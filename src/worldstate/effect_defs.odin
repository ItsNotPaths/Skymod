package worldstate

// Magic effects the inklib records define (magic_load.odin): the engine's table of them, keyed by form. A
// definition stands in for its MGEF's numbers, tags, conditions, stacking and scripts. Its archetype's
// class still comes from the plugin. Not saved: each game start loads them again.

import "core:log"
import "core:math"
import "../combat"
import "../formats/esm"
import "../gamedb"

Stat_Mod :: esm.Stat_Mod

Effect_Def :: struct {
	name:        string, // owned: its inklib id
	mods:        []Stat_Mod, // owned
	resist:      string, // owned: the AV that resists it (GetResistance); "" none
	stack:       Stack_Rule,
	nostack:     string, // owned: its group, where only the strongest runs; "" none
	taper:       f32, // seconds a timed copy goes on after its duration
	level_cap:   bool, // it lands only on a target whose level is at most its magnitude
	immune:      []string, // owned: a target with one of these tags stops it
	dispels:     []string, // owned: the tags it dispels as it lands
	conditions:  Expr, // what lets it land: the subject is the one hit, the target its caster
	behaviors:   []Effect_Behavior, // owned: they run in this order
}

// Effect_Behavior is one Lua behavior attached to an effect (an effect_behavior record).
Effect_Behavior :: struct {
	id:     string, // owned: its inklib id
	module: string, // owned: its Lua behavior module's ID
	params: []Behavior_Param, // owned
	hooks:  Effect_Hooks, // the VM pins them from `module`; unpinned with the definition
}

// Behavior_Param is one field of a behavior's fx.params.
Behavior_Param :: struct {
	name:  string, // owned
	value: Script_Value, // owned
}

// Script_Fn is a Lua function the VM pinned (a luaL_ref handle); 0 = unset.
Script_Fn :: distinct i32

// Effect_Hooks are the callbacks of an effect's behavior module, in the order an effect reaches them.
Effect_Hooks :: struct {
	on_cast, on_land, on_hit, on_start, on_tick, on_finish: Script_Fn,
}

// Stack_Rule is what a defined effect does when the same caster lands it again from the same source.
Stack_Rule :: enum u8 {
	Restart, // the running copy ends and the new one starts
	Add,     // both run (lingering poisons, weakness)
	Keep,    // the running copy stays and the new one does not land (No Recast)
}

// Hooked is a number at an engine moment, and what perks and hooks made of it.
Hooked :: struct {
	value:      f32,
	using part: combat.Part,
}

hooked :: proc(value: f32) -> Hooked {return {value, combat.KEEP}}

hooked_value :: proc(n: Hooked) -> f32 {return combat.apply(n.part, n.value)}

// Hooks run the Lua hooks (rt.hook; the VM sets them) after the perks, on the same parts; each false to stop
// its moment. magic_hit runs the magichit hooks, then own_hit the effect's own on_land and on_hit. An
// effect never starts another: a spell names all its effects.
// magic_cost runs magiccost, then own_cast the on_cast of the spell's effects. weapon_cost runs meleecost or
// archcost, and weapon_hit meleehit or archhit, by `ranged`; weapon_hit gives back the spells its hooks put on
// the target. armor_hit runs armorhit on one worn piece, and cannot stop anything.
// unpin releases a definition's callback. quest_var reads a quest script's member, for conditions.
Hooks :: struct {
	data:        rawptr,
	magic_hit:   proc(data: rawptr, e: ^Active_Effect, m, d: ^Hooked) -> bool,
	own_hit:     proc(data: rawptr, def: ^Effect_Def, e: ^Active_Effect) -> bool,
	magic_cost:  proc(data: rawptr, caster, spell: Form_ID, cost: ^Hooked) -> bool,
	own_cast:    proc(data: rawptr, caster, spell: Form_ID, cost: ^Hooked) -> bool,
	weapon_cost: proc(data: rawptr, actor, weapon: Form_ID, kind: combat.Attack_Kind, ranged: bool, cost: ^Hooked) -> bool,
	weapon_hit:  proc(data: rawptr, a: ^combat.Attack, ranged: bool, spells: ^[dynamic]Form_ID) -> bool,
	armor_hit:   proc(data: rawptr, wearer, item: Form_ID, rating: ^combat.Part),
	unpin:       proc(data: rawptr, fn: Script_Fn),
	quest_var:   proc(data: rawptr, quest: Form_ID, name: string) -> (f32, bool),
}

// set_effect_def makes `d` the definition for its form, and takes it over.
set_effect_def :: proc(ws: ^World_State, db: ^gamedb.DB, form: Form_ID, d: Effect_Def) {
	if old, ok := &ws.content.effect_defs[form]; ok {free_effect_def(&ws.hooks, old)}
	ws.content.effect_defs[form] = d
	if db.form_kinds[form] == .Unknown {db.form_kinds[form] = .MagicEffect} // `as MagicEffect`
}

// land_effect runs the perks and hooks on an effect's numbers as it lands, then a defined effect's own
// rules. False, and it does not start.
land_effect :: proc(ws: ^World_State, db: ^gamedb.DB, e: ^Active_Effect) -> bool {
	m, d := hooked(e.magnitude), hooked(e.duration)
	perk_effect(ws, db, e^, &m, &d)
	if ws.hooks.magic_hit != nil && !ws.hooks.magic_hit(ws.hooks.data, e, &m, &d) {return false}
	e.magnitude, e.duration = hooked_value(m), hooked_value(d)
	if def, defined := &ws.content.effect_defs[e.effect]; defined {land_defined(ws, db, def, e) or_return}
	if math.is_nan(e.duration) || math.is_inf(e.duration) { // a timed effect must end: only its source makes one last
		log.warnf("effect %X: landing set d to %v; it applies once", e.effect, e.duration)
		e.duration = 0
	}
	return true
}

@(private = "file")
land_defined :: proc(ws: ^World_State, db: ^gamedb.DB, def: ^Effect_Def, e: ^Active_Effect) -> bool {
	if def.level_cap && f32(actor_level(ws, db, e.target)) > e.magnitude {return false}
	for tag in def.immune {
		if has_tag(ws, db, e.target, tag) {return false}
	}
	expr_holds(ws, db, def.conditions, {subject = e.target, target = e.caster}) or_return
	if effect_has_hit_hooks(def^) && ws.hooks.own_hit != nil {ws.hooks.own_hit(ws.hooks.data, def, e) or_return}
	for tag in def.dispels {dispel_tagged(ws, db, e.target, tag)}
	return true
}

effect_has_hit_hooks :: proc(d: Effect_Def) -> bool {
	for b in d.behaviors {
		if b.hooks.on_land != 0 || b.hooks.on_hit != 0 {return true}
	}
	return false
}

// effect_resistance is the AV that resists `effect`: its definition's, else its record's; "" none.
effect_resistance :: proc(ws: ^World_State, db: ^gamedb.DB, effect: Form_ID) -> string {
	if d, ok := ws.content.effect_defs[effect]; ok {return d.resist}
	mgef, _ := gamedb.magic_effect_of(db, effect)
	return esm.av_name(mgef.info.resist_av)
}

// effect_scripts are the scripts an effect's instance runs: its own, and its archetype's class, with what
// the archetype names as its property (the actor a summon places, the bound weapon, a cloak's spell). They
// belong to the DB.
effect_scripts :: proc(db: ^gamedb.DB, effect: Form_ID, allocator := context.temp_allocator) -> []esm.Script_Attach {
	scripts := make([dynamic]esm.Script_Attach, allocator)
	append(&scripts, ..gamedb.form_scripts(db, effect))
	mgef, _ := gamedb.magic_effect_of(db, effect)
	class := gamedb.archetype_class(mgef.info.archetype)
	if class == "" {return scripts[:]}
	name: string
	#partial switch mgef.info.archetype {
	case .Summon_Creature: name = "Summon"
	case .Bound_Weapon:    name = "Weapon"
	case .Cloak:           name = "Spell"
	}
	props: []esm.Script_Prop
	if name != "" && mgef.related != 0 {
		props = make([]esm.Script_Prop, 1, allocator)
		props[0] = {name = name, kind = .Object, status = 1, value = esm.Prop_Object{form = mgef.related, alias = -1}}
	}
	append(&scripts, esm.Script_Attach{name = class, props = props})
	return scripts[:]
}

// unpin_effect_hooks releases a definition's callbacks.
unpin_effect_hooks :: proc(hooks: ^Hooks, d: ^Effect_Def) {
	for &b in d.behaviors {
		if hooks != nil && hooks.unpin != nil {
			for fn in transmute([size_of(Effect_Hooks) / size_of(Script_Fn)]Script_Fn)b.hooks {
				if fn != 0 {hooks.unpin(hooks.data, fn)}
			}
		}
		b.hooks = {}
	}
}

@(private)
free_effect_def :: proc(hooks: ^Hooks, d: ^Effect_Def) {
	unpin_effect_hooks(hooks, d)
	for m in d.mods {delete(m.stat)}
	delete(d.mods)
	for b in d.behaviors {
		delete(b.id)
		delete(b.module)
		for p in b.params {
			delete(p.name)
			free_script_value(p.value)
		}
		delete(b.params)
	}
	delete(d.behaviors)
	for s in ([]string{d.name, d.resist, d.nostack}) {delete(s)}
	free_tags(d.immune)
	free_tags(d.dispels)
	free_expr(d.conditions)
}
