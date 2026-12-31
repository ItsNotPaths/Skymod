package gamedb

// Sound descriptors (SNDR), the sound markers' bases (SOUN) and sound categories (SNCT).

import "core:strings"
import "../formats/esm"

// (hole alternate-sounds :tags (audio records) :sev polish) a descriptor's Alternate Sound For (SNAM, 247 vanilla: ITMFishUp -> ITMGenericUpLoFi) is not read; unsourced when Skyrim plays the alternate.

Sound_Loop :: enum u8 {
	None,
	Loop,
	Envelope_Fast,
	Envelope_Slow,
}

Sound_Descriptor :: struct {
	files:         []string, // ANAM variants, one picked per play: "sound\fx\...\x.wav", lowercased (owned)
	category:      Form_ID, // GNAM (SNCT)
	output:        Form_ID, // ONAM (SOPM)
	loop:          Sound_Loop, // LNAM
	freq_shift:    f32, // BNAM, a fraction of the file's rate: 0.1 plays 10% faster
	freq_variance: f32, // BNAM: up to this fraction faster or slower, per play
	priority:      u8,
	db_variance:   f32, // BNAM: up to this many dB quieter, per play
	attenuation:   f32, // BNAM: static attenuation, dB
	conditions:    []Condition, // CTDA, run on the sound's source: it plays only when all pass (owned)
}

// Sound_Output is an output model (SOPM): how a sound falls off with distance, and whether it pans.
Sound_Output :: struct {
	min, max:   f32, // ANAM, game units: the curve's first and last point
	curve:      [5]f32, // ANAM: the level at 5 even steps from min to max, 0..1
	attenuates: bool, // NAM1 bit 0
	pans:       bool, // MNAM 0 (mono / 3D); 1 is defined speaker output, which does not pan
}

// output_level is a sound's level at distance d under an output model.
output_level :: proc(o: Sound_Output, d: f32) -> f32 {
	if !o.attenuates || o.max <= o.min {return 1}
	t := clamp((d - o.min) / (o.max - o.min), 0, 1) * 4
	i := min(int(t), 3)
	return o.curve[i] + (o.curve[i + 1] - o.curve[i]) * (t - f32(i))
}

Sound_Category :: struct {
	parent: Form_ID, // PNAM
	volume: f32, // VNAM, 0..1
}

// sound_volume is a category's volume times its parents'.
sound_volume :: proc(db: ^DB, category: Form_ID) -> f32 {
	v := f32(1)
	c := category
	for hops := 0; c != 0 && hops < 8; hops += 1 {
		sc, ok := db.sound_categories[c]
		if !ok {break}
		v *= sc.volume
		c = sc.parent
	}
	return v
}

// Base_Sounds are the sounds a base form plays when used (a door or container opens, an
// activator is used, a plant harvested, an item picked up) and when done with (a door or container
// closes, an item is put down). A zero sound falls back to the DOBJ default named in `defaults`.
// An item also has sounds for going on and coming off (a weapon's, a potion's drink); a placed
// activator or light, a loop that plays while it is in earshot.
Base_Sounds :: struct {
	use, done:      Form_ID,
	equip, unequip: Form_ID,
	loop:           Form_ID,
	defaults:       [2]string, // DOBJ keys (default_sounds)
}

// base_sound is the sound a base plays when used, or with done when done with; 0 for none.
base_sound :: proc(db: ^DB, base: Form_ID, done := false) -> Form_ID {
	bs, ok := db.base_sounds[base]
	if !ok {return 0}
	s := bs.done if done else bs.use
	return s if s != 0 else default_object(db, bs.defaults[1 if done else 0])
}

// equip_sound is the sound an item makes going on (or, with on false, coming off): its own, else
// its pickup (put-down) sound.
equip_sound :: proc(db: ^DB, base: Form_ID, on: bool) -> Form_ID {
	bs := db.base_sounds[base]
	s := bs.equip if on else bs.unequip
	return s if s != 0 else base_sound(db, base, done = !on)
}

// default_sounds are the DOBJ keys of an item's pickup and put-down, "" for a base that is not an item.
@(private)
default_sounds :: proc(rec_type: string) -> [2]string {
	switch rec_type {
	case "WEAP": return {"PUSW", "PDSW"}
	case "ARMO": return {"PUSA", "PDSA"}
	case "BOOK": return {"PUSB", "PDSB"}
	case "INGR": return {"PUSI", "PDSI"}
	case "ALCH", "MISC", "KEYM", "AMMO", "SLGM", "SCRL": return {"PUSG", "PDSG"}
	}
	return {}
}

// base_sounds_from reads the sounds of a DOOR, CONT, ACTI, FLOR, LIGH or item base, without `defaults`.
base_sounds_from :: proc(rec_type: string, fl: []esm.Field, fm: ^esm.Form_Map) -> (bs: Base_Sounds) {
	switch rec_type {
	case "DOOR": return {use = field_form(fl, fm, "SNAM"), done = field_form(fl, fm, "ANAM")}
	case "CONT": return {use = field_form(fl, fm, "SNAM"), done = field_form(fl, fm, "QNAM")}
	case "ACTI": return {use = field_form(fl, fm, "VNAM"), loop = field_form(fl, fm, "SNAM")}
	case "LIGH": return {loop = field_form(fl, fm, "SNAM")}
	case "FLOR": return {use = field_form(fl, fm, "SNAM")}
	case "WEAP": bs = {equip = field_form(fl, fm, "NAM9"), unequip = field_form(fl, fm, "NAM8")}
	case "ALCH":
		if f, has := esm.find_field(fl, "ENIT"); has {bs.equip = data_form(fm, f.data, 16)} // its drink
	}
	if default_sounds(rec_type) != {} {bs.use, bs.done = field_form(fl, fm, "YNAM"), field_form(fl, fm, "ZNAM")}
	return
}

@(private)
put_base_sounds :: proc(db: ^DB, form: Form_ID, rec_type: string, sounds: Base_Sounds) {
	bs := sounds
	bs.defaults = default_sounds(rec_type)
	if bs != {} {db.base_sounds[form] = bs}
}

// asset_path reads a record's file name as an archive path under folder: "\Data\Sound\FX\x.wav",
// "Data\Sound\FX\x.wav" and "FX\x.wav" all name sound\fx\x.wav. Lowercased.
@(private)
asset_path :: proc(f: esm.Field, folder: string, allocator := context.allocator) -> string {
	name := strings.to_lower(strings.trim_right_null(string(f.data)), context.temp_allocator)
	name = strings.trim_prefix(strings.trim_left(name, "\\"), "data\\")
	if !strings.has_prefix(name, folder) {name = strings.concatenate({folder, name}, context.temp_allocator)}
	return strings.clone(name, allocator)
}

// default_object is the form the DOBJ record names under an engine key ("PUSG", "DMWL").
default_object :: proc(db: ^DB, key: string) -> Form_ID {
	k: [4]u8
	copy(k[:], key)
	return db.defaults[k]
}

sound_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (s: Sound_Descriptor, ok: bool) {
	files := make([dynamic]string, allocator)
	for f in fl {
		switch f.type {
		case "ANAM":
			append(&files, asset_path(f, "sound\\", allocator))
		case "LNAM":
			if len(f.data) >= 2 {
				switch f.data[1] {
				case 0x08: s.loop = .Loop
				case 0x10: s.loop = .Envelope_Fast
				case 0x20: s.loop = .Envelope_Slow
				}
			}
		case "BNAM":
			if len(f.data) < 6 {continue}
			s.freq_shift = f32(i8(f.data[0])) / 100
			s.freq_variance = f32(i8(f.data[1])) / 100
			s.priority = f.data[2]
			s.db_variance = f32(f.data[3])
			s.attenuation = f32(u16((^u16le)(&f.data[4])^)) / 100
		}
	}
	s.files = files[:]
	s.category, s.output = field_form(fl, fm, "GNAM"), field_form(fl, fm, "ONAM")
	s.conditions = conditions_from(fl, fm, allocator)
	return s, true
}

sound_output_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (o: Sound_Output, ok: bool) {
	if f, has := esm.find_field(fl, "ANAM"); has && len(f.data) >= 17 {
		o.min = f32((^f32le)(&f.data[4])^)
		o.max = f32((^f32le)(&f.data[8])^)
		for i in 0 ..< 5 {o.curve[i] = f32(f.data[12 + i]) / 100}
	}
	if f, has := esm.find_field(fl, "NAM1"); has && len(f.data) >= 1 {o.attenuates = f.data[0] & 1 != 0}
	if f, has := esm.find_field(fl, "MNAM"); has && len(f.data) >= 1 {o.pans = f.data[0] == 0}
	return o, true
}

// sound_marker_from is a SOUN's descriptor.
sound_marker_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (sound: Form_ID, ok: bool) {
	raw := esm.subrecord_formid(fl, "SDSC") or_return
	return esm.remap_form(fm, raw), true
}

// acoustic_loop_from is an ASPC's ambient loop. Its reverb (RDAT) and region sound (BNAM) are not read.
acoustic_loop_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (loop: Form_ID, ok: bool) {
	raw := esm.subrecord_formid(fl, "SNAM") or_return
	return esm.remap_form(fm, raw), true
}

sound_category_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> (c: Sound_Category, ok: bool) {
	c = {parent = field_form(fl, fm, "PNAM"), volume = 1}
	if f, has := esm.find_field(fl, "VNAM"); has && len(f.data) >= 2 {c.volume = f32(u16((^u16le)(&f.data[0])^)) / 65535}
	return c, true
}

// Default_Object is one DOBJ pair: a 4-byte engine key (a view into the record) and the form it names.
Default_Object :: struct {
	key:  string,
	form: Form_ID,
}

default_objects_from :: proc(fl: []esm.Field, fm: ^esm.Form_Map, allocator := context.allocator) -> []Default_Object {
	f, _ := esm.find_field(fl, "DNAM")
	out := make([dynamic]Default_Object, allocator)
	for at := 0; at + 8 <= len(f.data); at += 8 {
		key := string(f.data[at:][:4])
		if key != "\x00\x00\x00\x00" {append(&out, Default_Object{key, data_form(fm, f.data, at + 4)})} // else an empty slot
	}
	shrink(&out)
	return out[:]
}

@(private)
free_sound :: proc(db: ^DB, s: Sound_Descriptor) {
	for f in s.files {delete(f, db.allocator)}
	delete(s.files, db.allocator)
	free_conditions(db, s.conditions)
}
