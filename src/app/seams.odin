package main

// The host side of the plugin seams (ws.md Workstream H): the actor snapshot every seam reads, and
// each seam's host procs over worldstate.

import "base:runtime"
import "../actorstate"
import "../detection"
import "../gamedb"
import smath "../math"
import "../plugin"
import "../sighthost"
import "../worldhost"
import "../worldstate"

// Actor_Snapshot is the loaded actors as the seams see them, rebuilt each tick.
Actor_Snapshot :: struct {
	actors: [dynamic]plugin.Actor,
	last:   map[Form_ID][3]f32, // where each stood at the last snapshot
	ticks:  u64, // snapshots built
	noises: [dynamic]Made_Noise, // the last detection.GROUPS ticks of worldstate noises
}

Made_Noise :: struct {
	noise: detection.Noise,
	tick:  u64,
}

actor_snapshot :: proc(s: ^Actor_Snapshot, ws: ^worldstate.World_State, db: ^gamedb.DB, loaded: map[Form_ID]bool, dt: f32) {
	s.ticks += 1
	clear(&s.actors)
	for a in loaded {
		pos := worldstate.ref_pos(ws, db, a)
		cell, _ := gamedb.cell_by_formid(db, worldstate.ref_cell(ws, db, a))
		was, moved := s.last[a]
		append(&s.actors, plugin.Actor {
			id       = a,
			space    = worldstate.ref_space(ws, db, a),
			interior = cell.interior,
			pos      = pos,
			speed    = smath.length3(pos - was) / dt if moved else 0,
			dead     = worldstate.is_dead(ws, db, a),
			sneaking = actorstate.current(&ws.states, a) == actorstate.SNEAK,
		})
	}
	clear(&s.last)
	for a in s.actors {s.last[a.id] = a.pos}
}

actor_snapshot_destroy :: proc(s: ^Actor_Snapshot) {
	delete(s.actors)
	delete(s.last)
	delete(s.noises)
}

Detection_Host :: struct {
	using wd:    worldhost.Data, // first field so worldhost callbacks can cast rawptr to ^worldhost.Data
	sets:        [dynamic]detection.Pair,
	sight_world: plugin.World,
	refs:        map[Form_ID]plugin.Ref,
	sneak_dist:  f32,
	sneak_ext:   f32,
	orig_ref:    proc "c" (data: rawptr, ref: Form_ID) -> plugin.Ref,
	orig_setting: proc "c" (data: rawptr, name: cstring, fallback: f32) -> f32,
}

// detection_tick runs the detection seam over the snapshot and applies what it sets.
detection_tick :: proc(t: ^detection.Table, s: ^Actor_Snapshot, ws: ^worldstate.World_State, db: ^gamedb.DB, dt: f32) {
	known := make([dynamic]detection.Pair, 0, len(ws.awareness), context.temp_allocator)
	for k, a in ws.awareness {append(&known, detection.Pair{k[0], k[1], {a.level, a.detected}})}
	noises := heard_noises(s, ws, db)
	h := Detection_Host {
		wd         = {context, ws, db},
		sets       = make([dynamic]detection.Pair, context.temp_allocator),
		refs       = make(map[Form_ID]plugin.Ref, len(s.actors), context.temp_allocator),
		sneak_dist = gamedb.setting_float(db, "fSneakMaxDistance", 2500),
		sneak_ext  = gamedb.setting_float(db, "fSneakExteriorDistanceMult", 2.1),
	}
	w := worldhost.world(&h.wd)
	h.orig_ref = w.ref
	h.orig_setting = w.setting
	for a in s.actors {h.refs[a.id] = h.orig_ref(&h.wd, a.id)}
	h.sight_world = w
	h.sight_world.ref = detection_cached_ref
	h.sight_world.setting = detection_cached_setting
	inp := detection.Input {
		host   = {&h.sight_world, &h, detection_sight, detection_range, detection_light, detection_set},
		table  = t,
		tick   = s.ticks,
		dt     = dt,
		actors = plugin.span(s.actors[:]),
		known  = plugin.span(known[:]),
		noises = plugin.span(noises[:]),
	}
	t.tick(&inp)
	for p in h.sets {worldstate.set_awareness(ws, p.viewer, p.target, {p.awareness.level, p.awareness.detected})}
}

@(private = "file")
detection_cached_ref :: proc "c" (data: rawptr, ref: Form_ID) -> plugin.Ref {
	#assert(offset_of(Detection_Host, wd) == 0)
	h := (^Detection_Host)(data)
	context = h.ctx
	if r, ok := h.refs[ref]; ok {return r}
	return h.orig_ref(&h.wd, ref)
}

@(private = "file")
detection_cached_setting :: proc "c" (data: rawptr, name: cstring, fallback: f32) -> f32 {
	h := (^Detection_Host)(data)
	switch string(name) {
	case "fSneakMaxDistance":         return h.sneak_dist
	case "fSneakExteriorDistanceMult": return h.sneak_ext
	}
	return h.orig_setting(&h.wd, name, fallback)
}

// heard_noises is what detection hears this tick: the window of made noises, and a footstep
// from each actor that moves.
@(private = "file")
heard_noises :: proc(s: ^Actor_Snapshot, ws: ^worldstate.World_State, db: ^gamedb.DB) -> [dynamic]detection.Noise {
	for n in ws.noises {append(&s.noises, Made_Noise{{n.owner, n.space, n.pos, n.loudness}, s.ticks})}
	clear(&ws.noises)
	kept := 0
	for m in s.noises {
		if s.ticks - m.tick >= detection.GROUPS {continue}
		s.noises[kept] = m
		kept += 1
	}
	resize(&s.noises, kept)
	out := make([dynamic]detection.Noise, 0, len(s.noises) + len(s.actors), context.temp_allocator)
	for m in s.noises {append(&out, m.noise)}
	for a in s.actors {
		if a.speed == 0 {continue}
		step := worldstate.sound_level(db, .Silent if a.sneaking else .Normal)
		append(&out, detection.Noise{a.id, a.space, a.pos, step})
	}
	return out
}

@(private = "file")
detection_sight :: proc "c" (data: rawptr, viewer, target: Form_ID) -> f32 {
	h := (^Detection_Host)(data)
	context = h.ctx
	return sighthost.level_with(&h.sight_world, viewer, target, .Cone)
}

@(private = "file")
detection_range :: proc "c" (data: rawptr, viewer: Form_ID) -> f32 {
	h := (^Detection_Host)(data)
	context = h.ctx
	return sighthost.range_with(&h.sight_world, viewer)
}

@(private = "file")
detection_light :: proc "c" (data: rawptr, target: Form_ID) -> f32 {
	h := (^Detection_Host)(data)
	context = h.ctx
	return sighthost.light(h.ws, h.db, target)
}

@(private = "file")
detection_set :: proc "c" (data: rawptr, p: detection.Pair) {
	h := (^Detection_Host)(data)
	context = h.ctx
	append(&h.sets, p)
}
