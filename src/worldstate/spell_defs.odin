package worldstate

// Spells the inklib records define (magic_load.odin): charged and held castables, abilities, what a scroll
// casts, and enchantments (tagged `enchantment`). A spell is data: how it is used and delivered, what
// it costs, and the effects it applies. Keyed by form like effects, and not saved. spell_view answers for a
// definition or a plugin's record alike.

import "core:math"
import "core:strings"
import "../combat"
import "../formats/esm"
import "../gamedb"
import "../magicphys"

// Spell_Use is how a spell is used (spell-use gives each its behaviour).
Spell_Use :: enum u8 {
	Charged, // charge, then release
	Held,    // runs while held
	Passive, // an ability: it runs while its owner has it
}

Spell_Def :: struct {
	name:     string, // owned: its inklib id
	display:  string, // owned: the name menus show
	use:      Spell_Use,
	constant: bool, // a constant effect: its effects last until removed
	self:     bool, // it hits the caster: no shape
	shape:    magicphys.Shape,
	anchor:   string, // owned: where on the caster it leaves; "" = the chest
	cost:     f32,
	entries:  [dynamic]Spell_Entry,
	half_cost_perk: Form_ID, // the perk that makes it cost half (SpellHasCastingPerk)
}

// Spell_Entry is one effect a spell applies, with its numbers.
Spell_Entry :: struct {
	effect:     Form_ID,
	m, d:       f32, // d in seconds
	area:       f32, // feet
	direct:     bool, // only the actor the shape strikes
	conditions: Expr, // whether it works now: the subject is the target, the target the caster
}

// set_spell_def makes `d` the definition for its form, and takes it over.
set_spell_def :: proc(ws: ^World_State, db: ^gamedb.DB, form: Form_ID, d: Spell_Def) {
	if old, ok := &ws.content.spell_defs[form]; ok {free_spell_def(old)}
	ws.content.spell_defs[form] = d
	if db.form_kinds[form] == .Unknown {db.form_kinds[form] = .Spell} // Spell.Cast and `as Spell` reach it
}

// source_entries is what a defined spell, power, shout or item applies: Active_Effect.item counts in it.
source_entries :: proc(ws: ^World_State, source: Form_ID) -> ([]Spell_Entry, bool) {
	if d, ok := ws.content.spell_defs[source]; ok {return d.entries[:], true}
	if d, ok := ws.content.power_defs[source]; ok {return d.entries[:], true}
	if d, ok := ws.content.item_defs[source]; ok {return d.entries[:], true}
	return nil, false
}

// cast_cost is a spell's cost as `caster` casts it: the base times 1 - (skill x
// fMagicCasterPCSkillCostBase)^fMagicPCSkillCostScale in the spell's `school` ("" = none), then the
// caster's perks, the magiccost hooks (rt.hook) and its effects' on_cast: false, and the cast is refused.
// (hole npc-cast-cost :tags magic :sev polish) unsourced: how fMagicCasterSkillCostMult 0.5 and fMagicSkillCostScale 0.5 shape an NPC's cost; every actor uses the PC settings.
cast_cost :: proc(ws: ^World_State, db: ^gamedb.DB, caster, spell: Form_ID, school: string, cost: f32) -> (f32, bool) {
	cost := cost
	if school != "" {
		skill := max(av_current(ws, db, caster, school), 0)
		base := gamedb.setting_float(db, "fMagicCasterPCSkillCostBase", 0.0025)
		scale := gamedb.setting_float(db, "fMagicPCSkillCostScale", 0.65)
		cost *= 1 - math.pow(skill * base, scale)
	}
	n := hooked(cost)
	run_perks(ws, db, {owner = caster, tabs = {spell, 0}, effect = spell}, {{point = .Mod_Spell_Cost, part = &n.part}})
	if ws.hooks.magic_cost != nil && !ws.hooks.magic_cost(ws.hooks.data, caster, spell, &n) {return 0, false}
	if ws.hooks.own_cast != nil && !ws.hooks.own_cast(ws.hooks.data, caster, spell, &n) {return 0, false}
	return max(hooked_value(n), 0), true
}

// run_cast_behaviors runs on_cast for a cast that does not go through cast_cost: it costs nothing. False, and
// the cast is refused.
run_cast_behaviors :: proc(ws: ^World_State, caster, spell: Form_ID) -> bool {
	free := hooked(0)
	return ws.hooks.own_cast == nil || ws.hooks.own_cast(ws.hooks.data, caster, spell, &free)
}

// weapon_cost runs the attacker's perks, then the meleecost hooks, or archcost for a shot (rt.hook), on the
// Stamina an attack costs `actor`: false, and it is refused.
weapon_cost :: proc(ws: ^World_State, db: ^gamedb.DB, actor, weapon: Form_ID, kind: combat.Attack_Kind, ranged: bool, cost: f32) -> (f32, bool) {
	n := hooked(cost)
	if .Power in kind {run_perks(ws, db, {owner = actor, tabs = {weapon, 0}}, {{point = .Mod_Power_Attack_Stamina, part = &n.part}})}
	if ws.hooks.weapon_cost != nil && !ws.hooks.weapon_cost(ws.hooks.data, actor, weapon, kind, ranged, &n) {return 0, false}
	return max(hooked_value(n), 0), true
}

// Spell_View is what casting and the menus read of a spell, from its definition or its record.
Spell_View :: struct {
	display:  string, // borrowed
	castable: bool, // not an ability or a defined power; a plugin's power record is castable too
	power:    bool, // a power, a lesser power or a shout
	ability:  bool, // it runs while its owner has it
	passive:  bool, // an ability or a constant effect: its effects last until removed
	self:     bool, // its shape hits the caster
	cost:     f32,
	entries:  []gamedb.Magic_Effect_Ref, // a definition's are in the temp allocator
	defined:  bool,
}

spell_view :: proc(ws: ^World_State, db: ^gamedb.DB, spell: Form_ID) -> (v: Spell_View, ok: bool) {
	if d, has := ws.content.spell_defs[spell]; has {
		ability := d.use == .Passive
		record, _ := gamedb.spell_of(db, spell)
		return {
			display  = def_display_name(ws, spell),
			castable = !ability,
			power    = record.info.type == .Voice, // no `use` stands for it
			ability  = ability,
			passive  = ability || d.constant,
			self     = d.self,
			cost     = d.cost,
			entries  = entry_refs(d.entries[:]),
			defined  = true,
		}, true
	}
	if d, has := ws.content.power_defs[spell]; has { // Spell.Cast: its first word, with no cooldown
		entries := entry_refs(word_entries(d, 0)) if len(d.words) > 0 else nil
		return {display = def_display_name(ws, spell), power = true, self = d.self, entries = entries, defined = true}, true
	}
	sp := gamedb.spell_of(db, spell) or_return
	ability := sp.info.type == .Ability
	passive := ability || sp.info.cast_type == .Constant_Effect
	return {
		display  = gamedb.name_of(db, spell),
		castable = !ability,
		power    = sp.info.type == .Power || sp.info.type == .Lesser_Power || sp.info.type == .Voice,
		ability  = ability,
		passive  = passive,
		self     = sp.info.delivery == .Self,
		cost     = f32(sp.info.cost),
		entries  = sp.effects,
	}, true
}

// def_display_name is the name menus show for a defined spell, power or effect: its inklib id when it has
// none, "" when nothing defines the form.
def_display_name :: proc(ws: ^World_State, form: Form_ID) -> string {
	if d, ok := ws.content.spell_defs[form]; ok {return d.display if d.display != "" else d.name}
	if d, ok := ws.content.power_defs[form]; ok {return d.display if d.display != "" else d.name}
	return ws.content.effect_defs[form].name
}

// casting_perk is the perk that makes a spell cost half; 0 none.
casting_perk :: proc(ws: ^World_State, db: ^gamedb.DB, spell: Form_ID) -> Form_ID {
	if d, ok := ws.content.spell_defs[spell]; ok {return d.half_cost_perk}
	sp, _ := gamedb.spell_of(db, spell)
	return sp.half_cost_perk
}

// in_school reports whether an effect, or an effect of a spell, is of a skill's school (an actor value's index).
in_school :: proc(ws: ^World_State, db: ^gamedb.DB, form: Form_ID, skill: i32) -> bool {
	if mgef, ok := gamedb.magic_effect_of(db, form); ok && form not_in ws.content.effect_defs {return mgef.info.magic_skill == skill}
	school := strings.concatenate({"school.", strings.to_lower(esm.av_name(skill), context.temp_allocator)}, context.temp_allocator)
	if has_tag(ws, db, form, school) {return true}
	v, _ := spell_view(ws, db, form)
	for e in v.entries {
		if mgef, ok := gamedb.magic_effect_of(db, e.effect); ok && e.effect not_in ws.content.effect_defs && mgef.info.magic_skill == skill {return true}
	}
	return false
}

// spell_school_name is the magic school of a spell, by its first effect, or by its costliest for a plugin's
// record; "" for none.
spell_school_name :: proc(ws: ^World_State, db: ^gamedb.DB, spell: Form_ID) -> string {
	v, _ := spell_view(ws, db, spell)
	main := 0 if v.defined else gamedb.spell_costliest_effect(db, spell) or_else 0
	form := v.entries[main].effect if len(v.entries) > 0 else spell
	for school in ([?]string{"Alteration", "Conjuration", "Destruction", "Illusion", "Restoration"}) {
		skill, _ := gamedb.actor_value_number(school)
		if in_school(ws, db, form, skill) {return school}
	}
	return ""
}

@(private)
free_spell_def :: proc(d: ^Spell_Def) {
	delete(d.name)
	delete(d.display)
	delete(d.anchor)
	free_entries(d.entries)
}

@(private)
free_entries :: proc(entries: [dynamic]Spell_Entry) {
	for e in entries {free_expr(e.conditions)}
	delete(entries)
}
