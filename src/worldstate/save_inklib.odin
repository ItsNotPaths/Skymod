package worldstate

// The inklib side of a save's identity bridge: the active mods, and the record behind each Lua form.
// A Lua form is a hash, so only the saved (kind, id) can follow a rename or show that a record is gone.

import "core:encoding/json"
import "core:log"
import "core:strings"
import "../formid"
import ink "../inklib/bindings"

Saved_Ink_Mod :: struct {
	name:  string,
	about: string, // its "about" JSON, "" for none
}

Saved_Ink_Form :: struct {
	form_id:       Form_ID,
	mod, kind, id: string, // mod = the one that defines the record
}

// Missing_Mod is a mod that a loaded save used and this install does not have.
Missing_Mod :: struct {
	name:      string, // a plugin's file name, or an inklib mod's name
	uuid:      string, // "" for an inklib mod
	is_inklib: bool,
}

// Mod_About is what a save reads from a mod's "about". A record key is "kind:old_id".
@(private = "file")
Mod_About :: struct {
	plugin:          string, // the plugin an imported mod came from
	renamed_records: map[string]string, // key -> the new id
	retired_records: []string,
}

@(private = "file")
read_about :: proc(mod: Saved_Ink_Mod) -> (about: Mod_About) {
	if mod.about == "" {return}
	if err := json.unmarshal_string(mod.about, &about, allocator = context.temp_allocator); err != nil {
		log.warnf("save: cannot read the \"about\" of %s: %v", mod.name, err)
		return {}
	}
	return
}

// ink_mods is the loaded mods in load order. The strings are views into `state`.
@(private)
ink_mods :: proc(state: ^ink.State) -> []Saved_Ink_Mod {
	count: u32
	ink.mod_count(state, &count)
	out := make([]Saved_Ink_Mod, count, context.temp_allocator)
	for &saved, i in out {
		mod: ^ink.Mod
		if ink.mod_at(state, u32(i), &mod) != .Done {continue}
		saved.name = ink.mod_name(mod)
		ink.about(mod, &saved.about)
	}
	return out
}

// index_lua_forms maps every native inklib record's Lua Form_ID to its (mod, kind, id).
@(private)
index_lua_forms :: proc(content: ^Content_DB) {
	clear(&content.lua_forms)
	content.lua_forms_state = content.records
	if content.records == nil {return}
	kinds: u32
	ink.kind_count(content.records, &kinds)
	for k in 0 ..< kinds {
		kind: string
		if ink.kind_at(content.records, k, &kind) != .Done {continue}
		count: u32
		ink.record_count(content.records, kind, &count)
		for i in 0 ..< count {
			r: ^ink.Record
			if ink.record_at(content.records, kind, i, &r) != .Done || ink.record_status(r) != .Present {continue}
			id := ink.record_id(r)
			if id in content.record_forms {continue} // an imported record has a plugin form
			form := formid.lua_form(kind, id)
			content.lua_forms[form] = {form, ink.mod_name(ink.record_source(r)), kind, id}
		}
	}
}

// ink_forms finds the record behind each form of `wanted`. The strings are views into the records.
@(private)
ink_forms :: proc(content: ^Content_DB, wanted: map[Form_ID]bool) -> []Saved_Ink_Form {
	if content.records == nil || len(wanted) == 0 {return nil}
	if content.lua_forms_state != content.records {index_lua_forms(content)}
	out := make([dynamic]Saved_Ink_Form, 0, len(wanted), context.temp_allocator)
	for form in wanted {
		if saved, ok := content.lua_forms[form]; ok {append(&out, saved)}
	}
	return out[:]
}

// ink_remap gives each saved form the form its record has now, 0 when the record is gone. It is empty
// without records, so every form then passes through.
@(private)
ink_remap :: proc(state: ^ink.State, saved: []Saved_Ink_Form) -> map[Form_ID]Form_ID {
	if state == nil || len(saved) == 0 {return nil}
	out := make(map[Form_ID]Form_ID, len(saved), context.temp_allocator)
	renamed := make(map[string]string, context.temp_allocator)
	retired := make(map[string]bool, context.temp_allocator)
	for mod in ink_mods(state) {
		about := read_about(mod)
		for key, id in about.renamed_records {renamed[key] = id}
		for key in about.retired_records {retired[key] = true}
	}
	for f in saved {
		id, live := current_id(state, f, renamed, retired)
		out[f.form_id] = formid.lua_form(f.kind, id) if live else 0
	}
	return out
}

// current_id follows the renames of a saved record; ok=false when it is retired, cyclic, or missing.
@(private = "file")
current_id :: proc(state: ^ink.State, saved: Saved_Ink_Form, renamed: map[string]string, retired: map[string]bool) -> (id: string, ok: bool) {
	id = saved.id
	for _ in 0 ..= len(renamed) {
		key := strings.concatenate({saved.kind, ":", id}, context.temp_allocator)
		if key in retired {return id, false}
		next, moved := renamed[key]
		if !moved {
			r: ^ink.Record
			return id, ink.find(state, saved.kind, id, &r) == .Done && ink.record_status(r) == .Present
		}
		id = next
	}
	log.warnf("save: rename cycle for %s:%s", saved.kind, saved.id)
	return id, false
}

// add_missing_ink_mods appends the saved mods that are not loaded. An imported mod whose plugin is already
// in `missing` stays out: it is the same mod to the player.
@(private)
add_missing_ink_mods :: proc(missing: ^[dynamic]Missing_Mod, state: ^ink.State, saved: []Saved_Ink_Mod) {
	if state == nil {return}
	loaded := make(map[string]bool, context.temp_allocator)
	for mod in ink_mods(state) {loaded[mod.name] = true}
	next: for mod in saved {
		if mod.name in loaded {continue}
		if plugin := read_about(mod).plugin; plugin != "" {
			for known in missing {
				if !known.is_inklib && strings.equal_fold(known.name, plugin) {continue next}
			}
		}
		append(missing, Missing_Mod{name = mod.name, is_inklib = true})
	}
}
