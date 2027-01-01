package unit_tests

// Compares two game databases, field by field: what the plugins say with what their records say.

import "base:runtime"
import "core:fmt"
import "core:reflect"
import "core:slice"
import "../../src/gamedb"

// db_differences names each DB field that is not the same, with its first entry that differs.
// `skip` names fields to leave out. Temp-allocated.
db_differences :: proc(want, got: ^gamedb.DB, skip: ..string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	for field in reflect.struct_fields_zipped(gamedb.DB) {
		if field.name == "allocator" || slice.contains(skip, field.name) {continue}
		a, b := member(want, field.offset, field.type), member(got, field.offset, field.type)
		if _, is_map := reflect.type_info_base(field.type).variant.(^runtime.Type_Info_Map); is_map {
			if text := map_difference(a, b); text != "" {append(&out, fmt.tprintf("%s: %s", field.name, text))}
		} else if text := difference(a, b); text != "" {
			append(&out, fmt.tprintf("%s%s", field.name, text))
		}
	}
	return out[:]
}

@(private = "file")
member :: proc(base: rawptr, offset: uintptr, type: ^runtime.Type_Info) -> any {return {rawptr(uintptr(base) + offset), type.id}}

@(private = "file")
map_difference :: proc(want, got: any) -> string {
	missing, extra, changed: int
	first: string
	it := 0
	for key, value in reflect.iterate_map(want, &it) {
		other := map_value(got, key)
		text: string
		if other == nil {
			missing += 1
			text = "missing"
		} else if text = difference(value, other); text != "" {
			changed += 1
		}
		if text != "" && first == "" {first = fmt.tprintf("%x%s%s", key, " " if other == nil else "", text)}
	}
	it = 0
	for key, _ in reflect.iterate_map(got, &it) {
		if map_value(want, key) != nil {continue}
		extra += 1
		if first == "" {first = fmt.tprintf("%x is extra", key)}
	}
	if first == "" {return ""}
	return fmt.tprintf("of %d: %d missing, %d extra, %d changed: %s", reflect.length(want), missing, extra, changed, first)
}

@(private = "file")
map_value :: proc(m, key: any) -> any {
	info := reflect.type_info_base(type_info_of(m.id)).variant.(^runtime.Type_Info_Map)
	raw := (^runtime.Raw_Map)(m.data)
	if raw.len == 0 {return nil}
	value := runtime.__dynamic_map_get(raw, info.map_info, info.map_info.key_hasher(key.data, runtime.map_seed(raw^)), key.data)
	return {value, info.value.id} if value != nil else nil
}

// difference is the path to the first member that is not the same, and both values; "" for equal ones.
@(private = "file")
difference :: proc(want, got: any) -> string {
	info := reflect.type_info_base(type_info_of(want.id))
	#partial switch t in info.variant {
	case ^runtime.Type_Info_Struct:
		for field in reflect.struct_fields_zipped(want.id) {
			text := difference(member(want.data, field.offset, field.type), member(got.data, field.offset, field.type))
			if text != "" {return fmt.tprintf(".%s%s", field.name, text)}
		}
		return ""
	case ^runtime.Type_Info_Union:
		a, b := reflect.union_variant_typeid(want), reflect.union_variant_typeid(got)
		if a != b {return fmt.tprintf(": want %v, got %v", a, b)}
		return difference({want.data, a}, {got.data, b}) if a != nil else ""
	case ^runtime.Type_Info_Slice, ^runtime.Type_Info_Dynamic_Array, ^runtime.Type_Info_Array, ^runtime.Type_Info_Enumerated_Array:
		n, m := reflect.length(want), reflect.length(got)
		for i in 0 ..< min(n, m) {
			if text := difference(reflect.index(want, i), reflect.index(got, i)); text != "" {return fmt.tprintf("[%d]%s", i, text)}
		}
		return fmt.tprintf(": want %d items, got %d", n, m) if n != m else ""
	case ^runtime.Type_Info_Map:
		text := map_difference(want, got)
		return fmt.tprintf(": %s", text) if text != "" else ""
	case ^runtime.Type_Info_String:
		return fmt.tprintf(": want %q, got %q", want, got) if (^string)(want.data)^ != (^string)(got.data)^ else ""
	case ^runtime.Type_Info_Float:
		a, _ := reflect.as_f64(want)
		b, _ := reflect.as_f64(got)
		return fmt.tprintf(": want %v, got %v", a, b) if a != b && !(a != a && b != b) else ""
	}
	if runtime.memory_compare(want.data, got.data, info.size) != 0 {return fmt.tprintf(": want %x, got %x", want, got)}
	return ""
}
