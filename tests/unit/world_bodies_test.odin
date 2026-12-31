package unit_tests

// Spells and zones as bodies in a real Jolt world: thick sweeps, cone and sphere volumes, pushes,
// sockets, and zones that hear actors through sensors.

import "base:runtime"
import "core:math"
import "core:math/linalg"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:testing"
import "../../src/formats/esm"
import "../../src/formid"
import "../../src/gamedb"
import "../../src/magic"
import "../../src/magicphys"
import "../../src/physics"
import "../../src/plugin"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/worldstate"

@(private = "file") SPELL :: formid.Form_ID(0x800)
@(private = "file") CELL :: formid.Form_ID(0x100)
@(private = "file") STONE :: u32(3741512247) // Havok's SKY_HAV_MAT_STONE
@(private = "file") STEP :: f32(1.0 / 60)
@(private = "file") RADIUS, HALF_H :: f32(20), f32(40)
@(private = "file") CHEST :: f32(60)

@(private = "file")
Shove :: struct {
	target:   formid.Form_ID,
	pos, vel: [3]f32,
}

// Stage is a caster and its targets in a Jolt world, with a host that answers from it.
@(private = "file")
Stage :: struct {
	ctx:     runtime.Context,
	phys:    physics.World,
	def:     magicphys.Def,
	caster:  formid.Form_ID,
	actors:  [dynamic]plugin.Actor,
	chars:   [dynamic]physics.Character,
	sockets: ^worldstate.World_State, // set: anchors are its actors' sockets
	db:      gamedb.DB,
	bodies:  [dynamic]magicphys.Body,
	next:    magicphys.Body_ID,
	hits:    [dynamic]magic.Hit,
	shoves:  [dynamic]Shove,
	swept:   [dynamic]magicphys.Sweep_Hit,
}

@(private = "file")
stage_init :: proc(t: ^testing.T, s: ^Stage) {
	ok: bool
	s.phys, ok = physics.world_create(1024)
	testing.expect(t, ok, "world_create")
	s.caster = 0x10
	add_actor(t, s, s.caster, {})
}

@(private = "file")
stage_destroy :: proc(s: ^Stage) {
	for &c in s.chars {physics.character_destroy(&c)}
	physics.world_destroy(&s.phys)
	delete(s.actors)
	delete(s.chars)
	delete(s.bodies)
	delete(s.hits)
	delete(s.shoves)
	delete(s.swept)
}

@(private = "file")
add_actor :: proc(t: ^testing.T, s: ^Stage, id: formid.Form_ID, feet: [3]f32) {
	c, ok := physics.character_create(&s.phys, feet, RADIUS, HALF_H, u64(id))
	testing.expect(t, ok, "character_create")
	append(&s.chars, c)
	append(&s.actors, plugin.Actor{id = id, pos = feet})
}

@(private = "file")
stage_host :: proc(s: ^Stage) -> (host: magicphys.Host, queries: magicphys.Queries) {
	host = {
		data = s,
		def = proc "c" (data: rawptr, spell: formid.Form_ID) -> magicphys.Def {return (^Stage)(data).def},
		anchor = proc "c" (data: rawptr, actor: formid.Form_ID, name: cstring) -> magicphys.Anchor {
			s := (^Stage)(data)
			context = s.ctx
			if s.sockets != nil {
				sock, _ := worldstate.actor_socket(s.sockets, &s.db, actor, string(name))
				return {sock.pos, sock.dir}
			}
			for a in s.actors {if a.id == actor {return {a.pos + {0, 0, CHEST}, {0, 1, 0}}}}
			return {}
		},
		strike = proc "c" (data: rawptr, from, to: [3]f32, radius: f32, skip: formid.Form_ID) -> magicphys.Strike {
			s := (^Stage)(data)
			context = s.ctx
			for r in physics.ray_hits(&s.phys, from, to) {
				if r.owner != u64(skip) {return {true, formid.Form_ID(r.owner), from + (to - from) * r.fraction}}
			}
			return {}
		},
		spawn = proc "c" (data: rawptr, b: magicphys.Body) -> magicphys.Body_ID {
			s := (^Stage)(data)
			context = s.ctx
			s.next += 1
			body := b
			body.id = s.next
			append(&s.bodies, body)
			return body.id
		},
		put = proc "c" (data: rawptr, b: magicphys.Body) {
			for &have in (^Stage)(data).bodies {if have.id == b.id {have = b}}
		},
		remove = proc "c" (data: rawptr, id: magicphys.Body_ID) {
			s := (^Stage)(data)
			context = s.ctx
			for b, i in s.bodies {if b.id == id {unordered_remove(&s.bodies, i); break}}
		},
		hit = proc "c" (data: rawptr, h: magic.Hit) {
			s := (^Stage)(data)
			context = s.ctx
			append(&s.hits, h)
		},
		place = proc "c" (data: rawptr, spell, caster: formid.Form_ID, pos: [3]f32) {},
	}
	queries = {
		sweep = proc "c" (data: rawptr, from, to: [3]f32, radius: f32, skip: formid.Form_ID) -> magicphys.Sweep_Hit {
			s := (^Stage)(data)
			context = s.ctx
			for r in physics.shape_cast_sphere(&s.phys, from, to, radius, u64(skip)) {
				hit := magicphys.Sweep_Hit{{true, formid.Form_ID(r.target), r.pos}, r.normal, r.part, r.material}
				append(&s.swept, hit)
				return hit
			}
			return {}
		},
		overlap = proc "c" (data: rawptr, q: magicphys.Volume_Query, out: [^]magicphys.Volume_Hit, cap: u32) -> u32 {
			s := (^Stage)(data)
			context = s.ctx
			hits: []physics.Hit
			switch q.kind {
			case .Sphere: hits = physics.overlap_sphere(&s.phys, q.pos, q.radius, u64(q.skip))
			case .Box:    hits = physics.overlap_box(&s.phys, q.pos, q.half, skip_owner = u64(q.skip))
			case .Cone:   hits = physics.overlap_cone(&s.phys, q.pos, q.dir, q.length, q.half_angle, u64(q.skip))
			}
			n := min(len(hits), int(cap))
			for r, i in hits[:n] {out[i] = {formid.Form_ID(r.target), r.pos, r.normal, r.part, r.material}}
			return u32(n)
		},
		impulse = proc "c" (data: rawptr, target: formid.Form_ID, pos, vel: [3]f32) {
			s := (^Stage)(data)
			context = s.ctx
			append(&s.shoves, Shove{target, pos, vel})
		},
	}
	return
}

// cast_stage casts `shape` along +Y from the caster's anchor, then runs `ticks` more of 0.1 s.
@(private = "file")
cast_stage :: proc(s: ^Stage, shape: magicphys.Shape, ticks := 0, anchor: cstring = "") {
	s.ctx = context
	s.def = {shape, anchor}
	clear(&s.hits)
	clear(&s.shoves)
	clear(&s.swept)
	clear(&s.bodies)
	host, queries := stage_host(s)
	table := magicphys.BUILTIN
	at := host.anchor(s, s.caster, anchor)
	casts := []magicphys.Cast{{spell = SPELL, caster = s.caster, from = at.pos, aim = at.dir}}
	inp := magicphys.Input {
		host    = host,
		queries = queries,
		table   = &table,
		dt      = 0.1,
		gravity = physics.GRAVITY,
		actors  = plugin.span(s.actors[:]),
		casts   = plugin.span(casts),
	}
	table.tick(&inp)
	inp.casts = {}
	for _ in 0 ..< ticks {
		inp.bodies = plugin.span(slice.clone(s.bodies[:], context.temp_allocator))
		table.tick(&inp)
	}
}

@(private = "file")
hit_count :: proc(s: ^Stage, id: formid.Form_ID) -> (n: int) {
	for h in s.hits {if h.target == id {n += 1}}
	return
}

@(private = "file")
expect_vec :: proc(t: ^testing.T, got, want: [3]f32, what: string, within: f32 = 0.5, loc := #caller_location) {
	testing.expectf(t, linalg.distance(got, want) < within, "%s: got %v, want %v", what, got, want, loc = loc)
}

// A thick projectile strikes what a ray along its path misses, and says where, and on what.
@(test)
test_world_bodies_thick_projectile :: proc(t: ^testing.T) {
	TARGET :: formid.Form_ID(0x20)
	OFF, THIN, THICK :: f32(18), f32(10), f32(25)
	s: Stage
	stage_init(t, &s)
	defer stage_destroy(&s)
	body := physics.add_static_capsule(&s.phys, {OFF, 300, 20}, {OFF, 300, 100}, THIN, STONE)
	physics.set_owner(&s.phys, body, u64(TARGET))
	append(&s.actors, plugin.Actor{id = TARGET, pos = {OFF, 300, 0}})

	for r in physics.ray_hits(&s.phys, {0, 0, CHEST}, {0, 1000, CHEST}) {testing.expect(t, r.owner != u64(TARGET), "a thin ray misses it")}
	cast_stage(&s, {kind = .Projectile, speed = 1000, range = 2000, radius = THICK}, 5)

	testing.expect(t, len(s.hits) == 1 && s.hits[0].target == TARGET && s.hits[0].direct, "the thick one strikes it")
	testing.expect_value(t, len(s.bodies), 0)
	if !testing.expect_value(t, len(s.swept), 1) {return}
	reach := THIN + THICK
	normal := [3]f32{-OFF, -math.sqrt(reach * reach - OFF * OFF), 0} / reach
	expect_vec(t, s.swept[0].normal, normal, "normal", 0.02)
	expect_vec(t, s.swept[0].pos, [3]f32{OFF, 300, CHEST} + normal * THIN, "contact")
	testing.expect_value(t, s.swept[0].material, STONE)
}

// A spray hits each actor its cone touches once as the front passes, then each second; a wall hides one.
@(test)
test_world_bodies_spray_cone :: proc(t: ^testing.T) {
	NEAR, EDGE, SIDE, HIDDEN :: formid.Form_ID(0x20), formid.Form_ID(0x21), formid.Form_ID(0x22), formid.Form_ID(0x23)
	SPREAD :: f32(0.4)
	s: Stage
	stage_init(t, &s)
	defer stage_destroy(&s)
	add_actor(t, &s, NEAR, {0, 200, 0})
	edge_x := 300 * math.tan(SPREAD) + RADIUS / 2 // its middle is outside the cone, its side is in
	add_actor(t, &s, EDGE, {edge_x, 300, 0})
	add_actor(t, &s, SIDE, {-300, 200, 0})
	add_actor(t, &s, HIDDEN, {-90, 400, 0})
	physics.add_box(&s.phys, {40, 5, 200}, {-80, 340, 0})

	cast_stage(&s, {kind = .Spray, range = 500, speed = 1000, spread = SPREAD, lasts = 1.5}, 8)
	testing.expect_value(t, hit_count(&s, NEAR), 1)
	testing.expect_value(t, hit_count(&s, EDGE), 1)
	testing.expect_value(t, hit_count(&s, SIDE), 0)
	testing.expect_value(t, hit_count(&s, HIDDEN), 0)
	testing.expect_value(t, hit_count(&s, s.caster), 0)

	cast_stage(&s, {kind = .Spray, range = 500, speed = 1000, spread = SPREAD, lasts = 1.5}, 16)
	testing.expect_value(t, hit_count(&s, NEAR), 2) // again a second later
	testing.expect_value(t, len(s.bodies), 0)
}

// An aura reaches an actor it only touches, not one past it, behind a wall, or the caster.
@(test)
test_world_bodies_aura_sphere :: proc(t: ^testing.T) {
	TOUCHED, PAST, HIDDEN :: formid.Form_ID(0x20), formid.Form_ID(0x21), formid.Form_ID(0x22)
	s: Stage
	stage_init(t, &s)
	defer stage_destroy(&s)
	add_actor(t, &s, TOUCHED, {0, 200 + RADIUS / 2, 0})
	add_actor(t, &s, PAST, {0, -200 - RADIUS * 2, 0})
	add_actor(t, &s, HIDDEN, {150, 0, 0})
	physics.add_box(&s.phys, {5, 100, 200}, {100, 0, 0})

	cast_stage(&s, {kind = .Aura, radius = 200})
	testing.expect_value(t, len(s.hits), 1)
	testing.expect_value(t, hit_count(&s, TOUCHED), 1)
}

// A thick projectile that lands on the floor bursts above it, so the floor hides nobody.
@(test)
test_world_bodies_burst_off_the_floor :: proc(t: ^testing.T) {
	TARGET :: formid.Form_ID(0x20)
	s: Stage
	stage_init(t, &s)
	defer stage_destroy(&s)
	physics.add_static_mesh(&s.phys, {{-900, -900, 0}, {900, -900, 0}, {900, 900, 0}, {-900, 900, 0}}, {0, 1, 2, 0, 2, 3})
	add_actor(t, &s, TARGET, {100, 400, 0})
	cast_stage(&s, {kind = .Projectile, speed = 1000, range = 2000, radius = 25, gravity = 1, burst = 250}, 8) // it falls to the floor
	testing.expect_value(t, len(s.swept), 1)
	testing.expect_value(t, hit_count(&s, TARGET), 1)
}

// A hit pushes along the flight, a burst outward, and a shape with no impulse not at all.
@(test)
test_world_bodies_impulse :: proc(t: ^testing.T) {
	TARGET, BESIDE :: formid.Form_ID(0x20), formid.Form_ID(0x21)
	s: Stage
	stage_init(t, &s)
	defer stage_destroy(&s)
	add_actor(t, &s, TARGET, {0, 300, 0})
	for shape in ([]magicphys.Shape{{kind = .Beam, range = 1000, radius = 5, impulse = 450}, {kind = .Projectile, speed = 1000, range = 1000, radius = 5, impulse = 450}}) {
		cast_stage(&s, shape, 4)
		if !testing.expect_value(t, len(s.shoves), 1) {continue}
		testing.expect_value(t, s.shoves[0].target, TARGET)
		expect_vec(t, s.shoves[0].vel, {0, 450, 0}, "along the flight")
		expect_vec(t, s.shoves[0].pos, {0, 300 - RADIUS, CHEST}, "where it struck")
	}

	add_actor(t, &s, BESIDE, {200, 300, 0})
	cast_stage(&s, {kind = .Beam, range = 1000, radius = 5, burst = 400, impulse = 450})
	testing.expect_value(t, len(s.shoves), 2) // each actor once
	for p in s.shoves {
		if p.target != BESIDE {continue}
		testing.expect(t, p.vel.x > 400 && abs(linalg.length(p.vel) - 450) < 0.5, "outward, at full strength")
	}

	cast_stage(&s, {kind = .Beam, range = 1000, radius = 5, burst = 400})
	testing.expect(t, len(s.hits) == 2 && len(s.shoves) == 0, "no impulse, no push")
}

// A spell leaves the socket its definition names, and one that follows stays on that socket.
@(test)
test_world_bodies_leaves_the_hand :: proc(t: ^testing.T) {
	s: Stage
	stage_init(t, &s)
	defer stage_destroy(&s)
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	s.sockets = &ws
	s.caster = worldstate.create_ref(&ws, 0x7, 0, {}, {}, 1)
	hand, _ := worldstate.actor_socket(&ws, &s.db, s.caster, "hand.right")
	chest, _ := worldstate.actor_socket(&ws, &s.db, s.caster, "chest")
	testing.expect(t, hand.pos.x > chest.pos.x + 5, "the hand is to the right of the chest")

	shape := magicphys.Shape{kind = .Spray, range = 300, speed = 100, spread = 0.3, lasts = 5, follow = true}
	cast_stage(&s, shape, 2, "hand.right")
	if testing.expect_value(t, len(s.bodies), 1) {expect_vec(t, s.bodies[0].pos, hand.pos, "at the hand", 0.01)}
	cast_stage(&s, shape, 2)
	if testing.expect_value(t, len(s.bodies), 1) {expect_vec(t, s.bodies[0].pos, chest.pos, "no name: at the chest", 0.01)}
}

@(private = "file")
BEHAVIOR :: `return {
	on_enter = function(z) __log = (__log or "") .. "enter;"; assert(z.zone === ref(0x700) and z.actor === ref(0x800)) end,
	on_leave = function(z) __log = __log .. "leave;" end,
}`

@(private = "file")
TRAP :: `local rt = require('skymod.rt')
local C = rt.class("Trap", nil)
C.__fn["ontriggerenter"] = function(self, who) __heard = (__heard or "") .. "enter;"; assert(who === ref(0x800)) end
C.__fn["ontriggerleave"] = function(self, who) __heard = __heard .. "leave;" end
return C`

// An actor whose capsule walks through a zone's sensor enters once and leaves once. Its ref stands
// far away the whole time, so nothing but the sensor can tell.
@(test)
test_world_bodies_zone_sensor :: proc(t: ^testing.T) {
	ZONE, NPC :: formid.Form_ID(0x700), formid.Form_ID(0x800)
	reg: script.Registry
	script.init(&reg)
	defer script.destroy(&reg)
	db: gamedb.DB
	defer delete(db.form_kinds)
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	vm: slua.VM
	testing.expect(t, slua.init(&vm, &reg, script.Call{ws = &ws, db = &db}), "VM init")
	defer slua.destroy(&vm)
	tmp, _ := os.temp_dir(context.temp_allocator)
	dir, _ := filepath.join({tmp, "skymod_world_bodies_zone"}, context.temp_allocator)
	_ = os.make_directory_all(dir)
	defer os.remove_all(dir)
	file, _ := filepath.join({dir, "trap.lua"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(file, TRAP) == nil, "write the script")
	slua.set_script_dirs(&vm, {dir})
	testing.expect_value(t, slua.attach(&vm, ZONE, []esm.Script_Attach{{name = "Trap"}}, false), 1)
	_, bok := slua.register_behavior(&vm, "zones/test", BEHAVIOR)
	testing.expect(t, bok, "the behavior")

	ws.attached[CELL] = make([dynamic]formid.Form_ID)
	ws.ai.loaded[NPC] = true
	worldstate.set_moved(&ws, ZONE, CELL, {}, {200, 0, 60})
	worldstate.set_moved(&ws, NPC, CELL, {}, {9000, 0, 0})
	ws.zones[ZONE] = {shape = {half = {50, 50, 60}, kind = .Box}, left = 60, behavior = "zones/test"}

	phys, pok := physics.world_create(1024)
	testing.expect(t, pok, "world_create")
	defer physics.world_destroy(&phys)
	physics.add_box(&phys, {1000, 1000, 10}, {0, 0, -10})
	physics.add_sensor_box(&phys, {50, 50, 60}, {200, 0, 60}, owner = u64(ZONE))
	npc, _ := physics.character_create(&phys, {}, RADIUS, HALF_H, u64(NPC))
	defer physics.character_destroy(&npc)

	entered_at, left_at: f32
	for _ in 0 ..< 120 {
		physics.character_move(&phys, &npc, {200, 0}, false, STEP)
		physics.step(&phys, STEP)
		was := len(ws.in_triggers)
		slua.tick_triggers(&vm, &db, &ws, STEP, &phys)
		x := physics.character_position(&npc).x
		if len(ws.in_triggers) > was {entered_at = x}
		if len(ws.in_triggers) < was {left_at = x}
	}
	testing.expectf(t, abs(entered_at - (150 - RADIUS)) < 10, "in as its side meets the zone, got x=%v", entered_at)
	testing.expectf(t, abs(left_at - (250 + RADIUS)) < 10, "out as its side leaves the zone, got x=%v", left_at)
	slua.drain(&vm)
	testing.expect(t, slua.do_string(&vm, `assert(__heard == "enter;leave;", __heard)`), "OnTriggerEnter, then OnTriggerLeave")
	testing.expect(t, slua.do_string(&vm, `assert(__log == "enter;leave;", __log)`), "the behavior heard one of each")
	testing.expect(t, abs(ws.zones[ZONE].left - 58) < 0.01, "the zone aged")
	testing.expect_value(t, len(physics.drain_sensor_events(&phys)), 0) // the triggers took them all
}

// Nothing is left behind, and a removed sensor takes its body with it.
@(test)
test_world_bodies_clean_destruction :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		s: Stage
		stage_init(t, &s)
		defer stage_destroy(&s)
		add_actor(t, &s, 0x20, {0, 200, 0})
		before := physics.num_bodies(&s.phys)
		sensor := physics.add_sensor_sphere(&s.phys, 100, {0, 200, 0}, 0x700)
		for _ in 0 ..< 3 {physics.step(&s.phys, STEP)}
		physics.remove_body(&s.phys, sensor)
		testing.expect_value(t, physics.num_bodies(&s.phys), before)
		cast_stage(&s, {kind = .Projectile, speed = 1000, range = 1000, radius = 25, burst = 100, impulse = 100}, 3)
		cast_stage(&s, {kind = .Spray, range = 300, speed = 500, spread = 0.4}, 3)
		testing.expect(t, len(s.hits) > 0, "it ran")
	}
	testing.expect_value(t, len(track.allocation_map), 0)
	testing.expect_value(t, len(track.bad_free_array), 0)
}
