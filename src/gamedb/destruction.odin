package gamedb

// Destructible objects: a base's DEST health and the stages damage takes it through (worldstate
// keeps each ref's damage).

import "../formats/esm"

Destructible :: struct {
	health: i32,
	stages: []esm.Destruction_Stage, // owned, models too; explosion and debris remapped
}

destructible_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (d: Destructible, ok: bool) {
	d.health, d.stages = esm.destruction(fl, allocator) or_return
	for &s in d.stages {
		s.explosion, s.debris = esm.remap_form(fm, u32(s.explosion)), esm.remap_form(fm, u32(s.debris))
		s.model = own(s.model, allocator)
	}
	return d, true
}

@(private)
free_destructible :: proc(db: ^DB, d: Destructible) {
	for s in d.stages {delete(s.model, db.allocator)}
	delete(d.stages, db.allocator)
}

destructible_of :: proc(db: ^DB, base: Form_ID) -> (Destructible, bool) {
	return db.destructibles[base]
}
