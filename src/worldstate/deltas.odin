package worldstate

// Deltas is owner -> form -> a count against what the records give the owner (inventories, spell
// lists). The records are read again on every use, so a mod update shows in an old save; only the
// changes are saved.
Deltas :: map[Form_ID]map[Form_ID]i32

@(private)
delta_upsert :: proc(m: ^Deltas, owner: Form_ID) -> ^map[Form_ID]i32 {
	if owner not_in m {m[owner] = make(map[Form_ID]i32)}
	return &m[owner]
}

// drop_deltas puts an owner back to its records.
@(private)
drop_deltas :: proc(m: ^Deltas, owner: Form_ID) {
	if inner, ok := m[owner]; ok {delete(inner)}
	delete_key(m, owner)
}

@(private)
free_deltas :: proc(m: ^Deltas) {
	for _, &inner in m {delete(inner)}
	delete(m^)
}

// Form_Set is a saved set of forms (cleared locations, vampires, werewolves).
Form_Set :: map[Form_ID]bool
