package unit_tests

// What the sections of a save promise: every saved field is there under its name, a form whose mod or record
// is gone leaves no old id behind, and what a load drops it also frees.

import "base:runtime"
import "core:encoding/cbor"
import "core:hash"
import "core:mem"
import "core:os"
import "core:reflect"
import "core:strings"
import "core:testing"
import "../../src/actorstate"
import "../../src/formid"
import "../../src/gamedb"
import "../../src/records"
import ws "../../src/worldstate"

@(private = "file") HERE :: u32(0x10) // the mod's slot when it saves
@(private = "file") MOVED :: u32(0x20) // its slot on the other install
@(private = "file") MISSING :: u32(0x30) // a mod the other install lacks
@(private = "file") REMOVED :: ws.Form_ID(0xDEAD) // the local id of a record that a mod update removed

@(private = "file")
fid :: proc(slot: u32, local: ws.Form_ID) -> ws.Form_ID {return ws.Form_ID(slot) << 32 | local}

@(private = "file")
identify :: proc(user: rawptr, slot: u32) -> (uuid, filename: string, ok: bool) {
	switch slot {
	case HERE:    return "uuid-cool", "Cool.esp", true
	case MISSING: return "uuid-gone", "Missing.esp", true
	}
	return
}

@(private = "file")
resolve :: proc(user: rawptr, uuid, filename: string) -> (slot: u32, ok: bool) {return MOVED, uuid == "uuid-cool"}

@(private = "file")
exists :: proc(user: rawptr, form: ws.Form_ID) -> bool {return form & 0xFFFF_FFFF != REMOVED}

// reload saves `src` and loads the file into `dst`, which must not have been made yet.
@(private = "file")
reload :: proc(t: ^testing.T, src, dst: ^ws.World_State, path: string, saving, loading: ^ws.Form_Bridge, loc := #caller_location) {
	testing.expect(t, ws.save_to_file(src, path, {save_number = 1}, saving), "save", loc = loc)
	ws.init(dst)
	_, ok := ws.load_from_file(dst, path, loading)
	testing.expect(t, ok, "load", loc = loc)
}

// tracked runs `body` and expects every allocation it made to be freed once.
@(private = "file")
tracked :: proc(t: ^testing.T, body: proc(t: ^testing.T), loc := #caller_location) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	track.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array
	{
		context.allocator = mem.tracking_allocator(&track)
		body(t)
	}
	for _, leak in track.allocation_map {testing.expectf(t, false, "%v leaked %v bytes", leak.location, leak.size, loc = loc)}
	testing.expect_value(t, len(track.bad_free_array), 0, loc)
}

// ── schema ───────────────────────────────────────────────────────────────────

// can_save: CBOR holds the type, and the walkers know how to remap and free it.
@(private = "file")
can_save :: proc(ti: ^runtime.Type_Info, seen: ^map[typeid]bool) -> bool {
	if ti.id in seen {return true}
	seen[ti.id] = true
	#partial switch info in runtime.type_info_base(ti).variant {
	case ^runtime.Type_Info_Integer, ^runtime.Type_Info_Float, ^runtime.Type_Info_Boolean, ^runtime.Type_Info_Enum,
	     ^runtime.Type_Info_Bit_Set, ^runtime.Type_Info_Matrix:
		return true
	case ^runtime.Type_Info_String:        return !info.is_cstring
	case ^runtime.Type_Info_Array:         return can_save(info.elem, seen)
	case ^runtime.Type_Info_Slice:         return can_save(info.elem, seen)
	case ^runtime.Type_Info_Dynamic_Array: return can_save(info.elem, seen)
	case ^runtime.Type_Info_Map:           return can_save(info.key, seen) && can_save(info.value, seen)
	case ^runtime.Type_Info_Union:
		for variant in info.variants {if !can_save(variant, seen) {return false}}
		return true
	case ^runtime.Type_Info_Struct:
		for field in reflect.struct_fields_zipped(ti.id) {
			if reflect.struct_tag_get(field.tag, "save") == "-" {return false}
			if reflect.struct_tag_get(field.tag, "cbor") != "-" && !can_save(field.type, seen) {return false}
		}
		return true
	}
	return false
}

@(test)
test_save_schema :: proc(t: ^testing.T) {
	path := "/tmp/skymod_save_schema.skysave"
	defer os.remove(path)
	s: ws.World_State
	ws.init(&s)
	defer ws.destroy(&s)
	// One entry in each index, so that only its tag keeps it out of the file.
	ws.set_disabled(&s, 0x10, 0x20, true)
	unit := ws.create_ref(&s, 0x11, 0x20, {}, {}, 1)
	db := gamedb.build(nil)
	defer gamedb.destroy(&db)
	ws.add_unit(&s, &db, unit, {base = 0x11, holder = 0x12})
	alias, _ := formid.alias_handle(0x13, 1)
	ws.fill_alias(&s, alias, 0x12)
	ws.start_effect(&s, {effect = 0x14, target = 0x12})
	append(&s.pending_avs, ws.Pending_AV{actor = 0x12})
	defer clear(&s.pending_avs)
	append(&s.missing_mods, ws.Missing_Mod{})
	testing.expect(t, ws.save_to_file(&s, path, {}), "save")

	listed, ok := ws.list_sections(path, context.temp_allocator)
	testing.expect(t, ok, "list")
	derived := 0
	seen := make(map[typeid]bool, context.temp_allocator)
	for field in reflect.struct_fields_zipped(ws.Save_State) {
		if reflect.struct_tag_get(field.tag, "save") == "-" {
			derived += 1
			testing.expectf(t, reflect.length(reflect.struct_field_value({&s.save, typeid_of(ws.Save_State)}, field)) > 0, "%s is empty here", field.name)
			for section in listed {testing.expectf(t, section.name != field.name, "%s is in the file", field.name)}
		} else if field.type.id != actorstate.Model { // it saves actorstate.Saved
			testing.expectf(t, can_save(field.type, &seen), "%s has a type a save cannot hold", field.name)
		}
	}
	testing.expect_value(t, derived, 7)
}

// ── container ────────────────────────────────────────────────────────────────

@(private = "file")
Section :: struct {
	name:    string,
	payload: []u8,
}

// write_save packs a v4 file by hand, from the format's description.
@(private = "file")
write_save :: proc(t: ^testing.T, path: string, sections: []Section) {
	put :: proc(out: ^[dynamic]u8, v: $T) {
		bytes := transmute([size_of(T)]u8)v
		append(out, ..bytes[:])
	}
	manifest, err := cbor.marshal(ws.Save_Manifest{save_number = 1}, allocator = context.temp_allocator)
	testing.expect(t, err == nil, "encode")
	out := make([dynamic]u8, context.temp_allocator)
	append(&out, "SKYSAVE\x00")
	put(&out, u32le(4))
	put(&out, u32le(len(manifest)))
	append(&out, ..manifest)
	put(&out, u32le(hash.crc32(manifest)))
	put(&out, u32le(len(sections)))
	offset := len(out)
	for s in sections {offset += 2 + len(s.name) + 8 + 4 + 4 + 4}
	for s in sections {
		put(&out, u16le(len(s.name)))
		append(&out, s.name)
		put(&out, u64le(offset))
		put(&out, u32le(len(s.payload)))
		put(&out, u32le(len(s.payload)))
		put(&out, u32le(hash.crc32(s.payload)))
		offset += len(s.payload)
	}
	for s in sections {append(&out, ..s.payload)}
	testing.expect(t, os.write_entire_file(path, out[:]) == nil, "write")
}

@(test)
test_save_sections :: proc(t: ^testing.T) {
	tracked(t, proc(t: ^testing.T) {
		path := "/tmp/skymod_save_sections.skysave"
		defer os.remove(path)
		s: ws.World_State
		ws.init(&s)
		defer ws.destroy(&s)
		ws.set_global(&s, 0x100, 42)
		ws.set_display_name(&s, 0x200, "Bob")
		testing.expect(t, ws.save_to_file(&s, path, {save_number = 1}), "save")

		listed, ok := ws.list_sections(path, context.temp_allocator)
		testing.expect(t, ok, "list")
		names := make(map[string]ws.Section_Info, context.temp_allocator)
		for section in listed {names[section.name] = section}
		testing.expect(t, "globals" in names && "display_names" in names, "a store with entries has a section")
		testing.expect(t, "quests" not_in names && "weather" not_in names && "camera" not_in names, "an empty one has none")

		read_globals :: proc(t: ^testing.T, path: string) -> (globals: map[ws.Form_ID]f32) {
			payload, found := ws.read_section(path, "globals", context.temp_allocator)
			testing.expect(t, found && cbor.unmarshal(payload, &globals, allocator = context.temp_allocator) == nil, "decode one section alone")
			return
		}
		testing.expect_value(t, read_globals(t, path)[0x100], 42)
		_, found := ws.read_section(path, "quests", context.temp_allocator)
		testing.expect(t, !found, "an absent section")

		// One damaged section: the others still read alone, and a full load changes nothing.
		data, _ := os.read_entire_file(path, context.temp_allocator)
		data[names["display_names"].offset + 1] ~= 0xFF
		testing.expect(t, os.write_entire_file(path, data) == nil, "write")
		testing.expect_value(t, read_globals(t, path)[0x100], 42)
		_, found = ws.read_section(path, "display_names", context.temp_allocator)
		testing.expect(t, !found, "a damaged section")
		ws.set_global(&s, 0x100, 7)
		_, ok = ws.load_from_file(&s, path)
		testing.expect(t, !ok && s.globals[0x100] == 7 && s.display_names[0x200] == "Bob", "a failed load changes nothing")
	})
}

@(test)
test_save_unknown_section :: proc(t: ^testing.T) {
	tracked(t, proc(t: ^testing.T) {
		path := "/tmp/skymod_save_unknown.skysave"
		defer os.remove(path)
		globals := make(map[ws.Form_ID]f32, context.temp_allocator)
		globals[0x100] = 42
		payload, _ := cbor.marshal(globals, allocator = context.temp_allocator)
		write_save(t, path, {{"from_the_future", {0xFF, 0x00, 0x13}}, {"globals", payload}, {"by_cell", payload}})
		s: ws.World_State
		ws.init(&s)
		defer ws.destroy(&s)
		m, ok := ws.load_from_file(&s, path)
		testing.expect(t, ok && m.save_number == 1, "load")
		testing.expect_value(t, s.globals[0x100], 42)
		testing.expect_value(t, len(s.by_cell), 0)
		testing.expect_value(t, s.player, formid.START_CHARACTER)
	})
}

// A file cut short anywhere, or a section that is not what its field holds, must fail and leak nothing.
@(test)
test_save_damaged_file :: proc(t: ^testing.T) {
	tracked(t, proc(t: ^testing.T) {
		path := "/tmp/skymod_save_damaged.skysave"
		defer os.remove(path)
		s: ws.World_State
		ws.init(&s)
		defer ws.destroy(&s)
		fill(&s)
		testing.expect(t, ws.save_to_file(&s, path, {save_number = 1}), "save")
		whole, _ := os.read_entire_file(path, context.temp_allocator)
		for size := 0; size < len(whole); size += 7 {
			testing.expect(t, os.write_entire_file(path, whole[:size]) == nil, "write")
			_, ok := ws.load_from_file(&s, path)
			testing.expectf(t, !ok, "loaded %d of %d bytes", size, len(whole))
		}

		names := make(map[ws.Form_ID]string, context.temp_allocator)
		names[0x1], names[0x2] = "one", "two"
		payload, _ := cbor.marshal(names, allocator = context.temp_allocator)
		with_tail := make([]u8, len(payload) + 1, context.temp_allocator)
		copy(with_tail, payload)
		for bad in ([]Section{{"globals", payload}, {"display_names", payload[:len(payload) - 1]}, {"display_names", with_tail}, {"script_state", payload}}) {
			write_save(t, path, {{"display_names", payload}, bad} if bad.name != "display_names" else {bad})
			_, ok := ws.load_from_file(&s, path)
			testing.expectf(t, !ok, "loaded a bad %s", bad.name)
		}
		write_save(t, path, {{"display_names", payload}, {"display_names", payload}})
		_, dup_ok := ws.load_from_file(&s, path)
		testing.expect(t, !dup_ok, "duplicate section names")
		testing.expect_value(t, s.display_names[fid(HERE, 1)], "Bob")
	})
}

// ── forms that are gone ──────────────────────────────────────────────────────

@(test)
test_save_dead_ids :: proc(t: ^testing.T) {
	tracked(t, proc(t: ^testing.T) {
		path := "/tmp/skymod_save_dead_ids.skysave"
		defer os.remove(path)
		A, B := fid(HERE, 0xA), fid(HERE, 0xB)
		DEAD := fid(MISSING, 0xC)
		src, dst: ws.World_State
		ws.init(&src)
		defer ws.destroy(&src)

		ws.set_disabled(&src, A, DEAD, true)
		ws.set_disabled(&src, B, A, true)
		ws.create_ref(&src, DEAD, A, {}, {}, 1)
		ws.create_ref(&src, A, DEAD, {}, {}, 1)
		whole := ws.create_ref(&src, A, B, {}, {}, 1)
		src.units[A] = {base = B, holder = DEAD}
		src.units[B] = {base = B, holder = A, owner = DEAD}
		src.jailed[A] = {faction = B, cell = DEAD}
		src.jailed[B] = {faction = B, cell = A, until = 9, outfit = DEAD}
		src.factions[A] = make(map[ws.Form_ID]i32)
		(&src.factions[A])[DEAD] = 1
		src.factions[B] = make(map[ws.Form_ID]i32)
		(&src.factions[B])[DEAD] = 1
		(&src.factions[B])[A] = 2
		src.owners[A], src.owners[B] = DEAD, 0
		src.zones[A] = {spell = B, left = 3} // no caster, nothing to follow
		src.zones[B] = {spell = B, caster = DEAD}
		src.visuals[1] = {form = DEAD, ref = A, node = strings.clone("gone")}
		src.visuals[2] = {form = B, ref = A, node = strings.clone("here")}
		ws.register_anim_event(&src, A, DEAD, "Gone")
		ws.register_anim_event(&src, A, B, "Here")

		src.camera = {dist = 5, target = DEAD}
		src.weather = {current = DEAD, outgoing = DEAD, natural = A, override = DEAD, request = DEAD, transition = 0.5}
		src.quest_events[A] = {type = ws.STORY_KILL, keyword = DEAD, location1 = DEAD, location2 = DEAD, ref1 = DEAD, ref2 = B, object = DEAD, form = DEAD, quest = DEAD, value1 = 3}
		actions := make([dynamic]ws.Action_Run)
		append(&actions, ws.Action_Run{index = 4, info = DEAD, speaker = DEAD, pack = DEAD})
		src.scenes[A] = {actions = actions}
		guild, _ := ws.make_faction(&src, "Guild", {flags = 2, jail = DEAD, follower_wait = A, stolen_chest = DEAD, player_chest = DEAD, crime_group = DEAD, jail_outfit = DEAD})
		player_alias, _ := formid.alias_handle(A, 1)
		ws.fill_alias(&src, player_alias, formid.PLAYER)
		ws.set_display_name(&src, A, "first")
		ws.set_display_name(&src, fid(0x11, 0xA), "collide")

		id_collide :: proc(user: rawptr, slot: u32) -> (uuid, filename: string, ok: bool) {
			if slot == 0x11 {return "uuid-dup", "Dup.esp", true}
			return identify(user, slot)
		}
		res_collide :: proc(user: rawptr, uuid, filename: string) -> (slot: u32, ok: bool) {
			if uuid == "uuid-dup" {return MOVED, true}
			return resolve(user, uuid, filename)
		}
		saving, loading := ws.Form_Bridge{identify = id_collide}, ws.Form_Bridge{resolve = res_collide}
		reload(t, &src, &dst, path, &saving, &loading)
		defer ws.destroy(&dst)
		A, B = fid(MOVED, 0xA), fid(MOVED, 0xB)

		testing.expect(t, len(dst.ref_deltas) == 1 && dst.ref_deltas[B].cell == A, "a delta in a missing cell drops")
		testing.expect(t, len(dst.created) == 1 && dst.created[whole].base == A, "a created ref needs its base and its cell")
		testing.expect_value(t, len(dst.units), 1)
		testing.expect_value(t, dst.units[B], ws.Unit{base = B, holder = A})
		testing.expect_value(t, len(dst.jailed), 1)
		testing.expect_value(t, dst.jailed[B], ws.Jailed{faction = B, cell = A, until = 9})
		testing.expect(t, len(dst.factions) == 1 && len(dst.factions[B]) == 1 && dst.factions[B][A] == 2, "a membership of a missing faction drops")
		owner, kept := dst.owners[B]
		testing.expect(t, len(dst.owners) == 1 && kept && owner == 0, "0 is a value, not a missing form")
		testing.expect(t, len(dst.zones) == 1 && dst.zones[A].left == 3, "a zone may have no caster, but not a missing one")
		testing.expect_value(t, len(dst.visuals), 1)
		for _, v in dst.visuals {testing.expect_value(t, v.node, "here")}
		testing.expect(t, len(dst.anim_regs[A]) == 1 && dst.anim_regs[A][0] == {B, "here"}, "a registration of a missing form drops")

		testing.expect_value(t, dst.camera, ws.Camera{dist = 5})
		testing.expect_value(t, dst.weather, ws.Weather_State{natural = A, transition = 0.5})
		testing.expect_value(t, dst.quest_events[A], ws.Story_Event{type = ws.STORY_KILL, ref2 = B, value1 = 3})
		testing.expect(t, len(dst.scenes[A].actions) == 1 && dst.scenes[A].actions[0] == {index = 4}, "a scene keeps an action whose line is missing")
		f := dst.script_factions[guild].data
		testing.expect_value(t, f.flags, 2)
		testing.expect_value(t, [6]ws.Form_ID{f.jail, f.follower_wait, f.stolen_chest, f.player_chest, f.crime_group, f.jail_outfit}, [6]ws.Form_ID{1 = A})
		moved_alias, _ := formid.alias_handle(A, 1)
		testing.expect_value(t, dst.aliases[moved_alias], formid.PLAYER)
		testing.expect(t, len(dst.display_names) == 1 && A in dst.display_names, "colliding remapped keys drop one and free it")
		testing.expect(t, len(dst.missing_mods) == 1 && dst.missing_mods[0].name == "Missing.esp", "the missing mod is listed")
	})
}

@(private = "file")
add_var :: proc(s: ^ws.World_State, form: ws.Form_ID, name: string, value: ws.Script_Value) {
	ws.add_script_var(s, form, {strings.clone("door"), strings.clone(name), value})
}

@(private = "file")
add_removed :: proc(s: ^ws.World_State, a, gone: ws.Form_ID) {
	ws.inv_add(s, a, gone, 2)
	ws.inv_add(s, a, a, 3)
	ws.inv_add(s, gone, a, 4)
	ws.add_to_list(s, a, gone)
	ws.add_to_list(s, a, a)
	ws.add_to_list(s, gone, a)
	ws.add_item_filter(s, a, gone)
	ws.set_disabled(s, gone, a, true)
	ws.set_disabled(s, a, a, true)
	ws.quest_set_stage(s, gone, 10)
	ws.quest_set_objective(s, gone, 10, .Displayed, true)
	ws.quest_set_stage(s, a, 20)
	ws.set_display_name(s, gone, "Gone")

	add_var(s, gone, "x", i32(1))
	add_var(s, a, "kept", i32(5))
	add_var(s, a, "ref", gone)
	list := make([]ws.Script_Value, 3)
	list[0], list[1], list[2] = strings.clone("text"), a, gone
	add_var(s, a, "list", list)

	of_gone, _ := formid.alias_handle(gone, 1)
	of_a, _ := formid.alias_handle(a, 1)
	of_a2, _ := formid.alias_handle(a, 2)
	ws.fill_alias(s, of_gone, a)
	ws.fill_alias(s, of_a, gone)
	ws.fill_alias(s, of_a2, a)

	actorstate.restore(&s.states, {gone, "Sit"})
	s.equipment[a] = {}
	append(&(&s.equipment[a]).worn, ws.Worn{item = gone, slots = {.Head}})
	s.camera = {target = gone}
	s.weather = {current = gone, natural = a}
}

@(private = "file")
expect_removed :: proc(t: ^testing.T, s: ^ws.World_State, a: ws.Form_ID, loc := #caller_location) {
	testing.expect(t, len(s.inventories) == 1 && len(s.inventories[a]) == 1 && s.inventories[a][a] == 3, "inventories", loc = loc)
	testing.expect(t, len(s.list_adds) == 1 && len(s.list_adds[a]) == 1 && s.list_adds[a][0] == a, "form lists", loc = loc)
	testing.expect(t, a not_in s.item_filters, "a filter list that lost all its filters lets every item pass", loc = loc)
	testing.expect(t, len(s.ref_deltas) == 1 && a in s.ref_deltas && len(s.by_cell) == 1, "ref deltas", loc = loc)
	testing.expect(t, len(s.quests) == 1 && s.quests[a].stage == 20 && s.quests[a].done[20], "quests", loc = loc)
	testing.expect_value(t, len(s.display_names), 0, loc)
	testing.expect(t, len(s.script_state) == 1 && len(s.script_state[a]) == 1, "script members", loc = loc)
	testing.expect(t, s.script_state[a][0].name == "kept" && s.script_state[a][0].value.(i32) == 5, "the sound member stays", loc = loc)
	alias, _ := formid.alias_handle(a, 2)
	testing.expect(t, len(s.aliases) == 1 && s.aliases[alias] == a && len(s.alias_holders) == 1, "aliases", loc = loc)
	testing.expect_value(t, len(actorstate.saved(&s.states)), 0, loc)
	worn, dressed := s.equipment[a]
	testing.expect(t, dressed && len(worn.worn) == 0, "an actor whose gear is gone stays undressed", loc = loc)
	testing.expect_value(t, s.camera.target, 0, loc)
	testing.expect_value(t, s.weather, ws.Weather_State{natural = a}, loc)
}

@(test)
test_save_removed_forms :: proc(t: ^testing.T) {
	tracked(t, proc(t: ^testing.T) {
		path := "/tmp/skymod_save_removed.skysave"
		defer os.remove(path)
		saving := ws.Form_Bridge{identify = identify}
		same := ws.Form_Bridge{exists = exists}
		other := ws.Form_Bridge{resolve = resolve, exists = exists}
		src: ws.World_State
		ws.init(&src)
		defer ws.destroy(&src)
		add_removed(&src, fid(HERE, 0xA), fid(HERE, REMOVED))
		{
			dst: ws.World_State
			reload(t, &src, &dst, path, nil, &same)
			defer ws.destroy(&dst)
			expect_removed(t, &dst, fid(HERE, 0xA))
		}
		{
			dst: ws.World_State
			reload(t, &src, &dst, path, &saving, &other)
			defer ws.destroy(&dst)
			expect_removed(t, &dst, fid(MOVED, 0xA))
			testing.expect_value(t, len(dst.missing_mods), 0)
			dst2: ws.World_State
			reload(t, &dst, &dst2, path, nil, nil)
			defer ws.destroy(&dst2)
			worn, dressed := dst2.equipment[fid(MOVED, 0xA)]
			testing.expect(t, dressed && len(worn.worn) == 0, "an undressed actor stays undressed across another save")
		}
	})
}

// The player is in no plugin. A word of power has no record: only the importer's table, or a shout, names it.
@(test)
test_form_exists :: proc(t: ^testing.T) {
	load :: proc(t: ^testing.T, db: ^gamedb.DB, mods: ..records.Mod_Text) {
		recs, ok := records.open_memory_editable(mods)
		testing.expect(t, ok, "open the records")
		defer records.close_records(&recs)
		imported := make(map[string]string, context.temp_allocator)
		imported["torch"] = "Fire.esp:000200"
		imported["lamp"] = "Fire.esp:000201"
		imported["fire/word"] = "Fire.esp:000202"
		gamedb.load_all_records(db, recs.state, imported, nil)
	}
	FIRE :: `{"masters": [], "about": {"plugin": "Fire.esp"}, "records": [
		{"verb": "define", "kind": "weapon", "id": "torch"},
		{"verb": "define", "kind": "weapon", "id": "lamp"},
		{"verb": "define", "kind": "shout", "id": "roar", "words": ["fire/000123"]},
		{"verb": "define", "kind": "region", "id": "coast"}]}`
	db: gamedb.DB
	defer gamedb.destroy(&db)
	load(t, &db, {"fire", FIRE})
	slot := db.plugin_slots["fire.esp"]
	torch, lamp, word, number := fid(slot, 0x200), fid(slot, 0x201), fid(slot, 0x202), fid(slot, 0x123)
	testing.expect(t, gamedb.form_exists(&db, torch) && gamedb.form_exists(&db, lamp), "imported records")
	testing.expect(t, gamedb.form_exists(&db, word) && gamedb.form_exists(&db, number), "forms with no record")
	testing.expect(t, !gamedb.form_exists(&db, 0) && !gamedb.form_exists(&db, number + 1), "a form that nothing names")
	testing.expect(t, gamedb.form_exists(&db, formid.lua_form("region", "coast")), "a record that no other index holds")
	testing.expect(t, gamedb.form_exists(&db, formid.PLAYER) && gamedb.form_exists(&db, formid.START_CHARACTER), "the player")
	testing.expect(t, gamedb.form_exists(nil, number + 1), "no DB can tell nothing")

	load(t, &db, {"fire", FIRE}, {"dark", `{"masters": ["fire"], "records": [{"verb": "delete", "kind": "weapon", "id": "lamp"}]}`})
	testing.expect(t, gamedb.form_exists(&db, torch) && !gamedb.form_exists(&db, lamp), "reloading with a deleting mod drops the lamp")
}

// ── round trip ───────────────────────────────────────────────────────────────

@(private = "file")
fill :: proc(s: ^ws.World_State) {
	A, B := fid(HERE, 1), fid(HERE, 2)
	ws.set_display_name(s, A, "Bob")
	ws.start_clock(s, 201, 7, 17, 8, 1)
	s.clock.played = 30
	s.difficulty = .Novice

	ws.av_create(s, "Hunger", 0, .Timer)
	ws.av_set_base(s, A, "Hunger", 9)
	ws.av_set_base(s, B, "Hunger", 4)
	ws.av_mod(s, A, "Health", 5)
	ws.av_damage(s, nil, A, "Health", 7)

	s.equipment[A] = {}
	append(&(&s.equipment[A]).worn, ws.Worn{item = B, slots = {.Head, .Hair}, kept = true})
	actorstate.restore(&s.states, {A, "Sit"})
	ranks := make([]gamedb.Faction_Rank, 1)
	ranks[0] = {3, strings.clone("Lord"), strings.clone("Lady")}
	ws.make_faction(s, "Guild", {flags = 2, ranks = ranks, jail = A, crime = {murder = 1000}, has_crime = true})

	list := make([]ws.Script_Value, 3)
	list[0], list[1], list[2] = strings.clone("text"), B, true
	add_var(s, A, "list", list)
	add_var(s, A, "ref", B)
	add_var(s, A, "none", ws.Form_ID(0))
	ws.reset_script_state(s, B) // its OnInit ran, and no member changed

	h := ws.start_effect(s, {effect = A, spell = B, target = A, magnitude = 4, landed = 6})
	fields := make([dynamic]ws.FX_Field)
	append(&fields, ws.FX_Field{strings.clone("burn"), strings.clone("ticks"), f32(2.5)})
	ws.set_effect_state(s, h, fields)
	orphan := make([dynamic]ws.FX_Field)
	append(&orphan, ws.FX_Field{strings.clone("burn"), strings.clone("ticks"), f32(1)})
	ws.set_effect_state(s, formid.effect_handle(99), orphan)

	ws.play_visual(s, {kind = .Impact, form = B, ref = A, node = "NPC Head"})
	append(&s.projectiles, ws.Flight{ref = A, shooter = B, weapon = B, damage = 12, vel = {0, 1, 0}, launched = true})
	blob := make([]u8, 300)
	blob[299] = 7
	s.plugin_blobs[strings.clone("combat")] = blob
}

@(test)
test_save_round_trip :: proc(t: ^testing.T) {
	tracked(t, proc(t: ^testing.T) {
		path := "/tmp/skymod_save_round_trip.skysave"
		defer os.remove(path)
		src, dst: ws.World_State
		ws.init(&src)
		defer ws.destroy(&src)
		fill(&src)
		saving, loading := ws.Form_Bridge{identify = identify}, ws.Form_Bridge{resolve = resolve, exists = exists}
		reload(t, &src, &dst, path, &saving, &loading)
		defer ws.destroy(&dst)
		A, B := fid(MOVED, 1), fid(MOVED, 2)

		testing.expect_value(t, dst.display_names[A], "Bob")
		testing.expect_value(t, dst.clock, src.clock)
		testing.expect_value(t, dst.difficulty, ws.Difficulty.Novice)

		health := dst.actor_values[A]["Health"]
		testing.expect(t, health.permanent == 5 && health.damage == -7 && health.pause == 0 && health.base == nil, "an engine actor value, without its regen pause")
		testing.expect(t, len(dst.actor_values[A]) == 1 && B not_in dst.actor_values && len(dst.pending_avs) == 2, "a mod's waits for its mod")
		ws.av_create(&dst, "hunger", 0, .Timer)
		testing.expect_value(t, len(dst.pending_avs), 0)
		dst.clock.played += 2
		testing.expect_value(t, ws.av_current(&dst, nil, A, "hunger"), 7) // the timer went on from its start

		testing.expect_value(t, len(dst.equipment[A].worn), 1)
		testing.expect_value(t, dst.equipment[A].worn[0], ws.Worn{item = B, slots = {.Head, .Hair}, kept = true})
		states := actorstate.saved(&dst.states)
		testing.expect(t, len(states) == 1 && states[0] == {A, "Sit"}, "the actor state")
		testing.expect_value(t, len(dst.script_factions), 1)
		for _, f in dst.script_factions {
			testing.expect(t, f.name == "Guild" && f.data.jail == A && f.data.crime.murder == 1000 && f.data.has_crime, "the script faction")
			testing.expect(t, len(f.data.ranks) == 1 && f.data.ranks[0] == {3, "Lord", "Lady"}, "its ranks")
		}

		vars, ran := dst.script_state[B]
		testing.expect(t, ran && len(vars) == 0, "a form whose OnInit ran is known with no members")
		vars = dst.script_state[A]
		testing.expect_value(t, len(vars), 3)
		list := vars[0].value.([]ws.Script_Value)
		testing.expect(t, len(list) == 3 && list[0].(string) == "text" && list[1].(ws.Form_ID) == B && list[2].(bool), "a list member")
		testing.expect(t, vars[1].value.(ws.Form_ID) == B && vars[2].value.(ws.Form_ID) == 0, "ref members, None too")

		testing.expect_value(t, len(dst.effect_states), 1) // the orphan went
		for h, e in dst.effects {
			testing.expect(t, e.target == A && e.magnitude == 4 && e.landed == 0, "the effect")
			testing.expect(t, len(ws.effects_on(&dst, A)) == 1 && dst.effect_states[h][0].value.(f32) == 2.5, "its index and state")
		}
		testing.expect(t, len(dst.projectiles) == 1 && dst.projectiles[0].damage == 12 && !dst.projectiles[0].launched, "a projectile launches again")
		testing.expect(t, len(dst.plugin_blobs["combat"]) == 300 && dst.plugin_blobs["combat"][299] == 7, "a plugin's bytes")

		// A load in the same session gives the visual a handle that nobody has seen.
		before := dst.next_visual
		_, ok := ws.load_from_file(&dst, path, &loading)
		testing.expect(t, ok && len(dst.visuals) == 1 && dst.next_visual == before + 1, "load again")
		testing.expect(t, dst.visuals[dst.next_visual].form == B && dst.visuals[dst.next_visual].node == "NPC Head", "the visual")
	})
}
