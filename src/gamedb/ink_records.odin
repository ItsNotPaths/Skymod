package gamedb

// What every loader of the merged inklib records shares: the form behind an id, and conditions.

import "core:encoding/json"
import "core:log"
import "core:strconv"
import "core:strings"
import "../formats/esm"
import "../formid"
import ink "../inklib/bindings"

// LINK_KINDS are the kinds that a symbol can name. Of two records with one id, the first kind here answers
// a link that does not say its kind.
@(private = "file")
LINK_KINDS := [?]string {
	"weapon", "armor", "consumable", "other_form", "container", "leveled_list", "form_list", "outfit", "recipe",
	"spell", "shout", "enchantment", "perk", "magic_effect",
	"actor_base", "race", "class", "faction", "keyword", "global", "equip_type", "movement_type", "voice_type",
	"quest", "dialogue_branch", "dialogue_topic", "dialogue_info", "ai_package", "message",
	"location", "worldspace", "cell", "placement",
}

@(private = "file")
Link_Key :: struct {
	kind, id: string, // kind "" for any
}

// Links resolves the ids in records. It lives in the temp allocator.
Links :: struct {
	db:    ^DB,
	forms: map[Link_Key]Form_ID,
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
	intern_plugins(db, state, forms)
	l := Links{db, make(map[Link_Key]Form_ID, len(forms) * 3, context.temp_allocator)}
	for id, text in forms {
		if form, ok := form_from_text(db, text); ok {l.forms[{"", id}] = form}
	}
	for imported in ([]bool{true, false}) { // an authored record may take the editor id of an imported one
		for kind in LINK_KINDS {
			for r in ink.present(state, kind) {
				id := ink.record_id(r)
				if (id in forms) != imported {continue}
				form := record_form(db, forms, r)
				l.forms[{kind, id}] = form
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
intern_plugins :: proc(db: ^DB, state: ^ink.State, forms: map[string]string) {
	count: u32
	ink.mod_count(state, &count)
	for i in 0 ..< count {
		mod: ^ink.Mod
		text: string
		about: struct {plugin: string}
		if ink.mod_at(state, i, &mod) != .Done || ink.about(mod, &text) != .Done {continue}
		if json.unmarshal_string(text, &about, allocator = context.temp_allocator) == nil {intern_plugin(db, about.plugin)}
	}
	for _, text in forms {
		file, _, _ := strings.partition(text, ":")
		intern_plugin(db, file)
	}
}

@(private = "file")
intern_plugin :: proc(db: ^DB, file: string) {
	key := strings.to_lower(file, context.temp_allocator)
	if key == "" || key in db.plugin_slots {return}
	slot := u32(0)
	for _, used in db.plugin_slots {slot = max(slot, used + 1)}
	db.plugin_slots[strings.clone(key, db.allocator)] = slot
	append(&db.load_slots, slot)
}

// record_link is the form make_links gave a record.
record_link :: proc(l: ^Links, r: ^ink.Record) -> Form_ID {return l.forms[{ink.record_kind(r), ink.record_id(r)}]}

// link is the form that a symbol names, 0 for none. `kind` picks one of two records with the same id.
link :: proc(l: ^Links, v: ^ink.Value, kind := "") -> Form_ID {
	id := ink.as_text(v)
	if id == "" {return 0}
	if form, ok := l.forms[{kind, id}]; ok {return form}
	if form, ok := l.forms[{"", id}]; ok {return form}
	if form, ok := form_by_editor_id(l.db, id); ok {return form}
	log.warnf("records: nothing is called %q", id)
	return 0
}

// link_list is a list of symbols as forms, owned by the DB; nil when it is unset.
link_list :: proc(l: ^Links, list: ^ink.Value, kind := "") -> []Form_ID {
	items := ink.items(list)
	if len(items) == 0 {return nil}
	out := make([]Form_ID, len(items), l.db.allocator)
	for v, i in items {out[i] = link(l, v, kind)}
	return out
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
