package worldstate

// Loads the magic of the merged inklib records (Content_DB.records) into the definitions: effects first,
// then what applies them, then perks. A record's form is the plugin record it was imported from, or the
// one its editor_id names, else one made from its id.
// (hole rider-rules :tags (magic unclaimed) :sev gap) perk riders (93 MGEFs: Intense Flames, Deep Freeze, Disintegrate, Impact) are entries of spells unevenly: none on scrolls, staffs, weapon enchantments or runes, and 34 test the player ref. Wanted: each rider stays an entry of the items that carry it (a spell names all its effects), with its per-spell values (Impact 0.05/0.25/0.5), its perk gate in the rider effect's own conditions; decide per item whether scrolls, staves and runes get the entries vanilla forgot.
// (hole stage-families :tags (magic records unclaimed) :sev gap) the vampire stages (AbVampire, VampireSunDamage, VampireStrength) and DLC1SeranaHMSBonusStage are one ability per stage: author each family as one effect with the stage as its magnitude, and patch the scripts that AddSpell them to ApplyEffect it.

import "core:log"
import "core:math"
import "core:reflect"
import "core:strconv"
import "core:strings"
import "../formats/esm"
import "../formid"
import "../gamedb"
import ink "../inklib/bindings"
import "../magicphys"

@(private = "file")
Loader :: struct {
	ws: ^World_State,
	db: ^gamedb.DB,
}

// load_magic defines every magic record. The VM binds the behaviors after it (slua.bind_effect_behaviors).
load_magic :: proc(ws: ^World_State, db: ^gamedb.DB) {
	state := ws.content.records
	if state == nil {return}
	l := Loader{ws, db}
	for kind in NAMED_KINDS { // names first: a record may name a later one
		for r in ink.present(state, kind) {name_record(l, r, record_form(l, r))}
	}
	for r in ink.present(state, "magic_effect") {load_effect(l, r)}
	for r in ink.present(state, "spell") {
		if ink.as_text(ink.get(r, "use")) == "power" {load_power(l, r)} else {load_spell(l, r)}
	}
	for r in ink.present(state, "enchantment") {
		load_spell(l, r)
		add_tag(ws, record_form(l, r), "enchantment")
	}
	for r in ink.present(state, "shout") {load_shout(l, r)}
	for r in ink.present(state, "consumable") {load_item(l, r)}
	for r in ink.present(state, "perk") {load_perk(l, r)}
}

// ── names and forms ──────────────────────────────────────────────────────────

@(private = "file")
record_form :: proc(l: Loader, r: ^ink.Record) -> Form_ID {
	return gamedb.record_form(l.db, l.ws.content.record_forms, r)
}

@(private = "file")
name_record :: proc(l: Loader, r: ^ink.Record, form: Form_ID) {
	names := []string{ink.record_id(r), ink.as_text(ink.get(r, "editor_id")) if formid.is_lua_form(form) else ""}
	for name in names {
		key := name_key(ink.record_kind(r), name)
		if name != "" && key not_in l.ws.content.names {l.ws.content.names[strings.clone(key)] = form}
	}
}

// link is the form that a symbol names; 0 with a warning when there is none.
@(private = "file")
link :: proc(l: Loader, r: ^ink.Record, v: ^ink.Value, kind: string) -> Form_ID {
	return link_name(l, r, ink.as_text(v), kind)
}

@(private = "file")
link_name :: proc(l: Loader, r: ^ink.Record, name: string, kind := "") -> Form_ID {
	if name == "" {return 0}
	form, ok := form_by_name(l.ws, l.db, name, kind)
	if !ok {log.warnf("records: %s: nothing is called %q", ink.record_id(r), name)}
	return form
}

@(private = "file")
compile :: proc(l: Loader, r: ^ink.Record, v: ^ink.Value) -> Expr {
	if v == nil || expr_api.compile == nil {return nil}
	expr, err := expr_api.compile(l.ws, l.db, v)
	if err != "" {log.warnf("records: %s: %s", ink.record_id(r), err)}
	return expr
}

@(private = "file")
load_tags :: proc(l: Loader, r: ^ink.Record, form: Form_ID) {
	tags := make([dynamic]string, context.temp_allocator)
	for v in ink.items(ink.get(r, "tags")) {append(&tags, ink.as_text(v))}
	append(&tags, ..keyword_tags(l, r))
	set_tags(l.ws, form, tags[:])
}

// keyword_tags is a kw.<editor id> tag for each of a record's keywords.
@(private = "file")
keyword_tags :: proc(l: Loader, r: ^ink.Record) -> []string {
	tags := make([dynamic]string, context.temp_allocator)
	for v in ink.items(ink.get(r, "keywords")) {
		name := ink.as_text(v)
		if form, ok := form_by_name(l.ws, l.db, name); ok {
			if edid := gamedb.keyword_editor_id(l.db, form); edid != "" {name = edid}
		}
		append(&tags, strings.concatenate({"kw.", name}, context.temp_allocator))
	}
	return tags[:]
}

// ── effects ──────────────────────────────────────────────────────────────────

@(private = "file")
load_effect :: proc(l: Loader, r: ^ink.Record) {
	form := record_form(l, r)
	d := Effect_Def {
		name       = strings.clone(ink.record_id(r)),
		resist     = strings.clone(ink.as_text(ink.get(r, "resist_value"))),
		nostack    = strings.clone(ink.as_text(ink.get(r, "nostack"))),
		behavior   = strings.clone(ink.as_text(ink.get(r, "behavior"))),
		taper      = ink.as_number(ink.get(r, "taper_duration")),
		level_cap  = ink.as_bool(ink.get(r, "level_cap")),
		conditions = compile(l, r, ink.get(r, "conditions")),
		scripts    = read_scripts(l, r),
	}
	state: ink.Field_State
	ink.field(r, "scripts", state = &state)
	d.has_scripts = state != .Unset
	switch ink.as_text(ink.get(r, "stack")) {
	case "add":  d.stack = .Add
	case "keep": d.stack = .Keep
	}
	mods := ink.items(ink.get(r, "stat_mods"))
	d.mods = make([]Stat_Mod, len(mods))
	for v, i in mods {
		d.mods[i] = read_stat_mod(v)
		d.taper = max(d.taper, d.mods[i].taper_duration)
	}
	immune := make([dynamic]string, context.temp_allocator)
	for v in ink.items(ink.get(r, "immune")) {append(&immune, ink.as_text(v))}
	d.immune = clone_tags(immune[:])
	if ink.as_bool(ink.get(r, "dispel_keywords")) {d.dispels = clone_tags(keyword_tags(l, r))}
	set_effect_def(l.ws, l.db, form, d)
	load_tags(l, r, form)
}

@(private = "file")
read_stat_mod :: proc(v: ^ink.Value) -> (m: Stat_Mod) {
	m = {
		stat           = strings.clone(ink.as_text(ink.get(v, "stat"))),
		flat           = ink.as_number(ink.get(v, "flat")),
		scale          = ink.as_number(ink.get(v, "scale"), 1),
		taper_weight   = ink.as_number(ink.get(v, "taper_weight"), 1),
		taper_curve    = ink.as_number(ink.get(v, "taper_curve")),
		taper_duration = ink.as_number(ink.get(v, "taper_duration")),
		detrimental    = ink.as_bool(ink.get(v, "detrimental")),
		recover        = ink.as_bool(ink.get(v, "recover")),
		on_caster      = ink.as_bool(ink.get(v, "on_caster")),
	}
	switch ink.as_text(ink.get(v, "knob")) {
	case "amount":   m.knob = .Amount
	case "capacity": m.knob = .Capacity
	}
	return
}

// ── scripts ──────────────────────────────────────────────────────────────────

// read_scripts is a record's `scripts` as its plugin's VMAD had them: the importer's put_scripts, undone.
@(private = "file")
read_scripts :: proc(l: Loader, r: ^ink.Record) -> []esm.Script_Attach {
	REMOVED :: 3 // esm.Script_Attach.status
	list := ink.items(ink.get(r, "scripts"))
	out := make([]esm.Script_Attach, len(list))
	for v, i in list {
		fields := ink.items(ink.get(v, "props"))
		props := make([dynamic]esm.Script_Prop, 0, len(fields))
		for f in fields {append(&props, read_script_prop(l, r, f) or_continue)}
		out[i] = {
			name   = strings.clone(ink.as_text(ink.get(v, "name"))),
			status = REMOVED if ink.as_bool(ink.get(v, "removed")) else 0,
			props  = props[:],
		}
	}
	return out
}

// read_script_prop is false for a type that no property has.
@(private = "file")
read_script_prop :: proc(l: Loader, r: ^ink.Record, v: ^ink.Value) -> (p: esm.Script_Prop, ok: bool) {
	name, type := ink.as_text(ink.get(v, "name")), ink.as_text(ink.get(v, "prop_type"))
	p.kind, ok = enum_named(esm.Prop_Kind, type)
	if !ok {
		log.warnf("records: %s: script property %s: no type %q", ink.record_id(r), name, type)
		return
	}
	p.name, p.status = strings.clone(name), 1
	list := ink.items(ink.get(v, "val_list"))
	switch p.kind {
	case .Object: p.value = esm.Prop_Object{link(l, r, ink.get(v, "val_ref"), ""), i16(ink.as_int(ink.get(v, "val_int"), -1))}
	case .String: p.value = strings.clone(ink.as_text(ink.get(v, "val_text")))
	case .Int:    p.value = i32(ink.as_int(ink.get(v, "val_int")))
	case .Float:  p.value = ink.as_number(ink.get(v, "val_float"))
	case .Bool:   p.value = ink.as_bool(ink.get(v, "val_bool"))
	case .Object_Array:
		out := make([]esm.Prop_Object, len(list))
		for item, i in list {out[i] = read_object_item(l, r, ink.as_text(item))}
		p.value = out
	case .String_Array:
		out := make([]string, len(list))
		for item, i in list {out[i] = strings.clone(ink.as_text(item))}
		p.value = out
	case .Int_Array:
		out := make([]i32, len(list))
		for item, i in list {out[i] = i32(strconv.parse_int(ink.as_text(item), 10) or_else 0)}
		p.value = out
	case .Float_Array:
		out := make([]f32, len(list))
		for item, i in list {out[i] = strconv.parse_f32(ink.as_text(item)) or_else 0}
		p.value = out
	case .Bool_Array:
		out := make([]bool, len(list))
		for item, i in list {out[i] = ink.as_text(item) == "true"}
		p.value = out
	}
	return
}

// read_object_item reads an object in a list: an id, or "<quest>#<alias>".
@(private = "file")
read_object_item :: proc(l: Loader, r: ^ink.Record, text: string) -> esm.Prop_Object {
	if at := strings.last_index_byte(text, '#'); at >= 0 {
		if alias, ok := strconv.parse_int(text[at + 1:], 10); ok {return {link_name(l, r, text[:at]), i16(alias)}}
	}
	return {link_name(l, r, text), -1}
}

// ── what applies them ────────────────────────────────────────────────────────

// add_entries reads a source's effects. An entry with no area, beside one that has it, hits only what the
// shape struck.
@(private = "file")
add_entries :: proc(l: Loader, r: ^ink.Record, out: ^[dynamic]Spell_Entry, most := max(int)) {
	list := ink.items(ink.get(r, "effects"))
	any_area := false
	for v in list {any_area ||= ink.as_number(ink.get(v, "area")) > 0}
	for v in list[:min(len(list), most)] {
		e := Spell_Entry {
			effect = link(l, r, ink.get(v, "effect"), "magic_effect"),
			m      = ink.as_number(ink.get(v, "magnitude")),
			d      = ink.as_number(ink.get(v, "duration")),
			area   = ink.as_number(ink.get(v, "area")),
		}
		if e.effect == 0 {continue}
		hits := ink.as_text(ink.get(v, "hits"))
		e.direct = hits == "direct" || hits == "" && any_area && e.area == 0
		e.conditions = compile(l, r, ink.get(v, "conditions"))
		append(out, e)
	}
}

// mark_status tags a hostile effect that a source runs for a while `status`.
@(private = "file")
mark_status :: proc(l: Loader, entries: []Spell_Entry) {
	for e in entries {
		if e.d > 0 && source_tag(l.ws, e.effect, "hostile") {add_tag(l.ws, e.effect, "status")}
	}
}

@(private = "file")
source_tag :: proc(ws: ^World_State, form: Form_ID, tag: string) -> bool {
	for t in ws.content.tags[form] {
		if t == tag {return true}
	}
	return false
}

@(private = "file")
load_spell :: proc(l: Loader, r: ^ink.Record) {
	form := record_form(l, r)
	d := Spell_Def {
		name     = strings.clone(ink.record_id(r)),
		display  = strings.clone(ink.as_text(ink.get(r, "name"))),
		anchor   = strings.clone(ink.as_text(ink.get(r, "anchor"))),
		cost     = ink.as_number(ink.get(r, "cost")),
		constant = ink.as_text(ink.get(r, "cast_type")) == "constant",
		half_cost_perk = link(l, r, ink.get(r, "half_cost_perk"), "perk"),
	}
	switch ink.as_text(ink.get(r, "use")) {
	case "held":    d.use = .Held
	case "passive": d.use = .Passive
	case "":        if ink.as_text(ink.get(r, "cast_type")) == "concentration" {d.use = .Held}
	}
	add_entries(l, r, &d.entries)
	d.self, d.shape = read_shape(l, r, d.entries[:])
	d.shape.held = d.use == .Held
	passive := d.constant || d.use == .Passive
	d.self ||= passive
	set_spell_def(l.ws, l.db, form, d)
	load_tags(l, r, form)
	if !passive {mark_status(l, d.entries[:])}
}

// load_item reads a potion, a poison or an ingredient, which is used from the inventory (eating an
// ingredient applies its first effect alone), or a scroll, which a hand holds and casts as the spell of
// the same form.
@(private = "file")
load_item :: proc(l: Loader, r: ^ink.Record) {
	form := record_form(l, r)
	type := ink.as_text(ink.get(r, "consumable_type"))
	use := ink.as_text(ink.get(r, "use"))
	d := Item_Def{}
	if use == "hand" || use == "" && type == "scroll" {
		d.use, d.casts = .Hand, link(l, r, ink.get(r, "casts"), "spell")
		if d.casts == 0 {
			d.casts = form
			load_spell(l, r)
		}
	} else {
		add_entries(l, r, &d.entries, 1 if type == "ingredient" else max(int))
	}
	set_item_def(l.ws, l.db, form, d)
	load_tags(l, r, form)
	if type == "poison" {add_tag(l.ws, form, "poison")}
	mark_status(l, d.entries[:])
}

// load_power reads a power or a lesser power: one word, and its cooldown.
@(private = "file")
load_power :: proc(l: Loader, r: ^ink.Record) {
	form := record_form(l, r)
	d := new_power(r)
	add_entries(l, r, &d.entries)
	d.self, _ = read_shape(l, r, d.entries[:])
	word := Power_Word{count = len(d.entries)}
	clock: gamedb.AV_Kind
	word.cooldown, clock = read_cooldown(r)
	append(&d.words, word)
	d.cooldown = strings.clone(power_timer(r, ink.record_id(r)) if word.cooldown > 0 else "")
	set_power_def(l.ws, l.db, form, d, clock)
	load_tags(l, r, form)
	mark_status(l, d.entries[:])
}

// load_shout reads a shout: a word for each of its spells. Its words recover in real seconds
// (`recovery`), or all by its `cooldown`, on the Voice timer that shouts share.
@(private = "file")
load_shout :: proc(l: Loader, r: ^ink.Record) {
	form := record_form(l, r)
	d := new_power(r)
	cooldown, clock := read_cooldown(r)
	recovery := ink.items(ink.get(r, "recovery"))
	for v, i in ink.items(ink.get(r, "spells")) {
		word := Power_Word{first = len(d.entries), cooldown = cooldown}
		if i < len(recovery) {word.cooldown, clock = ink.as_number(recovery[i]), .Timer}
		spell: ^ink.Record
		if ink.find(l.ws.content.records, "spell", ink.as_text(v), &spell) != .Done || ink.record_status(spell) != .Present {
			log.warnf("records: %s: no spell %q", ink.record_id(r), ink.as_text(v))
			break
		}
		add_entries(l, spell, &d.entries)
		word.count = len(d.entries) - word.first
		if i == 0 {d.self, _ = read_shape(l, spell, d.entries[:])}
		append(&d.words, word)
	}
	if ink.get(r, "shape") != nil {d.self, _ = read_shape(l, r, d.entries[:])}
	d.cooldown = strings.clone(power_timer(r, "Voice"))
	if d.mult == "" {d.mult = strings.clone("ShoutRecoveryMult")}
	set_power_def(l.ws, l.db, form, d, clock)
	load_tags(l, r, form)
	mark_status(l, d.entries[:])
}

@(private = "file")
new_power :: proc(r: ^ink.Record) -> Power_Def {
	return {
		name    = strings.clone(ink.record_id(r)),
		display = strings.clone(ink.as_text(ink.get(r, "name"))),
		mult    = strings.clone(ink.as_text(ink.get(r, "mult"))),
	}
}

@(private = "file")
power_timer :: proc(r: ^ink.Record, unset: string) -> string {
	timer := ink.as_text(ink.get(r, "timer"))
	return timer if timer != "" else unset
}

@(private = "file")
read_cooldown :: proc(r: ^ink.Record) -> (f32, gamedb.AV_Kind) {
	text := ink.as_text(ink.get(r, "cooldown"))
	v, game, ok := parse_cooldown(text)
	if text != "" && !ok {log.warnf("records: %s: cooldown %q is not \"15s\" or \"24h\"", ink.record_id(r), text)}
	return v, .Game_Timer if game else .Timer
}

// read_shape is how a source reaches its target: its own `shape`, or the one its delivery and the first
// projectile of its effects give it. An area on a self spell is an aura; elsewhere it bursts where the
// shape lands. A touch that a hit carries has none.
@(private = "file")
read_shape :: proc(l: Loader, r: ^ink.Record, entries: []Spell_Entry) -> (self: bool, s: magicphys.Shape) {
	if v := ink.get(r, "shape"); v != nil {
		switch ink.as_text(ink.get(v, "form")) {
		case "self":       return true, {}
		case "beam":       s.kind = .Beam
		case "spray":      s.kind = .Spray
		case "projectile": s.kind = .Projectile
		case "aura":       s.kind = .Aura
		}
		s.range = ink.as_number(ink.get(v, "range"))
		s.speed = ink.as_number(ink.get(v, "speed"))
		s.gravity = ink.as_number(ink.get(v, "gravity"))
		s.radius = ink.as_number(ink.get(v, "radius"))
		s.spread = ink.as_number(ink.get(v, "spread")) * math.RAD_PER_DEG
		s.burst = ink.as_number(ink.get(v, "burst"))
		s.lasts = ink.as_number(ink.get(v, "lasts"))
		s.follow = ink.as_bool(ink.get(v, "follow"))
		s.place = ink.as_bool(ink.get(v, "place"))
		return
	}
	area: f32
	for e in entries {area = max(area, e.area * esm.UNITS_PER_FOOT)}
	delivery := ink.as_text(ink.get(r, "delivery"))
	switch delivery {
	case "self":
		if area > 0 {return false, {kind = .Aura, radius = area}}
		return true, {}
	case "contact", "":
		return
	}
	p, has := first_projectile(l, entries)
	range := ink.as_number(ink.get(r, "range"))
	switch {
	case !has || p.type == .Beam || delivery == "target_actor":
		s = {kind = .Beam, range = p.range if p.range > 0 else range if range > 0 else 4096}
	case p.type == .Flame || p.type == .Cone:
		return false, {kind = .Spray, range = p.range, speed = p.speed, spread = (p.cone_spread if p.cone_spread > 0 else 15) * math.RAD_PER_DEG}
	case:
		s = {kind = .Projectile, speed = p.speed, range = p.range, radius = p.collision_radius, place = delivery == "target_location"}
		if p.type == .Lobber || p.type == .Arrow {s.gravity = p.gravity}
	}
	s.burst = area
	return
}

@(private = "file")
first_projectile :: proc(l: Loader, entries: []Spell_Entry) -> (esm.Projectile, bool) {
	for e in entries {
		mgef: ^ink.Record
		if ink.find(l.ws.content.records, "magic_effect", l.ws.content.effect_defs[e.effect].name, &mgef) != .Done {continue}
		form, _ := form_by_name(l.ws, l.db, ink.as_text(ink.get(mgef, "projectile")))
		if p, ok := gamedb.projectile_of(l.db, form); ok {return p, true}
	}
	return {}, false
}

// ── perks ────────────────────────────────────────────────────────────────────

@(private = "file")
load_perk :: proc(l: Loader, r: ^ink.Record) {
	d := Perk_Def{name = strings.clone(ink.record_id(r))}
	for child in ink.children(r, "perk_entry") {
		if e, ok := read_perk_entry(l, child); ok {append(&d.entries, e)}
	}
	form := record_form(l, r)
	if old, ok := &l.ws.content.perk_defs[form]; ok {free_perk_def(old)}
	l.ws.content.perk_defs[form] = d
}

// read_perk_entry is false for an entry that no moment runs.
@(private = "file")
read_perk_entry :: proc(l: Loader, r: ^ink.Record) -> (e: Perk_Entry, ok: bool) {
	if ink.as_text(ink.get(r, "entry_kind")) != "entry_point" {return}
	point := enum_named(gamedb.Entry_Point, ink.as_text(ink.get(r, "entry_point"))) or_return
	if point not_in PERK_POINTS {return}
	func, known := enum_named(gamedb.Perk_Function, ink.as_text(ink.get(r, "func")))
	#partial switch func {
	case .Set_Value, .Add_Value, .Multiply_Value, .Multiply_1_Plus_AV_Mult, .Select_Spell:
	case: known = false
	}
	if !known {
		log.warnf("records: %s: no perk function %q here", ink.record_id(r), ink.as_text(ink.get(r, "func")))
		return
	}
	e = {
		point    = point,
		func     = func,
		priority = i32(ink.as_number(ink.get(r, "priority"))),
		value    = ink.as_number(ink.get(r, "value")),
		spell    = link(l, r, ink.get(r, "spell"), "spell"),
	}
	answered := true
	for tab, i in ([?]string{"tab_0", "tab_1", "tab_2"}) {
		e.tabs[i] = compile(l, r, ink.get(r, tab))
		answered &&= e.tabs[i] == nil || expr_api.answered(e.tabs[i])
	}
	if !answered {
		for t in e.tabs {free_expr(t)}
		return {}, false
	}
	e.stat = strings.clone(ink.as_text(ink.get(r, "stat")))
	return e, true
}

// enum_named is the value whose name is `name` in lower case.
@(private = "file")
enum_named :: proc($E: typeid, name: string) -> (E, bool) {
	for field in reflect.enum_fields_zipped(E) {
		if strings.equal_fold(field.name, name) {return E(field.value), true}
	}
	return {}, false
}
