package gamedb

// The visual records scripts and effects play: effect shaders (EFSH), art objects (ARTO), impacts
// (IPCT, IPDS), image space modifiers (IMAD) and visual effects (RFCT). The sim reads their
// durations; the graphics seam reads the rest through record views.

import "base:runtime"
import "core:mem"
import "core:strings"
import "../formats/esm"

Effect_Shader :: struct {
	fill_texture, particle_texture, holes_texture, membrane_palette, particle_palette: string, // (owned)
	data:          esm.Effect_Shader_Data,
	addon_models:  Form_ID, // DEBR
	ambient_sound: Form_ID, // SNDR or SOUN
}

// Art_Kind is an ARTO's DNAM.
Art_Kind :: enum u32 {
	Magic_Casting,
	Magic_Hit,
	Enchantment,
}

Art_Object :: struct {
	model: string, // (owned)
	kind:  Art_Kind,
}

Impact :: struct {
	model:        string, // (owned)
	data:         esm.Impact_Data,
	decal:        esm.Decal,
	has_decal:    bool,
	texture_sets: [2]Form_ID, // DNAM, ENAM (TXST)
	sounds:       [2]Form_ID, // SNAM, NAM1
	hazard:       Form_ID, // NAM2
}

// Impact_Entry is one IPDS entry: the impact on a surface of `material` (MATT).
Impact_Entry :: struct {
	material, impact: Form_ID,
}

Imod :: struct {
	info:   esm.Imod_Info,
	curves: [esm.Imod_Curve][]esm.Keyframe, // (owned)
	tint:   []esm.Color_Keyframe, // TNAM (owned)
	fade:   []esm.Color_Keyframe, // NAM3 (owned)
}

// Imod_Record is an Imod as the records hold it: only the curves with keys.
Imod_Record :: struct {
	info:       esm.Imod_Info,
	curves:     []Imod_Keys,
	tint, fade: []esm.Color_Keyframe,
}

Imod_Keys :: struct {
	curve: esm.Imod_Curve,
	keys:  []esm.Keyframe,
}

// Visual_Effect is an RFCT: the art it plays and the shader it plays with it; 0 = none.
Visual_Effect :: struct {
	art, shader: Form_ID,
	flags:       u32, // RFCT_*
}

RFCT_FACE_TARGET :: 0x1
RFCT_ATTACH_TO_CAMERA :: 0x2
RFCT_INHERIT_ROTATION :: 0x4

// imod_duration is how long an Apply of an IMAD plays, in seconds; 0 = a hold modifier, on until
// removed (FadeToBlackHoldImod).
imod_duration :: proc(db: ^DB, imod: Form_ID) -> f32 {
	m, ok := db.imods[imod]
	return m.info.duration if ok && m.info.animatable else 0
}

// impact_duration is the longest effect duration of an IPDS's impacts.
impact_duration :: proc(db: ^DB, set: Form_ID) -> (longest: f32) {
	entries, _ := db.impact_sets[set]
	for e in entries {
		if i, ok := db.impacts[e.impact]; ok {longest = max(longest, i.data.duration)}
	}
	return
}

effect_shader_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (e: Effect_Shader, ok: bool) {
	texts := [?]struct {tag: string, to: ^string} {
		{"ICON", &e.fill_texture}, {"ICO2", &e.particle_texture}, {"NAM7", &e.holes_texture},
		{"NAM8", &e.membrane_palette}, {"NAM9", &e.particle_palette},
	}
	for t in texts {
		if f, has := esm.find_field(fl, t.tag); has {t.to^ = own(esm.cstr(f.data), allocator)}
	}
	if f, has := esm.find_field(fl, "DATA"); has {
		e.data = esm.effect_shader_data(f.data)
		e.addon_models = data_form(fm, f.data, esm.EFSH_ADDON_MODELS_AT)
		e.ambient_sound = data_form(fm, f.data, esm.EFSH_AMBIENT_SOUND_AT)
	}
	return e, true
}

art_object_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (a: Art_Object, ok: bool) {
	a.model = own(esm.model_path(fl), allocator)
	if f, has := esm.find_field(fl, "DNAM"); has && len(f.data) >= 4 {a.kind = Art_Kind(u32((^u32le)(&f.data[0])^))}
	return a, true
}

impact_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (i: Impact, ok: bool) {
	i.model = own(esm.model_path(fl), allocator)
	if f, has := esm.find_field(fl, "DATA"); has {i.data = esm.impact_data(f.data)}
	if f, has := esm.find_field(fl, "DODT"); has {i.decal, i.has_decal = esm.decal(f.data), true}
	links := [?]struct {tag: string, to: ^Form_ID} {
		{"DNAM", &i.texture_sets[0]}, {"ENAM", &i.texture_sets[1]}, {"SNAM", &i.sounds[0]}, {"NAM1", &i.sounds[1]}, {"NAM2", &i.hazard},
	}
	for l in links {l.to^ = field_form(fl, fm, l.tag)}
	return i, true
}

// impact_set_from reads an IPDS's entries: one PNAM per material, (MATT u32, IPCT u32).
impact_set_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> ([]Impact_Entry, bool) {
	entries := make([dynamic]Impact_Entry, allocator)
	for f in fl {
		if f.type == "PNAM" && len(f.data) >= 8 {
			append(&entries, Impact_Entry{data_form(fm, f.data, 0), data_form(fm, f.data, 4)})
		}
	}
	return entries[:], true
}

// imod_from reads an IMAD: DNAM, then each curve's keyframes from its own subrecord.
imod_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (m: Imod, ok: bool) {
	f := esm.find_field(fl, "DNAM") or_return
	m.info = esm.imod_info(f.data) or_return
	for tag, c in esm.IMOD_CURVE_TAGS {m.curves[c] = keyframes(fl, tag, esm.Keyframe, allocator)}
	m.tint = keyframes(fl, "TNAM", esm.Color_Keyframe, allocator)
	m.fade = keyframes(fl, "NAM3", esm.Color_Keyframe, allocator)
	return m, true
}

// visual_effect_from reads an RFCT's DATA: ARTO u32@0, EFSH u32@4, flags u32@8.
visual_effect_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (e: Visual_Effect, ok: bool) {
	f := esm.find_field(fl, "DATA") or_return
	if len(f.data) < 12 {return}
	return {data_form(fm, f.data, 0), data_form(fm, f.data, 4), u32((^u32le)(&f.data[8])^)}, true
}

// data_form is the form ID at `at` in a data block; 0 past a short block's end.
@(private)
data_form :: proc(fm: ^esm.Form_Map, d: []u8, at: int) -> Form_ID {
	return esm.remap_form(fm, u32((^u32le)(&d[at])^)) if at + 4 <= len(d) else 0
}

// field_form is the form ID in subrecord `tag`, 0 without one.
@(private)
field_form :: proc(fl: []esm.Field, fm: ^esm.Form_Map, tag: string) -> Form_ID {
	raw, _ := esm.subrecord_formid(fl, tag)
	return esm.remap_form(fm, raw)
}

@(private)
own :: proc(s: string, allocator: runtime.Allocator) -> string {
	return strings.clone(s, allocator) if s != "" else ""
}

// keyframes copies the packed keyframes of subrecord `tag`; nil when absent.
@(private = "file")
keyframes :: proc(fl: []esm.Field, tag: string, $T: typeid, allocator: runtime.Allocator) -> []T {
	f, has := esm.find_field(fl, tag)
	if !has || len(f.data) < size_of(T) {return nil}
	out := make([]T, len(f.data) / size_of(T), allocator)
	mem.copy(raw_data(out), raw_data(f.data), len(out) * size_of(T))
	return out
}

@(private)
free_effect_shader :: proc(db: ^DB, e: Effect_Shader) {
	for s in ([]string{e.fill_texture, e.particle_texture, e.holes_texture, e.membrane_palette, e.particle_palette}) {delete(s, db.allocator)}
}

@(private)
free_art_object :: proc(db: ^DB, a: Art_Object) {delete(a.model, db.allocator)}

@(private)
free_impact :: proc(db: ^DB, i: Impact) {delete(i.model, db.allocator)}

@(private)
free_imod :: proc(db: ^DB, m: Imod) {
	for c in m.curves {delete(c, db.allocator)}
	delete(m.tint, db.allocator)
	delete(m.fade, db.allocator)
}
