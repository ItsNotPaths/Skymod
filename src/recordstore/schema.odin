package recordstore

// Layered text record store. Mods supply JSONL ops, and the store merges them by field.
// This package knows nothing about Skyrim. The design is in mydocs/engine-refactor.md.

import "core:mem"
import "core:strings"

Kind_ID :: distinct u16 // 0 is invalid
Field_ID :: distinct u16 // index into Kind.fields

Field_Type :: enum u8 {
	Bool,
	Int,
	Float,
	String,
	Ref,
	Vec2,
	Vec3,
	Vec4,
	Array,
	Object,
}

Field_Def :: struct {
	name:        string,
	type:        Field_Type,
	required:    bool,
	default_val: Value,
}

Kind_Def :: struct {
	name:        string,
	parent_kind: string,
	ordered:     bool,
	fields:      []Field_Def,
}

Kind :: struct {
	id:          Kind_ID,
	name:        string,
	parent_id:   Kind_ID,
	child_slot:  int, // index into the child lists of the parent record
	child_count: int, // number of kinds that have this kind as parent
	ordered:     bool,
	fields:      []Field_Def,
	field_ids:   map[string]Field_ID,
}

Schema :: struct {
	allocator:  mem.Allocator,
	arena:      mem.Dynamic_Arena,
	kinds:      []Kind, // by Kind_ID
	kind_ids:   map[string]Kind_ID,
	max_fields: int,
}

Schema_Error_Code :: enum u8 {
	None,
	Invalid_Name,
	Reserved_Name,
	Duplicate_Kind,
	Duplicate_Field,
	Unknown_Parent,
	Parent_Cycle,
	Bad_Default,
	Too_Many,
}

// The strings point into the caller's Kind_Defs.
Schema_Error :: struct {
	code:  Schema_Error_Code,
	kind:  string,
	field: string,
}

// Keys with a fixed meaning on an op line. No field can use these names.
Meta_Key :: enum u8 {
	Op,
	Kind,
	Id,
	Parent,
	After,
	Fields,
}

@(rodata)
META_NAMES := [Meta_Key]string {
	.Op     = "op",
	.Kind   = "kind",
	.Id     = "id",
	.Parent = "parent",
	.After  = "after",
	.Fields = "fields",
}

Char_Flag :: enum u8 {
	Space,
	Id,
	Digit,
}
Char_Flags :: bit_set[Char_Flag;u8]

// Newline is not a space, because it ends a record.
@(rodata)
CHARS := [256]Char_Flags {
	' '        = {.Space},
	'\t'       = {.Space},
	'\r'       = {.Space},
	'a' ..= 'z' = {.Id},
	'0' ..= '9' = {.Id, .Digit},
	'_'        = {.Id},
	'.'        = {.Id},
	'-'        = {.Id},
	'/'        = {.Id},
}

valid_id :: proc(s: string) -> bool {
	for i in 0 ..< len(s) {
		if .Id not_in CHARS[s[i]] {
			return false
		}
	}
	return len(s) > 0
}

meta_key :: proc(name: string) -> (key: Meta_Key, ok: bool) {
	for meta_name, meta in META_NAMES {
		if meta_name == name {
			return meta, true
		}
	}
	return
}

// Copies everything it needs from `defs`.
compile_schema :: proc(defs: []Kind_Def, allocator := context.allocator) -> (schema: ^Schema, err: Schema_Error) {
	schema = new(Schema, allocator)
	schema.allocator = allocator
	mem.dynamic_arena_init(&schema.arena, allocator, allocator)

	err = compile_kinds(schema, defs)
	if err.code == .None {
		err = link_parents(schema, defs)
	}
	if err.code != .None {
		destroy_schema(schema)
		schema = nil
	}
	return
}

destroy_schema :: proc(schema: ^Schema) {
	if schema == nil {
		return
	}
	mem.dynamic_arena_destroy(&schema.arena)
	free(schema, schema.allocator)
}

// Returns 0 for an unknown kind.
kind_id :: proc(schema: ^Schema, name: string) -> Kind_ID {
	return schema.kind_ids[name]
}

field_id :: proc(schema: ^Schema, kind: Kind_ID, name: string) -> (id: Field_ID, ok: bool) {
	return schema.kinds[kind].field_ids[name]
}

@(private = "file")
compile_kinds :: proc(schema: ^Schema, defs: []Kind_Def) -> Schema_Error {
	if len(defs) >= int(max(Kind_ID)) {
		return {code = .Too_Many}
	}
	arena := mem.dynamic_arena_allocator(&schema.arena)
	schema.kinds = make([]Kind, len(defs) + 1, arena)
	schema.kind_ids = make(map[string]Kind_ID, arena)

	for def, i in defs {
		if !valid_id(def.name) {
			return {code = .Invalid_Name, kind = def.name}
		}
		if def.name in schema.kind_ids {
			return {code = .Duplicate_Kind, kind = def.name}
		}
		if len(def.fields) >= int(NO_FIELD) {
			return {code = .Too_Many, kind = def.name}
		}
		kind := &schema.kinds[i + 1]
		kind.id = Kind_ID(i + 1)
		kind.name = strings.clone(def.name, arena)
		kind.ordered = def.ordered
		kind.fields = make([]Field_Def, len(def.fields), arena)
		kind.field_ids = make(map[string]Field_ID, arena)
		schema.kind_ids[kind.name] = kind.id
		schema.max_fields = max(schema.max_fields, len(def.fields))

		for field, f in def.fields {
			if code := check_field(kind, field); code != .None {
				return {code, def.name, field.name}
			}
			copied := field
			copied.name = strings.clone(field.name, arena)
			copied.default_val = clone_value(field.default_val, arena)
			kind.fields[f] = copied
			kind.field_ids[copied.name] = Field_ID(f)
		}
	}
	return {}
}

@(private = "file")
check_field :: proc(kind: ^Kind, field: Field_Def) -> Schema_Error_Code {
	if !valid_id(field.name) {
		return .Invalid_Name
	}
	if _, reserved := meta_key(field.name); reserved {
		return .Reserved_Name
	}
	if field.name in kind.field_ids {
		return .Duplicate_Field
	}
	if field.default_val != nil && !check_value(field.default_val, field.type) {
		return .Bad_Default
	}
	return .None
}

@(private = "file")
link_parents :: proc(schema: ^Schema, defs: []Kind_Def) -> Schema_Error {
	for def, i in defs {
		if def.parent_kind == "" {
			continue
		}
		kind := &schema.kinds[i + 1]
		kind.parent_id = kind_id(schema, def.parent_kind)
		if kind.parent_id == 0 {
			return {code = .Unknown_Parent, kind = def.name}
		}
		parent := &schema.kinds[kind.parent_id]
		kind.child_slot = parent.child_count
		parent.child_count += 1
	}
	for def, i in defs {
		steps := 0
		for id := schema.kinds[i + 1].parent_id; id != 0; id = schema.kinds[id].parent_id {
			steps += 1
			if steps > len(defs) {
				return {code = .Parent_Cycle, kind = def.name}
			}
		}
	}
	return {}
}
