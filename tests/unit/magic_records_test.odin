package unit_tests

// Magic that inklib records define: what the native Stat_Mods do to actor values, what a source's record
// becomes, how a later mod changes it, and what perks do to a number. Behaviors are in
// lua_behaviors_test.odin; the way from a plugin to a cast is in esm_importer_test.odin.

import "core:fmt"
import "core:mem"
import "core:slice"
import "core:testing"
import "../../src/combat"
import "../../src/conditions"
import "../../src/formats/esm"
import "../../src/formid"
import "../../src/gamedb"
import "../../src/worldstate"

_ :: conditions // it compiles the records' conditions

@(private = "file") TARGET :: gamedb.Form_ID(0x700)
@(private = "file") CASTER :: gamedb.Form_ID(0x701)

@(private = "file")
Bench :: struct {
	ws: worldstate.World_State,
	db: gamedb.DB,
}

@(private = "file")
bench_init :: proc(t: ^testing.T, b: ^Bench, mods: ..string, loc := #caller_location) {
	b.db.form_kinds = make(map[gamedb.Form_ID]gamedb.Form_Kind, context.temp_allocator)
	b.db.global_by_edid = make(map[string]gamedb.Form_ID, context.temp_allocator)
	b.db.global_by_edid["gamehour"] = formid.GAME_HOUR
	worldstate.init(&b.ws)
	set_records(t, &b.ws, ..mods, loc = loc)
	worldstate.load_magic(&b.ws, &b.db)
	for a in ([]gamedb.Form_ID{TARGET, CASTER}) {
		for av in ([]string{"Health", "Magicka"}) {worldstate.av_set_base(&b.ws, a, av, 100)}
	}
}

@(private = "file")
bench_destroy :: proc(b: ^Bench) {
	worldstate.destroy(&b.ws)
	if b.db.allocator.procedure != nil {gamedb.destroy(&b.db)}
}

@(private = "file")
form :: proc(b: ^Bench, kind, id: string) -> gamedb.Form_ID {return form_of(&b.ws, &b.db, kind, id)}

// lands starts an effect of `mods` on TARGET from CASTER, with the taper its definition gives.
@(private = "file")
lands :: proc(b: ^Bench, e: worldstate.Active_Effect) -> gamedb.Form_ID {
	e := e
	e.effect, e.target, e.caster = form(b, "magic_effect", "fx"), TARGET, CASTER
	if !e.lasts {e.taper = b.ws.content.effect_defs[e.effect].taper}
	return worldstate.start_effect(&b.ws, e)
}

@(private = "file")
wait :: proc(b: ^Bench, h: gamedb.Form_ID, seconds: f32) {
	for _ in 0 ..< int(seconds * 4) {worldstate.advance_effect(&b.ws, &b.db, h, 0.25)}
}

@(private = "file")
expect_av :: proc(t: ^testing.T, b: ^Bench, actor: gamedb.Form_ID, av: string, current, capacity: f32, loc := #caller_location) {
	got, most := worldstate.av_current(&b.ws, &b.db, actor, av), worldstate.av_max(&b.ws, &b.db, actor, av)
	testing.expectf(t, abs(got - current) < 0.01 && abs(most - capacity) < 0.01, "%s: %v of %v, want %v of %v", av, got, most, current, capacity, loc = loc)
}

@(private = "file")
EFFECT :: `{"verb": "define", "kind": "magic_effect", "id": "fx", "stat_mods": [`

@(test)
test_stat_mod_amounts :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, EFFECT + `{"stat": "Health", "detrimental": true}]}`)
	defer bench_destroy(&b)

	wait(&b, lands(&b, {magnitude = 10}), 1)
	expect_av(t, &b, TARGET, "Health", 90, 100) // no duration: once, and the change stays
	burn := lands(&b, {magnitude = 5, duration = 4})
	wait(&b, burn, 2)
	expect_av(t, &b, TARGET, "Health", 80, 100) // a duration: its magnitude each second
	wait(&b, burn, 9)
	expect_av(t, &b, TARGET, "Health", 70, 100) // it stops at its duration
}

// After its duration an amount goes on at weight * (1 - time / duration) ^ curve of its rate.
@(test)
test_stat_mod_taper :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, EFFECT + `{"stat": "Health", "detrimental": true, "taper_weight": 0.5, "taper_curve": 1, "taper_duration": 2}]}`)
	defer bench_destroy(&b)

	burn := lands(&b, {magnitude = 10, duration = 2})
	wait(&b, burn, 2)
	expect_av(t, &b, TARGET, "Health", 80, 100)
	wait(&b, burn, 1)
	expect_av(t, &b, TARGET, "Health", 76.25, 100) // 10 * 0.5 * (1 - 0.25)
	wait(&b, burn, 5)
	expect_av(t, &b, TARGET, "Health", 75, 100)
}

// A capacity is held while the effect runs. An amount that recovers is held too.
@(test)
test_stat_mod_capacity :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, EFFECT + `{"stat": "Health", "recover": true},
		{"stat": "Magicka", "knob": "capacity", "flat": 5, "scale": 2, "detrimental": true}]}`)
	defer bench_destroy(&b)

	hold := lands(&b, {magnitude = 10, duration = 2})
	wait(&b, hold, 1)
	expect_av(t, &b, TARGET, "Health", 110, 110)
	expect_av(t, &b, TARGET, "Magicka", 75, 75) // 5 + 2 * 10
	wait(&b, hold, 2)
	expect_av(t, &b, TARGET, "Health", 100, 100)
	expect_av(t, &b, TARGET, "Magicka", 100, 100)

	lands(&b, {magnitude = 20, lasts = true})
	expect_av(t, &b, TARGET, "Health", 120, 120)
}

// A dual effect moves a second stat by its weight; an absorb gives the caster what the target loses.
@(test)
test_stat_mod_pairs :: proc(t: ^testing.T) {
	{
		b: Bench
		bench_init(t, &b, EFFECT + `{"stat": "Health", "detrimental": true}, {"stat": "Magicka", "scale": 0.5, "detrimental": true}]}`)
		defer bench_destroy(&b)
		wait(&b, lands(&b, {magnitude = 20}), 1)
		expect_av(t, &b, TARGET, "Health", 80, 100)
		expect_av(t, &b, TARGET, "Magicka", 90, 100)
	}
	{
		b: Bench
		bench_init(t, &b, EFFECT + `{"stat": "Health", "knob": "amount", "detrimental": true}, {"stat": "Health", "knob": "amount", "on_caster": true}]}`)
		defer bench_destroy(&b)
		worldstate.av_damage(&b.ws, &b.db, CASTER, "Health", 50)
		wait(&b, lands(&b, {magnitude = 5, duration = 3}), 4)
		expect_av(t, &b, TARGET, "Health", 85, 100)
		expect_av(t, &b, CASTER, "Health", 65, 100)
	}
}

@(private = "file")
SOURCES :: `
	{"verb": "define", "kind": "magic_effect", "id": "burn", "tags": ["magic.fire", "hostile"], "stat_mods": [{"stat": "Health", "detrimental": true}]},
	{"verb": "define", "kind": "magic_effect", "id": "chill", "stat_mods": [{"stat": "Health", "detrimental": true}]},
	{"verb": "define", "kind": "spell", "id": "firebolt", "name": "Firebolt", "use": "charged", "cost": 40, "tags": ["tier.novice"],
	 "shape": {"form": "projectile", "speed": 2500}, "effects": [{"effect": "burn", "magnitude": 25}]},
	{"verb": "define", "kind": "spell", "id": "breath1", "effects": [{"effect": "burn", "magnitude": 50}]},
	{"verb": "define", "kind": "spell", "id": "breath2", "effects": [{"effect": "burn", "magnitude": 70}, {"effect": "chill", "magnitude": 1}]},
	{"verb": "define", "kind": "shout", "id": "breath", "spells": ["breath1", "breath2"], "recovery": [30, 50]},
	{"verb": "define", "kind": "enchantment", "id": "fiery", "cost": 12, "effects": [{"effect": "burn", "magnitude": 5}]},
	{"verb": "define", "kind": "consumable", "id": "draught", "consumable_type": "potion", "effects": [{"effect": "chill", "magnitude": 1}, {"effect": "burn", "magnitude": 2}]},
	{"verb": "define", "kind": "consumable", "id": "root", "consumable_type": "ingredient", "effects": [{"effect": "chill", "magnitude": 1}, {"effect": "burn", "magnitude": 2}]},
	{"verb": "define", "kind": "consumable", "id": "venom", "consumable_type": "poison", "effects": [{"effect": "chill", "magnitude": 4, "duration": 5}]},
	{"verb": "define", "kind": "consumable", "id": "scroll", "consumable_type": "scroll", "delivery": "self", "effects": [{"effect": "burn", "magnitude": 9}]}`

@(test)
test_magic_sources :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, SOURCES)
	defer bench_destroy(&b)
	c := &b.ws.content

	bolt := c.spell_defs[form(&b, "spell", "firebolt")]
	testing.expect(t, bolt.display == "Firebolt" && bolt.cost == 40 && bolt.use == .Charged, "the spell's own fields")
	testing.expect(t, bolt.shape.kind == .Projectile && bolt.shape.speed == 2500, "its shape")
	testing.expect(t, worldstate.has_tag(&b.ws, &b.db, form(&b, "spell", "firebolt"), "tier.novice"), "its tags")

	breath := c.power_defs[form(&b, "shout", "breath")]
	testing.expect_value(t, len(breath.words), 2)
	if len(breath.words) == 2 {
		testing.expect(t, breath.words[0].cooldown == 30 && breath.words[1].cooldown == 50, "a cooldown for each word")
		testing.expect(t, breath.words[0].count == 1 && breath.words[1].first == 1 && breath.words[1].count == 2, "each word has its spell's effects")
	}

	ench := form(&b, "enchantment", "fiery")
	testing.expect(t, c.spell_defs[ench].cost == 12 && worldstate.has_tag(&b.ws, &b.db, ench, "enchantment"), "an enchantment")

	testing.expect_value(t, len(c.item_defs[form(&b, "consumable", "draught")].entries), 2)
	testing.expect_value(t, len(c.item_defs[form(&b, "consumable", "root")].entries), 1) // eating gives the first effect alone
	venom := form(&b, "consumable", "venom")
	testing.expect(t, worldstate.has_tag(&b.ws, &b.db, venom, "poison"), "a poison")
	chill := form(&b, "magic_effect", "chill")
	testing.expect(t, !worldstate.has_tag(&b.ws, &b.db, chill, "poison"), "its effect is not one: other sources share it")
	for source in ([]gamedb.Form_ID{venom, ench}) {
		worldstate.start_effect(&b.ws, {spell = source, effect = chill, target = TARGET, caster = CASTER, duration = 5})
	}
	worldstate.dispel_tagged(&b.ws, &b.db, TARGET, "poison")
	for h in worldstate.effects_on(&b.ws, TARGET) {
		e := b.ws.effects[h]
		testing.expect(t, e.ended == (e.spell == venom), "a cure ends the poison alone")
	}
	scroll := form(&b, "consumable", "scroll")
	testing.expect(t, c.item_defs[scroll].use == .Hand && c.item_defs[scroll].casts == scroll, "a hand holds a scroll, which casts itself")
	testing.expect_value(t, len(c.spell_defs[scroll].entries), 1)
}

// A later mod changes one field with a patch and unsets one with clear; the others stay.
@(test)
test_magic_overrides :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, SOURCES, `
		{"verb": "patch", "kind": "spell", "id": "firebolt", "cost": 10, "clear": ["shape", "tags"]},
		{"verb": "patch", "kind": "magic_effect", "id": "burn", "stat_mods": [{"stat": "Magicka", "detrimental": true}]},
		{"verb": "patch", "kind": "shout", "id": "breath", "recovery": [3, 5]},
		{"verb": "patch", "kind": "enchantment", "id": "fiery", "effects": [{"effect": "chill", "magnitude": 8}]},
		{"verb": "patch", "kind": "consumable", "id": "venom", "clear": ["effects"]}`)
	defer bench_destroy(&b)
	c := &b.ws.content

	id := form(&b, "spell", "firebolt")
	bolt := c.spell_defs[id]
	testing.expect(t, bolt.cost == 10 && bolt.display == "Firebolt" && len(bolt.entries) == 1, "one field changes")
	testing.expect(t, bolt.shape.speed == 0 && !worldstate.has_tag(&b.ws, &b.db, id, "tier.novice"), "clear unsets the shape and the tags")
	burn := c.effect_defs[form(&b, "magic_effect", "burn")]
	testing.expect(t, len(burn.mods) == 1 && burn.mods[0].stat == "Magicka", "an effect's stat mods")
	breath := c.power_defs[form(&b, "shout", "breath")]
	testing.expect(t, len(breath.words) == 2 && breath.words[1].cooldown == 5, "a shout's cooldowns")
	fiery := c.spell_defs[form(&b, "enchantment", "fiery")]
	testing.expect(t, len(fiery.entries) == 1 && fiery.entries[0].effect == form(&b, "magic_effect", "chill"), "an enchantment's effects")
	testing.expect_value(t, len(c.item_defs[form(&b, "consumable", "venom")].entries), 0)
}

@(private = "file")
MENU :: `
	{"verb": "define", "kind": "magic_effect", "id": "frost", "tags": ["magic.frost", "school.destruction"]},
	{"verb": "define", "kind": "magic_effect", "id": "plain"},
	{"verb": "define", "kind": "spell", "id": "frostbolt", "name": "Frost Bolt", "cost": 25, "effects": [{"effect": "frost", "magnitude": 8}, {"effect": "plain"}]},
	{"verb": "define", "kind": "spell", "id": "unnamed", "effects": [{"effect": "plain"}]},
	{"verb": "define", "kind": "spell", "id": "hide", "name": "Thick Hide", "use": "passive", "effects": [{"effect": "plain"}]},
	{"verb": "define", "kind": "spell", "id": "cloak", "name": "Flame Cloak", "use": "power", "effects": [{"effect": "plain"}]},
	{"verb": "define", "kind": "spell", "id": "murmur", "use": "power"}`

// The magic menu shows a spell that only an inklib record defines: its name, cost, kind and school.
@(test)
test_spell_menu_views :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, MENU)
	defer bench_destroy(&b)
	frost, plain := form(&b, "magic_effect", "frost"), form(&b, "magic_effect", "plain")
	bolt, unnamed, hide := form(&b, "spell", "frostbolt"), form(&b, "spell", "unnamed"), form(&b, "spell", "hide")
	cloak, murmur := form(&b, "spell", "cloak"), form(&b, "spell", "murmur")

	v, ok := worldstate.spell_view(&b.ws, &b.db, bolt)
	testing.expect(t, ok && v.display == "Frost Bolt" && v.cost == 25, "its name and cost")
	testing.expect(t, v.castable && !v.power && !v.ability, "a hand casts it")
	testing.expect(t, len(v.entries) == 2 && v.entries[0].effect == frost && v.entries[0].magnitude == 8, "its effects")
	v, ok = worldstate.spell_view(&b.ws, &b.db, unnamed)
	testing.expect(t, ok && v.display == "unnamed" && v.castable, "its id when it has no name")
	v, ok = worldstate.spell_view(&b.ws, &b.db, hide)
	testing.expect(t, ok && v.ability && v.passive && !v.castable && !v.power, "nothing casts an ability")
	v, ok = worldstate.spell_view(&b.ws, &b.db, cloak)
	testing.expect(t, ok && v.display == "Flame Cloak" && v.power && !v.castable && len(v.entries) == 1, "a power")
	slots, either := worldstate.item_slots(&b.ws, &b.db, cloak)
	testing.expect(t, slots == {.Voice} && !either, "a defined power equips in Voice")

	testing.expect_value(t, worldstate.spell_school_name(&b.ws, &b.db, bolt), "Destruction")
	testing.expect_value(t, worldstate.spell_school_name(&b.ws, &b.db, unnamed), "")

	names := []struct {form: gamedb.Form_ID, name: string} {
		{bolt, "Frost Bolt"}, {unnamed, "unnamed"}, {cloak, "Flame Cloak"}, {murmur, "murmur"}, {plain, "plain"}, {TARGET, ""},
	}
	for n in names {testing.expect_value(t, worldstate.def_display_name(&b.ws, n.form), n.name)}

	for spell in ([]gamedb.Form_ID{bolt, cloak}) {
		worldstate.give_spell(&b.ws, &b.db, CASTER, spell)
		testing.expect(t, slice.contains(worldstate.spell_list(&b.ws, &b.db, CASTER), spell), "the actor knows it")
	}
}

// A plugin's spell record answers the same questions: its type makes it a power, its costliest effect its school.
@(test)
test_spell_menu_plugin_record :: proc(t: ^testing.T) {
	CHEAP, COSTLY :: gamedb.Form_ID(0x800), gamedb.Form_ID(0x801)
	b: Bench
	bench_init(t, &b, MENU)
	defer bench_destroy(&b)
	b.db.magic_effects = make(map[gamedb.Form_ID]gamedb.Magic_Effect, context.temp_allocator)
	b.db.spells = make(map[gamedb.Form_ID]gamedb.Spell, context.temp_allocator)
	b.db.names = make(map[gamedb.Form_ID]string, context.temp_allocator)
	b.db.magic_effects[CHEAP] = {info = {base_cost = 1, magic_skill = 18}} // Alteration
	b.db.magic_effects[COSTLY] = {info = {base_cost = 9, magic_skill = 22}} // Restoration
	effects := []gamedb.Magic_Effect_Ref{{effect = CHEAP}, {effect = COSTLY}}
	kinds := []struct {type: esm.Spell_Type, power: bool}{{.Spell, false}, {.Power, true}, {.Lesser_Power, true}, {.Voice, true}}
	for k, i in kinds {
		spell := gamedb.Form_ID(0x810 + i)
		b.db.spells[spell] = {info = {type = k.type, cost = 30}, effects = effects}
		b.db.names[spell] = "Mend"
		v, ok := worldstate.spell_view(&b.ws, &b.db, spell)
		testing.expectf(t, ok && v.power == k.power && v.display == "Mend" && v.cost == 30, "%v", k.type)
		testing.expect_value(t, worldstate.spell_school_name(&b.ws, &b.db, spell), "Restoration")
	}

	bolt := form(&b, "spell", "frostbolt")
	b.db.spells[bolt] = {info = {type = .Voice}}
	v, _ := worldstate.spell_view(&b.ws, &b.db, bolt)
	testing.expect(t, v.power, "a voice record stays a power when a definition has its form")
}

// entry is a perk_entry record of `perk`: `more` holds its value and its tabs.
@(private = "file")
entry :: proc(perk, id, point, func, more: string) -> string {
	return fmt.tprintf(`, {{"verb": "define", "kind": "perk_entry", "id": "%s", "perk": "%s", "entry_kind": "entry_point", "entry_point": "%s", "func": "%s", %s}`, id, perk, point, func, more)
}

@(private = "file")
hour_is :: proc(op: string, value: int) -> string {
	return fmt.tprintf(`{{"mode": "all", "groups": [{{"mode": "all", "items": [{{"pred": "GetGlobalValue", "op": "%s", "value": %d, "param1": "gamehour"}}]}}]}}`, op, value)
}

@(private = "file")
PERK :: `{"verb": "define", "kind": "perk", "id": "p"}`

@(private = "file")
strike :: proc(b: ^Bench, kind: combat.Attack_Kind = {}) -> (a: combat.Attack, spells: [dynamic]gamedb.Form_ID) {
	a = combat.attack(CASTER, TARGET, 0x900, kind)
	spells = make([dynamic]gamedb.Form_ID, context.temp_allocator)
	worldstate.perk_attack(&b.ws, &b.db, &a, &spells)
	return
}

@(test)
test_perk_attack_points :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, fmt.tprint(
		`{"verb": "define", "kind": "spell", "id": "stagger"}, `, PERK,
		entry("p", "e1", "mod_attack_damage", "multiply_value", `"value": 1.5`),
		entry("p", "e2", "calculate_my_critical_hit_chance", "add_value", `"value": 10`),
		entry("p", "e3", "calculate_my_critical_hit_damage", "multiply_value", `"value": 2`),
		entry("p", "e4", "mod_target_damage_resistance", "multiply_value", `"value": 0.25`),
		entry("p", "e5", "mod_sneak_attack_mult", "set_value", `"value": 6`),
		entry("p", "e6", "apply_combat_hit_spell", "select_spell", `"spell": "stagger"`),
		entry("p", "e7", "apply_bashing_spell", "select_spell", `"spell": "stagger"`),
		entry("p", "e8", "mod_power_attack_damage", "add_value", `"value": 0.25`),
		`, {"verb": "define", "kind": "perk", "id": "tough"}`,
		entry("tough", "t1", "mod_incoming_damage", "multiply_value", `"value": 0.5`),
		sep = ""))
	defer bench_destroy(&b)

	a, spells := strike(&b)
	testing.expect(t, a.damage == combat.KEEP && len(spells) == 0, "nobody has a perk")
	worldstate.perk_add(&b.ws, CASTER, form(&b, "perk", "p"))
	a, spells = strike(&b)
	testing.expect_value(t, a.damage, combat.Part{mult = 1.5})
	testing.expect_value(t, a.crit_chance, combat.Part{mult = 1, add = 10})
	testing.expect_value(t, a.crit_damage, combat.Part{mult = 2})
	testing.expect_value(t, a.armor_pen, combat.Part{mult = 0.25})
	testing.expect_value(t, a.sneak_mult, combat.Part{mult = 1, set = 6, has_set = true})
	testing.expect_value(t, a.power_mult, combat.Part{mult = 1, add = 0.25})
	testing.expect(t, len(spells) == 1 && spells[0] == form(&b, "spell", "stagger"), "the hit spell")
	_, spells = strike(&b, {.Bash})
	testing.expect_value(t, len(spells), 2) // and the bash's

	worldstate.perk_add(&b.ws, TARGET, form(&b, "perk", "tough"))
	a, _ = strike(&b)
	testing.expect_value(t, a.damage, combat.Part{mult = 0.75}) // the target's perk cuts it
}

// An entry runs while its conditions hold, and a tab on a form that is none fails. Of two that set one number,
// the lowest priority wins.
@(test)
test_perk_conditions_and_order :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, fmt.tprint(PERK,
		entry("p", "night", "mod_armor_rating", "multiply_value", fmt.tprint(`"value": 2, "tab_0": `, hour_is(">=", 20), sep = "")),
		entry("p", "held", "mod_power_attack_stamina", "multiply_value", fmt.tprint(`"value": 0.5, "tab_1": `, hour_is(">=", 0), sep = "")),
		entry("p", "low", "mod_armor_rating", "set_value", `"value": 7, "priority": 1`),
		entry("p", "high", "mod_armor_rating", "set_value", `"value": 9, "priority": 5`),
		sep = ""))
	defer bench_destroy(&b)
	worldstate.perk_add(&b.ws, CASTER, form(&b, "perk", "p"))

	rating :: proc(b: ^Bench, hour: f32) -> combat.Part {
		b.ws.globals[formid.GAME_HOUR] = hour
		part := combat.KEEP
		worldstate.perk_armor(&b.ws, &b.db, CASTER, 0x910, &part)
		return part
	}
	testing.expect_value(t, rating(&b, 12), combat.Part{mult = 1, set = 7, has_set = true})
	testing.expect_value(t, rating(&b, 22), combat.Part{mult = 2, set = 7, has_set = true})

	stamina, _ := worldstate.weapon_cost(&b.ws, &b.db, CASTER, 0x900, {.Power}, false, 40)
	testing.expect_value(t, stamina, 20)
	stamina, _ = worldstate.weapon_cost(&b.ws, &b.db, CASTER, 0, {.Power}, false, 40)
	testing.expect_value(t, stamina, 40) // no weapon for tab 1
	stamina, _ = worldstate.weapon_cost(&b.ws, &b.db, CASTER, 0x900, {}, false, 40)
	testing.expect_value(t, stamina, 40) // not a power attack
}

// The caster's perks change a spell's cost and what it lands with, then the target's. A magnitude multiplier
// lengthens an effect that power makes longer.
@(test)
test_perk_spell_points :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, fmt.tprint(SOURCES,
		`, {"verb": "define", "kind": "magic_effect", "id": "calm", "tags": ["power.duration"]}, `, PERK,
		entry("p", "cost", "mod_spell_cost", "multiply_value", `"value": 0.5`),
		entry("p", "power", "mod_spell_magnitude", "multiply_value", `"value": 1.5`),
		entry("p", "longer", "mod_spell_duration", "add_value", `"value": 2`),
		`, {"verb": "define", "kind": "perk", "id": "ward"}`,
		entry("ward", "in", "mod_incoming_spell_magnitude", "multiply_value", `"value": 0.5`),
		entry("ward", "short", "mod_incoming_spell_duration", "multiply_value", `"value": 0.5`),
		sep = ""))
	defer bench_destroy(&b)
	bolt := form(&b, "spell", "firebolt")
	land :: proc(t: ^testing.T, b: ^Bench, spell: gamedb.Form_ID, effect: string) -> (m, d: f32) {
		e := worldstate.Active_Effect{spell = spell, effect = form(b, "magic_effect", effect), target = TARGET, caster = CASTER, magnitude = 20, duration = 10}
		testing.expect(t, worldstate.land_effect(&b.ws, &b.db, &e), "it lands")
		return e.magnitude, e.duration
	}

	worldstate.perk_add(&b.ws, CASTER, form(&b, "perk", "p"))
	cost, _ := worldstate.cast_cost(&b.ws, &b.db, CASTER, bolt, "", 40)
	testing.expect_value(t, cost, 20)
	cost, _ = worldstate.cast_cost(&b.ws, &b.db, TARGET, bolt, "", 40)
	testing.expect_value(t, cost, 40) // the target has no perk
	m, d := land(t, &b, bolt, "burn")
	testing.expect(t, m == 30 && d == 12, "magnitude and duration")
	m, d = land(t, &b, bolt, "calm")
	testing.expectf(t, m == 20 && d == 18, "power lengthens it: m %v, d %v", m, d) // (10 + 2) * 1.5

	worldstate.perk_add(&b.ws, TARGET, form(&b, "perk", "ward"))
	m, d = land(t, &b, bolt, "burn")
	testing.expect(t, m == 15 && d == 6, "then the target's perks")
}

@(private = "file")
SCRIPTED :: `
	{"verb": "define", "kind": "spell", "id": "base/some_spell"},
	{"verb": "define", "kind": "magic_effect", "id": "fx", "scripts": [{"name": "OldScript", "props": [
		{"name": "Count", "prop_type": "int", "val_int": 3},
		{"name": "Target", "prop_type": "object", "val_ref": "base/some_spell"}]}]}`

// fx_scripts are the scripts of the effect "fx", from a DB that holds the records.
@(private = "file")
fx_scripts :: proc(b: ^Bench) -> []esm.Script_Attach {
	b.db = {}
	gamedb.load_all_records(&b.db, b.ws.content.records, nil, nil)
	return worldstate.effect_scripts(&b.db, form(b, "magic_effect", "fx"))
}

// An effect runs the scripts its record names, as the last mod left them.
@(test)
test_effect_scripts :: proc(t: ^testing.T) {
	{
		b: Bench
		bench_init(t, &b, SCRIPTED)
		defer bench_destroy(&b)
		scripts := fx_scripts(&b)
		testing.expect(t, len(scripts) == 1 && scripts[0].name == "OldScript" && len(scripts[0].props) == 2, "the record's script")
		if len(scripts) == 1 && len(scripts[0].props) == 2 {
			count, target := scripts[0].props[0], scripts[0].props[1]
			testing.expect(t, count.name == "Count" && count.kind == .Int && count.value.(i32) == 3, "an int")
			testing.expect_value(t, target.value.(esm.Prop_Object), esm.Prop_Object{form(&b, "spell", "base/some_spell"), -1})
		}
	}
	{
		b: Bench
		bench_init(t, &b, SCRIPTED, `{"verb": "patch", "kind": "magic_effect", "id": "fx", "scripts": [
			{"name": "NewScript", "props": [{"name": "Speed", "prop_type": "float", "val_float": 1.5}]}, {"name": "Gone", "removed": true}]}`)
		defer bench_destroy(&b)
		scripts := fx_scripts(&b)
		testing.expect(t, len(scripts) == 2 && scripts[0].name == "NewScript" && scripts[0].props[0].value.(f32) == 1.5, "a patch replaces the list")
		testing.expect(t, len(scripts) == 2 && esm.script_attach_removed(scripts[1]), "a script it takes off")
	}
	for patch in ([]string{`"clear": ["scripts"]`, `"scripts": []`}) {
		b: Bench
		bench_init(t, &b, SCRIPTED, fmt.tprintf(`{{"verb": "patch", "kind": "magic_effect", "id": "fx", %s}}`, patch))
		defer bench_destroy(&b)
		testing.expectf(t, len(fx_scripts(&b)) == 0, "%s leaves none", patch)
	}
}

// Every property type comes back as the importer wrote it.
@(test)
test_effect_script_props :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, `{"verb": "define", "kind": "spell", "id": "s"},
		{"verb": "define", "kind": "magic_effect", "id": "fx", "scripts": [{"name": "All", "props": [
			{"name": "a", "prop_type": "string", "val_text": "hi"},
			{"name": "b", "prop_type": "bool", "val_bool": true},
			{"name": "c", "prop_type": "object", "val_ref": "s", "val_int": 0},
			{"name": "d", "prop_type": "object_array", "val_list": ["s", "s#4", ""]},
			{"name": "e", "prop_type": "string_array", "val_list": ["x", "y"]},
			{"name": "f", "prop_type": "int_array", "val_list": ["-1", "2"]},
			{"name": "g", "prop_type": "float_array", "val_list": ["0.5", "2"]},
			{"name": "h", "prop_type": "bool_array", "val_list": ["true", "false"]},
			{"name": "i", "prop_type": "object"},
			{"name": "j", "prop_type": "nonsense"}]}]}`)
	defer bench_destroy(&b)
	scripts := fx_scripts(&b)
	if !testing.expect(t, len(scripts) == 1 && len(scripts[0].props) == 9, "each known type") {return}
	s := form(&b, "spell", "s")
	want := []esm.Prop_Value {
		"hi", true, esm.Prop_Object{s, 0}, []esm.Prop_Object{{s, -1}, {s, 4}, {0, -1}}, []string{"x", "y"},
		[]i32{-1, 2}, []f32{0.5, 2}, []bool{true, false}, esm.Prop_Object{0, -1},
	}
	for p, i in scripts[0].props {
		testing.expectf(t, fmt.tprint(p.value) == fmt.tprint(want[i]), "%s: %v, want %v", p.name, p.value, want[i])
	}
}

@(test)
test_effect_scripts_no_leaks :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		test_effect_scripts(t)
		test_effect_script_props(t)
	}
	for _, leak in track.allocation_map {testing.expectf(t, false, "leaked %d bytes from %v", leak.size, leak.location)}
	testing.expect_value(t, len(track.bad_free_array), 0)
}
