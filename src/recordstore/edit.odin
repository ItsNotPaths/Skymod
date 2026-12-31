package recordstore

import "core:slice"
import "core:strings"

// Edits change the merged records in place. Each changed record keeps its state from before the
// edit layer, and the emitted ops are the difference between the two.

Edit_Layer :: struct {
	active:  bool,
	mod:     Mod_Index,
	touched: [dynamic]^Record, // in emit order
}

// A record as the mods below the edit layer left it.
Edit_State :: struct {
	vals:    []Value,
	parent:  ^Record,
	defined: bool,
	alive:   bool,
	moved:   bool, // the edit layer chose its position
}

Edit_Error :: enum u8 {
	None,
	No_Edit, // call begin_edit first
	Unknown_Kind,
	Unknown_Field,
	Duplicate_Field,
	Invalid_Id,
	Not_Found,
	Already_Exists,
	Bad_Value,
	Required_Field, // the field has no value and no default
	Bad_Parent,
	Bad_Anchor, // the anchor is not a visible sibling, or the kind is not ordered
}

// Opens a new mod on top of the load order. A cell layer can edit the same mod as its base store.
begin_edit :: proc(s: ^Store, mod_id: string, masters: []string) -> Load_Error {
	if base := s.base; base != nil && base.edit.active && !s.edit.active {
		if mod, found := mod_index(s, mod_id); found && mod == base.edit.mod {
			s.edit.mod = mod
			s.edit.active = true
			return nil
		}
	}
	check_new_mod(s, mod_id, masters) or_return
	s.edit.mod = add_mod(s, mod_id, masters)
	s.edit.active = true
	return nil
}

// `parent` is necessary for child kinds. `after` is optional, and only for ordered kinds.
edit_define :: proc(
	s: ^Store,
	kind: Kind_ID,
	id: string,
	fields: []Field_Write,
	parent := "",
	after := "",
) -> Edit_Error {
	def := editable_kind(s, kind) or_return
	if !valid_id(id) {
		return .Invalid_Id
	}
	if get_record(s, kind, id) != nil {
		return .Already_Exists
	}
	for w, i in fields {
		check_write(def, w) or_return
		for earlier in fields[:i] {
			if earlier.field == w.field {
				return .Duplicate_Field
			}
		}
	}
	if !has_required(def, fields) {
		return .Required_Field
	}
	has_parent := get_record(s, def.parent_id, parent) != nil if def.parent_id != 0 else parent == ""
	if !has_parent {
		return .Bad_Parent
	}
	if after != "" {
		check_anchor(s, def, id, parent, after) or_return
	}

	arena := arena_of(s)
	rec := own_record(s, kind, id)
	if rec == nil {
		rec = new_record(s, kind, strings.clone(id, arena))
	}
	touch(s, rec)
	if rec.parent != nil && rec.parent.id != parent {
		// The record goes to the end of its new siblings, so its op must come after theirs.
		save_order(siblings_of(s, rec))
		rec.edit.moved = true
		at, _ := slice.linear_search(s.edit.touched[:], rec)
		ordered_remove(&s.edit.touched, at)
		append(&s.edit.touched, rec)
	}
	writes := make([]Field_Write, len(fields), arena)
	for w, i in fields {
		writes[i] = {w.field, clone_value(w.val, arena)}
	}
	define_record(s, rec, parent, writes)
	if after != "" {
		reorder(s, rec, after)
	}
	return .None
}

edit_set_field :: proc(s: ^Store, kind: Kind_ID, id: string, field: Field_ID, val: Value) -> Edit_Error {
	def := editable_kind(s, kind) or_return
	check_write(def, {field, val}) or_return
	rec := editable_record(s, kind, id) or_return
	touch(s, rec)
	if !value_equal(rec.vals[field], val) {
		rec.vals[field] = clone_value(val, arena_of(s))
	}
	return .None
}

edit_clear_field :: proc(s: ^Store, kind: Kind_ID, id: string, field: Field_ID) -> Edit_Error {
	def := editable_kind(s, kind) or_return
	if int(field) >= len(def.fields) {
		return .Unknown_Field
	}
	if needs_value(def.fields[field]) {
		return .Required_Field
	}
	rec := editable_record(s, kind, id) or_return
	touch(s, rec)
	rec.vals[field] = nil
	return .None
}

edit_delete :: proc(s: ^Store, kind: Kind_ID, id: string) -> Edit_Error {
	editable_kind(s, kind) or_return
	rec := editable_record(s, kind, id) or_return
	touch(s, rec)
	rec.alive = false
	rec.deleted_by = s.edit.mod
	return .None
}

// `after` is a sibling ID, or FIRST.
edit_reorder :: proc(s: ^Store, kind: Kind_ID, id: string, after: string) -> Edit_Error {
	def := editable_kind(s, kind) or_return
	rec := editable_record(s, kind, id) or_return
	check_anchor(s, def, id, rec.parent.id if rec.parent != nil else "", after) or_return
	touch(s, rec)
	reorder(s, rec, after)
	return .None
}

// Writes the ops of the edit layer only. Hidden records under a deleted parent are left out.
emit_jsonl :: proc(s: ^Store, sb: ^strings.Builder) {
	sets := make([dynamic]Field_Write, s.allocator)
	clears := make([dynamic]Field_Write, s.allocator)
	defer delete(sets)
	defer delete(clears)

	for rec in s.edit.touched {
		type, changed := record_edit(rec)
		if !changed || (rec.alive && !visible(rec)) {
			continue
		}
		clear(&sets)
		clear(&clears)
		parent := rec.edit.parent if type == .Delete else rec.parent
		op := Op {
			type   = type,
			kind   = rec.def.id,
			id     = rec.id,
			parent = parent.id if parent != nil else "",
		}
		if type != .Delete {
			op.after = edited_anchor(s, rec)
			for val, i in rec.vals {
				write := Field_Write{Field_ID(i), val}
				field_type, field_changed := field_edit(rec, write.field)
				if !field_changed || (type == .Define && val == nil) {
					continue
				}
				append(&clears if field_type == .Clear else &sets, write)
			}
		}
		op.fields = sets[:]
		if type != .Patch || len(sets) > 0 || op.after != "" {
			write_op(sb, s.schema, op)
		}
		if len(clears) > 0 {
			op.type = .Clear
			op.after = ""
			op.fields = clears[:]
			write_op(sb, s.schema, op)
		}
	}
}

// The op that the edit layer needs for the record. A patch can still have no changed fields.
@(private)
record_edit :: proc(rec: ^Record) -> (type: Op_Type, changed: bool) {
	below := rec.edit
	if below == nil {
		return
	}
	if !rec.alive {
		return .Delete, below.alive
	}
	if !below.alive || rec.parent != below.parent {
		return .Define, true
	}
	return .Patch, true
}

// The op that the edit layer needs for the field.
@(private)
field_edit :: proc(rec: ^Record, field: Field_ID) -> (type: Op_Type, changed: bool) {
	type = record_edit(rec) or_return
	if type != .Patch {
		return type, type == .Define
	}
	if value_equal(field_val(rec, field), or_default(rec, rec.edit.vals, field)) {
		return .Patch, false
	}
	return .Clear if rec.vals[field] == nil else .Patch, true
}

// The visible sibling before a moved record. Empty if no `after` is necessary.
@(private = "file")
edited_anchor :: proc(s: ^Store, rec: ^Record) -> string {
	list := siblings_of(s, rec)
	if !rec.edit.moved || in_base_order(list, rec.parent) {
		return ""
	}
	at, _ := slice.linear_search(list.items[:], rec)
	#reverse for other in list.items[:at] {
		if other.alive {
			return other.id
		}
	}
	return FIRST
}

// Skips the base records that moved to a different parent.
@(private = "file")
in_base_order :: proc(list: ^Siblings, parent: ^Record) -> bool {
	if !list.has_base {
		return true
	}
	at := 0
	for rec in list.base {
		if rec.parent != parent {
			continue
		}
		if at >= len(list.items) || list.items[at] != rec {
			return false
		}
		at += 1
	}
	return true
}

@(private = "file")
editable_kind :: proc(s: ^Store, kind: Kind_ID) -> (def: ^Kind, err: Edit_Error) {
	if !s.edit.active {
		return nil, .No_Edit
	}
	if kind == 0 || int(kind) >= len(s.schema.kinds) {
		return nil, .Unknown_Kind
	}
	return &s.schema.kinds[kind], .None
}

@(private = "file")
editable_record :: proc(s: ^Store, kind: Kind_ID, id: string) -> (rec: ^Record, err: Edit_Error) {
	if get_record(s, kind, id) == nil {
		return nil, .Not_Found
	}
	return own_record(s, kind, id), .None
}

@(private = "file")
check_write :: proc(def: ^Kind, w: Field_Write) -> Edit_Error {
	if int(w.field) >= len(def.fields) {
		return .Unknown_Field
	}
	return .None if check_value(w.val, def.fields[w.field].type) else .Bad_Value
}

@(private = "file")
check_anchor :: proc(s: ^Store, def: ^Kind, id: string, parent: string, after: string) -> Edit_Error {
	if !def.ordered || after == id {
		return .Bad_Anchor
	}
	if after == FIRST {
		return .None
	}
	anchor := s.tables[def.id].by_id[after]
	if anchor == nil || !visible(anchor) || (anchor.parent != nil && anchor.parent.id != parent) {
		return .Bad_Anchor
	}
	return .None
}

// Saves the state below the edit layer, once per record.
@(private = "file")
touch :: proc(s: ^Store, rec: ^Record) {
	if rec.edit != nil {
		return
	}
	arena := arena_of(s)
	below := Edit_State {
		vals    = slice.clone(rec.vals, arena),
		parent  = rec.parent,
		defined = rec.defined,
		alive   = rec.alive,
	}
	rec.edit = new_clone(below, arena)
	append(&s.edit.touched, rec)
}

@(private = "file")
reorder :: proc(s: ^Store, rec: ^Record, after: string) {
	list := siblings_of(s, rec)
	save_order(list)
	move_after(list, rec, find_sibling(s, rec, after))
	rec.edit.moved = true
}

// Call this before the edit layer moves a record in the list or out of it.
@(private = "file")
save_order :: proc(list: ^Siblings) {
	if !list.has_base {
		append(&list.base, ..list.items[:])
		list.has_base = true
	}
}

// True when the mods below already put the record under its current parent. A reload then keeps that
// position, and all other records go to the end.
@(private)
holds_position :: proc(rec: ^Record) -> bool {
	return rec.edit != nil && rec.edit.defined && rec.edit.parent == rec.parent
}
