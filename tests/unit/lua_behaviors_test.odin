package unit_tests

import "core:fmt"
import "core:math/linalg"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:testing"
import "../../src/combat"
import "../../src/formats/esm"
import "../../src/formid"
import "../../src/gamedb"
import ink "../../src/inklib/bindings"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/worldstate"
import lua "../../vendor/lua"

@(private = "file") TARGET :: gamedb.Form_ID(0x700)
@(private = "file") CASTER :: gamedb.Form_ID(0x701)
@(private = "file") QUEST :: gamedb.Form_ID(0x900)

// Bench is a VM over a temp scripts folder. Its fields are pointed into, so it never moves.
@(private = "file")
Bench :: struct {
	dir: string,
	reg: script.Registry,
	ws:  worldstate.World_State,
	db:  gamedb.DB,
	vm:  slua.VM,
}

@(private = "file")
bench_init :: proc(t: ^testing.T, b: ^Bench, name: string, files: [][2]string = nil) {
	tmp, _ := os.temp_dir(context.temp_allocator)
	b.dir, _ = filepath.join({tmp, name}, context.temp_allocator)
	os.remove_all(b.dir)
	for file in files {
		p, _ := filepath.join({b.dir, file[0]}, context.temp_allocator)
		_ = os.make_directory_all(filepath.dir(p))
		testing.expect(t, os.write_entire_file(p, transmute([]u8)file[1]) == nil, "write fixture")
	}
	script.init(&b.reg)
	worldstate.init(&b.ws)
	worldstate.sim_enter()
	testing.expect(t, slua.init(&b.vm, &b.reg, script.Call{ws = &b.ws, db = &b.db}), "VM init")
	slua.set_script_dirs(&b.vm, {b.dir})
	worldstate.av_set_base(&b.ws, TARGET, "Health", 100)
	run(t, b, `rt, world = require("skymod.rt"), require("skymod.world")
		target, caster, log = ref(0x700), ref(0x701), ""`)
}

@(private = "file")
bench_destroy :: proc(b: ^Bench) {
	slua.destroy(&b.vm)
	worldstate.destroy(&b.ws)
	worldstate.sim_leave()
	delete(b.db.form_kinds) // loading an effect marks its form a MagicEffect
	script.destroy(&b.reg)
	os.remove_all(b.dir)
}

// with_quest gives QUEST the script `name`, which start_game then runs.
@(private = "file")
with_quest :: proc(b: ^Bench, name: string) {
	b.db.form_scripts = make(map[gamedb.Form_ID]esm.Form_Scripts, context.temp_allocator)
	scripts := make([]esm.Script_Attach, 1, context.temp_allocator)
	scripts[0] = {name = name}
	b.db.form_scripts[QUEST] = {scripts = scripts}
	b.db.quest_baseline = make(map[gamedb.Form_ID]gamedb.Quest_Baseline, context.temp_allocator)
	b.db.quest_baseline[QUEST] = {}
}

@(private = "file")
run :: proc(t: ^testing.T, b: ^Bench, src: string, loc := #caller_location) {
	testing.expect(t, slua.do_string(&b.vm, src), "the Lua chunk runs", loc = loc)
}

@(private = "file")
expect_log :: proc(t: ^testing.T, b: ^Bench, want: string, loc := #caller_location) {
	run(t, b, fmt.tprintf("assert(log == %q, log)", want), loc)
}

@(private = "file")
tick :: proc(b: ^Bench, n := 1) {
	for _ in 0 ..< n {slua.tick_effects(&b.vm, &b.ws, 1)}
}

@(private = "file")
only_effect :: proc(t: ^testing.T, b: ^Bench, loc := #caller_location) -> (e: worldstate.Active_Effect) {
	testing.expect_value(t, len(b.ws.effects), 1, loc = loc)
	for _, x in b.ws.effects {e = x}
	return
}

@(private = "file")
LIFECYCLE :: `return {
	on_land = function(fx)
		if fx.m.value > 100 then return false end
		fx.m.mult, fx.d.set = 2, 3
		fx.state.from_land = fx.m.value
		log = log .. "land;"
	end,
	on_start = function(fx)
		assert(fx.target == target and fx.caster == caster and fx.m == 20 and fx.d == 3 and fx.elapsed == 0)
		assert(fx.state.from_land == 10, "on_land and on_start share fx.state")
		fx.state = { ticks = 0 }
		log = log .. "start;"
	end,
	on_tick = function(fx, dt)
		assert(dt == 1 and fx.handle == world.effects_on(target)[0])
		fx.state.ticks = fx.state.ticks + 1
		log = log .. "tick" .. math.tointeger(fx.elapsed) .. ";"
	end,
	on_finish = function(fx) log = log .. "finish" .. fx.state.ticks .. ";" end,
}`

@(private = "file")
BURN :: `{"verb": "define", "kind": "magic_effect", "id": "burn", "tags": ["magic.fire"]},
	{"verb": "define", "kind": "effect_behavior", "id": "burn_lua", "magic_effect": "burn", "behavior": "Test/Burn"}`

// ── modules and lifecycle ────────────────────────────────────────────────────

@(test)
test_behaviors_lifecycle :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_lifecycle")
	defer bench_destroy(&b)

	hooks, ok := slua.register_behavior(&b.vm, "test/burn", LIFECYCLE)
	testing.expect(t, ok && hooks.on_land > 0 && hooks.on_start > 0 && hooks.on_tick > 0 && hooks.on_finish > 0, "each callback is pinned")
	testing.expect(t, hooks.on_hit == 0 && hooks.on_cast == 0, "an absent callback is unset")
	load_records(t, &b.vm, BURN)
	def := b.ws.content.effect_defs[formid.lua_form("magic_effect", "burn")]
	testing.expect(t, len(def.behaviors) == 1 && def.behaviors[0].hooks.on_tick > 0, "the callbacks sit on the definition")

	run(t, &b, `assert(world.start_effect("burn", target, caster, { magnitude = 101, duration = 9 }) == nil, "on_land blocks it")`)
	testing.expect_value(t, len(b.ws.effects), 0)

	run(t, &b, `assert(world.start_effect("burn", target, caster, { magnitude = 10, duration = 9 }))`)
	e := only_effect(t, &b)
	testing.expect(t, e.magnitude == 20 && e.duration == 3, "on_land changed m and d")
	tick(&b, 3)
	expect_log(t, &b, "land;start;tick1;tick2;finish2;")
	tick(&b, 3)
	expect_log(t, &b, "land;start;tick1;tick2;finish2;")
	testing.expect(t, len(b.ws.effects) == 0 && len(b.vm.fx_states) == 0, "the effect and its state are gone")
}

// Dispelling an effect still runs on_finish; an inactive effect does not tick.
@(test)
test_behaviors_dispel_and_inactive :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_dispel")
	defer bench_destroy(&b)
	slua.register_behavior(&b.vm, "test/burn", `return {
		on_tick = function() log = log .. "tick;" end,
		on_finish = function() log = log .. "finish;" end,
	}`)
	load_records(t, &b.vm, BURN)
	run(t, &b, `h = world.start_effect("burn", target, caster, { lasts = true })`)
	tick(&b)
	for _, &e in b.ws.effects {e.inactive = true}
	tick(&b)
	expect_log(t, &b, "tick;")
	run(t, &b, `world.dispel(h); assert(#world.effects_on(target) == 0)`)
	tick(&b, 2)
	expect_log(t, &b, "tick;finish;")
	testing.expect_value(t, len(b.ws.effects), 0)
}

// Two mods that do not know of each other attach a behavior each to one effect: no conflict, and both run,
// in load order, on the same m and d. Either one can stop the landing.
@(test)
test_behaviors_from_two_mods :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_two_mods")
	defer bench_destroy(&b)
	for name in ([]string{"spark", "smoke"}) {
		slua.register_behavior(&b.vm, name, fmt.tprintf(`local function note(event)
				return function(fx)
					assert(fx.behavior == "burn_%s", fx.behavior)
					log = log .. "%s." .. event .. ";"
				end
			end
			return {{
				on_land = function(fx)
					note("land")(fx)
					fx.m.add = fx.m.add + 5
					return fx.m.value <= fx.params.most
				end,
				on_start = note("start"), on_tick = note("tick"), on_finish = note("finish"),
			}}`, name, name))
	}

	set_records(t, &b.ws, `{"verb": "define", "kind": "magic_effect", "id": "burn"}`)
	state := b.ws.content.records
	for mod in ([][2]string{
		{"sparks", `{"masters": ["m0"], "records": [{"verb": "define", "kind": "effect_behavior", "id": "burn_spark", "magic_effect": "burn", "behavior": "spark", "params": [{"name": "most", "integer": 200}]}]}`},
		{"smokes", `{"masters": ["m0"], "records": [{"verb": "define", "kind": "effect_behavior", "id": "burn_smoke", "magic_effect": "burn", "behavior": "smoke", "params": [{"name": "most", "integer": 100}]}]}`},
	}) {
		testing.expect_value(t, ink.add_mod(state, mod[0], mod[1]), ink.Result.Done)
	}
	testing.expect_value(t, ink.merge(state), ink.Result.Done)
	conflicts, problems: u32
	ink.conflict_count(state, &conflicts)
	ink.problem_count(state, &problems)
	testing.expect(t, conflicts == 0 && problems == 0, "the two mods do not conflict")
	worldstate.load_magic(&b.ws, &b.db)
	slua.bind_effect_behaviors(&b.vm)

	for stopped in ([]struct {magnitude: int, log: string}{{201, "spark.land;"}, {101, "spark.land;smoke.land;"}}) {
		run(t, &b, fmt.tprintf(`log = ""; assert(world.start_effect("burn", target, caster, {{ magnitude = %d, duration = 2 }}) == nil)`, stopped.magnitude))
		expect_log(t, &b, stopped.log)
	}
	run(t, &b, `log = ""; world.start_effect("burn", target, caster, { magnitude = 10, duration = 2 })`)
	testing.expect_value(t, only_effect(t, &b).magnitude, 20)
	tick(&b, 3)
	expect_log(t, &b, "spark.land;smoke.land;spark.start;smoke.start;spark.tick;smoke.tick;spark.finish;smoke.finish;")
}

// One module serves many effect_behavior records: each call gets the params of its own record.
@(test)
test_behaviors_params :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_params")
	defer bench_destroy(&b)
	slua.register_behavior(&b.vm, "shared", `
		local function keep(event) return function(fx) got[event .. " " .. fx.behavior] = fx.params end end
		return { on_land = keep("land"), on_hit = keep("hit"), on_start = keep("start"), on_tick = keep("tick"), on_finish = keep("finish") }`)
	load_records(t, &b.vm, `
		{"verb": "define", "kind": "magic_effect", "id": "burn"},
		{"verb": "define", "kind": "effect_behavior", "id": "full", "magic_effect": "burn", "behavior": "shared", "params": [
			{"name": "label", "text": "hot"}, {"name": "count", "integer": 7}, {"name": "scale", "decimal": 2}, {"name": "off", "boolean": false},
			{"name": "effect", "ref": "burn"}, {"name": "bones", "list": ["head", "hand"]}, {"name": "unset"}]},
		{"verb": "define", "kind": "effect_behavior", "id": "other", "magic_effect": "burn", "behavior": "shared", "params": [{"name": "label", "text": "cold"}]},
		{"verb": "define", "kind": "effect_behavior", "id": "bare", "magic_effect": "burn", "behavior": "shared"}`)
	run(t, &b, `got = {}; world.start_effect("burn", target, caster, { duration = 2 })`)
	tick(&b, 3)
	run(t, &b, `for _, event in ipairs({ "land", "hit", "start", "tick", "finish" }) do
			local p = got[event .. " full"]
			assert(p.label == "hot" and p.off == false and p.unset == nil)
			assert(p.count == 7 and math.type(p.count) == "integer")
			assert(p.scale == 2 and math.type(p.scale) == "float")
			assert(type(p.effect) == "userdata" and rawequal(p.effect, world.ref("burn")))
			assert(#p.bones == 2 and p.bones[0] == "head" and p.bones[1] == "hand")
			local other = got[event .. " other"]
			assert(other.label == "cold" and other.count == nil)
			assert(next(got[event .. " bare"]) == nil)
		end`)
}

// Behaviors on one effect, of one module or of two, use the same fx.state keys: each sees only its own
// writes, from on_land to on_finish.
@(test)
test_behaviors_isolated_state :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_isolated")
	defer bench_destroy(&b)
	for module in ([]string{"shared", "separate"}) {
		slua.register_behavior(&b.vm, module, `
			local function write(fx)
				assert(fx.state.tag == fx.behavior, fx.state.tag)
				fx.state.count = fx.state.count + fx.params.step
			end
			local function replace(fx)
				assert(fx.state.tag == fx.behavior, fx.state.tag)
				fx.state = { tag = fx.behavior, count = fx.state.count + fx.params.step }
			end
			return {
				on_land = function(fx)
					assert(next(fx.state) == nil, "a landing starts with no state")
					fx.state = { tag = fx.behavior, count = fx.params.step }
				end,
				on_hit = write, on_start = replace, on_tick = write,
				on_finish = function(fx) replace(fx); total[fx.behavior] = fx.state.count end,
			}`)
	}
	load_records(t, &b.vm, `
		{"verb": "define", "kind": "magic_effect", "id": "burn"},
		{"verb": "define", "kind": "effect_behavior", "id": "ones", "magic_effect": "burn", "behavior": "shared", "params": [{"name": "step", "integer": 1}]},
		{"verb": "define", "kind": "effect_behavior", "id": "tens", "magic_effect": "burn", "behavior": "shared", "params": [{"name": "step", "integer": 10}]},
		{"verb": "define", "kind": "effect_behavior", "id": "hundreds", "magic_effect": "burn", "behavior": "separate", "params": [{"name": "step", "integer": 100}]}`)
	run(t, &b, `total = {}; world.start_effect("burn", target, caster, { duration = 3 })`)
	tick(&b, 4)
	run(t, &b, `for behavior, step in pairs({ ones = 1, tens = 10, hundreds = 100 }) do
			assert(total[behavior] == 6 * step, behavior .. " " .. tostring(total[behavior])) -- land, hit, start, 2 ticks, finish
		end`)
}

// Modules load from nested folders by lower-case ID; a later mod's file wins, unless it is broken.
@(test)
test_behaviors_from_folders :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_folders", {
		{"low/behaviors/Magic/Cloak.lua", `return { on_tick = function() end }`},
		{"low/behaviors/magic/deep/rune.lua", `return { on_enter = function() end }`},
		{"low/behaviors/plain.lua", `return { on_hit = function() end }`},
		{"high/behaviors/magic/cloak.lua", `return { on_finish = function() end }`},
		{"high/behaviors/plain.lua", `return {`},
	})
	defer bench_destroy(&b)
	low, _ := filepath.join({b.dir, "low"}, context.temp_allocator)
	high, _ := filepath.join({b.dir, "high"}, context.temp_allocator)
	slua.set_script_dirs(&b.vm, {low, high})

	cloak, ok := slua.resolve_behavior(&b.vm, "MAGIC/Cloak")
	testing.expect(t, ok && cloak.on_finish > 0 && cloak.on_tick == 0, "the later mod's file replaces the earlier one's")
	again, _ := slua.resolve_behavior(&b.vm, "magic/cloak")
	testing.expect_value(t, again, cloak) // pinned once
	rune, rok := slua.resolve_behavior(&b.vm, "magic/deep/rune")
	testing.expect(t, rok && rune.on_enter > 0, "nested folders")
	_, none := slua.resolve_behavior(&b.vm, "magic/none")
	testing.expect(t, !none, "no such module")
}

// ── hooks ────────────────────────────────────────────────────────────────────

@(private = "file")
TAGGED :: `
	{"verb": "define", "kind": "magic_effect", "id": "flame", "tags": ["magic.fire", "hostile"]},
	{"verb": "define", "kind": "magic_effect", "id": "chill", "tags": ["magic.frost", "hostile"]}`

@(test)
test_behaviors_tagged_hooks :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_tagged")
	defer bench_destroy(&b)
	load_records(t, &b.vm, TAGGED)
	run(t, &b, `calls = 0
		world.hook("Fire", { kind = "magichit", tags = { "magic.fire", "hostile" }, fn = function(e) calls = calls + 1; e.m.mult = e.m.mult * 3 end })
		world.hook("Both", { kind = "magichit", tags = { "magic.fire", "magic.frost" }, fn = function() error("no effect has both tags") end })`)
	land :: proc(t: ^testing.T, b: ^Bench, effect: string, want: f32, loc := #caller_location) {
		run(t, b, fmt.tprintf(`h = world.start_effect(%q, target, caster, {{ magnitude = 10, lasts = true }})`, effect), loc)
		testing.expect_value(t, only_effect(t, b, loc).magnitude, want, loc = loc)
		run(t, b, `world.dispel(h)`, loc)
		tick(b, 2)
	}
	land(t, &b, "chill", 10)
	run(t, &b, `assert(calls == 0, "frost never enters the fire hook")`)
	land(t, &b, "flame", 30)
	run(t, &b, `assert(calls == 1)`)

	// (10 + 5) * 3, whichever of the two runs first
	run(t, &b, `add = function(e) e.m.add = e.m.add + 5 end
		world.hook("After", { magichit = add })`)
	land(t, &b, "flame", 45)
	run(t, &b, `world.hook("Fire", nil)
		world.hook("After", nil)
		world.hook("First", { tags = { "magic.fire" }, magichit = add })
		world.hook("Second", { hit = function(e) e.m.mult = e.m.mult * 3 end })`)
	land(t, &b, "flame", 45)
	run(t, &b, `world.hook("SECOND", { magichit = function(e) e.m.set = 7 end })`) // in any case, in its place
	land(t, &b, "flame", 7)
	run(t, &b, `world.hook("First", nil); world.hook("Second", nil)`)
	land(t, &b, "flame", 10)
	run(t, &b, `assert(not pcall(world.hook, "Bad", 5), "a definition is a table")`)
}

// Costs and weapon hits filter on the spell or weapon, a hit also on its target.
@(test)
test_behaviors_tagged_kinds :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_kinds")
	defer bench_destroy(&b)
	SILVER, IRON :: gamedb.Form_ID(0x910), gamedb.Form_ID(0x911)
	worldstate.set_tags(&b.ws, SILVER, {"silver"})
	worldstate.set_tags(&b.ws, TARGET, {"undead"})
	run(t, &b, `world.hook("Light", { tags = "silver", action = function(c) c.cost.mult = 0.5 end })
		world.hook("Smite", { kind = "meleehit", tags = { "silver", "undead" }, fn = function(h) h.damage.add = 20 end })`)

	for c in ([]struct {weapon: gamedb.Form_ID, target: gamedb.Form_ID, cost: f32, damage: f32}{{SILVER, TARGET, 20, 20}, {IRON, TARGET, 40, 0}, {SILVER, CASTER, 20, 0}}) {
		cost, ok := worldstate.weapon_cost(&b.ws, &b.db, CASTER, c.weapon, {}, false, 40)
		testing.expect(t, ok, "the swing goes on")
		testing.expect_value(t, cost, c.cost)
		a := combat.attack(CASTER, c.target, c.weapon)
		spells := make([dynamic]gamedb.Form_ID, context.temp_allocator)
		testing.expect(t, b.ws.hooks.weapon_hit(b.ws.hooks.data, &a, false, &spells), "the hit goes on")
		testing.expect_value(t, a.damage.add, c.damage)
	}
}

// ── skymod.world ─────────────────────────────────────────────────────────────

@(test)
test_behaviors_world_api :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_world")
	defer bench_destroy(&b)
	CELL :: gamedb.Form_ID(0x980)
	b.db.cells = make(map[gamedb.Form_ID]gamedb.Cell, context.temp_allocator)
	b.db.cells[CELL] = {form_id = CELL, interior = true} // refs in no cell are far apart
	actor := worldstate.create_ref(&b.ws, 0x100, CELL, {100, -200, 50}, {0, 0, 1}, 1)
	other := worldstate.create_ref(&b.ws, 0x100, CELL, {100, -200, 80}, {0, 0, 0}, 1)
	b.db.global_by_edid = make(map[string]gamedb.Form_ID, context.temp_allocator)
	b.db.global_by_edid["myglobal"] = 0x990
	worldstate.av_set_base(&b.ws, actor, "Health", 100)
	run(t, &b, fmt.tprintf(`actor, other = ref(0x%X), ref(0x%X)`, actor, other))
	load_records(t, &b.vm, TAGGED)

	run(t, &b, `s, known = world.socket(actor, "hand.right")
		assert(known and s.dir.z == 0)
		_, unknown = world.socket(actor, "tail")
		assert(unknown == false)`)
	want, _ := worldstate.actor_socket(&b.ws, &b.db, actor, "hand.right")
	pos := [3]f32{lua_num(&b, "s.pos.x"), lua_num(&b, "s.pos.y"), lua_num(&b, "s.pos.z")}
	dir := [3]f32{lua_num(&b, "s.dir.x"), lua_num(&b, "s.dir.y"), lua_num(&b, "s.dir.z")}
	testing.expect(t, linalg.distance(pos, want.pos) < 0.01 && linalg.distance(dir, want.dir) < 0.01, "the engine's own socket")

	run(t, &b, `local p = world.pos(actor)
		assert(p.x == 100 and p.y == -200 and p.z == 50)
		assert(world.rot(actor).z == 1 and world.facing(other).y == 1)
		assert(world.distance(actor, other) == 30)`)

	run(t, &b, `world.damage_av(actor, "health", 30)
		assert(world.av(actor, "Health") == 70 and world.av_max(actor, "Health") == 100)
		world.restore_av(actor, "Health", 10)
		assert(world.av(actor, "Health") == 80)
		world.mod_av(actor, "Health", 20)
		assert(world.av_max(actor, "Health") == 120 and world.av(actor, "Health") == 100)
		assert(not world.is_dead(actor))
		world.damage_av(actor, "Health", 100)
		assert(world.is_dead(actor), "damage kills")`)

	run(t, &b, `assert(world.state(other) == "Stand" and world.set_state(other, "Sneak") and world.state(other) == "Sneak")
		world.set_global("MyGlobal", 4.5)
		assert(world.global("myglobal") == 4.5)
		assert(world.is_hostile(actor, other) == false)
		assert(world.has_tag(world.ref("flame"), "magic.fire") and not world.has_tag(world.ref("flame"), "magic.frost"))
		assert(world.has_tag(None, "magic.fire") == false and world.ref("nothing") == nil)`)

	run(t, &b, `a = world.start_effect("flame", other, actor, { magnitude = 5, duration = 10 })
		c = world.start_effect(world.ref("chill"), other, nil, { lasts = true })
		on = world.effects_on(other)
		assert(#on == 2 and on[0] == a and on[1] == c)
		world.dispel(a)
		assert(#world.effects_on(other) == 1 and world.effects_on(other)[0] == c)`)

	run(t, &b, `for _, bad in ipairs({
			function() world.av(actor, "Nothing") end,
			function() world.damage_av(None, "Health", 1) end,
			function() world.set_global("nothing", 1) end,
			function() world.start_effect("nothing", other) end,
		}) do assert(not pcall(bad), "a bad argument is an error") end`)
}

@(private = "file")
lua_num :: proc(b: ^Bench, expr: string) -> f32 {
	slua.do_string(&b.vm, fmt.tprintf("__n = %s", expr))
	lua.getglobal(b.vm.L, "__n")
	defer lua.pop(b.vm.L, 1)
	return f32(lua.tonumber(b.vm.L, -1))
}

// ── saves ────────────────────────────────────────────────────────────────────

@(private = "file") SLOT_OLD :: u32(0x10)
@(private = "file") SLOT_NEW :: u32(0x20)

// save_and_load saves the game, runs `after_save`, and loads it back with Cool.esp in SLOT_NEW.
@(private = "file")
save_and_load :: proc(t: ^testing.T, b: ^Bench, after_save := "", loc := #caller_location) {
	saving := worldstate.Form_Bridge {
		identify = proc(user: rawptr, slot: u32) -> (string, string, bool) {
			if slot == SLOT_OLD || slot == SLOT_NEW {return "uuid-cool", "Cool.esp", true}
			return "uuid-base", "Base.esm", slot == 0
		},
	}
	loading := worldstate.Form_Bridge {
		resolve = proc(user: rawptr, uuid, filename: string) -> (u32, bool) {return SLOT_NEW if uuid == "uuid-cool" else 0, true},
	}
	path, _ := filepath.join({b.dir, "state.skysave"}, context.temp_allocator)
	_ = os.make_directory_all(b.dir)
	slua.save_scripts(&b.vm)
	testing.expect(t, worldstate.save_to_file(&b.ws, path, {save_number = 1}, &saving), "save", loc = loc)
	run(t, b, after_save, loc)
	_, loaded := worldstate.load_from_file(&b.ws, path, &loading)
	testing.expect(t, loaded, "load", loc = loc)
	slua.reload_scripts(&b.vm, &b.db)
}

@(private = "file")
STATEFUL :: `return {
	on_land = function(fx) fx.state.landed = true end,
	on_start = function(fx)
		log = log .. "start;"
		local s = fx.state
		s.name, s.count, s.half, s.on, s.off = "ember", 7, 0.5, true, false
		s.friend, s.none = friend, None
		s.list, s.empty = { "a", 2, friend }, {}
		s.unsaved = { x = 1 }
	end,
	on_tick = function(fx) seen = fx.state end,
}`

// fx.state comes back from a save as it was, its refs moved to the slot their mod has now, and on_start
// does not run again. An effect saved before its first tick keeps what on_land wrote.
@(test)
test_behaviors_saved_state :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_saved")
	defer bench_destroy(&b)
	slua.register_behavior(&b.vm, "test/burn", STATEFUL)
	set_records(t, &b.ws, BURN)
	slua.start_game(&b.vm, &b.db)
	run(t, &b, `friend = ref(0x100000ABCD)`)
	run(t, &b, `world.start_effect("burn", target, caster, { lasts = true })`)
	tick(&b)
	run(t, &b, `assert(seen.landed and seen.count == 7)
		fresh = world.start_effect("burn", caster, caster, { lasts = true })`)

	save_and_load(t, &b, `seen.count, seen.name = 99, "changed after the save"`)
	run(t, &b, `seen, log = nil, ""`)

	run(t, &b, `world.dispel(fresh)`)
	tick(&b)
	expect_log(t, &b, "start;") // the fresh one's only
	run(t, &b, `assert(seen.name == "ember" and seen.count == 7 and math.type(seen.count) == "integer")
		assert(seen.half == 0.5 and seen.on == true and seen.off == false and seen.landed)
		assert(rawequal(seen.friend, ref(0x200000ABCD)), tostring(seen.friend))
		assert(rawequal(seen.none, None))
		assert(#seen.list == 3 and seen.list[0] == "a" and seen.list[1] == 2 and rawequal(seen.list[2], ref(0x200000ABCD)))
		assert(type(seen.empty) == "table" and #seen.empty == 0)
		assert(seen.unsaved == nil, "a nested table is not saved")`)
}

// Each behavior's fx.state comes back from a save as its own, also one saved before the first tick, and one
// whose behavior does not run between two saves.
@(test)
test_behaviors_saved_isolated_state :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_saved_isolated")
	defer bench_destroy(&b)
	run(t, &b, `friends = { ones = ref(0x100000ABCD), tens = ref(0x100000BEEF), late = ref(0x100000CAFE) }
		function land(fx) fx.state.tag, fx.state.count, fx.state.friend = fx.behavior, fx.params.step, friends[fx.behavior] end
		function see(fx) seen[(fx.target == target and "old " or "fresh ") .. fx.behavior] = fx.state end
		function expect(key, behavior, count, friend)
			local s = seen[key .. " " .. behavior]
			assert(s.tag == behavior and s.count == count and rawequal(s.friend, friend), key .. " " .. behavior)
		end
		seen = {}`)
	slua.register_behavior(&b.vm, "steady", `return {
		on_land = land, on_tick = see,
		on_start = function(fx) log = log .. fx.behavior .. ";"; fx.state.count = fx.state.count + fx.params.step end,
	}`)
	slua.register_behavior(&b.vm, "late", `return { on_land = land, on_finish = see }`)
	set_records(t, &b.ws, `
		{"verb": "define", "kind": "magic_effect", "id": "burn"},
		{"verb": "define", "kind": "effect_behavior", "id": "ones", "magic_effect": "burn", "behavior": "steady", "params": [{"name": "step", "integer": 1}]},
		{"verb": "define", "kind": "effect_behavior", "id": "tens", "magic_effect": "burn", "behavior": "steady", "params": [{"name": "step", "integer": 10}]},
		{"verb": "define", "kind": "effect_behavior", "id": "late", "magic_effect": "burn", "behavior": "late", "params": [{"name": "step", "integer": 100}]}`)
	slua.start_game(&b.vm, &b.db)
	run(t, &b, `old = world.start_effect("burn", target, caster, { lasts = true })`)
	tick(&b)
	expect_log(t, &b, "ones;tens;")
	run(t, &b, `fresh = world.start_effect("burn", caster, caster, { lasts = true })`)

	save_and_load(t, &b)
	run(t, &b, `seen, log = {}, ""`)
	tick(&b)
	expect_log(t, &b, "ones;tens;") // the fresh one's only
	save_and_load(t, &b)
	run(t, &b, `seen = {}`)
	tick(&b)
	expect_log(t, &b, "ones;tens;")
	run(t, &b, `world.dispel(old); world.dispel(fresh)`)
	tick(&b)
	run(t, &b, `for _, key in ipairs({ "old", "fresh" }) do
			expect(key, "ones", 2, ref(0x200000ABCD))
			expect(key, "tens", 20, ref(0x200000BEEF))
			expect(key, "late", 100, ref(0x200000CAFE))
		end`)
}

// ── coexistence and safety ───────────────────────────────────────────────────

@(private = "file")
CLASS :: `local rt = require("skymod.rt")
local C = rt.class("Papyrus", nil)
C.__vars = { ["::count_var"] = { type = "Int", default = 0 } }
C.__fn["ongameloaded"] = function(self)
	rt.hook("Legacy", { magichit = function(e) e.m.add = e.m.add + 1 end })
	rt.hook("LegacyTagged", { tags = { "magic.fire" }, magichit = function(e) e.m.mult = e.m.mult * 2 end })
end
C.__fn["oninit"] = function(self) self.vars["::count_var"] = 5 end
C.__fn["oneffectstart"] = function(self, target, caster) log = log .. "OnEffectStart;" end
C.__fn["oneffectfinish"] = function(self) log = log .. "OnEffectFinish;" end
return C
`

@(test)
test_behaviors_beside_papyrus :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_papyrus", {
		{"papyrus.lua", CLASS},
		{"behaviors/both.lua", `return {
			on_start = function() log = log .. "on_start;" end,
			on_finish = function() log = log .. "on_finish;" end,
		}`},
		{"behaviors/marks.lua", `return {
			on_land = function(fx) if fx.m.value > 100 then return false end; fx.state.taken, fx.d.set = fx.m.value, 4 end,
			on_hit = function(fx) fx.m.add = 100 end,
			on_start = function(fx) taken = fx.state.taken end,
		}`},
	})
	defer bench_destroy(&b)
	with_quest(&b, "Papyrus")
	b.db.form_scripts[formid.lua_form("magic_effect", "both")] = {scripts = []esm.Script_Attach{{name = "Papyrus"}}}
	set_records(t, &b.ws, `
		{"verb": "define", "kind": "magic_effect", "id": "both", "tags": ["magic.fire"]},
		{"verb": "define", "kind": "effect_behavior", "id": "both_lua", "magic_effect": "both", "behavior": "both"},
		{"verb": "define", "kind": "magic_effect", "id": "marks"},
		{"verb": "define", "kind": "effect_behavior", "id": "marks_lua", "magic_effect": "marks", "behavior": "marks"}`)
	slua.start_game(&b.vm, &b.db)
	run(t, &b, `assert(rt.instances_of(ref(0x900)).papyrus.vars["::count_var"] == 5, "the class ran OnInit")`)

	run(t, &b, `assert(world.start_effect("marks", target, caster, { magnitude = 200, duration = 1 }) == nil, "its own on_land stops it")
		world.start_effect("marks", target, caster, { magnitude = 10, duration = 1 })`)
	e := only_effect(t, &b)
	testing.expect(t, e.duration == 4 && e.magnitude == 111, "its on_land, then its on_hit")
	tick(&b, 6)
	run(t, &b, `assert(taken == 11, "on_land sees m after the rt.hooks")`)

	run(t, &b, `log = ""; world.start_effect("both", target, caster, { magnitude = 10, duration = 2 })`)
	testing.expect_value(t, only_effect(t, &b).magnitude, 22) // (10 + 1) * 2
	for _ in 0 ..< 4 {
		tick(&b)
		slua.drain(&b.vm)
	}
	expect_log(t, &b, "on_start;OnEffectStart;on_finish;OnEffectFinish;")
}

@(test)
test_behaviors_budget :: proc(t: ^testing.T) {
	b: Bench
	bench_init(t, &b, "skymod_behaviors_budget", {
		{"behaviors/stuck.lua", `return { on_land = function(fx) while true do end end, on_tick = function() while true do end end }`},
		{"behaviors/broken.lua", `return { on_tick = function() error("broken") end, on_finish = function() log = log .. "finish;" end }`},
	})
	defer bench_destroy(&b)
	load_records(t, &b.vm, `
		{"verb": "define", "kind": "magic_effect", "id": "stuck"},
		{"verb": "define", "kind": "effect_behavior", "id": "stuck_lua", "magic_effect": "stuck", "behavior": "stuck"},
		{"verb": "define", "kind": "magic_effect", "id": "broken"},
		{"verb": "define", "kind": "effect_behavior", "id": "broken_lua", "magic_effect": "broken", "behavior": "broken"}`)
	run(t, &b, `world.hook("Stuck", { magichit = function() while true do end end })
		assert(world.start_effect("stuck", target, caster, { duration = 2 }), "a stuck landing does not stop the effect")
		world.start_effect("broken", target, caster, { duration = 2 })`)
	tick(&b, 2)
	expect_log(t, &b, "finish;")
	_, ok := slua.register_behavior(&b.vm, "stuck_file", `while true do end`)
	testing.expect(t, !ok, "a module that never returns")
}

// Everything pinned is released: definitions made again, effects that end and modules registered again
// do not grow the registry, and a destroyed VM leaves no allocation.
@(test)
test_behaviors_no_leaks :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		b: Bench
		bench_init(t, &b, "skymod_behaviors_leaks", {{"behaviors/a/b.lua", `return {
			on_land = function(fx)
				assert(fx.params.label == "hot")
				fx.state.from_land, fx.state.ticks = "more", 0
				return fx.m.value <= 90
			end,
			on_tick = function(fx) fx.state = { from_land = fx.state.from_land, ticks = fx.state.ticks + 1 } end,
		}`}})
		defer bench_destroy(&b)
		set_records(t, &b.ws, BURN + `,
			{"verb": "define", "kind": "effect_behavior", "id": "burn_more", "magic_effect": "burn", "behavior": "a/b", "params": [
				{"name": "label", "text": "hot"}, {"name": "effect", "ref": "burn"}, {"name": "bones", "list": ["head", "hand"]}]}`)
		cycle :: proc(t: ^testing.T, b: ^Bench) {
			slua.register_behavior(&b.vm, "test/burn", LIFECYCLE)
			worldstate.load_magic(&b.ws, &b.db)
			slua.bind_effect_behaviors(&b.vm)
			run(t, b, `world.hook("Tagged", { tags = { "magic.fire" }, magichit = function() end })
				world.start_effect("burn", target, caster, { magnitude = 10 })`)
			tick(b)
			slua.save_scripts(&b.vm)
			testing.expect_value(t, len(b.ws.effect_states), 1)
			for _, fields in b.ws.effect_states {
				owners := make(map[string]bool, context.temp_allocator)
				for f in fields {owners[f.behavior] = true}
				testing.expect_value(t, len(owners), 2) // both behaviors have state
			}
			tick(b, 3)
			testing.expect(t, len(b.ws.effects) == 0 && len(b.ws.effect_states) == 0, "a saved state goes with its effect")
			run(t, b, `assert(world.start_effect("burn", target, caster, { magnitude = 95 }) == nil, "the second behavior stops it, after the first wrote state")`)
			// a landing the effect never starts from
			e := worldstate.Active_Effect{effect = formid.lua_form("magic_effect", "burn"), target = TARGET, caster = CASTER, magnitude = 1}
			testing.expect(t, worldstate.land_effect(&b.ws, &b.db, &e), "it lands")
			tick(b)
		}
		cycle(t, &b)
		cycle(t, &b)
		pinned := lua.rawlen(b.vm.L, lua.REGISTRYINDEX)
		for _ in 0 ..< 20 {cycle(t, &b)}
		testing.expect_value(t, lua.rawlen(b.vm.L, lua.REGISTRYINDEX), pinned)

		run(t, &b, `world.start_effect("burn", target, caster, { magnitude = 10 })`)
		tick(&b)
		slua.save_scripts(&b.vm)
		run(t, &b, `world.start_effect("burn", caster, caster, { magnitude = 10 })`) // destroyed while one runs and one waits to
	}
	for _, leak in track.allocation_map {testing.expectf(t, false, "leaked %d bytes from %v", leak.size, leak.location)}
	testing.expect_value(t, len(track.bad_free_array), 0)
}
