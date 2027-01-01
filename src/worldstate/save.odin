package worldstate

// `.skysave` serialization (mydocs/saves.md §4.2). Each field of Save_State is a named section of CBOR, so
// a field declares how it saves, loads and remaps by its type and its tags alone (save_reflect.odin). The
// indexes are not in the file: rebuild_indexes makes them after a load. Container:
//
//   "SKYSAVE\0"            8  magic
//   u32 format_version
//   u32 manifest_len ; manifest_cbor ; u32 manifest_crc
//   u32 section_count
//   per section: u16 name_len ; name ; u64 offset ; u32 raw_len ; u32 comp_len ; u32 crc32
//   the payloads
//
// An offset counts from the start of the file; a CRC is of the payload as stored. An empty store has no
// section. The names that start with "_" are the identity bridge, not fields.

// (hole save-compression :tags save :sev gap) CBOR is stored raw — Odin core ships no zstd, so a save is several times larger than it needs to be. The framing is already compression-ready.

import "base:runtime"
import "core:encoding/cbor"
import "core:hash"
import "core:log"
import "core:os"
import "core:reflect"
import "core:slice"
import "core:strings"
import "../actorstate"
import "../formid"
import "../gamedb"

MAGIC :: "SKYSAVE\x00"
FORMAT_VERSION :: u32(4)

SECTION_FORM_TABLE :: "_form_table" // []Saved_Slot
SECTION_INKLIB_MODS :: "_inklib_mods" // []Saved_Ink_Mod, in load order
SECTION_INKLIB_FORMS :: "_inklib_forms" // []Saved_Ink_Form

// Form_Bridge decouples the save from the packages that know this install's forms (§4.4): `identify` names a
// stable slot, `resolve` finds the slot that a saved identity has here, and `exists` is false for a form that
// a mod update removed. A nil hook skips its step; a nil bridge means the same install.
Form_Bridge :: struct {
	user:     rawptr,
	identify: proc(user: rawptr, slot: u32) -> (uuid: string, filename: string, ok: bool),
	resolve:  proc(user: rawptr, uuid: string, filename: string) -> (slot: u32, ok: bool),
	exists:   proc(user: rawptr, fid: Form_ID) -> bool,
}

// Save_Manifest is the small header the load menu reads without the sections. It owns no memory; the
// menu gets the location's name from game_cell.
Save_Manifest :: struct {
	schema_version: u32,
	save_number:    u32,
	created_unix:   i64, // wall-clock nanoseconds at save (display/sort only)
	game_cell:      Form_ID, // cell under the player: an interior or an exterior grid cell (0 = none)
	delta_count:    u32, // number of ref deltas (load-menu summary)
}

Section_Info :: struct {
	name:                      string,
	offset:                    u64,
	raw_len, comp_len, crc32: u32,
}

// Saved_Slot names the mod behind a stable slot that the save's forms use.
Saved_Slot :: struct {
	slot:     u32,
	uuid:     string,
	filename: string,
}

// Saved_Equip is one worn item. Its slots go by name, so a change of gamedb.Slot keeps worn gear right.
Saved_Equip :: struct {
	actor, item: Form_ID,
	slots:       []string,
	kept:        bool,
	outfit:      bool,
	sleep:       bool,
	unit:        Form_ID `save:"zero_missing"`,
}

// ── save ─────────────────────────────────────────────────────────────────────

@(private = "file")
Section :: struct {
	name:    string,
	payload: []u8,
}

// save_to_file writes Save_State to `path`. The caller sets the manifest's save_number, created_unix and
// game_cell. false on a marshal or write failure.
save_to_file :: proc(ws: ^World_State, path: string, m: Save_Manifest, bridge: ^Form_Bridge = nil) -> bool {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	man := m
	man.schema_version = FORMAT_VERSION
	man.delta_count = u32(len(ws.ref_deltas))

	sections := make([dynamic]Section, context.temp_allocator)
	refs := Form_Refs {
		slots     = make(map[u32]bool, context.temp_allocator),
		lua_forms = make(map[Form_ID]bool, context.temp_allocator),
	}
	for field in reflect.struct_fields_zipped(Save_State) {
		if !is_saved(field.tag) {continue}
		value := section_value(&ws.save, field)
		collect_form_refs(value, &refs)
		add_section(&sections, field.name, value) or_return
	}
	if bridge != nil && bridge.identify != nil {add_section(&sections, SECTION_FORM_TABLE, build_bridge(refs.slots, bridge)) or_return}
	if ws.content.records != nil {
		add_section(&sections, SECTION_INKLIB_MODS, ink_mods(ws.content.records)) or_return
		add_section(&sections, SECTION_INKLIB_FORMS, ink_forms(&ws.content, refs.lua_forms)) or_return
	}
	file := pack_file(man, sections[:]) or_return
	return os.write_entire_file(path, file) == nil
}

// section_value is what a field saves: itself, but for two stores that save a stabler view.
@(private = "file")
section_value :: proc(s: ^Save_State, field: reflect.Struct_Field) -> any {
	switch field.name {
	case "states":    return {new_clone(actorstate.saved(&s.states), context.temp_allocator), typeid_of([]actorstate.Saved)}
	case "equipment": return {new_clone(saved_equipment(s), context.temp_allocator), typeid_of([]Saved_Equip)}
	}
	return reflect.struct_field_value({s, typeid_of(Save_State)}, field)
}

@(private = "file")
saved_equipment :: proc(s: ^Save_State) -> []Saved_Equip {
	out := make([dynamic]Saved_Equip, 0, len(s.equipment), context.temp_allocator)
	for actor, eq in s.equipment {
		if len(eq.worn) == 0 {
			append(&out, Saved_Equip{actor = actor})
			continue
		}
		for w in eq.worn {
			names := make([dynamic]string, context.temp_allocator)
			for slot in w.slots {append(&names, reflect.enum_string(slot))}
			append(&out, Saved_Equip{actor, w.item, names[:], w.kept, w.outfit, w.sleep, w.unit})
		}
	}
	return out[:]
}

@(private = "file")
add_section :: proc(sections: ^[dynamic]Section, name: string, value: any) -> bool {
	if is_empty_section(value) {return true}
	payload, err := cbor.marshal(value, allocator = context.temp_allocator)
	if err != nil {return false}
	append(sections, Section{name, payload})
	return true
}

@(private = "file")
pack_file :: proc(man: Save_Manifest, sections: []Section) -> (file: []u8, ok: bool) {
	man_bytes, err := cbor.marshal(man, allocator = context.temp_allocator)
	if err != nil {return}
	buf := make([dynamic]u8, context.temp_allocator)
	append(&buf, MAGIC)
	put_int(&buf, FORMAT_VERSION)
	put_int(&buf, u32(len(man_bytes)))
	append(&buf, ..man_bytes)
	put_int(&buf, hash.crc32(man_bytes))
	put_int(&buf, u32(len(sections)))

	offset := len(buf)
	for s in sections {offset += size_of(u16) + len(s.name) + size_of(u64) + 3 * size_of(u32)}
	for s in sections {
		put_int(&buf, u16(len(s.name)))
		append(&buf, s.name)
		put_int(&buf, u64(offset))
		put_int(&buf, u32(len(s.payload))) // raw_len
		put_int(&buf, u32(len(s.payload))) // comp_len
		put_int(&buf, hash.crc32(s.payload))
		offset += len(s.payload)
	}
	for s in sections {append(&buf, ..s.payload)}
	return buf[:], true
}

// ── identity bridge ──────────────────────────────────────────────────────────

@(private)
Form_Refs :: struct {
	slots:     map[u32]bool,
	lua_forms: map[Form_ID]bool,
}

@(private)
Save_Remapper :: struct {
	bridge:    ^Form_Bridge,
	has_slots: bool, // the save names its slots, and the bridge can resolve them
	slots:     map[u32]u32,
	lua_forms: map[Form_ID]Form_ID, // 0 = its record is gone
}

// is_engine_form: the form is the same in every install.
@(private = "file")
is_engine_form :: proc(fid: Form_ID) -> bool {
	switch u32(fid >> 32) {
	case formid.CREATED_SLOT, formid.EFFECT_SLOT, formid.SCRIPT_FACTION_SLOT: return true
	}
	return fid == 0 || fid == formid.START_CHARACTER || fid == formid.PLAYER
}

@(private)
add_slot :: proc(seen: ^Form_Refs, fid: Form_ID) {
	if is_engine_form(fid) {return}
	if formid.is_lua_form(fid) {
		seen.lua_forms[fid] = true
		return
	}
	quest, _, is_alias := formid.alias_key(fid)
	seen.slots[u32((quest if is_alias else fid) >> 32)] = true
}

@(private = "file")
build_bridge :: proc(slots: map[u32]bool, bridge: ^Form_Bridge) -> []Saved_Slot {
	out := make([dynamic]Saved_Slot, 0, len(slots), context.temp_allocator)
	for slot in slots {
		if uuid, filename, ok := bridge.identify(bridge.user, slot); ok {append(&out, Saved_Slot{slot, uuid, filename})}
	}
	return out[:]
}

// remap_form is a saved form's id here; 0 and false when its mod or its record is gone.
@(private)
remap_form :: proc(rm: ^Save_Remapper, fid: Form_ID) -> (Form_ID, bool) {
	if is_engine_form(fid) {return fid, true}
	if formid.is_lua_form(fid) {
		now, known := rm.lua_forms[fid]
		return (now if known else fid), !known || now != 0
	}
	quest, id, is_alias := formid.alias_key(fid)
	target := quest if is_alias else fid
	if rm.has_slots {
		slot, ok := rm.slots[u32(target >> 32)]
		if !ok {return 0, false}
		target = Form_ID(slot) << 32 | (target & 0xFFFF_FFFF)
	}
	if b := rm.bridge; b != nil && b.exists != nil && !b.exists(b.user, target) {return 0, false}
	if is_alias {return formid.alias_handle(target, id)}
	return target, true
}

@(private = "file")
open_remapper :: proc(f: ^Save_File, content: ^Content_DB, bridge: ^Form_Bridge) -> (rm: Save_Remapper, missing: [dynamic]Missing_Mod, ok: bool) {
	slots: []Saved_Slot
	ink_mods: []Saved_Ink_Mod
	ink_forms: []Saved_Ink_Form
	decode_temp(f, SECTION_FORM_TABLE, &slots) or_return
	decode_temp(f, SECTION_INKLIB_MODS, &ink_mods) or_return
	decode_temp(f, SECTION_INKLIB_FORMS, &ink_forms) or_return

	missing = make([dynamic]Missing_Mod, context.temp_allocator)
	rm = {
		bridge    = bridge,
		has_slots = bridge != nil && bridge.resolve != nil && len(slots) > 0,
		slots     = make(map[u32]u32, context.temp_allocator),
		lua_forms = ink_remap(content.records, ink_forms),
	}
	if rm.has_slots {
		for s in slots {
			if now, found := bridge.resolve(bridge.user, s.uuid, s.filename); found {
				rm.slots[s.slot] = now
			} else {
				append(&missing, Missing_Mod{name = s.filename, uuid = s.uuid})
			}
		}
	}
	add_missing_ink_mods(&missing, content.records, ink_mods)
	return rm, missing, true
}

// ── load ─────────────────────────────────────────────────────────────────────

// read_manifest reads the header only, for the load menu. ok=false on a missing or corrupt file.
read_manifest :: proc(path: string, allocator := context.allocator) -> (m: Save_Manifest, ok: bool) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	_, man_bytes := open_header(path) or_return
	ok = cbor.unmarshal(man_bytes, &m, allocator = allocator) == nil
	return
}

// list_sections is the section table. The names are the caller's too, so a temp allocator is simplest.
list_sections :: proc(path: string, allocator := context.allocator) -> ([]Section_Info, bool) {
	f, ok := open_save(path)
	if !ok {return nil, false}
	out := slice.clone(f.sections, allocator)
	for &s in out {s.name = strings.clone(s.name, allocator)}
	return out, true
}

// read_section is the CBOR of one section; no other section is checked. false when the file has none.
read_section :: proc(path: string, name: string, allocator := context.allocator) -> ([]u8, bool) {
	f, ok := open_save(path)
	if !ok {return nil, false}
	payload, intact := section_payload(&f, name)
	if !intact || payload == nil {return nil, false}
	return slice.clone(payload, allocator), true
}

// load_from_file replaces Save_State with the save at `path`: it becomes this save, not a merge. The caches
// of the old game go; the content stays. On a missing or corrupt file nothing changes.
load_from_file :: proc(ws: ^World_State, path: string, bridge: ^Form_Bridge = nil) -> (m: Save_Manifest, ok: bool) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	f := open_save(path) or_return
	if cbor.unmarshal(f.manifest, &m, allocator = context.temp_allocator) != nil {return {}, false}
	// (hole save-modset-report :tags (save mods ui) :sev gap) a missing mod's data drops silently; ws.missing_mods lists the plugins and inklib mods a load did not find, but no UI shows it to the player.
	rm, missing := open_remapper(&f, &ws.content, bridge) or_return

	loaded: Save_State
	init_save(&loaded)
	if !load_fields(&loaded, &f, &rm) {
		destroy_save(&loaded)
		return {}, false
	}
	destroy_save(&ws.save)
	ws.save = loaded
	clear_sim_caches(&ws.sim)
	for mod in missing {append(&ws.missing_mods, Missing_Mod{strings.clone(mod.name), strings.clone(mod.uuid), mod.is_inklib})}
	rebuild_indexes(ws)
	return m, true
}

@(private = "file")
load_fields :: proc(s: ^Save_State, f: ^Save_File, rm: ^Save_Remapper) -> bool {
	warn_unknown_sections(f)
	for field in reflect.struct_fields_zipped(Save_State) {
		if !is_saved(field.tag) {continue}
		switch field.name {
		case "states":
			load_states(s, f, rm) or_return
		case "equipment":
			load_equipment(s, f, rm) or_return
		case:
			payload := section_payload(f, field.name) or_return
			if payload == nil {continue}
			value := reflect.struct_field_value({s, typeid_of(Save_State)}, field)
			decode(payload, value) or_return
			remap_value(value, rm, has_save_flag(field.tag, "zero_missing"))
		}
	}
	return true
}

@(private = "file")
load_states :: proc(s: ^Save_State, f: ^Save_File, rm: ^Save_Remapper) -> bool {
	saved: []actorstate.Saved
	decode_temp(f, "states", &saved) or_return
	for &entry in saved {
		if remap_value({&entry, typeid_of(actorstate.Saved)}, rm) {actorstate.restore(&s.states, entry)}
	}
	return true
}

// load_equipment keeps an actor whose items are all gone: it wears nothing, and does not dress again.
@(private = "file")
load_equipment :: proc(s: ^Save_State, f: ^Save_File, rm: ^Save_Remapper) -> bool {
	saved: []Saved_Equip
	decode_temp(f, "equipment", &saved) or_return
	for e in saved {
		actor := remap_form(rm, e.actor) or_continue
		if actor not_in s.equipment {s.equipment[actor] = {}}
		if e.item == 0 {continue}
		item := remap_form(rm, e.item) or_continue
		slots: gamedb.Slots
		for name in e.slots {
			if slot, known := reflect.enum_from_name(gamedb.Slot, name); known {slots += {slot}}
		}
		unit := Form_ID(0)
		if e.unit != 0 {
			if u, uok := remap_form(rm, e.unit); uok {unit = u}
		}
		if slots != {} {append(&(&s.equipment[actor]).worn, Worn{item, slots, e.kept, e.outfit, e.sleep, unit})}
	}
	return true
}

@(private = "file")
warn_unknown_sections :: proc(f: ^Save_File) {
	for s in f.sections {
		switch s.name {
		case SECTION_FORM_TABLE, SECTION_INKLIB_MODS, SECTION_INKLIB_FORMS: continue
		}
		field := reflect.struct_field_by_name(Save_State, s.name)
		if field.type == nil || !is_saved(field.tag) {log.warnf("save: skipped the unknown section %q", s.name)}
	}
}

// rebuild_indexes makes what the file leaves out, and drops what a load left without an owner.
@(private = "file")
rebuild_indexes :: proc(ws: ^World_State) {
	if ws.player == 0 {ws.player = formid.START_CHARACTER}
	ws.next_created = max(ws.next_created, formid.CREATED_FORM_BASE)
	for form, d in ws.ref_deltas {add_to_index(&ws.by_cell, d.cell, form)}
	for form, c in ws.created {add_to_index(&ws.created_by_cell, c.cell, form)}
	for id, u in ws.units {if u.holder != 0 {add_to_index(&ws.units_of, u.holder, id)}}
	for alias, form in ws.aliases {add_to_index(&ws.alias_holders, form, alias)}
	for h, e in ws.effects {index_effect(ws, h, e.target)}

	gone := make([dynamic]Form_ID, context.temp_allocator)
	for h, fields in ws.effect_states {if h not_in ws.effects || len(fields) == 0 {append(&gone, h)}}
	for h in gone {drop_effect_state(ws, h)}
	clear(&gone)
	for container, filters in ws.item_filters {if len(filters) == 0 {append(&gone, container)}} // an empty list lets nothing pass
	for container in gone {remove_item_filters(ws, container)}

	rekey_visuals(ws)
	split_pending_avs(ws)
}

// rekey_visuals gives each visual a handle that this session has not used.
@(private = "file")
rekey_visuals :: proc(ws: ^World_State) {
	loaded := ws.visuals
	defer delete(loaded)
	ws.visuals = make(map[u32]Visual)
	for _, v in loaded {
		ws.next_visual += 1
		ws.visuals[ws.next_visual] = v
	}
}

// split_pending_avs moves the values of mod actor values to pending_avs, until OnGameLoaded creates their
// names. An engine value takes its canonical name.
@(private = "file")
split_pending_avs :: proc(ws: ^World_State) {
	empty := make([dynamic]Form_ID, context.temp_allocator)
	for actor, &vals in ws.actor_values {
		names, _ := slice.map_keys(vals, context.temp_allocator)
		for name in names {
			canonical, is_engine := gamedb.actor_value_name(name)
			if is_engine && canonical == name {continue}
			_, value := delete_key(&vals, name)
			if is_engine {
				av_upsert(ws, actor, canonical)^ = value
				delete(name)
			} else {
				append(&ws.pending_avs, Pending_AV{actor, name, value})
			}
		}
		if len(vals) == 0 {append(&empty, actor)}
	}
	for actor in empty {
		delete(ws.actor_values[actor])
		delete_key(&ws.actor_values, actor)
	}
}

// ── container ────────────────────────────────────────────────────────────────

// Save_File is an open save, in temp memory.
@(private = "file")
Save_File :: struct {
	data:     []u8,
	manifest: []u8,
	sections: []Section_Info, // the names are views into data
}

@(private = "file")
Reader :: struct {
	data: []u8,
	pos:  int,
}

@(private = "file")
open_header :: proc(path: string) -> (r: Reader, manifest: []u8, ok: bool) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {return}
	r.data = data
	magic := take(&r, len(MAGIC)) or_return
	version := take_int(&r, u32) or_return
	if string(magic) != MAGIC || version != FORMAT_VERSION {return}
	size := take_int(&r, u32) or_return
	manifest = take(&r, int(size)) or_return
	crc := take_int(&r, u32) or_return
	return r, manifest, hash.crc32(manifest) == crc
}

@(private = "file")
open_save :: proc(path: string) -> (f: Save_File, ok: bool) {
	r, manifest := open_header(path) or_return
	count := take_int(&r, u32) or_return
	sections := make([dynamic]Section_Info, context.temp_allocator)
	seen := make(map[string]bool, context.temp_allocator)
	for _ in 0 ..< count {
		size := take_int(&r, u16) or_return
		s: Section_Info
		s.name = string(take(&r, int(size)) or_return)
		if s.name in seen {return}
		seen[s.name] = true
		s.offset = take_int(&r, u64) or_return
		s.raw_len = take_int(&r, u32) or_return
		s.comp_len = take_int(&r, u32) or_return
		s.crc32 = take_int(&r, u32) or_return
		append(&sections, s)
	}
	return {r.data, manifest, sections[:]}, true
}

// section_payload is a section's checked bytes: nil and true when the file has no such section.
@(private = "file")
section_payload :: proc(f: ^Save_File, name: string) -> (payload: []u8, intact: bool) {
	for s in f.sections {
		if s.name != name {continue}
		size := u64(len(f.data))
		if s.comp_len != s.raw_len || s.offset > size || u64(s.comp_len) > size - s.offset {return nil, false}
		payload = f.data[s.offset:][:s.comp_len]
		return payload, len(payload) > 0 && hash.crc32(payload) == s.crc32
	}
	return nil, true
}

// decode unmarshals into `value`, whose type only its type info knows: cbor.unmarshal needs a typed pointer.
@(private = "file")
decode :: proc(payload: []u8, value: any) -> bool {
	sr: strings.Reader
	d := cbor.Decoder{cbor.DEFAULT_MAX_PRE_ALLOC, {}, strings.to_reader(&sr, string(payload))}
	header, err := cbor._decode_header(d.reader)
	return err == nil && cbor._unmarshal_value(d, value, header, 0) == nil && strings.reader_length(&sr) == 0
}

// decode_temp reads a section into temp memory; `out` stays empty when the file has none.
@(private = "file")
decode_temp :: proc(f: ^Save_File, name: string, out: ^$T) -> bool {
	payload := section_payload(f, name) or_return
	return payload == nil || cbor.unmarshal(payload, out, allocator = context.temp_allocator) == nil
}

@(private = "file")
put_int :: proc(buf: ^[dynamic]u8, v: $T) {
	for i in 0 ..< uint(size_of(T)) {append(buf, u8(v >> (8 * i)))}
}

@(private = "file")
take :: proc(r: ^Reader, n: int) -> (bytes: []u8, ok: bool) {
	if n < 0 || n > len(r.data) - r.pos {return}
	defer r.pos += n
	return r.data[r.pos:][:n], true
}

@(private = "file")
take_int :: proc(r: ^Reader, $T: typeid) -> (v: T, ok: bool) {
	for b, i in take(r, size_of(T)) or_return {v |= T(b) << uint(8 * i)}
	return v, true
}
