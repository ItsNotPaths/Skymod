package gamedb

// What every loader of the merged inklib records shares: the form behind an id, fields, and conditions.

import "base:runtime"
import "core:encoding/json"
import "core:log"
import "core:strconv"
import "core:strings"
import "core:sync"
import "../formats/esm"
import "../formid"
import ink "../inklib/bindings"

// LINK_KINDS are the kinds that a symbol can name. Of two records with one id, the first kind here answers
// a link that does not say its kind.
@(private = "file")
LINK_KINDS := [?]string {
	"weapon", "armor", "consumable", "other_form", "container", "leveled_list", "form_list", "outfit", "recipe",
	"spell", "shout", "enchantment", "perk", "magic_effect", "projectile", "hazard",
	"effect_shader", "art_object", "imod", "impact", "impact_set", "visual_effect",
	"sound_descriptor", "sound_marker", "sound_category", "sound_output", "acoustic_space", "music_type", "music_track",
	"actor_value_info", "game_setting", "load_screen", "default_objects", "relationship", "association",
	"actor_base", "race", "class", "faction", "keyword", "global", "equip_type", "movement_type", "voice_type",
	"quest", "dialogue_branch", "dialogue_topic", "dialogue_info", "scene", "story_node", "ai_package", "message",
	"location", "worldspace", "cell", "placement",
	"encounter_zone", "weather", "climate", "region", "land_texture", "texture_set", "grass",
}

NO_FORM :: "none" // a symbol that names nothing, to keep a place in a list

@(private = "file")
Link_Key :: struct {
	kind, id: string, // kind "" for any
}

// Links resolves the ids in records. It lives in the temp allocator.
Links :: struct {
	db:    ^DB,
	state: ^ink.State,
	forms: map[Link_Key]Form_ID,
	slots: map[string]u32, // the slot of each imported mod's plugin
	blobs_roots: []string, // ink_world_cells.odin
	blobs:       map[string]Blob_Mod,
}

// RECORD_FILLS each fill a part of the DB. The world is last: its search indexes read the parts before it.
@(rodata)
RECORD_FILLS := [?]proc(l: ^Links){fill_actors_items, fill_base_magic, fill_scripts, fill_narrative_ai, fill_assets_misc, fill_world_cells}

// load_all_records fills the DB from the merged records. `forms` names the plugin form ("File.esm:012FCD")
// behind each imported id. `blobs_roots` are the records folders, which hold the terrain and the navmeshes.
// `progress` counts the RECORD_FILLS done. A DB with no allocator is made here.
load_all_records :: proc(db: ^DB, state: ^ink.State, forms: map[string]string, blobs_roots: []string, progress: ^int = nil) {
	if db.allocator.procedure == nil {db^ = init_empty(context.allocator)}
	if state == nil {return}
	context.allocator = db.allocator
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	l := make_links(db, state, forms)
	l.blobs_roots = blobs_roots
	for fill in RECORD_FILLS {
		fill(&l)
		if progress != nil {sync.atomic_add(progress, 1)}
	}
}

// record_form is the plugin form a record was imported from (`forms`: id -> "File.esm:012FCD"), or the
// plugin form its editor_id names, else one made from its id.
record_form :: proc(db: ^DB, forms: map[string]string, r: ^ink.Record) -> Form_ID {
	id := ink.record_id(r)
	if text, imported := forms[id]; imported {
		if form, ok := form_from_text(db, text); ok {return form}
	}
	if edid := ink.as_text(ink.get(r, "editor_id")); edid != "" {
		if form, ok := form_by_editor_id(db, edid); ok && !formid.is_lua_form(form) {return form}
	}
	return formid.lua_form(ink.record_kind(r), id)
}

// make_links gives every record its form and names the form by its editor id, unless another has the name.
make_links :: proc(db: ^DB, state: ^ink.State, forms: map[string]string) -> Links {
	l := Links {
		db    = db,
		state = state,
		forms = make(map[Link_Key]Form_ID, len(forms) * 3, context.temp_allocator),
		slots = make(map[string]u32, context.temp_allocator),
	}
	intern_plugins(&l, forms)
	for id, text in forms {
		form := form_from_text(db, text) or_continue
		l.forms[{"", id}] = form
		db.known_forms[form] = true // a word of power has no record
	}
	for kind in LINK_KINDS {
		for r in ink.with_state(state, kind, .Deleted) {
			form := record_form(db, forms, r)
			delete_key(&db.known_forms, form)
			delete_key(&db.form_kinds, form)
		}
	}
	for imported in ([]bool{true, false}) { // an authored record may take the editor id of an imported one
		for kind in LINK_KINDS {
			for r in ink.present(state, kind) {
				id := ink.record_id(r)
				if (id in forms) != imported {continue}
				form := record_form(db, forms, r)
				l.forms[{kind, id}] = form
				db.known_forms[form] = true
				if (Link_Key{"", id}) not_in l.forms {l.forms[{"", id}] = form}
				edid := ink.as_text(ink.get(r, "editor_id"))
				if _, taken := form_by_editor_id(db, edid); !taken {put_edid(db, &db.form_by_edid, form, edid)}
			}
		}
	}
	return l
}

// intern_plugins gives a slot to each plugin that the DB did not load, in load order.
@(private = "file")
intern_plugins :: proc(l: ^Links, forms: map[string]string) {
	count: u32
	ink.mod_count(l.state, &count)
	for i in 0 ..< count {
		mod: ^ink.Mod
		text: string
		about: struct {plugin: string}
		if ink.mod_at(l.state, i, &mod) != .Done || ink.about(mod, &text) != .Done {continue}
		if json.unmarshal_string(text, &about, allocator = context.temp_allocator) != nil || about.plugin == "" {continue}
		l.slots[ink.mod_name(mod)] = intern_plugin(l.db, about.plugin)
	}
	for _, text in forms {
		file, _, _ := strings.partition(text, ":")
		intern_plugin(l.db, file)
	}
}

@(private = "file")
intern_plugin :: proc(db: ^DB, file: string) -> (slot: u32) {
	key := strings.to_lower(file, context.temp_allocator)
	if known, ok := db.plugin_slots[key]; ok || key == "" {return known}
	for _, used in db.plugin_slots {slot = max(slot, used + 1)}
	db.plugin_slots[strings.clone(key, db.allocator)] = slot
	append(&db.load_slots, slot)
	return
}

// recordless_form is the form behind "skyrim/000014": the importer names a form with no record by its number.
@(private = "file")
recordless_form :: proc(l: ^Links, id: string) -> (form: Form_ID, ok: bool) {
	mod, _, number := strings.partition(id, "/")
	slot := l.slots[mod] or_return
	if len(number) != 6 {return}
	local := strconv.parse_uint(number, 16) or_return
	return Form_ID(slot) << 32 | Form_ID(local), true
}

// record_link is the form make_links gave a record.
record_link :: proc(l: ^Links, r: ^ink.Record) -> Form_ID {return l.forms[{ink.record_kind(r), ink.record_id(r)}]}

// link is the form that a symbol names, 0 for none. `kind` picks one of two records with the same id.
link :: proc(l: ^Links, v: ^ink.Value, kind := "") -> Form_ID {return link_id(l, ink.as_text(v), kind)}

link_id :: proc(l: ^Links, id: string, kind := "") -> Form_ID {
	if id == "" || id == NO_FORM {return 0}
	if form, ok := l.forms[{kind, id}]; ok {return form}
	if form, ok := l.forms[{"", id}]; ok {return form}
	if form, ok := form_by_editor_id(l.db, id); ok {return form}
	if form, ok := recordless_form(l, id); ok {
		l.db.known_forms[form] = true
		return form
	}
	log.warnf("records: nothing is called %q", id)
	return 0
}

// set_link stores the form that a field names, if it is set.
@(private)
set_link :: proc(l: ^Links, m: ^map[Form_ID]Form_ID, form: Form_ID, r: ^ink.Record, name: string, kind := "") {
	if v := ink.get(r, name); v != nil {m[form] = link(l, v, kind)}
}

// link_list is a list of symbols as forms, owned by the DB; nil when it is unset.
link_list :: proc(l: ^Links, list: ^ink.Value, kind := "") -> []Form_ID {
	items := ink.items(list)
	if len(items) == 0 {return nil}
	out := make([]Form_ID, len(items), l.db.allocator)
	for v, i in items {out[i] = link(l, v, kind)}
	return out
}

// ── kinds ────────────────────────────────────────────────────────────────────

@(private)
Shared :: enum {
	Name,
	Voice_Edid,
	Keywords,
	Worth, // gold value and weight
}

@(private)
Kind_Loader :: struct {
	kind:   string,
	class:  Form_Kind, // .Unknown when it has none, or `load` sets it
	shared: bit_set[Shared],
	load:   proc(l: ^Links, r: ^ink.Record, form: Form_ID),
}

@(private)
load_kinds :: proc(l: ^Links, loaders: []Kind_Loader) {
	for loader in loaders {
		for r in ink.present(l.state, loader.kind) {
			runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
			form := record_link(l, r)
			if loader.class != .Unknown {l.db.form_kinds[form] = loader.class}
			load_shared(l, r, form, loader.shared)
			loader.load(l, r, form)
		}
	}
}

@(private = "file")
load_shared :: proc(l: ^Links, r: ^ink.Record, form: Form_ID, shared: bit_set[Shared]) {
	db := l.db
	if .Name in shared {
		if name := own_text(l, r, "name"); name != "" {put(db, &db.names, form, name)} else {drop(db, &db.names, form)}
	}
	if .Voice_Edid in shared {
		edid := ink.as_text(ink.get(r, "editor_id"))
		if edid != "" {put(db, &db.voice_edids, form, strings.to_lower(edid, db.allocator))} else {drop(db, &db.voice_edids, form)}
	}
	if .Keywords in shared {
		if keywords := link_list(l, ink.get(r, "keywords"), "keyword"); keywords != nil {
			put(db, &db.keywords, form, keywords)
		} else {
			drop(db, &db.keywords, form)
		}
	}
	if .Worth in shared {
		db.base_value[form] = int_of(r, "value", i32)
		db.base_weight[form] = number_of(r, "weight")
	}
}

// ── fields of a record (^ink.Record) or a struct (^ink.Value) ────────────────

@(private)
int_of :: proc(r: ^$R, name: string, $T: typeid, unset: i64 = 0) -> T {return T(ink.as_int(ink.get(r, name), unset))}

@(private)
number_of :: proc(r: ^$R, name: string, unset: f32 = 0) -> f32 {return ink.as_number(ink.get(r, name), unset)}

@(private)
bool_of :: proc(r: ^$R, name: string) -> bool {return ink.as_bool(ink.get(r, name))}

@(private)
link_of :: proc(l: ^Links, r: ^$R, name: string, kind := "") -> Form_ID {return link(l, ink.get(r, name), kind)}

// own_text is a text field that the DB owns, "" when it is unset.
@(private)
own_text :: proc(l: ^Links, r: ^$R, name: string) -> string {
	text := ink.as_text(ink.get(r, name))
	return strings.clone(text, l.db.allocator) if text != "" else ""
}

// tag_of is a four-letter code ("KILL").
@(private)
tag_of :: proc(r: ^$R, name: string) -> (tag: [4]u8) {
	copy(tag[:], ink.as_text(ink.get(r, name)))
	return
}

@(private)
bytes_of :: proc(r: ^$R, name: string, out: []u8) {
	for v, i in ink.items(ink.get(r, name)) {
		if i < len(out) {out[i] = u8(ink.as_int(v))}
	}
}

@(private)
vec3_of :: proc(r: ^$R, name: string) -> [3]f32 {
	v := ink.get(r, name)
	return {number_of(v, "x"), number_of(v, "y"), number_of(v, "z")}
}

// read_each reads child records, or a list's structs, into a list that the DB owns.
@(private)
read_each :: proc(l: ^Links, from: []$E, read: proc(l: ^Links, from: E) -> $T) -> []T {
	out := make([]T, len(from), l.db.allocator)
	for e, i in from {out[i] = read(l, e)}
	return out
}

// contents_from reads a list of item_count.
@(private)
contents_from :: proc(l: ^Links, list: ^ink.Value) -> []Content_Entry {
	return read_each(l, ink.items(list), proc(l: ^Links, v: ^ink.Value) -> Content_Entry {
		return {link_of(l, v, "item"), int_of(v, "count", i32, 1)}
	})
}

// overrides_of reads the four package lists that an actor or an alias can replace.
@(private)
overrides_of :: proc(l: ^Links, r: ^$R) -> Override_Packages {
	return {
		combat     = link_of(l, r, "combat_override", "form_list"),
		spectator  = link_of(l, r, "spectator_override", "form_list"),
		corpse     = link_of(l, r, "corpse_override", "form_list"),
		guard_warn = link_of(l, r, "guard_warn_override", "form_list"),
	}
}

// ── conditions ───────────────────────────────────────────────────────────────

@(private = "file")
Run :: []Condition // one of them must hold

// read_conditions turns a condition_expr into a CTDA list: every OR run must hold, and an Or flag joins a
// condition to the next one. Negates go down to the operators, and an "any" of "all" groups is multiplied out.
// The list is the DB's (free_conditions).
read_conditions :: proc(l: ^Links, expr: ^ink.Value) -> []Condition {
	if expr == nil {return nil}
	negate := ink.as_bool(ink.get(expr, "negate"))
	any := is_any(expr, negate)
	runs := make([dynamic]Run, context.temp_allocator)
	for group, i in ink.items(ink.get(expr, "groups")) {
		more := group_runs(l, group, negate)
		if any && i > 0 {runs = either(runs[:], more)} else {append(&runs, ..more)}
	}
	out := make([dynamic]Condition, l.db.allocator)
	for run in runs {
		for c, i in run {
			c := c
			c.text = strings.clone(c.text, l.db.allocator) if c.text != "" else ""
			if i < len(run) - 1 {c.flags += {.Or}}
			append(&out, c)
		}
	}
	shrink(&out)
	return out[:]
}

// is_any: a negated "all" is an "any" of negated parts, and the other way round.
@(private = "file")
is_any :: proc(v: ^ink.Value, negate: bool) -> bool {return (ink.as_text(ink.get(v, "mode")) == "any") != negate}

@(private = "file")
group_runs :: proc(l: ^Links, group: ^ink.Value, negate: bool) -> []Run {
	negate := negate != ink.as_bool(ink.get(group, "negate"))
	items := ink.items(ink.get(group, "items"))
	conditions := make([]Condition, len(items), context.temp_allocator)
	for v, i in items {conditions[i] = read_condition(l, v, negate)}
	runs := make([dynamic]Run, context.temp_allocator)
	if is_any(group, negate) {
		append(&runs, conditions)
	} else {
		for i in 0 ..< len(conditions) {append(&runs, conditions[i:][:1])}
	}
	return runs[:]
}

// either is the runs that hold when all of `a` or all of `b` hold.
@(private = "file")
either :: proc(a, b: []Run) -> [dynamic]Run {
	out := make([dynamic]Run, 0, len(a) * len(b), context.temp_allocator)
	for x in a {
		for y in b {
			run := make([dynamic]Condition, 0, len(x) + len(y), context.temp_allocator)
			append(&run, ..x)
			append(&run, ..y)
			append(&out, run[:])
		}
	}
	return out
}

@(private = "file", rodata)
NEGATED_OP := [esm.Condition_Op]esm.Condition_Op {
	.Equal          = .NotEqual,
	.NotEqual       = .Equal,
	.Greater        = .LessOrEqual,
	.GreaterOrEqual = .Less,
	.Less           = .GreaterOrEqual,
	.LessOrEqual    = .Greater,
}

@(private = "file")
UNKNOWN_FUNCTION :: max(u16)

// read_condition: without "op" and "value" it tests `== 1`. Its text is the record's.
@(private = "file")
read_condition :: proc(l: ^Links, v: ^ink.Value, negate: bool) -> Condition {
	c := Condition {
		function  = condition_function(ink.as_text(ink.get(v, "pred"))),
		op        = ink.as_choice(ink.get(v, "op"), &esm.CONDITION_OP_NAMES),
		global    = link(l, ink.get(v, "global"), "global"),
		run_on    = ink.as_choice(ink.get(v, "run_on"), &esm.CONDITION_RUN_ON_NAMES),
		reference = link(l, ink.get(v, "ref")),
		param3    = i32(ink.as_int(ink.get(v, "param3"), -1)),
		text      = ink.as_text(ink.get(v, "text")),
	}
	if ink.get(v, "global") != nil {c.flags += {.Use_Global}} else {c.value = ink.as_number(ink.get(v, "value"), 1)}
	if ink.as_bool(ink.get(v, "swap")) {c.flags += {.Swap}}
	if ink.as_bool(ink.get(v, "use_aliases")) {c.flags += {.Use_Aliases}}
	if ink.as_bool(ink.get(v, "use_pack_data")) {c.flags += {.Use_Pack_Data}}
	if negate != ink.as_bool(ink.get(v, "negate")) {c.op = NEGATED_OP[c.op]}
	c.param1 = condition_param(l, c, 0, ink.get(v, "param1"))
	c.param2 = condition_param(l, c, 1, ink.get(v, "param2"))
	return c
}

// condition_function is the index of a function by its name, or "function_<index>" for one with no name.
@(private = "file")
condition_function :: proc(name: string) -> u16 {
	if index, known := esm.condition_function_by_name(name); known {return index}
	if index, ok := strconv.parse_uint(strings.trim_prefix(name, "function_"), 10); ok && index < uint(UNKNOWN_FUNCTION) {return u16(index)}
	log.warnf("records: no condition function %q", name)
	return UNKNOWN_FUNCTION
}

@(private = "file")
condition_param :: proc(l: ^Links, c: Condition, i: int, v: ^ink.Value) -> u64 {
	if v == nil {return 0}
	if esm.condition_param_is_form({function = c.function, flags = c.flags}, i) {return u64(link(l, v))}
	number, ok := condition_number(ink.as_text(v))
	if !ok {log.warnf("records: %q is not a number or an actor value", ink.as_text(v))}
	return number
}
