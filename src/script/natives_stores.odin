package script

// A-tier overlay natives (mydocs/scripting-natives.md §A) — the ones whose backing store already
// exists: GlobalVariable read/write over worldstate.globals, actor life-state over the new Dead
// field, and PlaceAtMe over the created-ref space. Small, high-frequency, no new store.

import "../worldstate"

register_stores :: proc(reg: ^Registry) {
	// GlobalVariable — `self` is the GLOB form; value lives in worldstate.globals.
	register(reg, "GlobalVariable", "GetValue", n_glob_get)
	register(reg, "GlobalVariable", "SetValue", n_glob_set)

	// Actor life-state.
	register(reg, "Actor", "Kill", n_actor_kill)
	register(reg, "Actor", "Resurrect", n_resurrect)
	register(reg, "Actor", "IsDead", n_actor_is_dead)

	// Spawning.
	register(reg, "ObjectReference", "PlaceAtMe", n_place_at_me)
}

// ── GlobalVariable ─────────────────────────────────────────────────────────────

n_glob_get :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.global_value(c.ws, c.db, c.self)
}

n_glob_set :: proc(c: ^Call, args: []Value) -> Value {
	set_global(c, c.self, arg_f32(args, 0, 0))
	return nil
}

// ── Actor life-state ───────────────────────────────────────────────────────────

// Kill(akKiller)
n_actor_kill :: proc(c: ^Call, args: []Value) -> Value {
	kill(c, c.self, arg_form(c, args, 0))
	return nil
}

n_resurrect :: proc(c: ^Call, args: []Value) -> Value {
	resurrect(c, c.self)
	return nil
}

n_actor_is_dead :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.is_dead(c.ws, c.db, c.self)
}

// ── PlaceAtMe ──────────────────────────────────────────────────────────────────

// PlaceAtMe(akFormToPlace, aiCount, abForcePersist, abInitiallyDisabled) -> ObjectReference. Mints
// runtime refs of the base form at the caller's current position/cell (rotation from the caller's
// baseline). aiCount copies are spawned; Papyrus returns the LAST. abForcePersist is a persistence
// hint with no bearing on our overlay (created refs already persist). abInitiallyDisabled writes a
// Disabled delta on the new ref so the streamer skips it until Enable.
n_place_at_me :: proc(c: ^Call, args: []Value) -> Value {
	return form_or_none(place_at_me(c, arg_form(c, args, 0), max(1, int(arg_i32(args, 1, 1))), arg_bool(args, 3, false)))
}
