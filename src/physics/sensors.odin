package physics

import "base:runtime"
import "core:slice"
import "core:sync"

import jolt "../../vendor/joltc-odin"

// Sensor_Event is one moving body entering or leaving a sensor.
Sensor_Event :: struct {
	sensor, other:             Body,
	sensor_owner, other_owner: u64,
	entered:                   bool,
}

// Sensor_Log is what the contact callbacks share with the game thread. It is on the heap because
// World moves by value and Jolt keeps this address.
@(private)
Sensor_Log :: struct {
	lock:     sync.Mutex, // Jolt calls back from its worker threads
	listener: ^jolt.ContactListener,
	inside:   map[Sensor_Pair]Occupant,
	events:   [dynamic]Sensor_Event,
}

@(private)
Sensor_Pair :: struct {
	sensor, other: Body,
}

// Occupant counts contacts because Jolt reports each sub-shape pair, and a compound body has many.
@(private)
Occupant :: struct {
	entry:    Sensor_Event,
	contacts: int,
}

// A sensor reports the moving bodies and characters inside it and blocks nothing. Solid queries
// never see it. Read what crossed it with drain_sensor_events after step. Returns 0 if degenerate.
add_sensor_box :: proc(w: ^World, half_extents: [3]f32, pos: [3]f32, rot := IDENTITY_QUAT, owner: u64 = 0) -> Body {
	return add_sensor(w, {kind = .Box, half = half_extents}, pos, rot, owner)
}

add_sensor_sphere :: proc(w: ^World, radius: f32, pos: [3]f32, owner: u64 = 0) -> Body {
	return add_sensor(w, {kind = .Sphere, radius = radius}, pos, IDENTITY_QUAT, owner)
}

// The capsule runs along its local Y; pass UPRIGHT to stand it on Z.
add_sensor_capsule :: proc(w: ^World, radius, half_h: f32, pos: [3]f32, rot := IDENTITY_QUAT, owner: u64 = 0) -> Body {
	return add_sensor(w, {kind = .Capsule, radius = radius, half_h = half_h}, pos, rot, owner)
}

@(private)
add_sensor :: proc(w: ^World, shape: Dyn_Shape, pos: [3]f32, rot: jolt.Quat, owner: u64) -> Body {
	sh := build_sub_shape(shape)
	if sh == nil {return 0}
	defer jolt.Shape_Destroy(sh) // the body keeps its own ref
	p := to_rvec(pos)
	r := rot
	// Kinematic and awake: a static sensor reports a leave when the body inside it falls asleep.
	bcs := jolt.BodyCreationSettings_Create3(sh, &p, &r, .Kinematic, LAYER_SENSOR)
	defer jolt.BodyCreationSettings_Destroy(bcs)
	jolt.BodyCreationSettings_SetIsSensor(bcs, true)
	jolt.BodyCreationSettings_SetCollideKinematicVsNonDynamic(bcs, true)
	jolt.BodyCreationSettings_SetUserData(bcs, owner)
	return jolt.BodyInterface_CreateAndAddBody(w.bodies, bcs, .Activate)
}

set_sensor_pose :: proc(w: ^World, b: Body, pos: [3]f32, rot := IDENTITY_QUAT) {
	p := to_rvec(pos)
	r := rot
	jolt.BodyInterface_SetPositionAndRotation(w.bodies, b, &p, &r, .Activate)
}

is_sensor :: proc(w: ^World, b: Body) -> bool {
	return jolt.BodyInterface_IsSensor(w.bodies, b)
}

// drain_sensor_events hands over every event since the last drain, oldest first. remove_body ends
// an occupancy without a leave event.
drain_sensor_events :: proc(w: ^World, allocator := context.temp_allocator) -> []Sensor_Event {
	log := w.sensors
	sync.guard(&log.lock)
	events := slice.clone(log.events[:], allocator)
	clear(&log.events)
	return events
}

@(private)
sensor_log_create :: proc(system: ^jolt.PhysicsSystem) -> ^Sensor_Log {
	log := new(Sensor_Log)
	// Made here so the callbacks grow them with this allocator, not their own context's.
	log.inside = make(map[Sensor_Pair]Occupant)
	log.events = make([dynamic]Sensor_Event)
	log.listener = jolt.ContactListener_Create(log)
	jolt.PhysicsSystem_SetContactListener(system, log.listener)
	return log
}

// Call after the physics system is gone.
@(private)
sensor_log_destroy :: proc(log: ^Sensor_Log) {
	if log == nil {return}
	jolt.ContactListener_Destroy(log.listener)
	allocator := log.events.allocator
	delete(log.inside)
	delete(log.events)
	free(log, allocator)
}

// sort_sensor_events orders one step's events, which worker threads log in any order. Stable, so a
// pair's enter and leave keep theirs.
@(private)
sort_sensor_events :: proc(events: []Sensor_Event) {
	slice.stable_sort_by(events, proc(a, b: Sensor_Event) -> bool {
		return a.sensor < b.sensor || a.sensor == b.sensor && a.other < b.other
	})
}

// forget_sensor_pairs drops a removed body's occupancies: Jolt recycles BodyIDs.
@(private)
forget_sensor_pairs :: proc(log: ^Sensor_Log, b: Body) {
	sync.guard(&log.lock)
	stale := make([dynamic]Sensor_Pair, context.temp_allocator)
	for pair in log.inside {
		if pair.sensor == b || pair.other == b {append(&stale, pair)}
	}
	for pair in stale {delete_key(&log.inside, pair)}
}

@(private)
sensor_procs := jolt.ContactListener_Procs {
	OnContactAdded   = sensor_contact_added,
	OnContactRemoved = sensor_contact_removed,
}

@(private)
sensor_contact_added :: proc "c" (user: rawptr, body1, body2: ^jolt.Body, _: ^jolt.ContactManifold, _: ^jolt.ContactSettings) {
	sensor, other := body1, body2
	if !jolt.Body_IsSensor(sensor) {sensor, other = other, sensor}
	if !jolt.Body_IsSensor(sensor) {return}

	context = runtime.default_context()
	log := (^Sensor_Log)(user)
	sync.guard(&log.lock)
	pair := Sensor_Pair{jolt.Body_GetID(sensor), jolt.Body_GetID(other)}
	if occupant, inside := &log.inside[pair]; inside {
		occupant.contacts += 1
		return
	}
	entry := Sensor_Event{pair.sensor, pair.other, jolt.Body_GetUserData(sensor), jolt.Body_GetUserData(other), true}
	log.inside[pair] = {entry, 1}
	append(&log.events, entry)
}

// The bodies may be gone by now, so this reads only the IDs and what the enter recorded.
@(private)
sensor_contact_removed :: proc "c" (user: rawptr, ids: ^jolt.SubShapeIDPair) {
	context = runtime.default_context()
	log := (^Sensor_Log)(user)
	sync.guard(&log.lock)
	pair := Sensor_Pair{ids.Body1ID, ids.Body2ID}
	if pair not_in log.inside {pair = {ids.Body2ID, ids.Body1ID}}
	occupant, inside := &log.inside[pair]
	if !inside {return}
	occupant.contacts -= 1
	if occupant.contacts > 0 {return}
	leave := occupant.entry
	leave.entered = false
	append(&log.events, leave)
	delete_key(&log.inside, pair)
}
