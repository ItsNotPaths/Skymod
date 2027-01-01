package gamedb

// Plain structs as inklib fields, by reflection: a struct is an object with a field for each member, a list
// is a list, and an array is one flat list. A Form_ID is a form, and an enum is its name in lower case. The
// importer writes with the same names (field_key, enum_key, array_items) and leaves out zero values.

import "core:mem"
import "core:reflect"
import "core:strconv"
import "core:strings"
import ink "../inklib/bindings"

// field_key is the name of a struct member in the records: inklib keeps "kind" for itself.
field_key :: proc(member: string) -> string {return "type" if member == "kind" else member}

// enum_key is a value's name in lower case, or its number when the enum has no name for it.
enum_key :: proc(value: any, allocator := context.allocator) -> string {
	if name, named := reflect.enum_name_from_value_any(value); named {return strings.to_lower(name, allocator)}
	number, _ := reflect.as_i64(value)
	buf: [32]u8
	return strings.clone(strconv.write_int(buf[:], number, 10), allocator)
}

// enum_from_key undoes enum_key.
enum_from_key :: proc($E: typeid, key: string) -> (value: E, ok: bool) {
	number := enum_number(E, key) or_return
	return E(number), true
}

@(private = "file")
enum_number :: proc(type: typeid, key: string) -> (n: i64, ok: bool) {
	names, values := reflect.enum_field_names(type), reflect.enum_field_values(type)
	for name, i in names {
		if strings.equal_fold(name, key) {return i64(values[i]), true}
	}
	return strconv.parse_i64(key)
}

// array_items are the scalars in an array, with those of the arrays in it.
array_items :: proc(array: any, allocator := context.temp_allocator) -> []any {
	add :: proc(value: any, out: ^[dynamic]any) {
		#partial switch _ in reflect.type_info_base(type_info_of(value.id)).variant {
		case ^reflect.Type_Info_Array, ^reflect.Type_Info_Enumerated_Array:
			for i in 0 ..< reflect.length(value) {add(reflect.index(value, i), out)}
		case:
			append(out, value)
		}
	}
	out := make([dynamic]any, allocator)
	add(array, &out)
	return out[:]
}

// read_fields fills a struct from a record or an object. A member that is unset stays as it is. The DB
// owns the texts and the lists.
@(private)
read_fields :: proc(l: ^Links, from: ^$R, to: ^$T) {read_members(l, from, {to, typeid_of(T)})}

// read_into fills one member. An unset value leaves it as it is.
@(private)
read_into :: proc(l: ^Links, v: ^ink.Value, to: ^$T) {
	if v != nil {read_value(l, v, {to, typeid_of(T)})}
}

@(private = "file")
read_members :: proc(l: ^Links, from: ^$R, to: any) {
	for member in reflect.struct_fields_zipped(to.id) {
		if v := ink.get(from, field_key(member.name)); v != nil {
			read_value(l, v, {rawptr(uintptr(to.data) + member.offset), member.type.id})
		}
	}
}

@(private = "file")
read_value :: proc(l: ^Links, v: ^ink.Value, to: any) {
	switch &x in to {
	case []Condition: x = read_conditions(l, v)
	case Form_ID:     x = link(l, v)
	case string:      x = own(ink.as_text(v), l.db.allocator)
	case bool:        x = ink.as_bool(v)
	case f32:         x = ink.as_number(v)
	case:
		info := reflect.type_info_base(type_info_of(to.id))
		#partial switch t in info.variant {
		case ^reflect.Type_Info_Struct:
			read_members(l, v, to)
		case ^reflect.Type_Info_Array, ^reflect.Type_Info_Enumerated_Array:
			items := ink.items(v)
			for item, i in array_items(to) {
				if i < len(items) {read_value(l, items[i], item)}
			}
		case ^reflect.Type_Info_Slice:
			items := ink.items(v)
			memory, _ := mem.alloc_bytes(len(items) * t.elem_size, t.elem.align, l.db.allocator)
			(^mem.Raw_Slice)(to.data)^ = {raw_data(memory), len(items)}
			for item, i in items {read_value(l, item, {raw_data(memory[i * t.elem_size:]), t.elem.id})}
		case ^reflect.Type_Info_Enum:
			number, _ := enum_number(to.id, ink.as_text(v))
			mem.copy(to.data, &number, info.size)
		case ^reflect.Type_Info_Integer:
			number := ink.as_int(v)
			mem.copy(to.data, &number, info.size)
		}
	}
}

// load_as stores a record, or an object in one, that is the fields of a DB struct.
@(private)
load_as :: proc(l: ^Links, m: ^map[Form_ID]$T, r: ^$R, form: Form_ID) {
	x: T
	read_fields(l, r, &x)
	put(l.db, m, form, x)
}
