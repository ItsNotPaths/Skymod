package main

// The host side of the magicphys seam (src/magicphys): the casts since the last tick, the live
// spell bodies, applying what the model answers, and the sensors of the runtime zones.

import "base:runtime"
import "core:math/linalg"
import "core:strings"
import "../gamedb"
import "../magic"
import "../magicphys"
import "../physics"
import "../plugin"
import "../script"
import smath "../math"
import "../worldhost"
import "../world"
import "../worldstate"

Spell_Bodies :: struct {
	list:    [dynamic]magicphys.Body,
	next:    magicphys.Body_ID,
	markers: [dynamic]Form_ID, // where placing spells landed, kept while an effect targets them
	sensors: map[Form_ID]physics.Body, // zone -> its sensor, in sensor_phys
	sensor_phys: ^physics.World,
}

@(private = "file")
Magicphys_Host :: struct {
	ctx:     runtime.Context,
	ws:      ^worldstate.World_State,
	db:      ^gamedb.DB,
	phys:    ^physics.World, // nil: nothing is struck
	space:   ^world.Space,
	bodies:  ^Spell_Bodies,
	puts:    [dynamic]magicphys.Body, // spawns too
	removes: [dynamic]magicphys.Body_ID,
	hits:    [dynamic]magic.Hit,
	places:  [dynamic]Place,
	pushes:  [dynamic]Push,
}

@(private = "file")
Push :: struct {
	target: Form_ID,
	vel:    [3]f32,
}

@(private = "file")
Place :: struct {
	spell, caster: Form_ID,
	pos:           [3]f32,
}

// tick_magicphys runs the magicphys seam over the casts since the last tick.
tick_magicphys :: proc(g: ^Game) {
	ws := &g.sim.ws
	defer clear(&ws.launches)
	casts := make([dynamic]magicphys.Cast, 0, len(ws.launches), context.temp_allocator)
	for l in ws.launches {
		def, _ := ws.content.spell_defs[l.spell]
		from, _ := worldstate.actor_socket(ws, &g.db, l.caster, def.anchor) // no name: the chest
		if l.target != 0 {
			to, _ := worldstate.actor_socket(ws, &g.db, l.target, "chest")
			from.dir = smath.normalize3(to.pos - from.pos)
		}
		append(&casts, magicphys.Cast{l.spell, l.caster, l.target, from.pos, from.dir})
	}
	sp := active_space(g)
	h := Magicphys_Host{ctx = context, ws = ws, db = &g.db, phys = sp.phys if sp != nil else nil, space = sp, bodies = &g.sim.spell_bodies}
	for list in ([]^runtime.Allocator{&h.puts.allocator, &h.removes.allocator, &h.hits.allocator, &h.places.allocator, &h.pushes.allocator}) {list^ = context.temp_allocator}
	tick_zone_sensors(g, h.phys)
	wd := worldhost.Data{context, ws, &g.db}
	view := worldhost.world(&wd)
	inp := magicphys.Input {
		host    = {&view, &h, magicphys_def, magicphys_anchor, magicphys_strike, magicphys_spawn, magicphys_put, magicphys_remove, magicphys_hit, magicphys_place},
		table   = &g.sim.magicphys,
		dt      = TICK_DT,
		gravity = physics.GRAVITY,
		actors  = plugin.span(g.sim.actors.actors[:]),
		casts   = plugin.span(casts[:]),
		bodies  = plugin.span(g.sim.spell_bodies.list[:]),
		queries = {magicphys_sweep, magicphys_overlap, magicphys_impulse},
	}
	g.sim.magicphys.tick(&inp)
	apply_bodies(&g.sim.spell_bodies, h.puts[:], h.removes[:])
	c := script.Call{ws = ws, db = &g.db}
	for hit in h.hits {script.start_spell(&c, hit.spell, hit.target, hit.caster)}
	for p in h.pushes {push_ref(ws, sp, p.target, p.vel)}
	for p in h.places {
		marker := worldstate.create_ref(ws, world.XMARKER, landing_cell(ws, &g.db, p.caster, p.pos), p.pos, {}, 1)
		append(&g.sim.spell_bodies.markers, marker)
		script.start_spell(&c, p.spell, marker, p.caster)
	}
	drop_markers(ws, &g.db, &g.sim.spell_bodies.markers)
}

// push_ref adds to a loaded actor's push, or knocks a ref's loose bodies.
@(private = "file")
push_ref :: proc(ws: ^worldstate.World_State, sp: ^world.Space, target: Form_ID, vel: [3]f32) {
	if target in ws.ai.loaded {
		ws.pushes[target] = (ws.pushes[target] or_else {}) + vel.xy
		return
	}
	r, _, ok := world.find_ref(sp, target)
	if !ok || sp.phys == nil {return}
	if r.dyn_body != 0 {physics.kick(sp.phys, r.dyn_body, vel)}
	for b in r.dyn_bodies {if b != 0 {physics.kick(sp.phys, b, vel)}}
}

// tick_zone_sensors keeps the zones' sensors in the world the sim steps, and points the triggers at
// it. A new world or a loaded game starts with none.
@(private = "file")
tick_zone_sensors :: proc(g: ^Game, phys: ^physics.World) {
	b := &g.sim.spell_bodies
	loaded := g.sim.trans.location == nil // until the first script phase after a load
	if phys != b.sensor_phys || loaded {clear_zone_sensors(b)}
	b.sensor_phys = phys if g.repl_ok else nil // the script phase drains their events
	if b.sensor_phys != nil {sync_zone_sensors(phys, &g.sim.ws, &g.db, &b.sensors)}
}

// sync_zone_sensors gives each live zone a sensor at its place and drops the others'. A new sensor
// reports everyone inside it, so its zone starts empty.
sync_zone_sensors :: proc(phys: ^physics.World, ws: ^worldstate.World_State, db: ^gamedb.DB, sensors: ^map[Form_ID]physics.Body) {
	stale := make([dynamic]Form_ID, context.temp_allocator)
	for id in sensors {
		if id not_in ws.zones || !worldstate.zone_runs(ws, db, id) {append(&stale, id)}
	}
	for id in stale {
		physics.remove_body(phys, sensors[id])
		delete_key(sensors, id)
	}
	for id, z in ws.zones {
		if !worldstate.zone_runs(ws, db, id) {continue}
		pos := worldstate.ref_pos(ws, db, id)
		rot := zone_rotation(worldstate.ref_rot(ws, db, id))
		if body, have := sensors[id]; have {
			if physics.body_origin(phys, body) != pos {physics.set_sensor_pose(phys, body, pos, rot)}
			continue
		}
		half := z.shape.half * worldstate.ref_scale(ws, db, id)
		body: physics.Body
		#partial switch z.shape.kind {
		case .Sphere: body = physics.add_sensor_sphere(phys, half.x, pos, u64(id))
		case .Box:    body = physics.add_sensor_box(phys, half, pos, rot, u64(id))
		}
		if body == 0 {continue}
		worldstate.empty_zone(ws, id)
		sensors[id] = body
	}
}

// zone_rotation is a ref's rotation as smath.trs applies it.
@(private = "file")
zone_rotation :: proc(rot: [3]f32) -> quaternion128 {
	return linalg.quaternion_from_matrix3_f32(linalg.matrix3_from_matrix4_f32(smath.trs({}, rot, 1)))
}

@(private = "file")
clear_zone_sensors :: proc(b: ^Spell_Bodies) {
	for _, body in b.sensors {physics.remove_body(b.sensor_phys, body)}
	clear(&b.sensors)
}

// landing_cell is the cell at `pos` in `near`'s worldspace; in an interior, `near`'s cell.
@(private = "file")
landing_cell :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, near: Form_ID, pos: [3]f32) -> Form_ID {
	cell := worldstate.ref_cell(ws, db, near)
	if c, ok := db.cells[cell]; ok && c.interior {return cell}
	under := gamedb.cell_under(db, worldstate.ref_space(ws, db, near), pos)
	return under if under != 0 else cell
}

// drop_markers deletes the landing markers no running effect targets: what a landing placed (a
// zone, a summon) is its own ref.
@(private = "file")
drop_markers :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, markers: ^[dynamic]Form_ID) {
	#reverse for m, i in markers {
		held := false
		for _, e in ws.effects {
			if e.target == m && !e.ended {held = true; break}
		}
		if held {continue}
		worldstate.set_deleted(ws, m, worldstate.ref_cell(ws, db, m))
		unordered_remove(markers, i)
	}
}

// (hole spell-body-saves :tags (magic save unclaimed) :sev gap) spell bodies and landing markers are not saved: a spell in flight at a save is gone after a load, and a marker an effect still held at the save is never deleted.
spell_bodies_destroy :: proc(b: ^Spell_Bodies) {
	clear_zone_sensors(b) // their world is still up
	delete(b.sensors)
	delete(b.list)
	delete(b.markers)
}

@(private = "file")
apply_bodies :: proc(b: ^Spell_Bodies, puts: []magicphys.Body, removes: []magicphys.Body_ID) {
	put: for p in puts {
		for &have in b.list {
			if have.id == p.id {have = p; continue put}
		}
		append(&b.list, p)
	}
	for id in removes {
		for have, i in b.list {
			if have.id == id {unordered_remove(&b.list, i); break}
		}
	}
}

// magicphys_def is a defined spell's shape; a record's has none until magic-translate defines it.
@(private = "file")
magicphys_def :: proc "c" (data: rawptr, spell: Form_ID) -> magicphys.Def {
	h := (^Magicphys_Host)(data)
	context = h.ctx
	d, ok := h.ws.content.spell_defs[spell]
	if !ok {return {}}
	return {d.shape, strings.clone_to_cstring(d.anchor, context.temp_allocator)}
}

@(private = "file")
magicphys_strike :: proc "c" (data: rawptr, from, to: [3]f32, radius: f32, skip: Form_ID) -> magicphys.Strike {
	return magicphys_sweep(data, from, to, radius, skip).strike
}

// magicphys_sweep is the first thing a sphere meets along from..to, or a ray without a radius.
@(private = "file")
magicphys_sweep :: proc "c" (data: rawptr, from, to: [3]f32, radius: f32, skip: Form_ID) -> magicphys.Sweep_Hit {
	h := (^Magicphys_Host)(data)
	context = h.ctx
	if h.phys == nil {return {}}
	if radius > 0 {
		for r in physics.shape_cast_sphere(h.phys, from, to, radius, skip_owner = u64(skip)) {
			return {{true, Form_ID(r.target), r.pos}, r.normal, r.part, r.material}
		}
		return {}
	}
	for r in physics.ray_hits(h.phys, from, to) {
		other := Form_ID(r.owner)
		if other == skip && skip != 0 {continue}
		return {strike = {true, other, from + (to - from) * r.fraction}, part = r.part, material = r.material}
	}
	return {}
}

// magicphys_overlap gives the loaded actors first, so scenery never fills `out` before them.
@(private = "file")
magicphys_overlap :: proc "c" (data: rawptr, q: magicphys.Volume_Query, out: [^]magicphys.Volume_Hit, cap: u32) -> u32 {
	h := (^Magicphys_Host)(data)
	context = h.ctx
	if h.phys == nil {return 0}
	hits: []physics.Hit
	switch q.kind {
	case .Sphere: hits = physics.overlap_sphere(h.phys, q.pos, q.radius, u64(q.skip))
	case .Box:    hits = physics.overlap_box(h.phys, q.pos, q.half, skip_owner = u64(q.skip))
	case .Cone:   hits = physics.overlap_cone(h.phys, q.pos, q.dir, q.length, q.half_angle, u64(q.skip))
	}
	n: u32
	for actors in ([2]bool{true, false}) {
		for r in hits {
			if n == cap {return n}
			if (Form_ID(r.target) in h.ws.ai.loaded) != actors {continue}
			out[n] = {Form_ID(r.target), r.pos, r.normal, r.part, r.material}
			n += 1
		}
	}
	return n
}

@(private = "file")
magicphys_impulse :: proc "c" (data: rawptr, target: Form_ID, pos, vel: [3]f32) {
	h := (^Magicphys_Host)(data)
	context = h.ctx
	append(&h.pushes, Push{target, vel})
}

// (hole anchor-names :tags (magic animation unclaimed) :sev gap :needs (animation)) an anchor is an offset from the capsule, facing the actor's way (worldstate.actor_socket): "hand.left", "hand.right" and the rest need the skeleton's nodes.
@(private = "file")
magicphys_anchor :: proc "c" (data: rawptr, actor: Form_ID, name: cstring) -> magicphys.Anchor {
	h := (^Magicphys_Host)(data)
	context = h.ctx
	sock, _ := worldstate.actor_socket(h.ws, h.db, actor, string(name)) // no name: the chest
	return {sock.pos, sock.dir}
}

@(private = "file")
magicphys_spawn :: proc "c" (data: rawptr, b: magicphys.Body) -> magicphys.Body_ID {
	h := (^Magicphys_Host)(data)
	context = h.ctx
	h.bodies.next += 1
	body := b
	body.id = h.bodies.next
	append(&h.puts, body)
	return body.id
}

@(private = "file")
magicphys_put :: proc "c" (data: rawptr, b: magicphys.Body) {
	h := (^Magicphys_Host)(data)
	context = h.ctx
	append(&h.puts, b)
}

@(private = "file")
magicphys_remove :: proc "c" (data: rawptr, id: magicphys.Body_ID) {
	h := (^Magicphys_Host)(data)
	context = h.ctx
	append(&h.removes, id)
}

// (hole area-entries :tags (magic unclaimed) :sev gap) a hit lands every entry of the spell: `hits = "direct"` entries (62 of 227 area spells mix areas) land on area hits too, and an actor struck and in the burst gets the spell once, as a direct hit.
@(private = "file")
magicphys_hit :: proc "c" (data: rawptr, hit: magic.Hit) {
	h := (^Magicphys_Host)(data)
	context = h.ctx
	append(&h.hits, hit)
}

@(private = "file")
magicphys_place :: proc "c" (data: rawptr, spell, caster: Form_ID, pos: [3]f32) {
	h := (^Magicphys_Host)(data)
	context = h.ctx
	append(&h.places, Place{spell, caster, pos})
}
