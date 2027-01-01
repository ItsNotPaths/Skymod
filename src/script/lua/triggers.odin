package script_lua

// Trigger volumes: a scripted ref with an XPRM box or sphere, or a zone made at runtime
// (worldstate.Zone), hears OnTriggerEnter and OnTriggerLeave as an actor, the player or a loaded
// NPC, crosses it. A runtime zone hears it from its Jolt sensor when there is a physics world; the
// rest are polled each tick.

import "core:log"
import "core:slice"
import "core:strings"
import lua "../../../vendor/lua"
import script ".."
import "../../formats/esm"
import "../../gamedb"
import smath "../../math"
import "../../physics"
import "../../worldstate"

// tick_triggers sends OnTriggerEnter / OnTriggerLeave(actor) for each enabled trigger and zone in
// the attached cells that an actor's height went into or out of since the last tick. A trigger that
// detaches or is disabled, or an actor that unloads, is forgotten without an event. Runtime zones
// age wherever they are; they and the placed hazards (PHZD) run in attached cells (cast_zone). With
// `phys`, every runtime zone has a sensor there, owned by its ref.
tick_triggers :: proc(vm: ^VM, db: ^gamedb.DB, ws: ^worldstate.World_State, dt: f32, phys: ^physics.World = nil) {
	events := physics.drain_sensor_events(phys) if phys != nil else nil
	actors := make([dynamic]script.Form_ID, context.temp_allocator)
	for actor in ws.ai.loaded {append(&actors, actor)}
	live := make(map[[2]script.Form_ID]bool, context.temp_allocator)
	for _, refs in ws.attached {
		for trig in refs {
			shape, ok := db.triggers[trig]
			if ok && worldstate.ref_enabled(ws, db, trig) {cross(vm, db, ws, trig, shape, actors[:], &live)}
		}
	}
	zones := make([dynamic]script.Form_ID, 0, len(ws.zones), context.temp_allocator)
	for id in ws.zones {append(&zones, id)}
	slice.sort(zones[:])
	for id in zones {
		z, live_zone := &ws.zones[id]
		if !live_zone {continue} // a behavior deleted it
		if z.left > 0 {
			z.left -= dt
			if z.left <= 0 {
				worldstate.set_deleted(ws, id, worldstate.ref_cell(ws, db, id))
				continue
			}
		}
		if z.follow != 0 {
			at := worldstate.ref_pos(ws, db, z.follow)
			if at != worldstate.ref_pos(ws, db, id) {worldstate.relocate(ws, id, worldstate.ref_cell(ws, db, z.follow), at, {})}
		}
		if !worldstate.zone_runs(ws, db, id) {continue}
		if phys != nil {
			sense(vm, ws, id, events, actors[:], &live)
		} else {
			cross(vm, db, ws, id, z.shape, actors[:], &live)
		}
		if z, ok := ws.zones[id]; ok {cast_zone(vm, db, ws, id, z, actors[:], dt)}
	}
	for id in db.placed_hazards {
		if z, _, ok := worldstate.hazard_zone(db, worldstate.ref_base(ws, db, id), 0); ok && worldstate.zone_runs(ws, db, id) {
			cross(vm, db, ws, id, z.shape, actors[:], &live)
			cast_zone(vm, db, ws, id, z, actors[:], dt)
		}
	}
	gone := make([dynamic][2]script.Form_ID, context.temp_allocator)
	for key in ws.in_triggers {
		if key not_in live {append(&gone, key)}
	}
	for key in gone {
		delete_key(&ws.in_triggers, key)
		delete_key(&ws.zone_waits, key)
	}
}

// cross sends the enter and leave events of one trigger or zone.
@(private = "file")
cross :: proc(vm: ^VM, db: ^gamedb.DB, ws: ^worldstate.World_State, trig: script.Form_ID, shape: esm.Primitive, actors: []script.Form_ID, live: ^map[[2]script.Form_ID]bool) {
	pos, rot, scale := worldstate.ref_pos(ws, db, trig), worldstate.ref_rot(ws, db, trig), worldstate.ref_scale(ws, db, trig)
	for actor in actors {
		key := [2]script.Form_ID{trig, actor}
		live[key] = true
		feet := worldstate.ref_pos(ws, db, actor)
		box := worldstate.actor_box(ws, db, actor)
		inside := worldstate.segment_in_primitive(shape, pos, rot, scale, feet, feet + {0, 0, box[1].z - box[0].z})
		set_inside(vm, ws, key, inside)
	}
}

// sense is cross from the zone's sensor events. It counts an actor's bodies, because a rebuilt
// capsule can enter before the old one leaves.
@(private = "file")
sense :: proc(vm: ^VM, ws: ^worldstate.World_State, zone: script.Form_ID, events: []physics.Sensor_Event, actors: []script.Form_ID, live: ^map[[2]script.Form_ID]bool) {
	for actor in actors {
		key := [2]script.Form_ID{zone, actor}
		live[key] = true
		bodies := 1 if key in ws.in_triggers else 0
		for e in events {
			if e.sensor_owner != u64(zone) || e.other_owner != u64(actor) {continue}
			bodies = max(bodies + (1 if e.entered else -1), 0)
			set_inside(vm, ws, key, bodies > 0)
		}
	}
}

// set_inside records whether an actor is in a trigger or zone, and tells scripts when that changes.
@(private = "file")
set_inside :: proc(vm: ^VM, ws: ^worldstate.World_State, key: [2]script.Form_ID, inside: bool) {
	if inside == (key in ws.in_triggers) {return}
	if inside {
		ws.in_triggers[key] = true
		send(vm, key[0], "OnTriggerEnter", key[1])
	} else {
		delete_key(&ws.in_triggers, key)
		delete_key(&ws.zone_waits, key)
		send(vm, key[0], "OnTriggerLeave", key[1])
	}
	run_zone_behavior(vm, ws, key, inside)
}

// run_zone_behavior calls the zone's on_enter or on_leave with { zone, actor, caster, spell }.
@(private = "file")
run_zone_behavior :: proc(vm: ^VM, ws: ^worldstate.World_State, key: [2]script.Form_ID, inside: bool) {
	z, _ := ws.zones[key[0]]
	if z.behavior == "" {return}
	hooks, ok := resolve_behavior(vm, z.behavior)
	if !ok {
		log.warnf("zone %X: no behavior %q", key[0], z.behavior)
		return
	}
	fn := hooks.on_enter if inside else hooks.on_leave
	if fn == 0 || !ensure_stack(vm) {return}
	L := vm.L
	top := lua.gettop(L)
	defer lua.settop(L, top)
	lua.createtable(L, 0, 4)
	ctx := lua.gettop(L)
	set_ref(L, ctx, "zone", key[0])
	set_ref(L, ctx, "actor", key[1])
	set_ref(L, ctx, "caster", z.caster)
	set_ref(L, ctx, "spell", z.spell)
	run_fn(vm, strings.concatenate({"behavior ", z.behavior}, context.temp_allocator), fn, ctx)
}

// cast_zone casts a zone's spell on each actor inside that zone_hits allows: on entry, then every
// `every` seconds. A once zone fires at the first such actor, on each within its burst, and goes.
@(private = "file")
cast_zone :: proc(vm: ^VM, db: ^gamedb.DB, ws: ^worldstate.World_State, id: script.Form_ID, z: worldstate.Zone, actors: []script.Form_ID, dt: f32) {
	if z.spell == 0 {return}
	c := vm.ctx
	for actor in actors {
		key := [2]script.Form_ID{id, actor}
		if key not_in ws.in_triggers || !worldstate.zone_hits(ws, db, z, actor) {continue}
		if z.every == 0 {
			at := worldstate.ref_pos(ws, db, id)
			for other in actors {
				near := smath.length3(worldstate.ref_pos(ws, db, other) - at) <= z.burst
				if near && worldstate.zone_hits(ws, db, z, other) {script.start_spell(&c, z.spell, other, z.caster)}
			}
			worldstate.set_deleted(ws, id, worldstate.ref_cell(ws, db, id))
			return
		}
		wait := ws.zone_waits[key] - dt
		if wait <= 0 {
			script.start_spell(&c, z.spell, actor, z.caster)
			wait = z.every
		}
		ws.zone_waits[key] = wait
	}
}
