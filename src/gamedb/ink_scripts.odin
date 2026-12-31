package gamedb

// Loads the scripts and the fragments of the merged inklib records, as the plugins' VMAD had them.

import "base:runtime"
import "core:log"
import "core:strconv"
import "core:strings"
import "../formats/esm"
import ink "../inklib/bindings"

@(private = "file", rodata)
SCRIPTED_KINDS := [?]string {
	"placement", "actor_base", "weapon", "armor", "consumable", "container", "other_form", "magic_effect", "perk",
	"quest", "dialogue_info", "scene", "ai_package",
}

SCRIPT_INHERITED :: 1 // esm.Script_Attach.status
SCRIPT_REMOVED :: 3
PROP_AUTHORED :: 1 // esm.Script_Prop.status
PROP_REMOVED :: 3

@(private)
fill_scripts :: proc(l: ^Links) {
	drop_all(l.db, &l.db.form_scripts)
	for kind in SCRIPTED_KINDS {
		for r in ink.present(l.state, kind) {
			runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
			form := record_link(l, r)
			if fs, has := read_form_scripts(l, r, form); has {put(l.db, &l.db.form_scripts, form, fs)}
		}
	}
}

@(private = "file")
read_form_scripts :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) -> (fs: esm.Form_Scripts, has: bool) {
	allocator := l.db.allocator
	fs.scripts = read_scripts(l, ink.get(r, "scripts"), allocator)
	fs.frag_file = own_text(l, r, "fragment_file")
	fs.fragments = read_each(l, ink.items(ink.get(r, "fragments")), proc(l: ^Links, v: ^ink.Value) -> (f: esm.Script_Fragment) {
		read_fields(l, v, &f)
		return
	})
	for &f in fs.fragments {
		if f.script == "" {f.script = strings.clone(fs.frag_file, allocator)}
	}
	if ink.record_kind(r) == "quest" {
		aliases := make([dynamic]esm.Alias_Scripts, allocator)
		for a in ink.children(r, "quest_alias") {
			scripts := read_scripts(l, ink.get(a, "scripts"), allocator)
			if len(scripts) > 0 {append(&aliases, esm.Alias_Scripts{{form, int_of(a, "alias_id", i16)}, scripts})}
		}
		shrink(&aliases)
		fs.aliases = aliases[:]
	}
	return fs, len(fs.scripts) > 0 || fs.frag_file != "" || len(fs.fragments) > 0 || len(fs.aliases) > 0
}

// read_scripts reads a list of script_attach. esm.free_form_scripts frees them.
read_scripts :: proc(l: ^Links, list: ^ink.Value, allocator := context.allocator) -> []esm.Script_Attach {
	context.allocator = allocator
	items := ink.items(list)
	if len(items) == 0 {return nil}
	out := make([]esm.Script_Attach, len(items))
	for v, i in items {
		fields := ink.items(ink.get(v, "props"))
		props := make([dynamic]esm.Script_Prop, 0, len(fields))
		for f in fields {append(&props, read_script_prop(l, f) or_continue)}
		shrink(&props)
		out[i] = {name = strings.clone(ink.as_text(ink.get(v, "name"))), props = props[:]}
		switch {
		case bool_of(v, "removed"):   out[i].status = SCRIPT_REMOVED
		case bool_of(v, "inherited"): out[i].status = SCRIPT_INHERITED
		}
	}
	return out
}

// read_script_prop is false for a type that no property has.
@(private = "file")
read_script_prop :: proc(l: ^Links, v: ^ink.Value) -> (p: esm.Script_Prop, ok: bool) {
	name, type := ink.as_text(ink.get(v, "name")), ink.as_text(ink.get(v, "prop_type"))
	p.kind, ok = enum_from_key(esm.Prop_Kind, type)
	if !ok {
		log.warnf("records: script property %s: no type %q", name, type)
		return
	}
	p.name = strings.clone(name)
	p.status = PROP_REMOVED if bool_of(v, "removed") else PROP_AUTHORED
	list := ink.items(ink.get(v, "val_list"))
	switch p.kind {
	case .Object:       p.value = esm.Prop_Object{link_of(l, v, "val_ref"), int_of(v, "val_int", i16, -1)}
	case .String:       p.value = strings.clone(ink.as_text(ink.get(v, "val_text")))
	case .Int:          p.value = int_of(v, "val_int", i32)
	case .Float:        p.value = number_of(v, "val_float")
	case .Bool:         p.value = bool_of(v, "val_bool")
	case .Object_Array: p.value = read_list(l, list, read_object_item)
	case .String_Array: p.value = read_list(l, list, proc(l: ^Links, text: string) -> string {return strings.clone(text)})
	case .Int_Array:    p.value = read_list(l, list, proc(l: ^Links, text: string) -> i32 {return i32(strconv.parse_int(text, 10) or_else 0)})
	case .Float_Array:  p.value = read_list(l, list, proc(l: ^Links, text: string) -> f32 {return strconv.parse_f32(text) or_else 0})
	case .Bool_Array:   p.value = read_list(l, list, proc(l: ^Links, text: string) -> bool {return text == "true"})
	}
	return
}

@(private = "file")
read_list :: proc(l: ^Links, list: []^ink.Value, read: proc(l: ^Links, text: string) -> $T) -> []T {
	out := make([]T, len(list))
	for v, i in list {out[i] = read(l, ink.as_text(v))}
	return out
}

// read_object_item reads an object in a list: an id, or "<quest>#<alias>".
@(private = "file")
read_object_item :: proc(l: ^Links, text: string) -> esm.Prop_Object {
	if at := strings.last_index_byte(text, '#'); at >= 0 {
		if alias, ok := strconv.parse_int(text[at + 1:], 10); ok {return {link_id(l, text[:at]), i16(alias)}}
	}
	return {link_id(l, text), -1}
}
