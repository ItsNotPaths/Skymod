package unit_tests

// A save names its inklib mods and the records its Lua forms come from. On load, a renamed record keeps its
// saved state, a record that is gone takes its state with it, and the missing mods are listed.

import "core:encoding/cbor"
import "core:hash"
import "core:os"
import "core:testing"
import "../../src/formid"
import "../../src/records"
import ws "../../src/worldstate"

@(private = "file")
ACTOR :: ws.Form_ID(0x14_0001)
@(private = "file")
CELL :: ws.Form_ID(0x1A26F)

@(private = "file")
FIRE :: `{"masters": [], "records": [
	{"verb": "define", "kind": "magic_effect", "id": "burn"},
	{"verb": "define", "kind": "spell", "id": "bolt"},
	{"verb": "define", "kind": "weapon", "id": "torch"},
	{"verb": "define", "kind": "faction", "id": "pyres"},
	{"verb": "define", "kind": "cell", "id": "forge", "interior": true},
	{"verb": "define", "kind": "placement", "id": "forge/door", "cell": "forge", "base": "torch"}
]}`

@(private = "file")
FROST :: `{"masters": [], "records": [
	{"verb": "define", "kind": "magic_effect", "id": "chill"},
	{"verb": "define", "kind": "spell", "id": "shard"},
	{"verb": "define", "kind": "weapon", "id": "icicle"},
	{"verb": "define", "kind": "faction", "id": "frosts"},
	{"verb": "define", "kind": "cell", "id": "cave", "interior": true},
	{"verb": "define", "kind": "placement", "id": "cave/door", "cell": "cave", "base": "icicle"}
]}`

// Forms is one form of each kind that fill_state saves state on.
@(private = "file")
Forms :: struct {
	effect, spell, weapon, faction, cell, door: ws.Form_ID,
}

@(private = "file")
forms_of :: proc(effect, spell, weapon, faction, cell, door: string) -> Forms {
	return {
		formid.lua_form("magic_effect", effect), formid.lua_form("spell", spell), formid.lua_form("weapon", weapon),
		formid.lua_form("faction", faction), formid.lua_form("cell", cell), formid.lua_form("placement", door),
	}
}

@(private = "file")
Game :: struct {
	using state: ws.World_State,
	recs:        records.Loaded_Records,
}

@(private = "file")
open_game :: proc(t: ^testing.T, g: ^Game, mods: ..records.Mod_Text, loc := #caller_location) {
	ok: bool
	g.recs, ok = records.open_memory_editable(mods)
	testing.expect(t, ok, "open the records", loc = loc)
	ws.init(&g.state)
	g.content.records = g.recs.state
}

@(private = "file")
close_game :: proc(g: ^Game) {
	ws.destroy(&g.state)
	records.close_records(&g.recs)
}

// fill_state puts each form in a store as a key or as a value.
@(private = "file")
fill_state :: proc(s: ^ws.World_State, f: Forms) {
	ws.set_disabled(s, f.door, f.cell, true)
	ws.inv_add(s, ACTOR, f.weapon, 3)
	ws.create_ref(s, f.weapon, CELL, {}, {}, 1)
	ws.create_ref(s, CELL, f.cell, {}, {}, 1)
	ws.faction_set_rank(s, ACTOR, f.faction, 2)
	ws.start_effect(s, {effect = f.effect, spell = f.spell, target = ACTOR, caster = ACTOR, lasts = true, magnitude = 7})
	append(&s.courier_waits, ws.Courier_Remove{courier = ACTOR, container = ACTOR, item = f.weapon})
}

// expect_state checks that the state fill_state made is all there, or that no trace of it is.
@(private = "file")
expect_state :: proc(t: ^testing.T, s: ^ws.World_State, f: Forms, there: bool, loc := #caller_location) {
	d, moved := ws.get(s, f.door)
	testing.expect_value(t, moved && d.cell == f.cell && d.disabled, there, loc)
	testing.expect_value(t, s.inventories[ACTOR][f.weapon], i32(3) if there else 0, loc)
	rank, member := s.factions[ACTOR][f.faction]
	testing.expect_value(t, member && rank == 2, there, loc)
	weapons, in_cell, casts, waits := 0, 0, 0, 0
	for _, c in s.created {
		if c.base == f.weapon {weapons += 1}
		if c.cell == f.cell {in_cell += 1}
	}
	for _, e in s.effects {if e.effect == f.effect && e.spell == f.spell && e.magnitude == 7 {casts += 1}}
	for w in s.courier_waits {if w.item == f.weapon {waits += 1}}
	want := 1 if there else 0
	testing.expect_value(t, [4]int{weapons, in_cell, casts, waits}, [4]int{want, want, want, want}, loc)
}

// expect_entries checks that `sets` fill_state sets are in the stores and nothing else, so no entry has a
// form of 0 in place of one that is gone.
@(private = "file")
expect_entries :: proc(t: ^testing.T, s: ^ws.World_State, sets: int, loc := #caller_location) {
	got := [?]int{len(s.ref_deltas), len(s.inventories[ACTOR]), len(s.created), len(s.factions[ACTOR]), len(s.effects), len(s.courier_waits)}
	testing.expect_value(t, got, [6]int{sets, sets, 2 * sets, sets, sets, sets}, loc)
}

@(private = "file")
save :: proc(t: ^testing.T, s: ^ws.World_State, path: string, bridge: ^ws.Form_Bridge = nil, loc := #caller_location) {
	testing.expect(t, ws.save_to_file(s, path, {save_number = 1}, bridge), "save", loc = loc)
}

@(private = "file")
load :: proc(t: ^testing.T, s: ^ws.World_State, path: string, bridge: ^ws.Form_Bridge = nil, loc := #caller_location) {
	_, ok := ws.load_from_file(s, path, bridge)
	testing.expect(t, ok, "load", loc = loc)
}

@(private = "file")
fire_forms :: proc() -> Forms {return forms_of("burn", "bolt", "torch", "pyres", "forge", "forge/door")}
@(private = "file")
frost_forms :: proc() -> Forms {return forms_of("chill", "shard", "icicle", "frosts", "cave", "cave/door")}

// read_body decodes the body section of a save.
@(private = "file")
read_body :: proc(t: ^testing.T, path: string) -> (body: ws.Save_Body) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	testing.expect(t, err == nil, "read the save")
	size :: proc(data: []u8, at: int) -> int {return int((^u32le)(raw_data(data[at:]))^)}
	at := len(ws.MAGIC) + 4
	at += 4 + size(data, at) + 4 // the manifest
	testing.expect(t, cbor.unmarshal(data[at + 4:][:size(data, at)], &body, allocator = context.temp_allocator) == nil, "decode the body")
	return
}

// write_save writes `body` in the save container, so a test can write a body of an older engine.
@(private = "file")
write_save :: proc(t: ^testing.T, path: string, body: any) {
	put :: proc(out: ^[dynamic]u8, v: u32) {
		bytes := transmute([4]u8)u32le(v)
		append(out, ..bytes[:])
	}
	out := make([dynamic]u8, context.temp_allocator)
	append(&out, ws.MAGIC)
	put(&out, ws.FORMAT_VERSION)
	for section in ([]any{ws.Save_Manifest{save_number = 1}, body}) {
		bytes, err := cbor.marshal(section, allocator = context.temp_allocator)
		testing.expect(t, err == nil, "encode")
		put(&out, u32(len(bytes)))
		append(&out, ..bytes)
		put(&out, hash.crc32(bytes))
	}
	testing.expect(t, os.write_entire_file(path, out[:]) == nil, "write")
}

@(test)
test_save_inklib_same_mods :: proc(t: ^testing.T) {
	path := "/tmp/skymod_save_inklib_same.skysave"
	defer os.remove(path)
	g: Game
	open_game(t, &g, {"fire", FIRE}, {"frost", FROST})
	defer close_game(&g)
	fill_state(&g, fire_forms())
	fill_state(&g, frost_forms())
	save(t, &g, path)

	body := read_body(t, path)
	testing.expect_value(t, len(body.inklib_mods), 2)
	testing.expect(t, body.inklib_mods[0].name == "fire" && body.inklib_mods[1].name == "frost", "the save names its mods in load order")
	testing.expect_value(t, len(body.inklib_forms), 12)
	named := false
	for f in body.inklib_forms {
		named ||= f == {formid.lua_form("spell", "shard"), "frost", "spell", "shard"}
	}
	testing.expect(t, named, "a form is saved with its mod, kind and id")

	load(t, &g, path)
	expect_state(t, &g, fire_forms(), true)
	expect_state(t, &g, frost_forms(), true)
	expect_entries(t, &g, 2)
	testing.expect_value(t, len(g.missing_mods), 0)
}

@(test)
test_save_inklib_missing_mod :: proc(t: ^testing.T) {
	path := "/tmp/skymod_save_inklib_missing.skysave"
	defer os.remove(path)
	src, dst: Game
	open_game(t, &src, {"fire", FIRE}, {"frost", FROST})
	defer close_game(&src)
	fill_state(&src, fire_forms())
	fill_state(&src, frost_forms())
	save(t, &src, path)

	open_game(t, &dst, {"fire", FIRE})
	defer close_game(&dst)
	load(t, &dst, path)
	expect_state(t, &dst, fire_forms(), true)
	expect_state(t, &dst, frost_forms(), false)
	expect_entries(t, &dst, 1)
	testing.expect_value(t, len(dst.missing_mods), 1)
	testing.expect_value(t, dst.missing_mods[0], ws.Missing_Mod{name = "frost", is_inklib = true})

	save(t, &dst, path) // the next save no longer names the mod
	load(t, &dst, path)
	testing.expect_value(t, len(dst.missing_mods), 0)
}

// A mod that only changed another mod's records goes: the records are still there, and so is their state.
@(test)
test_save_inklib_missing_override :: proc(t: ^testing.T) {
	OVERRIDE :: `{"masters": ["fire"], "records": [
		{"verb": "define", "kind": "spell", "id": "bolt", "cost": 9},
		{"verb": "patch", "kind": "weapon", "id": "torch", "name": "Brand"}
	]}`
	path := "/tmp/skymod_save_inklib_override.skysave"
	defer os.remove(path)
	src, dst: Game
	open_game(t, &src, {"fire", FIRE}, {"tweaks", OVERRIDE})
	defer close_game(&src)
	fill_state(&src, fire_forms())
	save(t, &src, path)

	open_game(t, &dst, {"fire", FIRE})
	defer close_game(&dst)
	load(t, &dst, path)
	expect_state(t, &dst, fire_forms(), true)
	testing.expect_value(t, len(dst.missing_mods), 1)
	testing.expect_value(t, dst.missing_mods[0].name, "tweaks")
}

@(test)
test_save_inklib_renamed_and_retired :: proc(t: ^testing.T) {
	// Version 3 of both mods: "bolt" was renamed twice, and "frosts" is retired though a record still has the id.
	NEW_FIRE :: `{"masters": [], "about": {"renamed_records": {
		"magic_effect:burn": "fire/burn", "spell:bolt": "fire/bolt", "spell:fire/bolt": "fire/firebolt", "weapon:torch": "fire/torch",
		"faction:pyres": "fire/pyres", "cell:forge": "fire/forge", "placement:forge/door": "fire/forge/door"}},
	"records": [
		{"verb": "define", "kind": "magic_effect", "id": "fire/burn"},
		{"verb": "define", "kind": "spell", "id": "fire/firebolt"},
		{"verb": "define", "kind": "weapon", "id": "fire/torch"},
		{"verb": "define", "kind": "faction", "id": "fire/pyres"},
		{"verb": "define", "kind": "cell", "id": "fire/forge", "interior": true},
		{"verb": "define", "kind": "placement", "id": "fire/forge/door", "cell": "fire/forge", "base": "fire/torch"}
	]}`
	NEW_FROST :: `{"masters": [], "about": {"retired_records": [
		"magic_effect:chill", "spell:shard", "weapon:icicle", "faction:frosts", "cell:cave", "placement:cave/door"]},
	"records": [{"verb": "define", "kind": "faction", "id": "frosts"}]}`

	path := "/tmp/skymod_save_inklib_renamed.skysave"
	defer os.remove(path)
	src, dst: Game
	open_game(t, &src, {"fire", FIRE}, {"frost", FROST})
	defer close_game(&src)
	fill_state(&src, fire_forms())
	fill_state(&src, frost_forms())
	save(t, &src, path)

	open_game(t, &dst, {"fire", NEW_FIRE}, {"frost", NEW_FROST})
	defer close_game(&dst)
	load(t, &dst, path)
	expect_state(t, &dst, forms_of("fire/burn", "fire/firebolt", "fire/torch", "fire/pyres", "fire/forge", "fire/forge/door"), true)
	expect_state(t, &dst, fire_forms(), false)
	expect_state(t, &dst, frost_forms(), false)
	expect_entries(t, &dst, 1)
	testing.expect_value(t, len(dst.missing_mods), 0)
}

// A rename cycle is an author's error: the load must end and drop the form, even when records exist.
@(test)
test_save_inklib_rename_cycle :: proc(t: ^testing.T) {
	path := "/tmp/skymod_save_inklib_cycle.skysave"
	defer os.remove(path)
	src, dst: Game
	open_game(t, &src, {"fire", FIRE})
	defer close_game(&src)
	ws.inv_add(&src, ACTOR, fire_forms().weapon, 3)
	save(t, &src, path)
	open_game(t, &dst, {"fire", `{"masters": [], "about": {"renamed_records": {"weapon:torch": "brand", "weapon:brand": "torch"}}, "records": [
		{"verb": "define", "kind": "weapon", "id": "torch"},
		{"verb": "define", "kind": "weapon", "id": "brand"}
	]}`})
	defer close_game(&dst)
	load(t, &dst, path)
	testing.expect_value(t, len(dst.inventories[ACTOR]), 0)
}

@(test)
test_save_inklib_forms_pass_through :: proc(t: ^testing.T) {
	path := "/tmp/skymod_save_inklib_legacy.skysave"
	defer os.remove(path)
	gone := formid.lua_form("weapon", "icicle")
	g: Game
	open_game(t, &g, {"fire", FIRE})
	defer close_game(&g)

	// A save from before the inklib fields says nothing about its forms.
	Old_Body :: struct {
		inventory: []ws.Saved_Inv,
	}
	write_save(t, path, Old_Body{{{ACTOR, gone, 3}}})
	load(t, &g, path)
	testing.expect_value(t, g.inventories[ACTOR][gone], 3)
	testing.expect_value(t, len(g.missing_mods), 0)

	// With no records loaded, nothing can tell which forms are gone.
	src: Game
	open_game(t, &src, {"frost", FROST})
	defer close_game(&src)
	fill_state(&src, frost_forms())
	save(t, &src, path)
	bare: ws.World_State
	ws.init(&bare)
	defer ws.destroy(&bare)
	load(t, &bare, path)
	expect_state(t, &bare, frost_forms(), true)
	testing.expect_value(t, len(bare.missing_mods), 0)
}

// An imported plugin is an inklib mod too: when it is missing, the player sees it once, by its file name.
@(test)
test_save_inklib_missing_plugin_listed_once :: proc(t: ^testing.T) {
	SLOT, UNNAMED :: 0x30, 0x31
	path := "/tmp/skymod_save_inklib_plugin.skysave"
	defer os.remove(path)
	src, dst: Game
	open_game(t, &src, {"gone", `{"masters": [], "about": {"plugin": "Gone.esp"}, "records": []}`}, {"frost", FROST})
	defer close_game(&src)
	ws.set_disabled(&src, ws.Form_ID(SLOT) << 32 | 0x77, CELL, true)
	ws.set_disabled(&src, ws.Form_ID(UNNAMED) << 32 | 0x78, CELL, true)
	saving := ws.Form_Bridge{identify = proc(user: rawptr, slot: u32) -> (string, string, bool) {
		if slot == SLOT {return "uuid-gone", "Gone.esp", true}
		if slot == UNNAMED {return "uuid-unnamed", "", true}
		return "", "", false
	}}
	save(t, &src, path, &saving)

	open_game(t, &dst, {"fire", FIRE})
	defer close_game(&dst)
	loading := ws.Form_Bridge{resolve = proc(user: rawptr, uuid, filename: string) -> (u32, bool) {return 0, false}}
	load(t, &dst, path, &loading)
	testing.expect_value(t, len(dst.missing_mods), 3)
	found_gone, found_unnamed, found_frost: bool
	for m in dst.missing_mods {
		found_gone ||= m == {name = "Gone.esp", uuid = "uuid-gone"}
		found_unnamed ||= m == {name = "", uuid = "uuid-unnamed"}
		found_frost ||= m == {name = "frost", is_inklib = true}
	}
	testing.expect(t, found_gone && found_unnamed && found_frost, "imported plugin dedups, native inklib mod stays")
}
