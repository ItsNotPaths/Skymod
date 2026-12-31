package gamedb

// Relationships (RELA, xEdit): the rank between two NPC_s and the kind of tie (ASTP: spouse,
// sibling, parent...). A pair has one record, read from either side.

import "../formats/esm"

Relationship :: struct {
	rank:        i32, // as GetRelationshipRank reads it: 4 Lover .. 0 Acquaintance .. -4 Archnemesis
	association: Form_ID, // ASTP
	parent:      Form_ID, // the NPC_ the record names first; the parent of a ParentChild tie
}

// ASTP DATA flag.
ASSOCIATION_FAMILY :: 0x1

// Relationship_Record is a RELA's DATA: `parent` is the NPC_ that it names first.
Relationship_Record :: struct {
	parent, child: Form_ID,
	rank:          i32, // Relationship.rank
	association:   Form_ID,
}

relationship_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (r: Relationship_Record, ok: bool) {
	f := esm.find_field(fl, "DATA") or_return
	if len(f.data) < 16 {return}
	rank := i32(u16(f.data[8]) | u16(f.data[9]) << 8) // 0 Lover .. 4 Acquaintance .. 8 Archnemesis
	return {data_form(fm, f.data, 0), data_form(fm, f.data, 4), 4 - rank, data_form(fm, f.data, 12)}, true
}

@(private)
put_relationship :: proc(db: ^DB, r: Relationship_Record) {
	db.relationships[pair(r.parent, r.child)] = {rank = r.rank, association = r.association, parent = r.parent}
}

association_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (flags: u32, ok: bool) {
	f := esm.find_field(fl, "DATA") or_return
	if len(f.data) < 1 {return}
	return u32(f.data[0]), true
}

// relationship is the authored tie between two NPC_s, either way round.
relationship :: proc(db: ^DB, a, b: Form_ID) -> (Relationship, bool) {
	if db == nil {return {}, false}
	return db.relationships[pair(a, b)]
}

association_is_family :: proc(db: ^DB, association: Form_ID) -> bool {
	return db.associations[association] & ASSOCIATION_FAMILY != 0
}

@(private = "file")
pair :: proc(a, b: Form_ID) -> [2]Form_ID {
	return {min(a, b), max(a, b)}
}
