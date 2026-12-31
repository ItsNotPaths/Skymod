package gamedb

// Loads the visuals, sounds, music, actor values, game settings and relationships of the merged inklib
// records.

import ink "../inklib/bindings"

@(private = "file", rodata)
LOADERS := [?]Kind_Loader {
	{"effect_shader", .EffectShader, {}, proc(l: ^Links, r: ^ink.Record, form: Form_ID) {load_as(l, &l.db.effect_shaders, r, form)}},
	{"art_object", .Unknown, {}, proc(l: ^Links, r: ^ink.Record, form: Form_ID) {load_as(l, &l.db.art_objects, r, form)}},
	{"impact", .Unknown, {}, proc(l: ^Links, r: ^ink.Record, form: Form_ID) {load_as(l, &l.db.impacts, r, form)}},
	{"impact_set", .Unknown, {}, load_impact_set},
	{"imod", .ImageSpaceModifier, {}, load_imod},
	{"visual_effect", .VisualEffect, {}, proc(l: ^Links, r: ^ink.Record, form: Form_ID) {load_as(l, &l.db.visual_effects, r, form)}},
	{"sound_descriptor", .Unknown, {}, load_sound},
	{"sound_marker", .Sound, {}, proc(l: ^Links, r: ^ink.Record, form: Form_ID) {set_link(l, &l.db.sound_markers, form, r, "sound", "sound_descriptor")}},
	{"sound_category", .SoundCategory, {}, load_sound_category},
	{"sound_output", .Unknown, {}, proc(l: ^Links, r: ^ink.Record, form: Form_ID) {load_as(l, &l.db.sound_outputs, r, form)}},
	{"acoustic_space", .Unknown, {}, proc(l: ^Links, r: ^ink.Record, form: Form_ID) {set_link(l, &l.db.acoustic_loops, form, r, "loop", "sound_descriptor")}},
	{"music_type", .MusicType, {}, proc(l: ^Links, r: ^ink.Record, form: Form_ID) {load_as(l, &l.db.music_types, r, form)}},
	{"music_track", .Unknown, {}, proc(l: ^Links, r: ^ink.Record, form: Form_ID) {load_as(l, &l.db.music_tracks, r, form)}},
	{"actor_value_info", .Unknown, {.Name}, load_actor_value},
	{"game_setting", .Unknown, {}, load_setting},
	{"load_screen", .Unknown, {}, load_tip},
	{"default_objects", .Unknown, {}, load_default_objects},
	{"relationship", .Unknown, {}, load_relationship},
	{"association", .Unknown, {}, proc(l: ^Links, r: ^ink.Record, form: Form_ID) {l.db.associations[form] = int_of(r, "flags", u32)}},
}

@(private)
fill_assets_misc :: proc(l: ^Links) {
	drop_assets_misc(l.db)
	load_kinds(l, LOADERS[:])
}

@(private = "file")
load_impact_set :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	entries: []Impact_Entry
	read_into(l, ink.get(r, "impacts"), &entries)
	put(l.db, &l.db.impact_sets, form, entries)
}

@(private = "file")
load_imod :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	if ink.get(r, "info") == nil {return}
	m: Imod
	record: Imod_Record
	read_fields(l, r, &record)
	m.info, m.tint, m.fade = record.info, record.tint, record.fade
	for c in record.curves {
		delete(m.curves[c.curve], l.db.allocator)
		m.curves[c.curve] = c.keys
	}
	delete(record.curves, l.db.allocator)
	put(l.db, &l.db.imods, form, m)
}

@(private = "file")
load_sound :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	load_as(l, &l.db.sounds, r, form)
	put_edid(l.db, &l.db.sound_by_edid, form, ink.as_text(ink.get(r, "editor_id")))
}

@(private = "file")
load_sound_category :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	l.db.sound_categories[form] = {parent = link_of(l, r, "parent", "sound_category"), volume = number_of(r, "volume", 1)}
}

@(private = "file")
load_actor_value :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	info: Actor_Value_Info
	read_fields(l, r, &info)
	tree: []Perk_Node
	read_into(l, ink.get(r, "perk_tree"), &tree)
	put_actor_value(l.db, form, info, tree)
}

// load_setting: the first letter of a setting's name is its type.
@(private = "file")
load_setting :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	name := ink.as_text(ink.get(r, "editor_id"))
	if name == "" {return}
	value: Game_Setting
	switch name[0] {
	case 'f': value = number_of(r, "val_float")
	case 'i': value = int_of(r, "val_int", i32)
	case 'b': value = bool_of(r, "val_bool")
	case 's': value = own_text(l, r, "val_text")
	case:     return
	}
	put_setting(l.db, name, value)
}

@(private = "file")
load_tip :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	if tip := own_text(l, r, "description"); tip != "" {append(&l.db.load_tips, tip)}
}

@(private = "file")
load_default_objects :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	for v in ink.children(r, "default_object") {
		put_default_object(l.db, {ink.as_text(ink.get(v, "key")), link_of(l, v, "form")})
	}
}

@(private = "file")
load_relationship :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	record: Relationship_Record
	read_fields(l, r, &record)
	put_relationship(l.db, record)
}
