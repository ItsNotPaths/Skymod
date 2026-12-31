package unit_tests

// World_State's three stores have their own lifetimes: a load replaces the save, a reset replaces
// the content, and neither reaches into the other.

import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:testing"
import "../../src/formats/esm"
import "../../src/formid"
import "../../src/gamedb"
import ink "../../src/inklib/bindings"
import "../../src/magicphys"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/worldstate"

@(private = "file") ACTOR :: gamedb.Form_ID(0x700)
@(private = "file") GLOBAL :: gamedb.Form_ID(0x800)
@(private = "file") CUP :: gamedb.Form_ID(0x900)
@(private = "file") RACE :: gamedb.Form_ID(0x500)

@(private = "file")
expect_no_leaks :: proc(t: ^testing.T, body: proc(t: ^testing.T), loc := #caller_location) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		body(t)
	}
	testing.expect_value(t, len(track.allocation_map), 0, loc)
	testing.expect_value(t, len(track.bad_free_array), 0, loc)
}

@(private = "file")
cup_db :: proc() -> (db: gamedb.DB) {
	db.form_kinds = make(map[gamedb.Form_ID]gamedb.Form_Kind, context.temp_allocator)
	db.form_by_edid = make(map[string]gamedb.Form_ID, context.temp_allocator)
	db.form_by_edid["cup"] = CUP
	return
}

// define_all gives every kind of definition one entry.
@(private = "file")
define_all :: proc(t: ^testing.T, ws: ^worldstate.World_State, db: ^gamedb.DB) {
	burn := []worldstate.Spell_Entry_Src{{effect = "Burn", m = 5, d = "3s"}}
	effect, eok := worldstate.set_effect_def(ws, db, {
		name = "Burn", resist = "FireResist", nostack = "Fire", behavior = "test/burn", tags = {"magic.fire"},
		terms = {{av = "Health", knob = .Amount, src = "-m * heat"}},
		defaults = {{"heat", 2}},
		scripts = {{name = "Moment", props = {{name = "Label", value = "hot"}}}},
	})
	_, sok := worldstate.set_spell_def(ws, db, {name = "Bolt", display = "Bolt", shape = "projectile", body = magicphys.Shape{speed = 100}, tags = {"tier.novice"}, entries = burn})
	_, pok := worldstate.set_power_def(ws, db, {name = "Roar", shape = "self", words = {{entries = burn, cooldown = "15s"}}})
	_, iok := worldstate.set_item_def(ws, db, {name = "Cup", form = "Cup", use = "inventory", tags = {"drink"}, entries = burn})
	testing.expect(t, eok && sok && pok && iok, "define an effect, a spell, a power and an item")
	ws.content.effect_defs[effect] = with_hooks(ws.content.effect_defs[effect])

	worldstate.av_create(ws, "Mana", 10, .Static)
	testing.expect(t, worldstate.set_formula(ws, .ZoneLevel, "level + 3"), "set a formula")
	changes := make(map[string]string, context.temp_allocator)
	changes["Mana"] = "level * 2"
	testing.expect(t, worldstate.set_level_choice(ws, "Mana", changes), "set a level choice")
	worldstate.seed_spell(ws, RACE, formid.lua_form("spell", "Bolt"), worldstate.GIVEN)
	worldstate.set_stolen_mark(ws, CUP, true)
	worldstate.set_effect_class(ws, db, "glow", {{av = "Stamina", knob = .Capacity, src = "m"}}, true, true)

	with_hooks :: proc(d: worldstate.Effect_Def) -> worldstate.Effect_Def {
		d := d
		d.hooks.on_land, d.hooks.on_tick = 3, 7
		return d
	}
}

@(private = "file")
expect_defined :: proc(t: ^testing.T, ws: ^worldstate.World_State, db: ^gamedb.DB, loc := #caller_location) {
	burn := ws.content.effect_defs[formid.lua_form("effect", "Burn")]
	testing.expect(t, burn.name == "Burn" && len(burn.terms) == 1 && len(burn.scripts) == 1 && burn.hooks.on_tick == 7, "the effect", loc = loc)
	testing.expect(t, len(ws.content.spell_defs[formid.lua_form("spell", "Bolt")].entries) == 1, "the spell", loc = loc)
	testing.expect(t, len(ws.content.power_defs[formid.lua_form("power", "Roar")].words) == 1, "the power", loc = loc)
	testing.expect(t, len(ws.content.item_defs[CUP].entries) == 1, "the item", loc = loc)
	testing.expect(t, worldstate.has_tag(ws, db, CUP, "drink"), "the tags", loc = loc)
	_, mana := worldstate.av_name(ws, "mana")
	testing.expect(t, mana, "the mod actor value", loc = loc)
	testing.expect_value(t, worldstate.calc(ws, .ZoneLevel, 1, 1, 1, 5), 8, loc = loc)
	testing.expect(t, "Mana" in ws.content.level_choices && "Health" in ws.content.level_choices, "the level choices", loc = loc)
	testing.expect_value(t, len(ws.content.spell_seeds[RACE]), 1, loc = loc)
	testing.expect(t, worldstate.takes_mark(ws, db, CUP), "the stolen mark", loc = loc)
	testing.expect(t, len(ws.content.effect_classes["glow"].terms) == 1, "the effect class", loc = loc)
}

@(private = "file")
expect_defaults :: proc(t: ^testing.T, c: ^worldstate.Content_DB, loc := #caller_location) {
	testing.expect(t, len(c.effect_defs) == 0 && len(c.spell_defs) == 0 && len(c.power_defs) == 0 && len(c.item_defs) == 0, "no definitions", loc = loc)
	testing.expect(t, len(c.tags) == 0 && len(c.mod_avs) == 0 && len(c.spell_seeds) == 0, "no tags, actor values or seeds", loc = loc)
	testing.expect(t, len(c.effect_classes) == 0 && len(c.effect_terms) == 0, "no effect classes", loc = loc)
	testing.expect_value(t, len(c.level_choices), 3, loc = loc) // Health, Magicka, Stamina
	testing.expect(t, len(c.stolen_marks) == 1 && !c.stolen_marks[formid.GOLD], "only gold's mark", loc = loc)
}

// fill_sim puts something in every cache a load clears.
@(private = "file")
fill_sim :: proc(ws: ^worldstate.World_State) {
	append(&ws.weathers_offered, 0x10)
	append(&ws.jail_orders, worldstate.Jail_Order{actor = ACTOR})
	append(&ws.asks, worldstate.Ask{message = 0x11})
	ws.answers[0x11] = 1
	ws.crime_members[0x12] = make([dynamic]gamedb.Form_ID)
	append(&ws.crime_members[0x12], ACTOR)
	ws.crime_members_built, ws.spread_in, ws.drops = 1, 0.5, 4
	ws.in_triggers[{0x13, ACTOR}] = true
	ws.zone_waits[{0x13, ACTOR}] = 2
}

@(test)
test_state_split_content_stands_alone :: proc(t: ^testing.T) {
	expect_no_leaks(t, proc(t: ^testing.T) {
		cfg := ink.Config{mod_cap = 1, kind_cap = 1, record_cap = 8, entry_cap = 8, problem_cap = 4}
		memory := make([]u8, ink.state_size(&cfg) + 16 * mem.Kilobyte)
		defer delete(memory)
		state: ^ink.State
		testing.expect_value(t, ink.open(raw_data(memory), len(memory), &cfg, &state), ink.Result.Done)
		testing.expect_value(t, ink.load_schema(state, `{"structs":[],"kinds":[{"name":"spell","fields":[{"name":"cost","type":"integer"}]}]}`), ink.Result.Done)
		testing.expect_value(t, ink.add_mod(state, "base", `{"masters":[],"records":[{"verb":"define","kind":"spell","id":"bolt","cost":5}]}`), ink.Result.Done)
		testing.expect_value(t, ink.merge(state), ink.Result.Done)
		bolt_cost :: proc(state: ^ink.State) -> (cost: i64) {
			record: ^ink.Record
			value: ^ink.Value
			ink.find(state, "spell", "bolt", &record)
			ink.field(record, "cost", &value)
			ink.integer(value, &cost)
			return
		}

		c: worldstate.Content_DB
		worldstate.init_content(&c)
		expect_defaults(t, &c)
		c.records = state
		c.stolen_marks[CUP] = true
		worldstate.reset_content(&c)
		expect_defaults(t, &c)
		testing.expect(t, c.records == state && bolt_cost(c.records) == 5, "a reset keeps the records")
		worldstate.destroy_content(&c)
		testing.expect(t, bolt_cost(state) == 5, "the state belongs to its opener")
	})
}

@(test)
test_state_split_load_keeps_content :: proc(t: ^testing.T) {
	db := cup_db()
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	define_all(t, &ws, &db)
	mana, _ := worldstate.av_name(&ws, "Mana")
	worldstate.set_global(&ws, GLOBAL, 1)
	worldstate.av_set_base(&ws, ACTOR, mana, 42)
	path := "/tmp/skymod_state_split_load.skysave"
	defer os.remove(path)
	testing.expect(t, worldstate.save_to_file(&ws, path, {save_number = 1}), "save")

	worldstate.set_global(&ws, GLOBAL, 2)
	worldstate.set_global(&ws, 0x801, 3)
	fill_sim(&ws)
	ws.hooks.data = &ws
	ws.next_visual = 9
	_, missing := worldstate.load_from_file(&ws, "/tmp/skymod_state_split_missing.skysave")
	testing.expect(t, !missing && len(ws.globals) == 2 && ws.drops == 4, "a failed load changes nothing")

	_, loaded := worldstate.load_from_file(&ws, path)
	testing.expect(t, loaded, "load")
	testing.expect(t, len(ws.globals) == 1 && ws.globals[GLOBAL] == 1, "the save's divergence replaces the old one")
	expect_defined(t, &ws, &db)
	testing.expect(t, len(ws.weathers_offered) == 0 && len(ws.jail_orders) == 0 && len(ws.asks) == 0 && len(ws.answers) == 0, "the old game's queues are empty")
	testing.expect(t, len(ws.crime_members) == 0 && ws.crime_members_built == 0 && ws.spread_in == 0 && ws.drops == 0, "its crime census and counters are gone")
	testing.expect(t, len(ws.in_triggers) == 0 && len(ws.zone_waits) == 0, "nobody is inside a trigger")
	testing.expect(t, ws.hooks.data == &ws && ws.next_visual == 9, "the VM's hooks and the visual counter stay")

	worldstate.av_create(&ws, "Mana", 10, .Static)
	testing.expect_value(t, worldstate.av_current(&ws, &db, ACTOR, "Mana"), 42) // though the name was there already
}

// A save's bytes are the same with and without definitions.
@(test)
test_state_split_save_holds_no_content :: proc(t: ^testing.T) {
	db := cup_db()
	saved :: proc(t: ^testing.T, ws: ^worldstate.World_State) -> []u8 {
		path := "/tmp/skymod_state_split_bytes.skysave"
		defer os.remove(path)
		testing.expect(t, worldstate.save_to_file(ws, path, {save_number = 1}), "save")
		data, err := os.read_entire_file(path, context.temp_allocator)
		testing.expect(t, err == nil, "read the save")
		return data
	}
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	worldstate.set_global(&ws, GLOBAL, 1)
	bare := saved(t, &ws)
	define_all(t, &ws, &db)
	fill_sim(&ws)
	testing.expect(t, string(saved(t, &ws)) == string(bare), "definitions and session caches stay out of the file")
}

@(test)
test_state_split_reset_content :: proc(t: ^testing.T) {
	expect_no_leaks(t, proc(t: ^testing.T) {
		db := cup_db()
		ws: worldstate.World_State
		worldstate.init(&ws)
		defer worldstate.destroy(&ws)
		unpinned: [dynamic]worldstate.Script_Fn
		defer delete(unpinned)
		ws.hooks = {data = &unpinned, unpin = proc(data: rawptr, fn: worldstate.Script_Fn) {append((^[dynamic]worldstate.Script_Fn)(data), fn)}}
		define_all(t, &ws, &db)
		mana, _ := worldstate.av_name(&ws, "Mana")
		worldstate.set_global(&ws, GLOBAL, 1)
		worldstate.av_set_base(&ws, ACTOR, mana, 42)

		mem.zero(raw_data(mana), len(mana)) // the content's memory: nothing may read it after the reset
		worldstate.reset_content(&ws.content, &ws.hooks)
		expect_defaults(t, &ws.content)
		testing.expect_value(t, worldstate.calc(&ws, .ZoneLevel, 1, 1, 1, 5), 5)
		testing.expect(t, len(unpinned) == 2 && unpinned[0] == 3 && unpinned[1] == 7, "each effect callback is unpinned once")
		testing.expect_value(t, ws.globals[GLOBAL], 1)
		worldstate.av_create(&ws, "Mana", 10, .Static)
		testing.expect_value(t, worldstate.av_current(&ws, &db, ACTOR, "Mana"), 42) // the save owns its names
	})
}

@(test)
test_state_split_no_leaks :: proc(t: ^testing.T) {
	expect_no_leaks(t, proc(t: ^testing.T) {
		db := cup_db()
		ws: worldstate.World_State
		worldstate.init(&ws)
		defer worldstate.destroy(&ws)
		path := "/tmp/skymod_state_split_leaks.skysave"
		defer os.remove(path)
		for _ in 0 ..< 2 {
			define_all(t, &ws, &db)
			mana, _ := worldstate.av_name(&ws, "Mana")
			worldstate.av_set_base(&ws, ACTOR, mana, 42)
			worldstate.set_global(&ws, GLOBAL, 1)
			worldstate.set_display_name(&ws, ACTOR, "Bob")
			fill_sim(&ws)
			testing.expect(t, worldstate.save_to_file(&ws, path, {save_number = 1}), "save")
			_, loaded := worldstate.load_from_file(&ws, path)
			testing.expect(t, loaded, "load")
		}
		fill_sim(&ws)
	})
}

// After a load, a definition no mod makes again is gone, and an effect run by its script class still
// works: the VM runs a class file once, so its formulas must outlive the reset.
@(test)
test_state_split_reload_scripts :: proc(t: ^testing.T) {
	tmp, _ := os.temp_dir(context.temp_allocator)
	dir, _ := filepath.join({tmp, "skymod_state_split_reload"}, context.temp_allocator)
	os.remove_all(dir)
	_ = os.make_directory_all(dir)
	defer os.remove_all(dir)
	class, _ := filepath.join({dir, "glow.lua"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(class, `local C = require('skymod.rt').class("Glow", nil)
C.__effect = { Health = { capacity = "m" } }
return C
`) == nil, "write the class")

	MGEF :: gamedb.Form_ID(0x901)
	db := cup_db()
	db.form_scripts = make(map[gamedb.Form_ID]esm.Form_Scripts, context.temp_allocator)
	db.form_scripts[MGEF] = {scripts = []esm.Script_Attach{{name = "Glow"}}}
	reg: script.Registry
	script.init(&reg)
	defer script.destroy(&reg)
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	worldstate.sim_enter()
	defer worldstate.sim_leave()
	vm: slua.VM
	testing.expect(t, slua.init(&vm, &reg, script.Call{ws = &ws, db = &db}), "VM init")
	defer slua.destroy(&vm)
	slua.set_script_dirs(&vm, {dir})

	slua.start_game(&vm, &db)
	worldstate.set_stolen_mark(&ws, CUP, true)
	worldstate.av_set_base(&ws, ACTOR, "Health", 100)
	worldstate.start_effect(&ws, {effect = MGEF, target = ACTOR, caster = ACTOR, lasts = true, magnitude = 20})
	slua.sync_refs(&vm)
	testing.expect_value(t, worldstate.av_max(&ws, &db, ACTOR, "Health"), 120)

	path := "/tmp/skymod_state_split_reload.skysave"
	defer os.remove(path)
	slua.save_scripts(&vm)
	testing.expect(t, worldstate.save_to_file(&ws, path, {save_number = 1}), "save")
	_, loaded := worldstate.load_from_file(&ws, path)
	testing.expect(t, loaded, "load")
	slua.reload_scripts(&vm, &db)
	testing.expect(t, CUP not_in ws.content.stolen_marks, "a definition nobody made again is gone")
	testing.expect_value(t, worldstate.av_max(&ws, &db, ACTOR, "Health"), 120)
}
