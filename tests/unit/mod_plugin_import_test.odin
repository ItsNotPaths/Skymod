package unit_tests

// Requirement tests for the plugins of a user mod folder: they become records beside the mod's authored ones,
// and only when the plugin is newer.

import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:testing"
import "core:time"
import "../../src/gamedb"
import conv "../../src/installer/converters"

@(private = "file")
IRON :: 0x801
@(private = "file")
RUBY :: 0x900 // the mod's own form

// user_mod is mods/<name> beside the base game's Data: its plugins are in `data`, its records in `out`.
@(private = "file")
user_mod :: proc(t: ^testing.T, base: Import_Fixture, name: string) -> (mod: Import_Fixture) {
	mod.root = base.root
	mod.data, _ = filepath.join({base.root, "mods", name}, context.temp_allocator)
	mod.out, _ = filepath.join({mod.data, "records"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(mod.out) == nil, "make the mod folder")
	return
}

@(private = "file")
extra_plugin :: proc(master: string, iron_value: i32) -> []u8 {
	return plugin_file({master}, misc(IRON, "Iron", iron_value), misc(0x0100_0000 | RUBY, "Ruby", 500))
}

@(private = "file")
expect_import :: proc(t: ^testing.T, base, mod: Import_Fixture, want: bool, plugins: ..string, loc := #caller_location) {
	imported, ok := conv.ensure_mod_records(mod.data, plugins, mod.out, nil, {base.data}, {base.out})
	testing.expect(t, ok, "import the mod", loc = loc)
	testing.expect_value(t, imported, want, loc)
}

// load_db opens both records folders with `plugins` in slots 0, 1, ...
@(private = "file")
load_db :: proc(t: ^testing.T, base, mod: Import_Fixture, plugins: ..string) -> (db: gamedb.DB) {
	order := make([]gamedb.Loaded_Plugin, len(plugins), context.temp_allocator)
	for name, i in plugins {order[i] = {name = name, self_slot = u32(i)}}
	db = gamedb.open_plugins(order)
	records, opened := conv.open_records({base.out, mod.out}, gamedb.plugin_order(&db))
	testing.expect(t, opened, "open the records")
	defer conv.close_records(&records)
	gamedb.load_all_records(&db, records.state, records.forms, records.blobs_roots)
	return
}

@(private = "file")
age :: proc(t: ^testing.T, dir, name: string, by: time.Duration) {
	path, _ := filepath.join({dir, name}, context.temp_allocator)
	at := time.time_add(time.now(), by)
	testing.expect(t, os.change_times(path, at, at) == nil, name)
}

@(test)
test_mod_plugin_import_dependent_esp :: proc(t: ^testing.T) {
	AUTHORED :: `{"masters": [], "records": []}`
	base := start_import(t, "mod_dependent")
	defer finish_import(&base)
	put_file(t, base, "Base.esm", plugin_file({}, misc(IRON, "Iron")))
	run_import(t, base, "Base.esm")
	mod := user_mod(t, base, "Extra")
	put_file(t, mod, "Extra.esp", extra_plugin("Base.esm", 77))
	put_file(t, mod, "records/authored.json", transmute([]u8)string(AUTHORED))

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		expect_import(t, base, mod, true, "Extra.esp")
		expect_import(t, base, mod, false, "Extra.esp")
	}
	for _, leak in track.allocation_map {testing.expectf(t, false, "%v leaks %d bytes", leak.location, leak.size)}
	testing.expect_value(t, len(track.bad_free_array), 0)
	testing.expect_value(t, out_file(t, mod, "authored.json"), AUTHORED)

	db := load_db(t, base, mod, "Base.esm", "Extra.esp")
	defer gamedb.destroy(&db)
	testing.expect_value(t, db.base_value[IRON], 77)
	testing.expect_value(t, db.base_value[gamedb.Form_ID(1) << 32 | RUBY], 500)
}

@(test)
test_mod_plugin_import_again_when_stale :: proc(t: ^testing.T) {
	base := start_import(t, "mod_stale")
	defer finish_import(&base)
	put_file(t, base, "Base.esm", plugin_file({}, misc(IRON, "Iron")))
	run_import(t, base, "Base.esm")
	mod := user_mod(t, base, "Extra")
	put_file(t, mod, "Extra.esp", extra_plugin("Base.esm", 77))
	expect_import(t, base, mod, true, "Extra.esp")

	put_file(t, mod, "Extra.esp", extra_plugin("Base.esm", 88))
	age(t, mod.data, "Extra.esp", time.Hour)
	expect_import(t, base, mod, true, "Extra.esp")
	db := load_db(t, base, mod, "Base.esm", "Extra.esp")
	defer gamedb.destroy(&db)
	testing.expect_value(t, db.base_value[IRON], 88)

	age(t, mod.data, "Extra.esp", -time.Hour)
	expect_import(t, base, mod, false, "Extra.esp")
	for ext in ([]string{"json", "ids"}) { // an import that stopped halfway has an old .ids
		age(t, mod.out, fmt.tprintf("extra.%s", ext), -2 * time.Hour)
		expect_import(t, base, mod, true, "Extra.esp")
		path, _ := filepath.join({mod.out, fmt.tprintf("extra.%s", ext)}, context.temp_allocator)
		os.remove(path)
		expect_import(t, base, mod, true, "Extra.esp")
	}
}

// Names collide on both sides: the master's records are not under its stem, and the mod has an authored file
// with the stem of its plugin.
@(test)
test_mod_plugin_import_keeps_names_apart :: proc(t: ^testing.T) {
	AUTHORED :: `{"masters": [], "records": [{"verb": "define", "kind": "keyword", "id": "extra/mine", "editor_id": "Mine"}]}`
	base := start_import(t, "mod_names")
	defer finish_import(&base)
	put_file(t, base, "Base.esm", plugin_file({}, misc(IRON, "Gold", 3)))
	put_file(t, base, "Base.esp", plugin_file({}, misc(IRON, "Iron")))
	run_import(t, base, "Base.esm", "Base.esp")
	mod := user_mod(t, base, "Extra")
	put_file(t, mod, "Extra.esp", extra_plugin("Base.esp", 77))
	put_file(t, mod, "records/extra.json", transmute([]u8)string(AUTHORED))

	expect_import(t, base, mod, true, "Extra.esp")
	expect_import(t, base, mod, false, "Extra.esp")
	testing.expect_value(t, out_file(t, mod, "extra.json"), AUTHORED)

	db := load_db(t, base, mod, "Base.esm", "Base.esp", "Extra.esp")
	defer gamedb.destroy(&db)
	_, authored := gamedb.form_by_editor_id(&db, "Mine")
	testing.expect(t, authored, "the authored record loads")
	testing.expect_value(t, db.base_value[IRON], 3)
	testing.expect_value(t, db.base_value[gamedb.Form_ID(1) << 32 | IRON], 77)
	testing.expect_value(t, db.base_value[gamedb.Form_ID(2) << 32 | RUBY], 500)
}
