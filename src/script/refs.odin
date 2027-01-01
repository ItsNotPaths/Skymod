package script

// Rules over placed refs: enable, move, place, activate and find. Each reads the overlay over the
// baseline, and a change to what the scene shows marks it dirty.

import "core:math/rand"
import "../gamedb"
import smath "../math"
import "../worldstate"

set_disabled :: proc(c: ^Call, ref: Form_ID, disabled: bool) {
	worldstate.set_disabled(c.ws, ref, worldstate.ref_cell(c.ws, c.db, ref), disabled)
	worldstate.mark_scene_dirty(c.ws, ref)
}

set_scale :: proc(c: ^Call, ref: Form_ID, scale: f32) {
	worldstate.set_scale(c.ws, ref, worldstate.ref_cell(c.ws, c.db, ref), scale)
	worldstate.mark_scene_dirty(c.ws, ref)
}

delete_ref :: proc(c: ^Call, ref: Form_ID) {
	worldstate.set_deleted(c.ws, ref, worldstate.ref_cell(c.ws, c.db, ref))
	worldstate.mark_scene_dirty(c.ws, ref)
}

// delete_when_able deletes at once when the ref's cell is not attached, else when it detaches.
delete_when_able :: proc(c: ^Call, ref: Form_ID) {
	cell := worldstate.ref_cell(c.ws, c.db, ref)
	if cell in c.ws.attached {
		worldstate.set_delete_when_detached(c.ws, ref, cell)
	} else {
		delete_ref(c, ref)
	}
}

// ref_deleted: a script's Delete, or a plugin that deleted the placement.
ref_deleted :: proc(c: ^Call, ref: Form_ID) -> bool {
	r, _ := gamedb.ref_by_formid(c.db, ref)
	return r.deleted || worldstate.is_deleted(c.ws, ref)
}

lock_ref :: proc(c: ^Call, ref: Form_ID, locked: bool) {
	worldstate.set_locked(c.ws, ref, worldstate.ref_cell(c.ws, c.db, ref), locked)
}

// damage_object is a script's damage, which a stage that ignores hits still takes.
damage_object :: proc(c: ^Call, ref: Form_ID, amount: f32) {
	worldstate.damage_object(c.ws, c.db, ref, amount, false)
}

// activate_ref queues the activation for the app's next tick. It returns whether default processing
// will run: false when blocked, unless `default_only` ignores the block.
activate_ref :: proc(c: ^Call, ref, by: Form_ID, default_only := false) -> bool {
	worldstate.request_activation(c.ws, ref, by, default_only)
	return default_only || !worldstate.activation_blocked(c.ws, ref)
}

// ── moving ───────────────────────────────────────────────────────────────────

// move_to puts `form` at `target` plus `offset`, facing the way the target faces (abMatchRotation)
// or keeping its own facing.
move_to :: proc(c: ^Call, form, target: Form_ID, offset: smath.Vec3, match_rotation := true) {
	dst := worldstate.ref_pos(c.ws, c.db, target) + offset
	rot := worldstate.ref_rot(c.ws, c.db, target if match_rotation else form)
	place(c, form, dst, rot, worldstate.ref_cell(c.ws, c.db, target))
}

// place moves `form` to `pos` facing `rot`, in `cell` (0 keeps its own).
place :: proc(c: ^Call, form: Form_ID, pos, rot: smath.Vec3, cell: Form_ID = 0) {
	worldstate.relocate(c.ws, form, cell if cell != 0 else worldstate.ref_cell(c.ws, c.db, form), pos, rot)
}

// move_when_unloaded moves at once when neither the ref's location nor the target's is loaded, else
// when a cell detach unloads both (settle_moves).
move_when_unloaded :: proc(c: ^Call, ref, target: Form_ID, offset: smath.Vec3) {
	if both_unloaded(c, ref, target) {
		move_to(c, ref, target, offset)
	} else {
		c.ws.pending_moves[ref] = {target, offset}
	}
}

// settle_moves runs the pending MoveToWhenUnloaded moves whose locations have both unloaded.
settle_moves :: proc(db: ^gamedb.DB, ws: ^worldstate.World_State) {
	c := Call{ws = ws, db = db}
	done := make([dynamic]Form_ID, context.temp_allocator)
	for ref, move in ws.pending_moves {
		if !both_unloaded(&c, ref, move.target) {continue}
		move_to(&c, ref, move.target, move.offset)
		append(&done, ref)
	}
	for ref in done {delete_key(&ws.pending_moves, ref)}
}

both_unloaded :: proc(c: ^Call, a, b: Form_ID) -> bool {
	return !location_loaded(c, worldstate.ref_location(c.ws, c.db, a)) && !location_loaded(c, worldstate.ref_location(c.ws, c.db, b))
}

// ── placing ──────────────────────────────────────────────────────────────────

// place_at_me mints `count` refs of `base` where the caller stands and returns the last; 0 for no base.
place_at_me :: proc(c: ^Call, base: Form_ID, count := 1, disabled := false) -> Form_ID {
	if base == 0 {return 0} // Papyrus: placing None places nothing and returns None
	cell := worldstate.ref_cell(c.ws, c.db, c.self)
	pos := worldstate.ref_pos(c.ws, c.db, c.self)
	rot: [3]f32
	if r, ok := gamedb.ref_by_formid(c.db, c.self); ok {
		rot = r.rot
	}

	// A hazard is a zone: an actor that places one is its caster; a trap's hits everyone.
	caster := c.self if gamedb.is_actor(c.db, worldstate.ref_base(c.ws, c.db, c.self)) else 0
	zone, h, hazard := worldstate.hazard_zone(c.db, base, caster)
	last: Form_ID
	for _ in 0 ..< count {
		last = worldstate.make_zone(c.ws, c.db, base, c.self, zone, int(h.limit)) if hazard else worldstate.create_ref(c.ws, base, cell, {pos.x, pos.y, pos.z}, rot, 1)
		if disabled {
			worldstate.set_disabled(c.ws, last, cell, true)
		}
		worldstate.mark_scene_dirty(c.ws, last)
	}
	return last
}

// place_actor_at_me is place_at_me for an actor. A leveled actor rolls at once, at the zone's level
// (`zone`, else the caller's) times `level_mod`.
place_actor_at_me :: proc(c: ^Call, base: Form_ID, level_mod: i32, zone: Form_ID) -> Form_ID {
	actor := place_at_me(c, base)
	if actor == 0 || worldstate.pick_list(c.ws, c.db, actor) == 0 {return actor}
	zone := zone if zone != 0 else gamedb.zone_of(c.db, c.self)
	worldstate.roll_pick(c.ws, c.db, actor, f32(worldstate.encounter_level(c.ws, c.db, zone, level_mod)))
	return actor
}

// ── reads ────────────────────────────────────────────────────────────────────

// ref_size is a ref's bounds box extent at its current scale: an actor's from its race, else its
// base's OBND.
ref_size :: proc(c: ^Call, ref: Form_ID) -> [3]f32 {
	base := worldstate.ref_base(c.ws, c.db, ref)
	if gamedb.is_actor(c.db, base) {
		box := worldstate.actor_box(c.ws, c.db, ref)
		return box[1] - box[0]
	}
	box, _ := gamedb.base_bounds(c.db, base)
	return (box[1] - box[0]) * worldstate.ref_scale(c.ws, c.db, ref)
}

// parent_cell reads 0 for an exterior cell that is not attached, as Papyrus does.
parent_cell :: proc(c: ^Call, ref: Form_ID) -> Form_ID {
	cell, ok := gamedb.cell_by_formid(c.db, worldstate.ref_grid_cell(c.ws, c.db, ref))
	if !ok || (!cell.interior && cell.form_id not_in c.ws.attached) {return 0}
	return cell.form_id
}

// nth_linked_ref follows the default link n times.
nth_linked_ref :: proc(c: ^Call, ref: Form_ID, n: i32) -> Form_ID {
	ref := ref
	for _ in 0 ..< n {
		ref, _ = gamedb.linked_ref(c.db, ref)
		if ref == 0 {break}
	}
	return ref
}

// trigger_object_count is how many actors are inside this trigger volume (script tick_triggers).
trigger_object_count :: proc(c: ^Call, trigger: Form_ID) -> (n: i32) {
	for key in c.ws.in_triggers {
		if key[0] == trigger {n += 1}
	}
	return
}

// ── finding ──────────────────────────────────────────────────────────────────

// Find_By is what a found ref must be: of base `want`, of a base in the list `want`, or any actor.
Find_By :: enum {
	Base,
	List,
	Actor,
}

@(private = "file")
Search :: struct {
	by:     Find_By,
	want:   Form_ID,
	center: smath.Vec3,
	radius: f32,
	random: bool,
	found:  Form_ID,
	best:   f32,
	seen:   int,
}

// find_closest and find_random search the loaded refs around a point; 0 for none. A loaded ref is
// enabled, not carried, and in a cell attached to the player's scene. Dead actors and the player
// count (CK wiki, Find*).
find_closest :: proc(c: ^Call, by: Find_By, want: Form_ID, center: smath.Vec3, radius: f32) -> Form_ID {
	return search(c, {by = by, want = want, center = center, radius = radius})
}

find_random :: proc(c: ^Call, by: Find_By, want: Form_ID, center: smath.Vec3, radius: f32) -> Form_ID {
	return search(c, {by = by, want = want, center = center, radius = radius, random = true})
}

// search visits the attached cells' placed refs, the persistent refs of their worldspace, the
// overlay's refs and the created refs; consider drops what is not loaded.
@(private = "file")
search :: proc(c: ^Call, s: Search) -> Form_ID {
	s := s
	s.best = max(f32)
	world: Form_ID
	for cell in c.ws.attached {
		consider_placed(c, &s, cell)
		if info, ok := gamedb.cell_by_formid(c.db, cell); ok && !info.interior {world = info.world_form_id}
	}
	if pcell, ok := gamedb.world_persistent_cell(c.db, world); ok {consider_placed(c, &s, pcell)}
	for id in c.ws.ref_deltas {consider(c, &s, id)}
	for id in c.ws.created {
		if id not_in c.ws.ref_deltas {consider(c, &s, id)}
	}
	return s.found
}

// consider_placed visits a cell's baseline refs and actors; one with a delta is visited from the overlay.
@(private = "file")
consider_placed :: proc(c: ^Call, s: ^Search, cell: Form_ID) {
	for list in ([2][]gamedb.Ref{gamedb.refs_of(c.db, cell), gamedb.actors_of(c.db, cell)}) {
		for r in list {
			if r.form_id not_in c.ws.ref_deltas {consider(c, s, r.form_id)}
		}
	}
}

// consider keeps a loaded match in range: the closest, or one picked uniformly (reservoir sampling).
@(private = "file")
consider :: proc(c: ^Call, s: ^Search, id: Form_ID) {
	if !matches(c, s^, worldstate.ref_base(c.ws, c.db, id)) {return}
	d := smath.length3(worldstate.ref_pos(c.ws, c.db, id) - s.center)
	if d > s.radius || worldstate.ref_grid_cell(c.ws, c.db, id) not_in c.ws.attached {return}
	if c.ws.units[id].holder != 0 || worldstate.is_deleted(c.ws, id) || !worldstate.ref_enabled(c.ws, c.db, id) {return}
	s.seen += 1
	keep := rand.int_max(s.seen) == 0 if s.random else d < s.best
	if keep {s.found, s.best = id, d}
}

@(private = "file")
matches :: proc(c: ^Call, s: Search, base: Form_ID) -> bool {
	switch s.by {
	case .Base: return base == s.want
	case .List: return worldstate.list_has(c.ws, c.db, s.want, base)
	case .Actor: return gamedb.is_actor(c.db, base)
	}
	return false
}
