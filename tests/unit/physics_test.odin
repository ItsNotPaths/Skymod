package unit_tests

// What gameplay needs from physics: sensors that report and never block, swept and overlap queries
// that name what they struck, and the Havok material of each struck part. Bare Jolt worlds, no assets.

import "core:math"
import "core:math/linalg"
import "core:mem"
import "core:slice"
import "core:testing"
import "../../src/physics"

@(private = "file") STEP :: f32(1.0 / 60.0)
@(private = "file") SENSOR :: u64(0x5E)
@(private = "file") VISITOR :: u64(0xB0)

@(private = "file")
near :: proc(a, b: [3]f32, within: f32 = 0.05) -> bool {return linalg.distance(a, b) < within}

@(private = "file")
expect_near :: proc(t: ^testing.T, got, want: [3]f32, what: string, within: f32 = 0.05, loc := #caller_location) {
	testing.expectf(t, near(got, want, within), "%s: got %v, want %v", what, got, want, loc = loc)
}

@(private = "file")
make_world :: proc(t: ^testing.T) -> physics.World {
	w, ok := physics.world_create(1024)
	testing.expect(t, ok, "world_create")
	return w
}

@(private = "file")
owned :: proc(w: ^physics.World, b: physics.Body, owner: u64) -> physics.Body {
	physics.set_owner(w, b, owner)
	return b
}

@(private = "file")
targets :: proc(hits: []physics.Hit) -> []u64 {
	out := make([]u64, len(hits), context.temp_allocator)
	for h, i in hits {out[i] = h.target}
	slice.sort(out)
	return out
}

// Exactly one enter, then one leave, both naming the pair.
@(private = "file")
expect_visit :: proc(t: ^testing.T, events: []physics.Sensor_Event, sensor: physics.Body, loc := #caller_location) {
	testing.expect_value(t, len(events), 2, loc = loc)
	for e, i in events {
		testing.expect_value(t, e.entered, i == 0, loc = loc)
		testing.expect_value(t, e.sensor, sensor, loc = loc)
		testing.expect_value(t, e.sensor_owner, SENSOR, loc = loc)
		testing.expect_value(t, e.other_owner, VISITOR, loc = loc)
	}
}

// A body falls through each sensor shape exactly as a body beside it falls through air.
@(test)
test_physics_sensor_reports_falling_body :: proc(t: ^testing.T) {
	Make :: #type proc(w: ^physics.World) -> physics.Body
	shapes := [?]Make {
		proc(w: ^physics.World) -> physics.Body {return physics.add_sensor_sphere(w, 50, {}, SENSOR)},
		proc(w: ^physics.World) -> physics.Body {return physics.add_sensor_box(w, {50, 50, 50}, {}, owner = SENSOR)},
		proc(w: ^physics.World) -> physics.Body {return physics.add_sensor_capsule(w, 30, 40, {}, physics.UPRIGHT, SENSOR)},
	}
	for make_sensor in shapes {
		w := make_world(t)
		defer physics.world_destroy(&w)
		sensor := make_sensor(&w)
		testing.expect(t, physics.is_sensor(&w, sensor), "a sensor says so")

		visitor := owned(&w, physics.add_sphere(&w, 10, {5, 0, 200}, is_dynamic = true), VISITOR)
		control := physics.add_sphere(&w, 10, {505, 0, 200}, is_dynamic = true)
		testing.expect(t, !physics.is_sensor(&w, visitor), "a solid body is no sensor")
		for _ in 0 ..< 90 {physics.step(&w, STEP)}

		testing.expect(t, physics.body_position(&w, visitor).z < -200, "it fell past the sensor")
		expect_near(t, physics.body_position(&w, visitor) + {500, 0, 0}, physics.body_position(&w, control), "undeflected")
		events := physics.drain_sensor_events(&w)
		expect_visit(t, events, sensor)
		if len(events) > 0 {testing.expect_value(t, events[0].other, visitor)}
		testing.expect_value(t, len(physics.drain_sensor_events(&w)), 0) // a drain empties the log
	}
}

// A walking character trips a sensor at full speed, and does not count it as something it bumped.
@(test)
test_physics_sensor_reports_character :: proc(t: ^testing.T) {
	w := make_world(t)
	defer physics.world_destroy(&w)
	physics.add_box(&w, {1000, 1000, 10}, {0, 0, -10})
	sensor := physics.add_sensor_box(&w, {50, 50, 60}, {200, 0, 60}, owner = SENSOR)
	c, ok := physics.character_create(&w, {0, 0, 0}, 20, 40, VISITOR)
	testing.expect(t, ok, "character_create")
	defer physics.character_destroy(&c)

	bumped := false
	for _ in 0 ..< 120 {
		physics.character_move(&w, &c, {200, 0}, false, STEP)
		physics.step(&w, STEP)
		bumped |= physics.character_touching(&w, &c) != 0
	}
	at := physics.character_position(&c)
	testing.expectf(t, math.abs(at.x - 400) < 5, "walked straight through, got x=%v", at.x)
	testing.expect(t, !bumped, "a sensor is not something to walk around")
	expect_visit(t, physics.drain_sensor_events(&w), sensor)
}

// A still character stays inside; moving the sensor off it is a leave.
@(test)
test_physics_sensor_moves :: proc(t: ^testing.T) {
	w := make_world(t)
	defer physics.world_destroy(&w)
	physics.add_box(&w, {1000, 1000, 10}, {0, 0, -10})
	sensor := physics.add_sensor_box(&w, {50, 50, 60}, {500, 0, 60}, owner = SENSOR)
	c, _ := physics.character_create(&w, {0, 0, 0}, 20, 40, VISITOR)
	defer physics.character_destroy(&c)

	physics.step(&w, STEP)
	testing.expect_value(t, len(physics.drain_sensor_events(&w)), 0)
	physics.set_sensor_pose(&w, sensor, {0, 0, 60})
	for _ in 0 ..< 60 {physics.step(&w, STEP)}
	physics.set_sensor_pose(&w, sensor, {500, 0, 60})
	physics.step(&w, STEP)
	expect_visit(t, physics.drain_sensor_events(&w), sensor)
}

// A crate of several parts that comes to rest inside a sensor enters once, and sleeping is not leaving.
@(test)
test_physics_sensor_keeps_sleeping_body :: proc(t: ^testing.T) {
	w := make_world(t)
	defer physics.world_destroy(&w)
	physics.add_box(&w, {1000, 1000, 10}, {0, 0, -10})
	physics.add_sensor_box(&w, {100, 100, 100}, {0, 0, 50}, owner = SENSOR)
	parts := []physics.Dyn_Shape {
		{kind = .Box, pos = {-20, 0, 0}, rot = physics.IDENTITY_QUAT, half = {10, 10, 10}},
		{kind = .Box, pos = {20, 0, 0}, rot = physics.IDENTITY_QUAT, half = {10, 10, 10}},
	}
	crate := owned(&w, physics.add_dynamic_body(&w, parts, {0, 0, 12}), VISITOR)
	physics.kick(&w, crate, {})
	for _ in 0 ..< 300 {physics.step(&w, STEP)}

	testing.expect(t, !physics.body_active(&w, crate), "the crate sleeps inside the sensor")
	events := physics.drain_sensor_events(&w)
	testing.expect_value(t, len(events), 1)
	testing.expect(t, len(events) == 1 && events[0].entered, "it entered and is still inside")
}

// A body of several parts leaves when its last part does.
@(test)
test_physics_sensor_waits_for_the_last_part :: proc(t: ^testing.T) {
	TOP :: f32(60) // the upper part, above the body's origin
	w := make_world(t)
	defer physics.world_destroy(&w)
	sensor := physics.add_sensor_box(&w, {50, 50, 50}, {}, owner = SENSOR)
	parts := []physics.Dyn_Shape {
		{kind = .Sphere, rot = physics.IDENTITY_QUAT, radius = 10},
		{kind = .Sphere, pos = {0, 0, TOP}, rot = physics.IDENTITY_QUAT, radius = 10},
	}
	body := owned(&w, physics.add_dynamic_body(&w, parts, {0, 0, 100}), VISITOR)
	physics.kick(&w, body, {0, 0, -100})

	events: [dynamic]physics.Sensor_Event
	defer delete(events)
	for _ in 0 ..< 120 {
		before := physics.body_origin(&w, body).z // a step finds contacts where it starts
		physics.step(&w, STEP)
		for e in physics.drain_sensor_events(&w) {
			append(&events, e)
			if !e.entered {testing.expectf(t, before + TOP + 10 <= -49, "left with a part inside, at z=%v", before)}
		}
	}
	expect_visit(t, events[:], sensor)
}

// Removing a body or a sensor ends the visit with no event, then or when a new body arrives.
@(test)
test_physics_sensor_forgets_removed_bodies :: proc(t: ^testing.T) {
	w := make_world(t)
	defer physics.world_destroy(&w)
	sensor := physics.add_sensor_sphere(&w, 500, {}, SENSOR)
	add_floater :: proc(w: ^physics.World) -> physics.Body {
		b := owned(w, physics.add_sphere(w, 10, {}, is_dynamic = true), VISITOR)
		physics.set_gravity_factor(w, b, 0)
		return b
	}
	first := add_floater(&w)
	physics.step(&w, STEP)
	testing.expect_value(t, len(physics.drain_sensor_events(&w)), 1)
	physics.remove_body(&w, first)
	for _ in 0 ..< 3 {physics.step(&w, STEP)}
	testing.expect_value(t, len(physics.drain_sensor_events(&w)), 0)

	second := add_floater(&w)
	physics.step(&w, STEP)
	events := physics.drain_sensor_events(&w)
	testing.expect(t, len(events) == 1 && events[0].entered && events[0].other == second, "the new body enters afresh")
	physics.remove_body(&w, sensor)
	for _ in 0 ..< 3 {physics.step(&w, STEP)}
	testing.expect_value(t, len(physics.drain_sensor_events(&w)), 0)
}

// Only a query that asks for sensors finds one.
@(test)
test_physics_sensor_invisible_to_solid_queries :: proc(t: ^testing.T) {
	w := make_world(t)
	defer physics.world_destroy(&w)
	physics.add_sensor_box(&w, {50, 50, 100}, {100, 0, 0}, owner = SENSOR)
	physics.optimize_broadphase(&w)

	from, to: [3]f32 = {0, 0, 0}, {200, 0, 0}
	testing.expect_value(t, len(physics.ray_hits(&w, from, to)), 0)
	testing.expect_value(t, len(physics.ray_hits(&w, from, to, cutouts = true)), 0)
	testing.expect(t, physics.capsule_fits(&w, {100, 0, -50}, 20, 40), "a capsule fits inside a sensor")
	testing.expect_value(t, len(physics.overlap_sphere(&w, {100, 0, 0}, 10)), 0)
	testing.expect_value(t, len(physics.shape_cast_sphere(&w, from, to, 10)), 0)

	overlapped := physics.overlap_sphere(&w, {100, 0, 0}, 10, include_sensors = true)
	testing.expect(t, slice.equal(targets(overlapped), []u64{SENSOR}), "an overlap can ask for sensors")
	swept := physics.shape_cast_sphere(&w, from, to, 10, include_sensors = true)
	testing.expect(t, slice.equal(targets(swept), []u64{SENSOR}), "a sweep can ask for sensors")
}

// Width counts: a thick sweep strikes what its centre line misses.
@(test)
test_physics_shape_cast_catches_what_a_ray_misses :: proc(t: ^testing.T) {
	w := make_world(t)
	defer physics.world_destroy(&w)
	owned(&w, physics.add_static_sphere(&w, {100, 25, 0}, 10), 1)
	physics.optimize_broadphase(&w)

	from, to: [3]f32 = {0, 0, 0}, {200, 0, 0}
	testing.expect_value(t, len(physics.ray_hits(&w, from, to)), 0)
	testing.expect_value(t, len(physics.shape_cast_sphere(&w, from, to, 5)), 0)
	testing.expect_value(t, len(physics.shape_cast_sphere(&w, from, to, 20)), 1)
	testing.expect_value(t, len(physics.shape_cast_box(&w, from, to, {20, 20, 20})), 1)
	testing.expect_value(t, len(physics.shape_cast_capsule(&w, from, to, 20, 40, physics.UPRIGHT)), 1)
	// A capsule lying along Y reaches it only when it lies that way.
	testing.expect_value(t, len(physics.shape_cast_capsule(&w, from, to, 5, 40)), 1)
	testing.expect_value(t, len(physics.shape_cast_capsule(&w, from, to, 5, 40, physics.UPRIGHT)), 0)
}

// Each sweep of a 20-unit-wide shape stops at the same wall, and passes on to the one behind it.
@(test)
test_physics_shape_cast_reports_hit :: proc(t: ^testing.T) {
	w := make_world(t)
	defer physics.world_destroy(&w)
	owned(&w, physics.add_box(&w, {10, 100, 100}, {300, 0, 0}, material = 8), 2)
	wall := owned(&w, physics.add_box(&w, {10, 100, 100}, {200, 0, 0}, material = 7), 1)
	physics.optimize_broadphase(&w)

	from, to: [3]f32 = {0, 0, 0}, {400, 0, 0}
	sweeps := [?][]physics.Hit {
		physics.shape_cast_sphere(&w, from, to, 20),
		physics.shape_cast_box(&w, from, to, {20, 20, 20}),
		physics.shape_cast_capsule(&w, from, to, 20, 40, physics.UPRIGHT),
	}
	for hits in sweeps {
		testing.expect_value(t, len(hits), 2)
		if len(hits) != 2 {continue}
		h := hits[0]
		testing.expect_value(t, h.target, 1)
		testing.expect_value(t, h.body, wall)
		testing.expect_value(t, h.material, 7)
		testing.expect(t, h.direct, "a sweep is a direct hit")
		testing.expectf(t, math.abs(h.fraction - 170.0 / 400) < 0.001, "fraction %v", h.fraction)
		testing.expectf(t, math.abs(h.pos.x - 190) < 0.1, "on the wall's near face, got %v", h.pos)
		expect_near(t, h.normal, {-1, 0, 0}, "the normal faces the sweep")
		testing.expect_value(t, hits[1].target, 2)
	}
	skipped := physics.shape_cast_sphere(&w, from, to, 20, skip_owner = 1)
	testing.expect(t, slice.equal(targets(skipped), []u64{2}), "skip_owner is passed over")
}

// A one-sided wall stops a sweep from behind, as it stops a ray. A sweep that starts inside a body
// hits it at once, even one that goes nowhere.
@(test)
test_physics_shape_cast_edge_cases :: proc(t: ^testing.T) {
	w := make_world(t)
	defer physics.world_destroy(&w)
	owned(&w, physics.add_static_mesh(&w, {{50, -100, -100}, {50, 100, -100}, {50, 0, 100}}, {0, 1, 2}), 1)
	owned(&w, physics.add_static_sphere(&w, {500, 0, 0}, 20), 2)
	physics.optimize_broadphase(&w)

	for from in ([?][3]f32{{0, 0, 0}, {100, 0, 0}}) {
		hits := physics.shape_cast_sphere(&w, from, {50, 0, 0} * 2 - from, 5)
		testing.expect_value(t, len(hits), 1)
		if len(hits) == 1 {
			expect_near(t, hits[0].pos, {50, 0, 0}, "on the wall")
			expect_near(t, hits[0].normal, linalg.normalize(from - {50, 0, 0}), "faces the sweep")
		}
	}
	for to in ([?][3]f32{{600, 0, 0}, {510, 0, 0}}) {
		hits := physics.shape_cast_sphere(&w, {510, 0, 0}, to, 5)
		testing.expect_value(t, len(hits), 1)
		if len(hits) == 1 {testing.expect_value(t, hits[0].fraction, 0)}
	}
	testing.expect_value(t, len(physics.shape_cast_sphere(&w, {}, {100, 0, 0}, 0)), 0)
}

@(test)
test_physics_overlap_reports_hit :: proc(t: ^testing.T) {
	w := make_world(t)
	defer physics.world_destroy(&w)
	ball := owned(&w, physics.add_static_sphere(&w, {50, 0, 0}, 10, material = 7), 1)
	owned(&w, physics.add_static_sphere(&w, {0, 200, 0}, 10), 2)
	physics.optimize_broadphase(&w)

	for hits in ([?][]physics.Hit{physics.overlap_sphere(&w, {}, 45), physics.overlap_box(&w, {}, {45, 45, 45})}) {
		testing.expect_value(t, len(hits), 1)
		if len(hits) != 1 {continue}
		h := hits[0]
		testing.expect_value(t, h.target, 1)
		testing.expect_value(t, h.body, ball)
		testing.expect_value(t, h.material, 7)
		testing.expect_value(t, h.fraction, 0)
		testing.expect(t, !h.direct, "an overlap is not a direct hit")
		expect_near(t, h.pos, {40, 0, 0}, "the nearest point of the ball")
		expect_near(t, h.normal, {-1, 0, 0}, "the normal points off the ball")
	}
	testing.expect_value(t, len(physics.overlap_sphere(&w, {}, 45, skip_owner = 1)), 0)
	// The box turns with its rotation.
	quarter := physics.IDENTITY_QUAT * linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 0, 1})
	testing.expect_value(t, len(physics.overlap_box(&w, {}, {45, 5, 5})), 1)
	testing.expect_value(t, len(physics.overlap_box(&w, {}, {45, 5, 5}, quarter)), 0)
}

// An area strikes a body once however many of its parts it covers, at the deepest part.
@(test)
test_physics_overlap_hits_a_body_once :: proc(t: ^testing.T) {
	w := make_world(t)
	defer physics.world_destroy(&w)
	parts := []physics.Dyn_Shape {
		{kind = .Sphere, pos = {-55, 0, 0}, rot = physics.IDENTITY_QUAT, radius = 10, material = 6},
		{kind = .Sphere, pos = {30, 0, 0}, rot = physics.IDENTITY_QUAT, radius = 10, material = 5},
	}
	owned(&w, physics.add_dynamic_body(&w, parts, {}), 1)
	physics.optimize_broadphase(&w)

	hits := physics.overlap_sphere(&w, {}, 50)
	testing.expect_value(t, len(hits), 1)
	if len(hits) == 1 {
		testing.expect_value(t, hits[0].material, 5)
		expect_near(t, hits[0].pos, {20, 0, 0}, "the deepest part")
	}
	testing.expect_value(t, len(physics.overlap_cone(&w, {-100, 0, 0}, {1, 0, 0}, 200, 0.3)), 1)
}

@(test)
test_physics_overlap_cone :: proc(t: ^testing.T) {
	AHEAD :: 1
	INSIDE_EDGE :: 2
	OUTSIDE :: 3
	BEHIND :: 4
	BEYOND :: 5
	w := make_world(t)
	defer physics.world_destroy(&w)
	owned(&w, physics.add_static_sphere(&w, {150, 0, 0}, 10, material = 9), AHEAD)
	owned(&w, physics.add_static_sphere(&w, {150, 60, 0}, 10), INSIDE_EDGE)
	owned(&w, physics.add_static_sphere(&w, {60, 0, 150}, 10), OUTSIDE)
	owned(&w, physics.add_static_sphere(&w, {-100, 0, 0}, 10), BEHIND)
	owned(&w, physics.add_static_sphere(&w, {300, 0, 0}, 10), BEYOND)
	physics.optimize_broadphase(&w)

	cone :: proc(w: ^physics.World, degrees: f32, skip: u64 = 0) -> []physics.Hit {
		return physics.overlap_cone(w, {}, {5, 0, 0}, 200, math.to_radians(degrees), skip) // any length of dir
	}
	hits := cone(&w, 30)
	testing.expect(t, slice.equal(targets(hits), []u64{AHEAD, INSIDE_EDGE}), "a narrow cone")
	for h in hits {
		testing.expect(t, !h.direct, "an overlap is not a direct hit")
		testing.expect(t, math.abs(linalg.length(h.normal) - 1) < 0.001, "a unit normal")
		if h.target != AHEAD {continue}
		testing.expect_value(t, h.material, 9)
		testing.expect(t, math.abs(linalg.distance(h.pos, [3]f32{150, 0, 0}) - 10) < 0.1, "on the ball's surface")
	}
	testing.expect(t, slice.equal(targets(cone(&w, 30, AHEAD)), []u64{INSIDE_EDGE}), "skip_owner is passed over")
	testing.expect(t, slice.equal(targets(cone(&w, 5)), []u64{AHEAD}), "a thin cone")
	testing.expect(t, slice.equal(targets(cone(&w, 100)), []u64{AHEAD, INSIDE_EDGE, OUTSIDE}), "a wide cone")
	testing.expect_value(t, len(physics.overlap_cone(&w, {}, {}, 200, 0.5)), 0)
}

// Each triangle answers with its own material, from either side; 0 means the mesh's own.
@(test)
test_physics_mesh_materials :: proc(t: ^testing.T) {
	STONE, WOOD, MESH :: u32(11), u32(22), u32(33)
	verts := [][3]f32 {
		{0, 0, 0}, {90, 0, 0}, {45, 90, 0},
		{100, 0, 0}, {190, 0, 0}, {145, 90, 0},
		{200, 0, 0}, {290, 0, 0}, {245, 90, 0},
	}
	indices := []u32{0, 1, 2, 3, 4, 5, 6, 7, 8}

	expect_material :: proc(t: ^testing.T, w: ^physics.World, tri: int, want: u32, loc := #caller_location) {
		above := [3]f32{45 + 100 * f32(tri), 30, 50}
		for from in ([?][3]f32{above, above * {1, 1, -1}}) {
			to := from * {1, 1, -1}
			rays := physics.ray_hits(w, from, to)
			sweeps := physics.shape_cast_sphere(w, from, to, 5)
			testing.expect(t, len(rays) > 0 && len(sweeps) > 0, "both strike the triangle", loc = loc)
			for h in rays {testing.expect_value(t, h.material, want, loc = loc)}
			for h in sweeps {testing.expect_value(t, h.material, want, loc = loc)}
		}
	}
	for two_sided in ([?]bool{false, true}) {
		w := make_world(t)
		defer physics.world_destroy(&w)
		physics.add_static_mesh(&w, verts, indices, two_sided = two_sided, material = MESH, tri_materials = {STONE, WOOD, 0})
		expect_material(t, &w, 0, STONE)
		expect_material(t, &w, 1, WOOD)
		expect_material(t, &w, 2, MESH)
	}
	w := make_world(t)
	defer physics.world_destroy(&w)
	physics.add_static_mesh(&w, verts, indices, material = MESH)
	expect_material(t, &w, 0, MESH)
}

// Every body builder carries its material to a ray, and a compound answers per part.
@(test)
test_physics_shape_materials :: proc(t: ^testing.T) {
	w := make_world(t)
	defer physics.world_destroy(&w)
	corners := [][3]f32{{-10, -10, -10}, {10, -10, -10}, {0, 10, -10}, {0, 0, 10}}
	physics.add_box(&w, {10, 10, 10}, {0, 0, 0}, material = 1)
	physics.add_sphere(&w, 10, {100, 0, 0}, material = 2)
	physics.add_static_sphere(&w, {200, 0, 0}, 10, material = 3)
	physics.add_static_capsule(&w, {300, -10, 0}, {300, 10, 0}, 10, material = 4)
	physics.add_static_hull(&w, corners, {400, 0, 0}, material = 5)
	physics.add_box(&w, {10, 10, 10}, {500, 0, 0}) // no material
	parts := []physics.Dyn_Shape {
		{kind = .Box, pos = {0, 0, 0}, rot = physics.IDENTITY_QUAT, half = {10, 10, 10}, material = 6},
		{kind = .Sphere, pos = {100, 0, 0}, rot = physics.IDENTITY_QUAT, radius = 10, material = 7},
		{kind = .Capsule, pos = {200, 0, 0}, rot = physics.IDENTITY_QUAT, radius = 10, half_h = 10, material = 8},
		{kind = .Hull, pos = {300, 0, 0}, rot = physics.IDENTITY_QUAT, points = corners, material = 9},
	}
	physics.add_dynamic_body(&w, parts, {600, 0, 0})
	physics.optimize_broadphase(&w)

	parts_seen: map[u32]bool
	defer delete(parts_seen)
	for want, i in ([?]u32{1, 2, 3, 4, 5, 0, 6, 7, 8, 9}) {
		x := f32(i) * 100
		hits := physics.ray_hits(&w, {x, 0, 50}, {x, 0, -50})
		testing.expect_value(t, len(hits), 1)
		if len(hits) != 1 {continue}
		testing.expect_value(t, hits[0].material, want)
		if want >= 6 {parts_seen[hits[0].part] = true}
	}
	testing.expect_value(t, len(parts_seen), len(parts))
}

// Far cells answer as exactly as f32 can hold a position there.
@(test)
test_physics_queries_far_from_origin :: proc(t: ^testing.T) {
	FAR :: [3]f32{50000, -40000, 1000}
	w := make_world(t)
	defer physics.world_destroy(&w)
	owned(&w, physics.add_static_sphere(&w, FAR + {100, 0, 0}, 10), 1)
	physics.optimize_broadphase(&w)

	for hits in ([?][]physics.Hit {
		physics.shape_cast_sphere(&w, FAR, FAR + {200, 0, 0}, 5),
		physics.overlap_sphere(&w, FAR, 95),
		physics.overlap_cone(&w, FAR, {1, 0, 0}, 95, math.PI / 2),
	}) {
		testing.expect_value(t, len(hits), 1)
		if len(hits) != 1 {continue}
		expect_near(t, hits[0].pos, FAR + {90, 0, 0}, "world position", 0.01)
		expect_near(t, hits[0].normal, {-1, 0, 0}, "normal", 0.01)
	}
	testing.expect_value(t, len(physics.overlap_cone(&w, FAR, {1, 0, 0}, 95, 0.3)), 1)
	testing.expect_value(t, len(physics.overlap_cone(&w, FAR, {-1, 0, 0}, 95, 0.3)), 0)
}

// A world torn down with a body inside a sensor and events unread frees all it took.
@(test)
test_physics_world_frees_everything :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		w := make_world(t)
		physics.add_sensor_sphere(&w, 100, {}, SENSOR)
		physics.add_sphere(&w, 10, {}, is_dynamic = true)
		for _ in 0 ..< 3 {physics.step(&w, STEP)}
		hits := physics.overlap_sphere(&w, {}, 50, include_sensors = true, allocator = context.allocator)
		testing.expect_value(t, len(hits), 2)
		delete(hits)
		testing.expect(t, len(track.allocation_map) > 0, "the world allocates here")
		physics.world_destroy(&w)
	}
	testing.expect_value(t, len(track.allocation_map), 0)
	testing.expect_value(t, len(track.bad_free_array), 0)
}
