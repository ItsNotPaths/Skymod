package recordstore

import "core:mem"
import "core:slice"
import "core:strings"

Mod_Index :: distinct u16 // load order position
NO_MOD :: max(Mod_Index)

Mod_Info :: struct {
	id:      string,
	masters: []string,
}

// `name` is copied. `text` is copied too, so the caller can free it.
Source :: struct {
	name: string,
	text: []byte,
}

Cell_Source :: struct {
	mod:          string, // a mod that the base store has loaded
	using source: Source,
}

// One op that changed a record. The newest step comes first.
Step :: struct {
	op:     ^Op,
	source: string,
	mod:    Mod_Index,
	prev:   ^Step,
}

// Use the procs below to read a record. Its values change only through the merge and the edit API.
Record :: struct {
	def:        ^Kind,
	id:         string,
	parent:     ^Record,
	vals:       []Value, // by Field_ID; nil means the schema default
	children:   []Siblings, // by Kind.child_slot
	steps:      ^Step,
	anchor:     ^Step, // op with an `after` that is not applied yet
	edit:       ^Edit_State,
	deleted_by: Mod_Index,
	defined:    bool, // false when only a child or an anchor names this record
	alive:      bool,
	placing:    bool,
}

Siblings :: struct {
	items:    [dynamic]^Record, // includes deleted records, so they keep their position
	base:     [dynamic]^Record, // the order that a reload gives without `after`; see save_order
	has_base: bool,
}

Kind_Table :: struct {
	by_id: map[string]^Record,
	all:   Siblings, // for root kinds, this is also the sibling order
}

Conflict_Type :: enum u8 {
	Redefine,
	Field_Override,
	Patch_Missing,
	Patch_Deleted,
	Delete_Missing,
	Delete_Conflict,
	Required_Missing, // the define was skipped
	Required_Cleared, // the clear was skipped for this field
	Parent_Missing, // the record stays hidden
	Parent_Mismatch, // the op was skipped
	Anchor_Missing, // the record keeps its position
	Anchor_Cycle, // the record keeps its position
}

Conflict :: struct {
	type:   Conflict_Type,
	kind:   Kind_ID,
	id:     string,
	field:  Field_ID, // NO_FIELD if the whole record is affected
	mod:    Mod_Index,
	other:  Mod_Index, // the earlier mod, or NO_MOD
	source: string,
	line:   int,
}

Provenance :: struct {
	mod:    Mod_Index,
	type:   Op_Type,
	source: string, // empty for the edit layer
	line:   int,
}

// Queries do not change the store, so threads can share it between loads and edits.
Store :: struct {
	allocator: mem.Allocator,
	arena:     mem.Dynamic_Arena,
	schema:    ^Schema,
	base:      ^Store, // set for a cell layer
	mods:      [dynamic]Mod_Info,
	packs:     [dynamic]Parsed_Pack,
	tables:    []Kind_Table, // by Kind_ID
	conflicts: [dynamic]Conflict,
	edit:      Edit_Layer,
}

// A store over a base store. `get_record` falls through to the base. Iteration sees only the
// records of the layer. An op on a base record changes a copy in the layer.
// Destroy the layer before its base, and do not change the base while the layer is open.
Cell_Layer :: Store

Mod_Error_Code :: enum u8 {
	Duplicate_Mod,
	Missing_Master, // not loaded, or later in the load order
	Unknown_Mod,
	Edit_Active, // no mod can load on top of the edit layer
	Too_Many_Mods,
}

Mod_Error :: struct {
	code: Mod_Error_Code,
	mod:  string,
}

Source_Error :: struct {
	source:      string,
	using parse: Parse_Error,
}

Load_Error :: union {
	Mod_Error,
	Source_Error,
}

// The schema must outlive the store. The allocator must be thread-safe.
make_store :: proc(schema: ^Schema, allocator := context.allocator) -> ^Store {
	s := new(Store, allocator)
	s.allocator = allocator
	s.schema = schema
	mem.dynamic_arena_init(&s.arena, allocator, allocator)
	arena := arena_of(s)
	s.mods.allocator = arena
	s.packs.allocator = arena
	s.conflicts.allocator = arena
	s.edit.touched.allocator = arena
	s.tables = make([]Kind_Table, len(schema.kinds), arena)
	for &table in s.tables {
		table.by_id.allocator = arena
		init_siblings(&table.all, arena)
	}
	return s
}

destroy_store :: proc(s: ^Store) {
	if s == nil {
		return
	}
	for &pack in s.packs {
		destroy_pack(&pack)
	}
	mem.dynamic_arena_destroy(&s.arena)
	free(s, s.allocator)
}

// Parses every source, then merges the mod on top. On an error, the store does not change.
load_mod :: proc(s: ^Store, id: string, masters: []string, sources: []Source) -> Load_Error {
	check_new_mod(s, id, masters) or_return
	first_pack := len(s.packs)
	for source in sources {
		if err := parse_source(s, source); err != nil {
			drop_packs(s, first_pack)
			return err
		}
	}
	mod := add_mod(s, id, masters)
	merge_packs(s, mod, first_pack, sources)
	return nil
}

// Loads the placement files of one cell. The mod order comes from `base`, not from `sources`.
load_cell_layer :: proc(base: ^Store, sources: []Cell_Source) -> (layer: ^Cell_Layer, err: Load_Error) {
	for source in sources {
		if _, found := mod_index(base, source.mod); !found {
			return nil, Mod_Error{.Unknown_Mod, source.mod}
		}
	}
	layer = make_store(base.schema, base.allocator)
	layer.base = base
	append(&layer.mods, ..base.mods[:])

	of_mod := make([dynamic]Source, base.allocator)
	defer delete(of_mod)
	for mod, i in base.mods {
		clear(&of_mod)
		first_pack := len(layer.packs)
		for source in sources {
			if source.mod != mod.id {
				continue
			}
			if err = parse_source(layer, source.source); err != nil {
				destroy_cell_layer(layer)
				return nil, err
			}
			append(&of_mod, source.source)
		}
		merge_packs(layer, Mod_Index(i), first_pack, of_mod[:])
	}
	return
}

destroy_cell_layer :: proc(layer: ^Cell_Layer) {
	destroy_store(layer)
}

mod_index :: proc(s: ^Store, id: string) -> (index: Mod_Index, ok: bool) {
	for mod, i in s.mods {
		if mod.id == id {
			return Mod_Index(i), true
		}
	}
	return NO_MOD, false
}

// Returns nil if the record does not exist, or if it or one of its parents is deleted.
get_record :: proc(s: ^Store, kind: Kind_ID, id: string) -> ^Record {
	rec := find_record(s, kind, id)
	return rec if rec != nil && visible(rec) else nil
}

// Also returns deleted records.
find_record :: proc(s: ^Store, kind: Kind_ID, id: string) -> ^Record {
	for layer := s; layer != nil; layer = layer.base {
		if rec := layer.tables[kind].by_id[id]; rec != nil {
			return rec if rec.defined else nil
		}
	}
	return nil
}

visible :: proc(rec: ^Record) -> bool {
	for r := rec; r != nil; r = r.parent {
		if !r.alive {
			return false
		}
	}
	return true
}

deleted_by :: proc(rec: ^Record) -> (mod: Mod_Index, ok: bool) {
	return rec.deleted_by, rec.defined && !rec.alive
}

// Usage: for rec in next_record(&it)
Record_Iter :: struct {
	items: []^Record,
	next:  int,
}

// Root kinds come in sibling order. Child kinds come in definition order.
iter_kind :: proc(s: ^Store, kind: Kind_ID) -> Record_Iter {
	return {items = s.tables[kind].all.items[:]}
}

children_of :: proc(s: ^Store, parent: ^Record, child_kind: Kind_ID) -> Record_Iter {
	child := &s.schema.kinds[child_kind]
	if child.parent_id != parent.def.id {
		return {}
	}
	return {items = parent.children[child.child_slot].items[:]}
}

next_record :: proc(it: ^Record_Iter) -> (rec: ^Record, ok: bool) {
	for it.next < len(it.items) {
		rec = it.items[it.next]
		it.next += 1
		if visible(rec) {
			return rec, true
		}
	}
	return nil, false
}

// Returns the schema default for an absent field, or nil if there is no default.
field_val :: proc(rec: ^Record, field: Field_ID) -> Value {
	return or_default(rec, rec.vals, field)
}

field_bool :: proc(rec: ^Record, field: Field_ID) -> (x: bool, ok: bool) #optional_ok {return as_bool(field_val(rec, field))}
field_int :: proc(rec: ^Record, field: Field_ID) -> (x: i64, ok: bool) #optional_ok {return as_int(field_val(rec, field))}
field_float :: proc(rec: ^Record, field: Field_ID) -> (x: f64, ok: bool) #optional_ok {return as_float(field_val(rec, field))}
field_string :: proc(rec: ^Record, field: Field_ID) -> (x: string, ok: bool) #optional_ok {return as_string(field_val(rec, field))}
field_vec2 :: proc(rec: ^Record, field: Field_ID) -> (x: [2]f32, ok: bool) #optional_ok {return as_vec2(field_val(rec, field))}
field_vec3 :: proc(rec: ^Record, field: Field_ID) -> (x: [3]f32, ok: bool) #optional_ok {return as_vec3(field_val(rec, field))}
field_vec4 :: proc(rec: ^Record, field: Field_ID) -> (x: [4]f32, ok: bool) #optional_ok {return as_vec4(field_val(rec, field))}
field_array :: proc(rec: ^Record, field: Field_ID) -> (x: []Value, ok: bool) #optional_ok {return as_array(field_val(rec, field))}
field_object :: proc(rec: ^Record, field: Field_ID) -> (x: []KV, ok: bool) #optional_ok {return as_object(field_val(rec, field))}

// Every op that set or cleared the field, oldest first. A define sets every field.
// The caller deletes the result.
field_history :: proc(s: ^Store, rec: ^Record, field: Field_ID, allocator := context.allocator) -> []Provenance {
	out := make([dynamic]Provenance, allocator)
	for step := rec.steps; step != nil; step = step.prev {
		if step.op.type == .Define || writes_field(step.op, field) {
			append(&out, Provenance{step.mod, step.op.type, step.source, step.op.line})
		}
	}
	slice.reverse(out[:])
	if type, changed := field_edit(rec, field); changed {
		append(&out, Provenance{mod = s.edit.mod, type = type})
	}
	return out[:]
}

@(private)
or_default :: proc(rec: ^Record, vals: []Value, field: Field_ID) -> Value {
	return vals[field] if vals[field] != nil else rec.def.fields[field].default_val
}

@(private)
arena_of :: proc(s: ^Store) -> mem.Allocator {
	return mem.dynamic_arena_allocator(&s.arena)
}

@(private)
check_new_mod :: proc(s: ^Store, id: string, masters: []string) -> Load_Error {
	if s.edit.active {
		return Mod_Error{.Edit_Active, id}
	}
	if _, loaded := mod_index(s, id); loaded {
		return Mod_Error{.Duplicate_Mod, id}
	}
	if len(s.mods) >= int(NO_MOD) {
		return Mod_Error{.Too_Many_Mods, id}
	}
	for master in masters {
		if _, loaded := mod_index(s, master); !loaded {
			return Mod_Error{.Missing_Master, master}
		}
	}
	return nil
}

@(private)
add_mod :: proc(s: ^Store, id: string, masters: []string) -> Mod_Index {
	arena := arena_of(s)
	info := Mod_Info{strings.clone(id, arena), make([]string, len(masters), arena)}
	for master, i in masters {
		info.masters[i] = strings.clone(master, arena)
	}
	append(&s.mods, info)
	return Mod_Index(len(s.mods) - 1)
}

@(private = "file")
parse_source :: proc(s: ^Store, source: Source) -> Load_Error {
	pack, err := parse_jsonl_parallel(s.schema, source.text, allocator = s.allocator)
	if err.code != .None {
		return Source_Error{source.name, err}
	}
	append(&s.packs, pack)
	return nil
}

@(private = "file")
drop_packs :: proc(s: ^Store, first_pack: int) {
	for &pack in s.packs[first_pack:] {
		destroy_pack(&pack)
	}
	resize(&s.packs, first_pack)
}

// Parents and anchors resolve after all ops of the mod, so file order does not matter for them.
@(private = "file")
merge_packs :: proc(s: ^Store, mod: Mod_Index, first_pack: int, sources: []Source) {
	packs := s.packs[first_pack:]
	names := make([]string, len(sources), s.allocator)
	defer delete(names, s.allocator)
	for source, i in sources {
		names[i] = strings.clone(source.name, arena_of(s))
	}

	for pack, i in packs {
		for &op in pack.ops {
			apply_op(s, Step{op = &op, source = names[i], mod = mod})
		}
	}

	chain := make([dynamic]^Record, s.allocator)
	defer delete(chain)
	for pack, i in packs {
		for &op in pack.ops {
			rec := s.tables[op.kind].by_id[op.id]
			if rec == nil {
				continue
			}
			if op.type == .Define && rec.alive && !visible(rec) {
				report(s, .Parent_Missing, Step{op = &op, source = names[i], mod = mod})
			}
			place_chain(s, rec, &chain)
		}
	}
}

@(private = "file")
apply_op :: proc(s: ^Store, step: Step) {
	op := step.op
	rec := own_record(s, op.kind, op.id)
	if op.type == .Define {
		if !has_required(&s.schema.kinds[op.kind], op.fields) {
			report(s, .Required_Missing, step)
			return
		}
		if rec == nil {
			rec = new_record(s, op.kind, op.id)
		} else if rec.alive {
			report(s, .Redefine, step, other = defined_by(rec))
		}
		define_record(s, rec, op.parent, op.fields)
		push_step(s, rec, step)
		return
	}

	deleting := op.type == .Delete
	if rec == nil || !rec.defined {
		report(s, deleting ? .Delete_Missing : .Patch_Missing, step)
		return
	}
	if !rec.alive {
		report(s, deleting ? .Delete_Conflict : .Patch_Deleted, step, other = rec.deleted_by)
		return
	}
	if rec.parent != nil && rec.parent.id != op.parent {
		report(s, .Parent_Mismatch, step)
		return
	}

	if deleting {
		rec.alive = false
		rec.deleted_by = step.mod
	}
	for w in op.fields {
		if w.val == nil && needs_value(rec.def.fields[w.field]) {
			report(s, .Required_Cleared, step, w.field)
			continue
		}
		if other, found := last_patcher(rec, w.field); found && other != step.mod {
			report(s, .Field_Override, step, w.field, other)
		}
		rec.vals[w.field] = w.val
	}
	push_step(s, rec, step)
}

@(private = "file")
push_step :: proc(s: ^Store, rec: ^Record, step: Step) {
	node := new_clone(step, arena_of(s))
	node.prev = rec.steps
	rec.steps = node
	if step.op.after != "" {
		rec.anchor = node
	}
}

@(private = "file")
report :: proc(s: ^Store, type: Conflict_Type, step: Step, field := NO_FIELD, other := NO_MOD) {
	append(
		&s.conflicts,
		Conflict {
			type = type,
			kind = step.op.kind,
			id = step.op.id,
			field = field,
			mod = step.mod,
			other = other,
			source = step.source,
			line = step.op.line,
		},
	)
}

@(private = "file")
writes_field :: proc(op: ^Op, field: Field_ID) -> bool {
	for w in op.fields {
		if w.field == field {
			return true
		}
	}
	return false
}

// The last mod that patched or cleared the field since the define. A patch over the define itself
// is normal use, not a conflict.
@(private = "file")
last_patcher :: proc(rec: ^Record, field: Field_ID) -> (mod: Mod_Index, ok: bool) {
	for step := rec.steps; step != nil && step.op.type != .Define; step = step.prev {
		if writes_field(step.op, field) {
			return step.mod, true
		}
	}
	return NO_MOD, false
}

@(private = "file")
defined_by :: proc(rec: ^Record) -> Mod_Index {
	for step := rec.steps; step != nil; step = step.prev {
		if step.op.type == .Define {
			return step.mod
		}
	}
	return NO_MOD
}

@(private)
needs_value :: proc(field: Field_Def) -> bool {
	return field.required && field.default_val == nil
}

@(private)
has_required :: proc(kind: ^Kind, writes: []Field_Write) -> bool {
	fields: for field, i in kind.fields {
		if !needs_value(field) {
			continue
		}
		for w in writes {
			if w.field == Field_ID(i) {
				continue fields
			}
		}
		return false
	}
	return true
}

@(private)
new_record :: proc(s: ^Store, kind: Kind_ID, id: string) -> ^Record {
	arena := arena_of(s)
	rec := new(Record, arena)
	rec.def = &s.schema.kinds[kind]
	rec.id = id
	rec.vals = make([]Value, len(rec.def.fields), arena)
	rec.children = make([]Siblings, rec.def.child_count, arena)
	for &list in rec.children {
		init_siblings(&list, arena)
	}
	s.tables[kind].by_id[id] = rec
	return rec
}

// The record in this layer. Copies it from the base store if only the base has it.
@(private)
own_record :: proc(s: ^Store, kind: Kind_ID, id: string) -> ^Record {
	if rec := s.tables[kind].by_id[id]; rec != nil || s.base == nil {
		return rec
	}
	from := find_record(s.base, kind, id)
	if from == nil {
		return nil
	}
	rec := new_record(s, kind, from.id)
	copy(rec.vals, from.vals)
	rec.steps = from.steps
	rec.alive = from.alive
	rec.deleted_by = from.deleted_by
	attach(s, rec, from.parent.id if from.parent != nil else "")
	return rec
}

// Replaces all fields. The caller checks the required fields.
@(private)
define_record :: proc(s: ^Store, rec: ^Record, parent_id: string, writes: []Field_Write) {
	slice.zero(rec.vals)
	for w in writes {
		rec.vals[w.field] = w.val
	}
	rec.alive = true
	attach(s, rec, parent_id)
}

// Adds the record to its lists. A record that stays under the same parent keeps its position.
@(private = "file")
attach :: proc(s: ^Store, rec: ^Record, parent_id: string) {
	if !rec.defined {
		rec.defined = true
		link(&s.tables[rec.def.id].all, rec)
	}
	if rec.def.parent_id == 0 {
		return
	}
	parent := own_record(s, rec.def.parent_id, parent_id)
	if parent == nil {
		parent = new_record(s, rec.def.parent_id, parent_id)
	}
	if rec.parent != parent {
		if rec.parent != nil {
			unlink(siblings_of(s, rec), rec)
		}
		rec.parent = parent
		link(siblings_of(s, rec), rec)
	}
}

@(private)
init_siblings :: proc(list: ^Siblings, arena: mem.Allocator) {
	list.items.allocator = arena
	list.base.allocator = arena
}

@(private)
siblings_of :: proc(s: ^Store, rec: ^Record) -> ^Siblings {
	return &rec.parent.children[rec.def.child_slot] if rec.parent != nil else &s.tables[rec.def.id].all
}

@(private = "file")
link :: proc(list: ^Siblings, rec: ^Record) {
	append(&list.items, rec)
	if list.has_base && !holds_position(rec) {
		append(&list.base, rec)
	}
}

@(private = "file")
unlink :: proc(list: ^Siblings, rec: ^Record) {
	remove_item(&list.items, rec)
	if list.has_base && !holds_position(rec) {
		remove_item(&list.base, rec)
	}
}

@(private = "file")
remove_item :: proc(items: ^[dynamic]^Record, rec: ^Record) {
	if at, found := slice.linear_search(items[:], rec); found {
		ordered_remove(items, at)
	}
}

// Puts the record right after `anchor`, or first if `anchor` is nil.
@(private)
move_after :: proc(list: ^Siblings, rec: ^Record, anchor: ^Record) {
	remove_item(&list.items, rec)
	at := 0
	if anchor != nil {
		at, _ = slice.linear_search(list.items[:], anchor)
		at += 1
	}
	inject_at(&list.items, at, rec)
}

// Also finds a deleted sibling, because it still marks a position.
@(private)
find_sibling :: proc(s: ^Store, rec: ^Record, id: string) -> ^Record {
	other := s.tables[rec.def.id].by_id[id]
	return other if other != nil && other.defined && other.parent == rec.parent else nil
}

// Applies the pending `after` of the record. Places its anchor first if that has to move too.
@(private = "file")
place_chain :: proc(s: ^Store, first: ^Record, chain: ^[dynamic]^Record) {
	clear(chain)
	for rec := first; rec != nil && rec.anchor != nil; rec = find_sibling(s, rec, rec.anchor.op.after) {
		if rec.placing {
			last := pop(chain)
			report(s, .Anchor_Cycle, last.anchor^)
			last.anchor = nil
			last.placing = false
			break
		}
		rec.placing = true
		append(chain, rec)
	}
	#reverse for rec in chain {
		after := rec.anchor.op.after
		anchor := find_sibling(s, rec, after)
		if anchor != nil || after == FIRST {
			move_after(siblings_of(s, rec), rec, anchor)
		} else {
			report(s, .Anchor_Missing, rec.anchor^)
		}
		rec.anchor = nil
		rec.placing = false
	}
}
