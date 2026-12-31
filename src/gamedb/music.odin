package gamedb

// Music types (MUSC) and their tracks (MUST).

import "base:runtime"
import "../formats/esm"

MUSIC_PLAYS_ONE :: 0x01 // FNAM: plays one track, then leaves
MUSIC_ABRUPT :: 0x02 // FNAM: starts without fading the music before it out
MUSIC_CYCLES :: 0x04 // FNAM: plays its tracks in order, not at random

Music_Type :: struct {
	flags:    u32, // FNAM, MUSIC_*
	priority: u16, // PNAM: the lowest number among the wanted types plays
	fade:     f32, // WNAM: seconds to fade the music before it out
	tracks:   []Form_ID, // TNAM, MUST (owned)
}

Music_Track_Kind :: enum u8 {
	Single,
	Palette, // plays one of its children, at random
	Silent, // plays nothing for its duration
}

Music_Track :: struct {
	kind:     Music_Track_Kind, // CNAM
	file:     string, // ANAM: "music\...\x.wav", lowercased (owned)
	duration: f32, // FLTV: a silent track's length, seconds
	children:   []Form_ID, // SNAM: a palette's tracks (owned)
	conditions: []Condition, // CTDA, run on the player: it is picked only when all pass (owned)
}

music_type_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (t: Music_Type, ok: bool) {
	for f in fl {
		switch f.type {
		case "FNAM": t.flags, _ = esm.field_u32(f)
		case "PNAM": if len(f.data) >= 2 {t.priority = u16((^u16le)(&f.data[0])^)}
		case "WNAM": t.fade, _ = esm.field_f32(f)
		case "TNAM": t.tracks = form_list(f, fm, allocator)
		}
	}
	return t, true
}

music_track_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (t: Music_Track, ok: bool) {
	for f in fl {
		switch f.type {
		case "CNAM":
			switch v, _ := esm.field_u32(f); v {
			case 0x23F678C3: t.kind = .Palette
			case 0xA1A9C4D5: t.kind = .Silent
			}
		case "ANAM": t.file = asset_path(f, "music\\", allocator)
		case "FLTV": t.duration, _ = esm.field_f32(f)
		case "SNAM": t.children = form_list(f, fm, allocator)
		}
	}
	t.conditions = conditions_from(fl, fm, allocator)
	return t, true
}

// form_list reads a field that is an array of form ids.
@(private = "file")
form_list :: proc(f: esm.Field, fm: ^esm.Form_Map, allocator: runtime.Allocator) -> []Form_ID {
	out := make([]Form_ID, len(f.data) / 4, allocator)
	for &o, i in out {o = data_form(fm, f.data, i * 4)}
	return out
}

@(private)
free_music_type :: proc(db: ^DB, t: Music_Type) {delete(t.tracks, db.allocator)}

@(private)
free_music_track :: proc(db: ^DB, t: Music_Track) {
	delete(t.file, db.allocator)
	delete(t.children, db.allocator)
	free_conditions(db, t.conditions)
}
