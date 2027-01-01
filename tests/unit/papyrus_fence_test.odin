package unit_tests

// The Papyrus fence (src/script/registry.odin): a VM with the engine layer alone runs behaviors and
// skymod.world, and legacy form ids resolve through .ids files with no plugin loaded.

import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:testing"
import "../../src/formid"
import "../../src/gamedb"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/worldstate"

@(private = "file") TARGET :: gamedb.Form_ID(0x700)
@(private = "file") CASTER :: gamedb.Form_ID(0x701)

// ── the engine layer alone ───────────────────────────────────────────────────

@(private = "file")
Bench :: struct {
	ws: worldstate.World_State,
	db: gamedb.DB,
	vm: slua.VM,
}

@(private = "file")
bench_init :: proc(t: ^testing.T, b: ^Bench) {
	worldstate.init(&b.ws)
	worldstate.sim_enter()
	testing.expect(t, slua.init_behaviors(&b.vm, script.Call{ws = &b.ws, db = &b.db}), "VM init")
	worldstate.av_set_base(&b.ws, TARGET, "Health", 100)
	run(t, b, `world = require("skymod.world")
		target, caster, log = ref(0x700), ref(0x701), ""`)
}

@(private = "file")
bench_destroy :: proc(b: ^Bench) {
	slua.destroy(&b.vm)
	worldstate.destroy(&b.ws)
	worldstate.sim_leave()
	delete(b.db.form_kinds)
}

@(private = "file")
run :: proc(t: ^testing.T, b: ^Bench, src: string, loc := #caller_location) {
	testing.expect(t, slua.do_string(&b.vm, src), "the Lua chunk runs", loc = loc)
}

@(private = "file")
BURN :: `{"verb": "define", "kind": "magic_effect", "id": "burn", "tags": ["magic.fire"]},
	{"verb": "define", "kind": "effect_behavior", "id": "burn_lua", "magic_effect": "burn", "behavior": "burn"}`

@(private = "file")
BURN_LUA :: `return {
	on_land = function(fx) fx.state.ticks, fx.d.set = 0, 2; log = log .. "land;" end,
	on_hit = function(fx) fx.m.add = 5; log = log .. "hit;" end,
	on_start = function(fx) assert(fx.target == target and fx.m == 25); log = log .. "start;" end,
	on_tick = function(fx, dt)
		fx.state.ticks = fx.state.ticks + 1
		world.damage_av(fx.target, "Health", fx.m * dt)
	end,
	on_finish = function(fx) log = log .. "finish" .. fx.state.ticks end,
}`

@(test)
test_fence_no_papyrus_installed :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b)
	defer bench_destroy(&b)
	testing.expect(t, b.vm.reg == nil, "no registry")
	run(t, &b, `for _, name in ipairs({ "skymod.rt", "skymod.params" }) do
			assert(package.preload[name] == nil and not pcall(require, name), name)
		end
		for _, name in ipairs({ "native_call", "Debug", "Game", "Utility", "ObjectReference", "Actor", "Form", "None" }) do
			assert(_G[name] == nil, name)
		end
		for name in pairs(_G) do assert(name:sub(0, 1) ~= "__", name .. " is one of rt.lua's") end`)
}

@(test)
test_fence_refs :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b)
	defer bench_destroy(&b)
	run(t, &b, `assert(ref(0x700) == target and target ~= caster and target ~= nil)
		assert(tostring(target) == "[ObjectReference 0x00000700]", tostring(target))
		assert(ref(0) == nil and ref("nothing") == nil)
		assert(target ~= { form = target }, "a table is no ref here")
		assert(not pcall(function() return target:IsDisabled() end), "a ref has no methods")
		assert(not pcall(world.av, { form = target }, "Health"), "nor is a table one for a verb")`)
}

@(test)
test_fence_behaviors :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b)
	defer bench_destroy(&b)
	b.db.global_by_edid = make(map[string]gamedb.Form_ID, context.temp_allocator)
	b.db.global_by_edid["gamehour"] = formid.GAME_HOUR
	b.ws.globals[formid.GAME_HOUR] = 21
	slua.register_behavior(&b.vm, "burn", BURN_LUA)
	set_records(t, &b.ws, BURN)
	slua.start_game(&b.vm, &b.db)

	run(t, &b, `assert(world.av(target, "Health") == 100 and world.has_tag(world.ref("burn"), "magic.fire"))
		world.hook("Double", { tags = { "magic.fire" }, magichit = function(e)
			assert(e.global.GameHour == 21 and e.target == target)
			e.m.mult = 2
		end })
		h = world.start_effect("burn", target, caster, { magnitude = 10, duration = 9 })
		assert(h and world.effects_on(target)[0] == h)`)
	for _ in 0 ..< 4 {slua.tick_effects(&b.vm, &b.ws, 1)}
	run(t, &b, `assert(log == "land;hit;start;finish1", log)
		assert(world.av(target, "Health") == 75, world.av(target, "Health"))
		assert(#world.effects_on(target) == 0)
		world.damage_av(target, "Health", 75)
		assert(world.is_dead(target))`)
	testing.expect_value(t, len(b.ws.effects), 0)

	// a new game drops the hooks
	slua.start_game(&b.vm, &b.db)
	testing.expect_value(t, len(b.vm.hooks), 0)
}

// The weapon and cost moments run their hooks, and the budget stops one that never returns.
@(test)
test_fence_hooks :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b)
	defer bench_destroy(&b)
	run(t, &b, `world.hook("Cheap", { magiccost = function(c) c.cost.mult = 0.5 end, meleecost = function() return false end })
		world.hook("Stuck", { magiccost = function() while true do end end })`)
	cost, ok := worldstate.cast_cost(&b.ws, &b.db, CASTER, 0x900, "", 40)
	testing.expect(t, ok && cost == 20, "the cast's cost")
	_, ok = worldstate.weapon_cost(&b.ws, &b.db, CASTER, 0x901, {}, false, 40)
	testing.expect(t, !ok, "a hook refuses the swing")
}

// The profile times behaviors and Papyrus handlers alike, each without the handlers it ran inside it.
@(test)
test_fence_profile :: proc(t: ^testing.T) {
	reg: script.Registry
	script.init(&reg)
	defer script.destroy(&reg)
	vm: slua.VM
	testing.expect(t, slua.init(&vm, &reg, {}), "VM init")
	defer slua.destroy(&vm)
	slua.set_profile(&vm, true)
	testing.expect(t, slua.do_string(&vm, `local rt = require("skymod.rt")
		for _ = 1, 2 do
			assert(rt.guard("outer", function()
				assert(rt.guard("inner", function() for _ = 1, 100000 do end end))
			end))
		end`), "the handlers run")
	outer, inner := vm.handlers.times["outer.guard"], vm.handlers.times["inner.guard"]
	testing.expect(t, outer.runs == 2 && inner.runs == 2, "each run counts")
	testing.expect(t, inner.ms > 0 && outer.ms < inner.ms, "the outer one's own time")
	slua.prof_report(&vm, 1, 5)
	testing.expect_value(t, len(vm.handlers.times), 0)
}

@(test)
test_fence_saved_state :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b)
	defer bench_destroy(&b)
	slua.register_behavior(&b.vm, "burn", `return {
		on_start = function(fx) fx.state.count, fx.state.friend = 7, caster end,
		on_tick = function(fx) seen = fx.state end,
	}`)
	set_records(t, &b.ws, BURN)
	slua.start_game(&b.vm, &b.db)
	run(t, &b, `world.start_effect("burn", target, caster, { lasts = true })`)
	slua.tick_effects(&b.vm, &b.ws, 1)
	slua.save_scripts(&b.vm)
	run(t, &b, `seen.count, seen = 99, nil`)
	slua.reload_scripts(&b.vm, &b.db)
	slua.tick_effects(&b.vm, &b.ws, 1)
	run(t, &b, `assert(seen.count == 7 and seen.friend == caster)`)
}

// ── GetFormFromFile ──────────────────────────────────────────────────────────

@(private = "file")
IDS :: "012eb7\tweapon\tskyrim/ironsword\n000014\tactor_base\tskyrim/player\n0000ff\tkeyword\tskyrim/unknown\n"

@(private = "file")
resolve_fake :: proc(user: rawptr, kind, ink_id: string) -> (script.Form_ID, bool) {
	return (^map[string]script.Form_ID)(user)[ink_id]
}

@(private = "file")
fake_forms :: proc() -> (forms: map[string]script.Form_ID) {
	forms = make(map[string]script.Form_ID, context.temp_allocator)
	forms["skyrim/ironsword"] = formid.lua_form("weapon", "skyrim/ironsword")
	forms["skyrim/player"] = 0x7
	return
}

@(test)
test_fence_ids_with_no_plugin :: proc(t: ^testing.T) {
	reg: script.Registry
	script.init(&reg)
	defer script.destroy(&reg)
	db: gamedb.DB
	forms := fake_forms()
	testing.expect_value(t, script.load_ids_text(&reg, "Skyrim.esm", IDS, resolve_fake, &forms), 2)

	vm: slua.VM
	testing.expect(t, slua.init(&vm, &reg, script.Call{db = &db}), "VM init")
	defer slua.destroy(&vm)
	sword := forms["skyrim/ironsword"]
	for call in ([]string{`return Game.GetFormFromFile(0x012EB7, "Skyrim.esm")`, `return Game.GetFormFromFile(0x01012EB7, "skyrim.esm")`}) {
		form, ok := slua.eval_form(&vm, call)
		testing.expectf(t, ok && form == sword, "%s: %X", call, form)
	}
	testing.expect(t, slua.do_string(&vm, `assert(Game.GetFormFromFile(0x14, "Skyrim.esm") == ref(7))
		assert(Game.GetFormFromFile(0xFF, "Skyrim.esm") == nil, "its record has no form")
		assert(Game.GetFormFromFile(0x99, "Skyrim.esm") == nil, "no such id")
		assert(Game.GetFormFromFile(0x012EB7, "Other.esm") == nil, "no such file")`), "the other ids")
}

// Where a plugin is loaded, its slot answers what no .ids file does.
@(test)
test_fence_ids_before_plugins :: proc(t: ^testing.T) {
	reg: script.Registry
	script.init(&reg)
	defer script.destroy(&reg)
	db: gamedb.DB
	db.plugin_slots = make(map[string]u32, context.temp_allocator)
	db.plugin_slots["skyrim.esm"] = 3
	forms := fake_forms()
	script.load_ids_text(&reg, "Skyrim.esm", IDS, resolve_fake, &forms)
	c := script.Call{db = &db}
	testing.expect_value(t, script.call(&reg, "Game", "GetFormFromFile", &c, {i32(0x14), "Skyrim.esm"}), script.Value(script.Form_ID(0x7)))
	testing.expect_value(t, script.call(&reg, "Game", "GetFormFromFile", &c, {i32(0x99), "Skyrim.esm"}), script.Value(script.Form_ID(3 << 32 | 0x99)))
}

@(test)
test_fence_ids_folder :: proc(t: ^testing.T) {
	tmp, _ := os.temp_dir(context.temp_allocator)
	dir, _ := filepath.join({tmp, "skymod_fence_ids"}, context.temp_allocator)
	os.remove_all(dir)
	os.make_directory_all(dir)
	defer os.remove_all(dir)
	for file in ([][2]string {
		{"my_mod.ids", IDS},
		{"my_mod.json", `{"masters": ["skyrim"],
"about": {"plugin": "My Mod.esp"},
"records": [ {"verb": "define" }]}`},
		{"plain.ids", IDS},
		{"notes.txt", IDS},
	}) {
		path, _ := filepath.join({dir, file[0]}, context.temp_allocator)
		testing.expect(t, os.write_entire_file(path, transmute([]u8)file[1]) == nil, "write fixture")
	}
	reg: script.Registry
	script.init(&reg)
	defer script.destroy(&reg)
	forms := fake_forms()
	testing.expect_value(t, script.load_ids_dir(&reg, dir, resolve_fake, &forms), 4)
	for file in ([]string{"My Mod.esp", "MY MOD.ESP", "Plain.esp"}) {
		form, ok := script.resolve_plugin_form(&reg, 0x14, file)
		testing.expectf(t, ok && form == 0x7, "%s", file)
	}
	_, ok := script.resolve_plugin_form(&reg, 0x14, "my_mod.esp")
	testing.expect(t, !ok, "its file names the plugin")
}

// ── leaks ────────────────────────────────────────────────────────────────────

@(test)
test_fence_no_leaks :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		test_fence_behaviors(t)
		test_fence_hooks(t)
		test_fence_saved_state(t)
		test_fence_profile(t)
		test_fence_ids_with_no_plugin(t)
		test_fence_ids_folder(t)
	}
	for _, leak in track.allocation_map {testing.expectf(t, false, "leaked %d bytes from %v", leak.size, leak.location)}
	testing.expect_value(t, len(track.bad_free_array), 0)
}
