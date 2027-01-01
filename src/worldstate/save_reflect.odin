package worldstate

// The generic half of a save: walks over any saved value by its type info. They find the forms in it, give
// each form its id in this install, and free what a load drops. A field tagged `save:"-"` or `cbor:"-"`
// is not part of the value.

import "base:runtime"
import "core:mem"
import "core:reflect"

@(private)
has_save_flag :: proc(tag: reflect.Struct_Tag, flag: string) -> bool {return reflect.struct_tag_get(tag, "save") == flag}

@(private)
is_saved :: proc(tag: reflect.Struct_Tag) -> bool {
	return !has_save_flag(tag, "-") && reflect.struct_tag_get(tag, "cbor") != "-"
}

@(private = "file")
base_info :: proc(v: any) -> ^runtime.Type_Info {return runtime.type_info_base(type_info_of(v.id))}

// is_plain: a value of this type holds no form and owns no memory.
@(private = "file")
is_plain :: proc(ti: ^runtime.Type_Info) -> bool {
	if ti.id == Form_ID {return false}
	#partial switch info in runtime.type_info_base(ti).variant {
	case ^runtime.Type_Info_Array:
		return is_plain(info.elem)
	case ^runtime.Type_Info_Struct, ^runtime.Type_Info_Union, ^runtime.Type_Info_Map, ^runtime.Type_Info_Slice,
	     ^runtime.Type_Info_Dynamic_Array, ^runtime.Type_Info_String:
		return false
	}
	return true
}

// each_element iterates a list, or nothing when its elements are plain (a plugin's blob is long).
@(private = "file")
each_element :: proc(list: any, it: ^int) -> (elem: any, ok: bool) {
	e, _, more := reflect.iterate_array(list, it)
	if !more || is_plain(type_info_of(e.id)) {return}
	return e, true
}

@(private)
collect_form_refs :: proc(v: any, seen: ^Form_Refs) {
	if v.id == Form_ID {
		add_slot(seen, (^Form_ID)(v.data)^)
		return
	}
	it: int
	#partial switch info in base_info(v).variant {
	case ^runtime.Type_Info_Struct:
		for field in reflect.struct_fields_zipped(v.id) {
			if is_saved(field.tag) {collect_form_refs(reflect.struct_field_value(v, field), seen)}
		}
	case ^runtime.Type_Info_Union:
		if variant := reflect.get_union_variant(v); variant.id != nil {collect_form_refs(variant, seen)}
	case ^runtime.Type_Info_Map:
		for key, value in reflect.iterate_map(v, &it) {
			collect_form_refs(key, seen)
			collect_form_refs(value, seen)
		}
	case ^runtime.Type_Info_Slice, ^runtime.Type_Info_Dynamic_Array, ^runtime.Type_Info_Array:
		for elem in each_element(v, &it) {collect_form_refs(elem, seen)}
	}
}

// remap_value remaps every form in `v`. false means an enclosing map entry or dynamic array element must drop;
// with `zero_missing`, a gone form becomes 0 instead.
@(private)
remap_value :: proc(v: any, rm: ^Save_Remapper, zero_missing := false) -> bool {
	if v.id == Form_ID {
		form := (^Form_ID)(v.data)
		ok: bool
		form^, ok = remap_form(rm, form^)
		return ok || zero_missing
	}
	whole := true
	#partial switch info in base_info(v).variant {
	case ^runtime.Type_Info_Struct:
		for field in reflect.struct_fields_zipped(v.id) {
			if !is_saved(field.tag) {continue}
			if !remap_value(reflect.struct_field_value(v, field), rm, zero_missing || has_save_flag(field.tag, "zero_missing")) {whole = false}
		}
	case ^runtime.Type_Info_Union:
		if variant := reflect.get_union_variant(v); variant.id != nil {whole = remap_value(variant, rm, zero_missing)}
	case ^runtime.Type_Info_Slice, ^runtime.Type_Info_Array:
		it: int
		for elem in each_element(v, &it) {
			if !remap_value(elem, rm, zero_missing) {whole = false}
		}
	case ^runtime.Type_Info_Map:
		remap_map(v, info.map_info, rm)
	case ^runtime.Type_Info_Dynamic_Array:
		remap_list(v, info.elem, rm)
	}
	return whole
}

// remap_map moves the entries that stay into a new map: an id that changes also changes its bucket.
@(private = "file")
remap_map :: proc(v: any, info: ^runtime.Map_Info, rm: ^Save_Remapper) {
	m := (^runtime.Raw_Map)(v.data)
	if m.len == 0 {return}
	kept := runtime.Raw_Map{allocator = m.allocator}
	it: int
	for key, value in reflect.iterate_map(v, &it) {
		keep := remap_value(key, rm) && !runtime.map_exists_dynamic(kept, info, uintptr(key.data)) // two old ids can become one
		keep = keep && remap_value(value, rm) && !(reflect.is_dynamic_map(base_info(value)) && reflect.length(value) == 0)
		if !keep {
			free_value(key)
			free_value(value)
			continue
		}
		runtime.__dynamic_map_set_without_hash(&kept, info, key.data, value.data)
	}
	_ = runtime.map_free_dynamic(m^, info)
	m^ = kept
}

@(private = "file")
remap_list :: proc(v: any, elem: ^runtime.Type_Info, rm: ^Save_Remapper) {
	if is_plain(elem) {return}
	list := (^runtime.Raw_Dynamic_Array)(v.data)
	kept := 0
	for i in 0 ..< list.len {
		from := rawptr(uintptr(list.data) + uintptr(i * elem.size))
		if !remap_value({from, elem.id}, rm) {
			free_value({from, elem.id})
			continue
		}
		if kept != i {mem.copy(rawptr(uintptr(list.data) + uintptr(kept * elem.size)), from, elem.size)}
		kept += 1
	}
	list.len = kept
}

// free_value frees what cbor.unmarshal allocated for `v`.
@(private)
free_value :: proc(v: any) {
	it: int
	#partial switch info in base_info(v).variant {
	case ^runtime.Type_Info_String:
		delete((^string)(v.data)^)
	case ^runtime.Type_Info_Struct:
		for field in reflect.struct_fields_zipped(v.id) {
			if is_saved(field.tag) {free_value(reflect.struct_field_value(v, field))}
		}
	case ^runtime.Type_Info_Union:
		if variant := reflect.get_union_variant(v); variant.id != nil {free_value(variant)}
	case ^runtime.Type_Info_Array:
		for elem in each_element(v, &it) {free_value(elem)}
	case ^runtime.Type_Info_Slice:
		for elem in each_element(v, &it) {free_value(elem)}
		free((^runtime.Raw_Slice)(v.data).data)
	case ^runtime.Type_Info_Dynamic_Array:
		for elem in each_element(v, &it) {free_value(elem)}
		list := (^runtime.Raw_Dynamic_Array)(v.data)
		free(list.data, list.allocator)
	case ^runtime.Type_Info_Map:
		for key, value in reflect.iterate_map(v, &it) {
			free_value(key)
			free_value(value)
		}
		_ = runtime.map_free_dynamic((^runtime.Raw_Map)(v.data)^, info.map_info)
	}
}

// is_empty_section: a store with no entries, or a value that is all zero. The file leaves it out.
@(private)
is_empty_section :: proc(v: any) -> bool {
	#partial switch _ in base_info(v).variant {
	case ^runtime.Type_Info_Map, ^runtime.Type_Info_Slice, ^runtime.Type_Info_Dynamic_Array:
		return reflect.length(v) == 0
	}
	return mem.check_zero_ptr(v.data, type_info_of(v.id).size)
}
