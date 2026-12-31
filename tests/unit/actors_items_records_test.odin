package unit_tests

// Requirement tests for the actors and items of the inklib records: what a plugin says about an actor, a faction
// or an item is what gamedb answers once the plugin is imported, and mods add to one record side by side.

import "core:fmt"
import "core:mem"
import "core:slice"
import "core:testing"
import "../../src/formats/esm"
import "../../src/formid"
import "../../src/gamedb"
import conv "../../src/installer/converters"

@(private = "file")
Form :: enum u32 {
	Iron = 0x801,
	Gold,
	Metal, // keyword
	Hour, // global
	Right, // equip type
	Left,
	Both,
	Walk, // movement type
	Voice,
	Nord,
	Warrior,
	Guild,
	Thieves,
	Chest,
	Jail,
	Bandit,
	Sword,
	Arrow,
	Helmet,
	Potion,
	Berry,
	Barrel,
	Loot,
	Foes,
	Spells,
	Kit,
	Set,
	Forge, // keyword
	Ingot,
	Buckle,
}

@(private = "file")
id_of :: proc(f: Form) -> gamedb.Form_ID {return gamedb.Form_ID(f)}

@(private = "file")
link :: proc(tag: string, f: Form) -> []u8 {return sub(tag, raw(f))}

@(private = "file")
name :: proc(s: string) -> []u8 {return sub("FULL", zstr(s))}

@(private = "file")
metal :: proc() -> []u8 {return cat(sub("KSIZ", raw(u32(1))), link("KWDA", .Metal))}

@(private = "file")
row :: proc(level: u32, item: Form, count: u32) -> []u8 {return sub("LVLO", raw(level), raw(item), raw(count))}

@(private = "file")
hour_test :: proc(op: esm.Condition_Op, flags: esm.Condition_Flags, hour: f32) -> []u8 {
	return global_ctda(op, flags, transmute(u32)hour, u32(Form.Hour), .Subject)
}

@(private = "file")
padded :: proc(size: int, at: ..struct {offset: int, bytes: []u8}) -> []u8 {
	out := make([]u8, size, context.temp_allocator)
	for part in at {copy(out[part.offset:], part.bytes)}
	return out
}

@(private = "file")
record :: proc(type: string, form: Form, fields: ..[]u8) -> []u8 {return rec(type, u32(form), edid(fmt.tprintf("Test%v", form)), cat(..fields))}

// world_plugin has one of each kind.
@(private = "file")
world_plugin :: proc() -> []u8 {
	race := padded(128, {0, {6, 10, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0}}, {16, raw([4]f32{1.03, 1, 1, 1})}, {36, raw([3]f32{50, 40, 30})})
	class := padded(36, {4, {6, 75, 3}}, {24, raw(f32(0.2))}, {32, {4, 1, 2}})
	acbs := padded(24, {0, raw(u32(esm.ACBS_UNIQUE))}, {4, raw([2]i16{-5, 7})}, {8, raw([4]u16{12, 2, 20, 110})}, {20, raw(i16(33))})
	aidt := padded(20, {0, {2, 3, 50, 0, 0, 1, 1}}, {8, raw([3]u32{900, 600, 300})})
	stats := padded(52, {0, {25, 30}}, {18, {5}}, {36, raw([3]u16{100, 60, 70})})
	sword := padded(100, {0, {1}}, {4, raw([2]f32{1.1, 0.9})}, {76, raw(i32(6))})
	crime := padded(20, {0, {1, 0}}, {2, raw([4]u16{1000, 40, 5, 25})}, {12, raw(f32(0.5))}, {16, raw([2]u16{100, 1000})})
	return plugin_file({},
		misc(u32(Form.Iron), "TestIron"), misc(u32(Form.Gold), "TestGold"), misc(u32(Form.Jail), "TestJail"),
		record("KYWD", .Metal), record("KYWD", .Forge),
		record("GLOB", .Hour, sub("FNAM", {'f'}), sub("FLTV", raw(f32(12.5)))),
		record("EQUP", .Right), record("EQUP", .Left),
		record("EQUP", .Both, sub("PNAM", raw([2]Form{.Right, .Left})), sub("DATA", raw(u32(1)))),
		record("MOVT", .Walk, sub("SPED", padded(44, {16, raw([2]f32{80, 370})}))),
		record("VTYP", .Voice, sub("DNAM", {1})),
		record("RACE", .Nord, name("Nord"), sub("DESC", zstr("Tall")), metal(), sub("DATA", race),
			sub("MNAM"), sub("ANAM", zstr("male.nif")), sub("FNAM"), sub("ANAM", zstr("female.nif")),
			sub("VTCK", raw([2]Form{.Voice, .Voice})), link("WKMV", .Walk), link("RNMV", .Walk)),
		record("CLAS", .Warrior, name("Warrior"), sub("DESC", zstr("Fights")), sub("DATA", class)),
		record("CONT", .Chest),
		record("FACT", .Thieves),
		record("FACT", .Guild, name("Guild"), sub("DATA", raw(u32(esm.FACT_VENDOR))),
			sub("XNAM", raw(Form.Thieves), raw(i32(-20)), raw(esm.Combat_Reaction.Enemy)),
			sub("XNAM", raw(Form.Guild), raw(i32(10)), raw(esm.Combat_Reaction.Ally)),
			sub("CRVA", crime), link("JAIL", .Jail), link("STOL", .Chest), link("CRGR", .Set), link("JOUT", .Kit),
			sub("RNAM", raw(u32(0))), sub("MNAM", zstr("Brother")), sub("FNAM", zstr("Sister")),
			sub("RNAM", raw(u32(1))), sub("MNAM", zstr("Master")),
			link("VENC", .Chest), sub("VENV", raw([6]u16{8, 20, 0, 0, 0, 0})),
			hour_test(.Greater, {.Or}, 8), hour_test(.Less, {}, 2), hour_test(.NotEqual, {}, 13)),
		record("NPC_", .Bandit, name("Bandit"), metal(), sub("OBND", raw([6]i16{-22, -14, 0, 22, 14, 128})), sub("ACBS", acbs),
			sub("SNAM", raw(Form.Guild), {1, 0, 0, 0}), link("RNAM", .Nord), link("CNAM", .Warrior), link("VTCK", .Voice),
			link("DOFT", .Kit), link("SOFT", .Kit), link("GNAM", .Set), link("CRIF", .Guild), link("DPLT", .Set), link("ECOR", .Set),
			sub("CNTO", raw(Form.Gold), raw(i32(9))), sub("AIDT", aidt), sub("DNAM", stats)),
		record("WEAP", .Sword, name("Sword"), metal(), link("ETYP", .Right), sub("DATA", raw(u32(25)), raw(f32(9)), raw(u16(7))), sub("DNAM", sword)),
		record("AMMO", .Arrow, name("Arrow"), sub("DATA", raw([2]u32{}), raw(f32(8)), raw(u32(1)))),
		record("ARMO", .Helmet, name("Helmet"), metal(), link("ETYP", .Both), sub("BOD2", raw([2]u32{2, u32(esm.Armor_Type.Heavy)})),
			sub("DATA", raw(u32(60)), raw(f32(5))), sub("DNAM", raw(i32(1500)))),
		record("ALCH", .Potion, name("Potion"), sub("DATA", raw(f32(0.5))), sub("ENIT", raw([5]u32{17, 0, 0, 0, 0}))),
		record("INGR", .Berry, name("Berry"), sub("DATA", raw(u32(3)), raw(f32(0.1)))),
		record("CONT", .Barrel, name("Barrel"), sub("CNTO", raw(Form.Gold), raw(i32(2))), sub("CNTO", raw(Form.Iron), raw(i32(4))), sub("DATA", {2})),
		record("LVLI", .Loot, sub("LVLD", {10}), sub("LVLF", {1}), link("LVLG", .Hour), row(1, .Iron, 1), row(1, .Iron, 1), row(5, .Gold, 3)),
		record("LVLN", .Foes, row(1, .Bandit, 1)),
		record("LVSP", .Spells),
		record("OTFT", .Kit, sub("INAM", raw([2]Form{.Helmet, .Sword}))),
		record("FLST", .Set, link("LNAM", .Gold), link("LNAM", .Iron), link("LNAM", .Gold), link("LNAM", .Arrow)),
		record("COBJ", .Ingot, sub("CNTO", raw(Form.Iron), raw(i32(2))), hour_test(.GreaterOrEqual, {}, 6), link("CNAM", .Gold), link("BNAM", .Forge), sub("NAM1", raw(u16(3)))),
		record("COBJ", .Buckle, link("CNAM", .Helmet), link("BNAM", .Forge), sub("NAM1", raw(u16(1)))))
}

// load_world imports the plugin and gives an empty DB its records and those of the authored mods.
@(private = "file")
load_world :: proc(t: ^testing.T, fx: Import_Fixture) -> (db: gamedb.DB) {
	put_file(t, fx, "World.esm", world_plugin())
	run_import(t, fx, "World.esm")
	records := open_import(t, fx, "world.esm")
	defer conv.close_records(&records) // the DB keeps no view of them
	gamedb.load_actors_items(&db, records.state, records.forms)
	return
}

@(private = "file")
expect_item :: proc(t: ^testing.T, db: ^gamedb.DB, form: Form, title: string, value: i32, weight: f32, kind: gamedb.Form_Kind, loc := #caller_location) {
	id := id_of(form)
	testing.expect_value(t, db.names[id], title, loc)
	testing.expect_value(t, db.base_value[id], value, loc)
	testing.expect_value(t, db.base_weight[id], weight, loc)
	testing.expect_value(t, db.form_kinds[id], kind, loc)
}

@(private = "file")
expect_forms :: proc(t: ^testing.T, got: []gamedb.Form_ID, want: ..Form, loc := #caller_location) {
	same := len(got) == len(want)
	for f, i in want {same = same && got[i] == id_of(f)}
	testing.expectf(t, same, "got %x, want %v", got, want, loc = loc)
}

@(private = "file")
expect_hour :: proc(t: ^testing.T, c: gamedb.Condition, op: esm.Condition_Op, flags: esm.Condition_Flags, hour: f32, loc := #caller_location) {
	want := gamedb.Condition{function = 74, op = op, flags = flags, value = hour, param1 = u64(Form.Hour), param3 = -1} // GetGlobalValue
	testing.expect_value(t, c, want, loc)
}

@(test)
test_records_actors_keep_what_the_plugin_says :: proc(t: ^testing.T) {
	fx := start_import(t, "actors")
	defer finish_import(&fx)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)

	race := db.races[id_of(.Nord)]
	testing.expect_value(t, race.description, "Tall")
	testing.expect_value(t, race.skeletons, [2]string{"male.nif", "female.nif"})
	testing.expect_value(t, race.voices, [2]gamedb.Form_ID{id_of(.Voice), id_of(.Voice)})
	testing.expect(t, race.walk == id_of(.Walk) && race.run == id_of(.Walk), "movement types")
	testing.expect(t, race.info.height_male == 1.03 && race.info.health == 50 && race.info.stamina == 30, "race stats")
	testing.expect_value(t, race.info.bonus_count, 1)
	testing.expect_value(t, race.info.bonuses[0], esm.Race_Skill_Bonus{6, 10})
	expect_forms(t, db.keywords[id_of(.Nord)], .Metal)
	testing.expect_value(t, db.movement[id_of(.Walk)], [2]f32{80, 370})
	testing.expect_value(t, db.voice_types[id_of(.Voice)], 1)
	testing.expect_value(t, db.voice_edids[id_of(.Voice)], "testvoice")

	class := db.classes[id_of(.Warrior)]
	testing.expect_value(t, class.description, "Fights")
	testing.expect(t, class.info.training_skill == 6 && class.info.training_level == 75 && class.info.skill_weights[0] == 3, "class skills")
	testing.expect(t, class.info.bleedout_default == 0.2 && class.info.health_weight == 4 && class.info.stamina_weight == 2, "class weights")

	a := db.actors[id_of(.Bandit)]
	testing.expect_value(t, db.names[id_of(.Bandit)], "Bandit")
	testing.expect_value(t, db.form_kinds[id_of(.Bandit)], gamedb.Form_Kind.ActorBase)
	testing.expect_value(t, a.flags, esm.ACBS_UNIQUE)
	testing.expect_value(t, [4]u16{a.level, a.calc_min, a.calc_max, a.speed_mult}, [4]u16{12, 2, 20, 110})
	testing.expect_value(t, [3]i16{a.magicka_off, a.stamina_off, a.health_off}, [3]i16{-5, 7, 33})
	testing.expect_value(t, [3]u16{a.base_health, a.base_magicka, a.base_stamina}, [3]u16{100, 60, 70})
	testing.expect(t, a.skills[1] == 30 && a.skill_offsets[0] == 5, "skills")
	testing.expect(t, a.race == id_of(.Nord) && a.class == id_of(.Warrior) && a.voice == id_of(.Voice), "race, class and voice")
	testing.expect(t, a.outfit == id_of(.Kit) && a.sleep_outfit == id_of(.Kit) && a.gift_filter == id_of(.Set), "outfits and gifts")
	testing.expect(t, a.crime_faction == id_of(.Guild) && a.default_packages == id_of(.Set) && a.overrides.combat == id_of(.Set), "crime and packages")
	testing.expect_value(t, a.bounds, [2][3]f32{{-22, -14, 0}, {22, 14, 128}})
	testing.expect_value(t, a.ai, [6]u8{2, 3, 50, 0, 0, 1})
	testing.expect_value(t, a.aggro, esm.Aggro{true, 900, 600, 300})
	testing.expect(t, slice.equal(a.factions, []gamedb.Faction_Membership{{id_of(.Guild), 1}}), "factions")
	testing.expect(t, slice.equal(a.inventory, []gamedb.Content_Entry{{id_of(.Gold), 9}}), "inventory")
}

@(test)
test_records_faction_keeps_its_ties_ranks_crime_and_shop :: proc(t: ^testing.T) {
	fx := start_import(t, "factions")
	defer finish_import(&fx)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)

	f := db.factions[id_of(.Guild)]
	testing.expect(t, slice.equal(f.relations, []gamedb.Faction_Relation{{id_of(.Thieves), -20, .Enemy}, {id_of(.Guild), 10, .Ally}}), "relations")
	testing.expect_value(t, len(f.ranks), 2)
	if len(f.ranks) == 2 {
		testing.expect_value(t, f.ranks[0], gamedb.Faction_Rank{0, "Brother", "Sister"})
		testing.expect_value(t, f.ranks[1], gamedb.Faction_Rank{1, "Master", ""})
	}
	testing.expect(t, f.has_crime && !db.factions[id_of(.Thieves)].has_crime, "only one has a crime table")
	testing.expect_value(t, f.crime, esm.Crime_Values{arrest = true, murder = 1000, assault = 40, trespass = 5, pickpocket = 25, escape = 100, werewolf = 1000, steal_multiplier = 0.5})
	testing.expect(t, f.jail == id_of(.Jail) && f.stolen_chest == id_of(.Chest) && f.crime_group == id_of(.Set) && f.jail_outfit == id_of(.Kit), "jail")
	testing.expect(t, f.vendor.start == 8 && f.vendor.end == 20, "shop hours")
	testing.expect(t, db.vendor_chests[id_of(.Chest)], "vendor chest")
	testing.expect_value(t, len(f.vendor.conditions), 3)
	if len(f.vendor.conditions) == 3 {
		expect_hour(t, f.vendor.conditions[0], .Greater, {.Or}, 8)
		expect_hour(t, f.vendor.conditions[1], .Less, {}, 2)
		expect_hour(t, f.vendor.conditions[2], .NotEqual, {}, 13)
	}
}

@(test)
test_records_items_and_lists_keep_what_the_plugin_says :: proc(t: ^testing.T) {
	fx := start_import(t, "items")
	defer finish_import(&fx)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)

	expect_item(t, &db, .Sword, "Sword", 25, 9, .Weapon)
	expect_item(t, &db, .Arrow, "Arrow", 1, 0, .Unknown)
	expect_item(t, &db, .Helmet, "Helmet", 60, 5, .Armor)
	expect_item(t, &db, .Potion, "Potion", 17, 0.5, .Potion)
	expect_item(t, &db, .Berry, "Berry", 3, 0.1, .Ingredient)
	expect_forms(t, db.keywords[id_of(.Sword)], .Metal)

	sword, arrow, helmet := db.equip_slots[id_of(.Sword)], db.equip_slots[id_of(.Arrow)], db.equip_slots[id_of(.Helmet)]
	testing.expect(t, sword.kind == .Weapon && sword.etyp == id_of(.Right) && sword.weapon_type == 1 && sword.damage == 7, "sword")
	testing.expect(t, sword.gear.speed == 1.1 && sword.gear.reach == 0.9 && sword.gear.skill == 6, "sword stats")
	testing.expect(t, arrow.kind == .Ammo && arrow.damage == 8, "arrow")
	testing.expect(t, helmet.kind == .Armor && helmet.etyp == id_of(.Both) && helmet.biped == 2, "helmet")
	testing.expect(t, helmet.gear.armor_rating == 15 && helmet.gear.armor_type == .Heavy, "helmet stats")
	expect_forms(t, db.equip_types[id_of(.Both)].parents, .Right, .Left)
	testing.expect(t, db.equip_types[id_of(.Both)].use_all && !db.equip_types[id_of(.Right)].use_all, "both hands")

	testing.expect(t, slice.equal(db.containers[id_of(.Barrel)], []gamedb.Content_Entry{{id_of(.Gold), 2}, {id_of(.Iron), 4}}), "barrel")
	testing.expect(t, id_of(.Chest) in db.containers, "an empty container is a container")
	testing.expect(t, db.respawning_containers[id_of(.Barrel)] && !db.respawning_containers[id_of(.Chest)], "respawns")

	loot := db.leveled_lists[id_of(.Loot)]
	testing.expect(t, loot.chance_none == 10 && loot.flags == 1 && loot.chance_global == id_of(.Hour), "loot rolls")
	testing.expect(t, slice.equal(loot.entries, []gamedb.Leveled_Entry{{1, id_of(.Iron), 1}, {1, id_of(.Iron), 1}, {5, id_of(.Gold), 3}}), "equal rows both stay")
	testing.expect_value(t, db.form_kinds[id_of(.Loot)], gamedb.Form_Kind.LeveledItem)
	testing.expect_value(t, db.form_kinds[id_of(.Foes)], gamedb.Form_Kind.LeveledActor)
	testing.expect_value(t, db.form_kinds[id_of(.Spells)], gamedb.Form_Kind.LeveledSpell)

	expect_forms(t, db.outfits[id_of(.Kit)], .Helmet, .Sword)
	expect_forms(t, db.form_lists[id_of(.Set)], .Gold, .Iron, .Gold, .Arrow)

	testing.expect_value(t, len(db.recipes_by_bench[id_of(.Forge)]), 2)
	ingot := db.recipes[id_of(.Ingot)]
	testing.expect(t, ingot.result == id_of(.Gold) && ingot.quantity == 3 && ingot.bench == id_of(.Forge), "recipe")
	testing.expect(t, slice.equal(ingot.ingredients, []gamedb.Content_Entry{{id_of(.Iron), 2}}), "ingredients")
	testing.expect_value(t, len(ingot.conditions), 1)
	if len(ingot.conditions) == 1 {expect_hour(t, ingot.conditions[0], .GreaterOrEqual, {}, 6)}

	testing.expect_value(t, db.keyword_edid[id_of(.Metal)], "TestMetal")
	testing.expect_value(t, db.keyword_by_edid["testmetal"], id_of(.Metal))
	testing.expect_value(t, db.global_values[id_of(.Hour)], 12.5)
	testing.expect_value(t, db.global_by_edid["testhour"], id_of(.Hour))
	form, named := gamedb.form_by_editor_id(&db, "TestBandit")
	testing.expect(t, named && form == id_of(.Bandit), "editor ids name forms")
}

@(private = "file")
RED :: `{"masters": ["world"], "records": [
	{"verb": "patch", "kind": "weapon", "id": "world/testsword", "damage": 12},
	{"verb": "define", "kind": "container_entry", "id": "red/more_berries", "container": "world/testbarrel", "item": "world/testberry", "count": 5},
	{"verb": "define", "kind": "leveled_entry", "id": "red/loot_berry", "leveled_list": "world/testloot", "item": "world/testberry", "level": 2},
	{"verb": "define", "kind": "form_list_entry", "id": "red/set_berry", "form_list": "world/testset", "after": "world/testset/3", "member": "world/testberry"},
	{"verb": "define", "kind": "outfit_entry", "id": "red/kit_arrow", "outfit": "world/testkit", "item": "world/testarrow"},
	{"verb": "define", "kind": "faction_relation", "id": "red/red_foe", "faction": "world/testguild", "target": "red/watch", "combat": "enemy"},
	{"verb": "define", "kind": "faction_rank", "id": "red/legend", "faction": "world/testguild", "rank_index": 5, "male_title": "Legend"},
	{"verb": "define", "kind": "faction", "id": "red/watch"},
	{"verb": "define", "kind": "weapon", "id": "red/axe", "editor_id": "RedAxe", "name": "Red Axe", "damage": 20, "value": 90, "weapon_type": 3},
	{"verb": "define", "kind": "armor", "id": "red/cap", "name": "Red Cap", "armor_type": "light", "armor_rating": 4, "keywords": ["world/testmetal"]},
	{"verb": "define", "kind": "actor_base", "id": "red/chief", "name": "Red Chief", "race": "world/testnord", "health": 300,
		"factions": [{"faction": "red/watch", "rank": 2}], "items": [{"item": "red/axe", "count": 1}]},
	{"verb": "define", "kind": "recipe", "id": "red/axe_recipe", "bench": "world/testforge", "result": "red/axe", "ingredients": [{"item": "world/testiron", "count": 6}],
		"conditions": {"mode": "any", "groups": [
			{"items": [{"pred": "GetGlobalValue", "param1": "world/testhour", "op": ">", "value": 8}]},
			{"negate": true, "items": [{"pred": "GetGlobalValue", "param1": "world/testhour", "op": ">=", "value": 2}]}]}}
]}`

@(private = "file")
BLUE :: `{"masters": ["world"], "records": [
	{"verb": "patch", "kind": "weapon", "id": "world/testsword", "value": 99},
	{"verb": "define", "kind": "container_entry", "id": "blue/more_potions", "container": "world/testbarrel", "item": "world/testpotion"},
	{"verb": "define", "kind": "leveled_entry", "id": "blue/loot_potion", "leveled_list": "world/testloot", "item": "world/testpotion"},
	{"verb": "define", "kind": "form_list_entry", "id": "blue/set_potion", "form_list": "world/testset", "after": "world/testset/3", "member": "world/testpotion"},
	{"verb": "define", "kind": "outfit_entry", "id": "blue/kit_potion", "outfit": "world/testkit", "item": "world/testpotion"},
	{"verb": "define", "kind": "faction_relation", "id": "blue/blue_friend", "faction": "world/testguild", "target": "world/testthieves", "combat": "friend", "modifier": 3},
	{"verb": "define", "kind": "faction_rank", "id": "blue/adept", "faction": "world/testguild", "rank_index": 3, "male_title": "Adept"}
]}`

@(test)
test_records_mods_add_to_one_record_side_by_side :: proc(t: ^testing.T) {
	fx := start_import(t, "layers")
	defer finish_import(&fx)
	put_authored(t, fx, "blue", BLUE)
	put_authored(t, fx, "red", RED)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)
	authored :: proc(kind, id: string) -> gamedb.Form_ID {return formid.lua_form(kind, id)}

	testing.expect_value(t, db.equip_slots[id_of(.Sword)].damage, 12)
	testing.expect_value(t, db.base_value[id_of(.Sword)], 99)
	testing.expect_value(t, db.base_weight[id_of(.Sword)], 9)

	barrel := db.containers[id_of(.Barrel)]
	testing.expect_value(t, len(barrel), 4)
	for want in ([]gamedb.Content_Entry{{id_of(.Gold), 2}, {id_of(.Iron), 4}, {id_of(.Berry), 5}, {id_of(.Potion), 1}}) {
		testing.expectf(t, slice.contains(barrel, want), "the barrel has no %v: %v", want, barrel)
	}
	loot := db.leveled_lists[id_of(.Loot)].entries
	testing.expect_value(t, len(loot), 5)
	testing.expect(t, slice.contains(loot, gamedb.Leveled_Entry{2, id_of(.Berry), 1}) && slice.contains(loot, gamedb.Leveled_Entry{1, id_of(.Potion), 1}), "loot of both mods")

	set := db.form_lists[id_of(.Set)]
	testing.expect_value(t, len(set), 6)
	expect_forms(t, set[:min(4, len(set))], .Gold, .Iron, .Gold, .Arrow) // the plugin's members keep their places
	testing.expect(t, slice.contains(set, id_of(.Berry)) && slice.contains(set, id_of(.Potion)), "members of both mods")
	kit := db.outfits[id_of(.Kit)]
	testing.expect(t, len(kit) == 4 && slice.contains(kit, id_of(.Arrow)) && slice.contains(kit, id_of(.Potion)), "outfit of both mods")

	guild := db.factions[id_of(.Guild)]
	testing.expect_value(t, len(guild.relations), 4)
	testing.expect(t, slice.contains(guild.relations, gamedb.Faction_Relation{authored("faction", "red/watch"), 0, .Enemy}), "red's foe")
	testing.expect(t, slice.contains(guild.relations, gamedb.Faction_Relation{id_of(.Thieves), 3, .Friend}), "blue's friend")
	ranks := make([dynamic]u32, context.temp_allocator)
	for r in guild.ranks {append(&ranks, r.index)}
	testing.expectf(t, slice.equal(ranks[:], []u32{0, 1, 3, 5}), "the ladder is in rank order: %v", ranks)

	axe, cap, chief := authored("weapon", "red/axe"), authored("armor", "red/cap"), authored("actor_base", "red/chief")
	testing.expect_value(t, db.names[axe], "Red Axe")
	testing.expect_value(t, db.base_value[axe], 90)
	testing.expect(t, db.equip_slots[axe].damage == 20 && db.equip_slots[axe].weapon_type == 3, "axe")
	found, named := gamedb.form_by_editor_id(&db, "redaxe")
	testing.expect(t, named && found == axe, "an authored editor id names its form")
	testing.expect(t, db.equip_slots[cap].gear.armor_rating == 4 && db.equip_slots[cap].gear.armor_type == .Light, "cap")
	expect_forms(t, db.keywords[cap], .Metal)
	testing.expect(t, db.actors[chief].race == id_of(.Nord) && db.actors[chief].base_health == 300, "chief")
	testing.expect(t, slice.equal(db.actors[chief].inventory, []gamedb.Content_Entry{{axe, 1}}), "the chief has the axe")
	testing.expect(t, slice.equal(db.actors[chief].factions, []gamedb.Faction_Membership{{authored("faction", "red/watch"), 2}}), "the chief is in the watch")

	recipe := db.recipes[authored("recipe", "red/axe_recipe")]
	testing.expect_value(t, len(db.recipes_by_bench[id_of(.Forge)]), 3)
	testing.expect(t, recipe.result == axe && recipe.quantity == 1, "axe recipe")
	testing.expect_value(t, len(recipe.conditions), 2)
	if len(recipe.conditions) == 2 {
		expect_hour(t, recipe.conditions[0], .Greater, {.Or}, 8)
		expect_hour(t, recipe.conditions[1], .Less, {}, 2)
	}
}

// A DB that a plugin walk filled takes the records in place of what it had, and frees all of it.
@(test)
test_records_replace_the_plugins_index_and_leak_nothing :: proc(t: ^testing.T) {
	fx := start_import(t, "replace")
	defer finish_import(&fx)
	world := world_plugin()
	put_file(t, fx, "World.esm", world)
	put_authored(t, fx, "red", RED)
	run_import(t, fx, "World.esm")

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		db := gamedb.build(world)
		defer gamedb.destroy(&db)
		TORCH, STALE :: gamedb.Form_ID(0xF01), gamedb.Form_ID(0xF02)
		db.equip_slots[TORCH] = {kind = .Light}
		db.equip_slots[STALE] = {kind = .Weapon}
		db.outfits[STALE] = make([]gamedb.Form_ID, 2)
		records := open_import(t, fx, "world.esm")
		defer conv.close_records(&records)
		for _ in 0 ..< 2 {gamedb.load_actors_items(&db, records.state, records.forms)}

		testing.expect(t, TORCH in db.equip_slots, "a light keeps its slot")
		testing.expect(t, STALE not_in db.equip_slots && STALE not_in db.outfits, "a form with no record goes")
		testing.expect_value(t, db.equip_slots[id_of(.Sword)].damage, 12)
		testing.expect_value(t, len(db.recipes_by_bench[id_of(.Forge)]), 3)
	}
	for _, leak in track.allocation_map {testing.expectf(t, false, "%v leaks %d bytes", leak.location, leak.size)}
	testing.expect_value(t, len(track.bad_free_array), 0)
}
