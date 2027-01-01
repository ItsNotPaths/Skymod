package worldstate

// Perks the inklib records define (magic_load.odin): the entry points of a perk that the engine asks for as
// an attack, a hit or a cast happens. An actor's perks change the parts of a number first; the Lua hooks
// (rt.hook) then change the same parts. Quest and ability entries still come from the plugin
// (gamedb/perk_entries.odin).
// (hole magic-perk-points :tags (magic player unclaimed) :sev gap) no moment asks for these: Mod_Spell_Range_To_Location (11 entries), Mod_Commanded_Actor_Limit (Twin Souls; the limit is the CommandedActorLimit AV), Apply_Sneaking_Spell, Apply_Reanimate_Spell and Mod_Shout_OK. The crafting, dual-cast, ward and soul points wait on their own holes.
// (hole swing-spell :tags combat :sev gap) no moment asks for Apply_Weapon_Swing_Spell (Quick Reflexes, 1 entry): it runs on the one blocking as an enemy power attacks, and no actor has a block or power-attack state.
// (hole perk-gap-conditions :tags (combat magic) :sev gap :needs (action-state-conditions)) an entry with a condition that has no engine body is left out: such a condition passes, so the entry would run on every hit.

import "core:slice"
import "../combat"
import "../gamedb"

Perk_Def :: struct {
	name:    string, // owned: its inklib id
	entries: [dynamic]Perk_Entry,
}

// Perk_Entry is one entry point of a perk.
Perk_Entry :: struct {
	point:    gamedb.Entry_Point,
	func:     gamedb.Perk_Function,
	priority: i32,
	value:    f32,
	stat:     string, // owned: the owner's actor value that Multiply_1_Plus_AV_Mult reads
	spell:    Form_ID, // Select_Spell's
	tabs:     [3]Expr, // its conditions on the owner, and on the moment's two other forms
}

// Perk_Moment is when perks run: whose, and the forms tabs 1 and 2 test. A tab with conditions
// fails on a form that is none (a fist has no weapon). `effect` answers the spell tests of tab 1.
Perk_Moment :: struct {
	owner:  Form_ID,
	tabs:   [2]Form_ID,
	effect: Form_ID,
}

// Perk_Part is a number that entries of `point` change. A multiplier goes to `mult` when it is set.
Perk_Part :: struct {
	point:      gamedb.Entry_Point,
	part, mult: ^combat.Part,
}

// run_perks runs the owner's perk entries for a moment, the highest priority first: of two Sets on one
// part the lowest priority wins. A Select_Spell entry adds its spell to `spells`.
run_perks :: proc(ws: ^World_State, db: ^gamedb.DB, m: Perk_Moment, parts: []Perk_Part, spells: ^[dynamic]Form_ID = nil) {
	if m.owner == 0 || len(ws.content.perk_defs) == 0 {return}
	Due :: struct {
		entry: Perk_Entry,
		part:  Perk_Part,
	}
	due := make([dynamic]Due, context.temp_allocator)
	for perk in perk_list(ws, db, m.owner) {
		for e in ws.content.perk_defs[perk].entries {
			for p in parts {
				if p.point == e.point {append(&due, Due{e, p})}
			}
		}
	}
	slice.stable_sort_by(due[:], proc(a, b: Due) -> bool {return a.entry.priority > b.entry.priority})
	for d in due {
		if perk_entry_holds(ws, db, d.entry, m) {change_part(ws, db, m.owner, d.entry, d.part, spells)}
	}
}

@(private = "file")
perk_entry_holds :: proc(ws: ^World_State, db: ^gamedb.DB, e: Perk_Entry, m: Perk_Moment) -> bool {
	asks := [3]Expr_Ask{{subject = m.owner, target = m.tabs[1]}, {subject = m.tabs[0], target = m.owner, effect = m.effect}, {subject = m.tabs[1], target = m.owner}}
	for expr, tab in e.tabs {
		if expr != nil && (asks[tab].subject == 0 || !expr_holds(ws, db, expr, asks[tab])) {return false}
	}
	return true
}

@(private = "file")
change_part :: proc(ws: ^World_State, db: ^gamedb.DB, owner: Form_ID, e: Perk_Entry, p: Perk_Part, spells: ^[dynamic]Form_ID) {
	mult := p.mult if p.mult != nil else p.part
	#partial switch e.func {
	case .Select_Spell:
		if spells != nil && e.spell != 0 {append(spells, e.spell)}
	case .Set_Value:
		p.part.set, p.part.has_set = e.value, true
	case .Add_Value:
		p.part.add += e.value
	case .Multiply_Value:
		mult.mult *= e.value
	case .Multiply_1_Plus_AV_Mult:
		mult.mult *= 1 + av_current(ws, db, owner, e.stat) * e.value
	}
}

// PERK_POINTS are the entry points that a moment asks for.
PERK_POINTS := bit_set[gamedb.Entry_Point; u128]{
	.Calculate_Weapon_Damage, .Mod_Attack_Damage, .Mod_Incoming_Damage, .Mod_Target_Damage_Resistance,
	.Calculate_My_Critical_Hit_Chance, .Calculate_My_Critical_Hit_Damage, .Mod_Power_Attack_Damage,
	.Mod_Power_Attack_Stamina, .Mod_Sneak_Attack_Mult, .Apply_Combat_Hit_Spell, .Apply_Bashing_Spell,
	.Mod_Armor_Rating, .Mod_Spell_Cost, .Mod_Spell_Magnitude, .Mod_Spell_Duration,
	.Mod_Incoming_Spell_Magnitude, .Mod_Incoming_Spell_Duration,
	.Mod_Player_Intimidation, .Mod_Bribe_Amount,
	.Mod_Alchemy_Effectiveness, .Mod_Ingredient_Effects_Learned, .Purify_Alchemy_Ingredients,
	.Mod_Tempering_Health, .Mod_Enchantment_Power, .Mod_Number_Of_Enchantments_Allowed,
}

// perk_attack runs both sides' perks on a weapon hit; `spells` gets the ones it puts on the target.
perk_attack :: proc(ws: ^World_State, db: ^gamedb.DB, a: ^combat.Attack, spells: ^[dynamic]Form_ID) {
	parts := [?]Perk_Part {
		{point = .Calculate_Weapon_Damage, part = &a.damage},
		{point = .Mod_Attack_Damage, part = &a.damage},
		{point = .Mod_Target_Damage_Resistance, part = &a.armor_pen},
		{point = .Calculate_My_Critical_Hit_Chance, part = &a.crit_chance},
		{point = .Calculate_My_Critical_Hit_Damage, part = &a.crit_damage},
		{point = .Mod_Power_Attack_Damage, part = &a.power_mult},
		{point = .Mod_Sneak_Attack_Mult, part = &a.sneak_mult},
		{point = .Apply_Combat_Hit_Spell, part = &a.damage},
		{point = .Apply_Bashing_Spell, part = &a.damage},
	}
	asked := parts[:] if .Bash in a.kind else parts[:len(parts) - 1]
	run_perks(ws, db, {owner = a.attacker, tabs = {a.weapon, a.target}}, asked, spells)
	run_perks(ws, db, {owner = a.target, tabs = {a.attacker, a.weapon}}, {{point = .Mod_Incoming_Damage, part = &a.damage}})
}

// perk_armor runs the wearer's perks on one worn piece's rating.
perk_armor :: proc(ws: ^World_State, db: ^gamedb.DB, wearer, item: Form_ID, rating: ^combat.Part) {
	run_perks(ws, db, {owner = wearer, tabs = {item, 0}}, {{point = .Mod_Armor_Rating, part = rating}})
}

// perk_effect runs the caster's perks on an effect that lands, then the target's. A multiplier on the
// magnitude lengthens an effect tagged power.duration instead.
@(private)
perk_effect :: proc(ws: ^World_State, db: ^gamedb.DB, e: Active_Effect, m, d: ^Hooked) {
	boost := &d.part if has_tag(ws, db, e.effect, "power.duration") else nil
	run_perks(ws, db, {e.caster, {e.spell, e.target}, e.effect}, {
		{.Mod_Spell_Magnitude, &m.part, boost},
		{.Mod_Spell_Duration, &d.part, nil},
	})
	run_perks(ws, db, {e.target, {e.spell, e.caster}, e.effect}, {
		{.Mod_Incoming_Spell_Magnitude, &m.part, boost},
		{.Mod_Incoming_Spell_Duration, &d.part, nil},
	})
}

@(private)
perk_temper_skill :: proc(ws: ^World_State, db: ^gamedb.DB, actor, item: Form_ID, skill: f32) -> f32 {
	part := combat.KEEP
	run_perks(ws, db, {owner = actor, tabs = {item, 0}}, {{point = .Mod_Tempering_Health, part = &part}})
	return combat.apply(part, skill)
}

@(private)
perk_bribe_amount :: proc(ws: ^World_State, db: ^gamedb.DB, target: Form_ID, raw: f32) -> i32 {
	part := combat.KEEP
	run_perks(ws, db, {owner = ws.player, tabs = {target, 0}}, {{point = .Mod_Bribe_Amount, part = &part}})
	return i32(max(combat.apply(part, raw), 0))
}

@(private)
perk_player_intimidation :: proc(ws: ^World_State, db: ^gamedb.DB, target: Form_ID, raw: f32) -> f32 {
	part := combat.KEEP
	run_perks(ws, db, {owner = ws.player, tabs = {target, 0}}, {{point = .Mod_Player_Intimidation, part = &part}})
	return combat.apply(part, raw)
}

ingredient_learn_count :: proc(ws: ^World_State, db: ^gamedb.DB, actor, ingr: Form_ID) -> i32 {
	part := combat.KEEP
	run_perks(ws, db, {owner = actor, tabs = {ingr, 0}}, {{point = .Mod_Ingredient_Effects_Learned, part = &part}})
	return max(i32(combat.apply(part, 1)), 1)
}

alchemy_effectiveness :: proc(ws: ^World_State, db: ^gamedb.DB, actor, effect: Form_ID) -> f32 {
	part := combat.KEEP
	run_perks(ws, db, {owner = actor, tabs = {effect, 0}, effect = effect}, {{point = .Mod_Alchemy_Effectiveness, part = &part}})
	return max(combat.apply(part, 1.0), 0.01)
}

purifies_alchemy :: proc(ws: ^World_State, db: ^gamedb.DB, actor: Form_ID) -> bool {
	part := combat.KEEP
	run_perks(ws, db, {owner = actor}, {{point = .Purify_Alchemy_Ingredients, part = &part}})
	return combat.apply(part, 0) > 0
}

enchantment_power_mult :: proc(ws: ^World_State, db: ^gamedb.DB, actor, item, ench: Form_ID, effect: Form_ID) -> f32 {
	part := combat.KEEP
	run_perks(ws, db, {owner = actor, tabs = {ench, item}, effect = effect}, {{point = .Mod_Enchantment_Power, part = &part}})
	return max(combat.apply(part, 1.0), 0.01)
}

max_enchantments_allowed :: proc(ws: ^World_State, db: ^gamedb.DB, actor, item: Form_ID) -> int {
	part := combat.KEEP
	run_perks(ws, db, {owner = actor, tabs = {item, 0}}, {{point = .Mod_Number_Of_Enchantments_Allowed, part = &part}})
	return max(int(combat.apply(part, 1)), 1)
}

@(private)
free_perk_def :: proc(d: ^Perk_Def) {
	delete(d.name)
	for e in d.entries {
		delete(e.stat)
		for t in e.tabs {free_expr(t)}
	}
	delete(d.entries)
}
