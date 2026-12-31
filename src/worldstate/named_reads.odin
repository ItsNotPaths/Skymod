package worldstate

// Reads by name, for scripts and plugins: a form, a condition function's argument, and the parts of an
// actor value (<actor>.av.<Name>.value, .capacity or .amount).

import "core:strconv"
import "core:strings"
import "../formats/esm"
import "../gamedb"

// condition_call answers a condition function run on `subject`; the conditions package sets it,
// since it sits above worldstate. Nil reads 0.
condition_call: proc(ws: ^World_State, db: ^gamedb.DB, c: gamedb.Condition, subject, target: Form_ID) -> f32

AV_Part :: enum u8 {
	Value,
	Capacity,
	Amount,
}

// Condition_Arg is a condition function argument: a form, a number, or a name (an editor id,
// "File.esm:012FCD", or an actor value's name).
Condition_Arg :: union {
	Form_ID,
	f64,
	string,
}

// condition_param converts one argument for a parameter of `kind`; the error says why it cannot.
condition_param :: proc(ws: ^World_State, db: ^gamedb.DB, kind: esm.Condition_Param, arg: Condition_Arg) -> (u64, string) {
	switch kind {
	case .None:   return 0, ""
	case .String: return 0, "a string parameter cannot be passed"
	case .Number:
		#partial switch a in arg {
		case f64:    return u64(i64(a)), ""
		case string: if v, ok := condition_number(a); ok {return v, ""}
		}
		return 0, "expected a number or an actor value name"
	case .Form, .Ref:
		#partial switch a in arg {
		case Form_ID: return u64(a), ""
		case string:  if f, ok := form_by_name(ws, db, a); ok {return u64(f), ""}
		}
		return 0, "unknown form"
	}
	return 0, ""
}

// condition_number reads a condition function's number parameter: a number, or an actor value's
// index by its name (GetActorValuePercent).
condition_number :: proc(text: string) -> (v: u64, ok: bool) {
	if v, ok := strconv.parse_i64(text); ok {return u64(v), true}
	name := gamedb.actor_value_name(text) or_return
	for av, i in esm.AV_NAMES {
		if av == name {return u64(i), true}
	}
	return 0, false
}

// form_by_name is the form a string names: "File.esm:012FCD", an inklib id ("skyrim/firebolt"), or an
// editor id. Records of two kinds may share an id: `kind` picks one, and a spell comes before an effect.
form_by_name :: proc(ws: ^World_State, db: ^gamedb.DB, text: string, kind := "") -> (f: Form_ID, ok: bool) {
	if file, colon, local := strings.partition(text, ":"); colon != "" {
		v := strconv.parse_u64(local, 16) or_return
		return gamedb.form_from_file(db, u32(v), file)
	}
	for k in NAMED_KINDS {
		if kind != "" && k != kind {continue}
		if f, ok = ws.content.names[name_key(k, text)]; ok {return}
	}
	if name, imported := ws.content.record_forms[text]; imported {return form_by_name(ws, db, name)}
	return gamedb.form_by_editor_id(db, text)
}

// NAMED_KINDS are the record kinds that define magic (load_magic).
@(private)
NAMED_KINDS := [?]string{"spell", "shout", "enchantment", "consumable", "perk", "magic_effect"}

@(private)
name_key :: proc(kind, name: string) -> string {
	return strings.to_lower(strings.concatenate({kind, ":", name}, context.temp_allocator), context.temp_allocator)
}

// av_part reads a part of `actor`'s actor value `name` (the naming rule's <actor>.av.<Name>.<part>):
// an engine or mod actor value, Level, or a perk by its editor id. An unknown name reads 0.
av_part :: proc(ws: ^World_State, db: ^gamedb.DB, actor: Form_ID, name: string, part: AV_Part) -> f32 {
	if name == "Level" {return f32(actor_level(ws, db, actor))}
	if av, ok := av_name(ws, name); ok {
		switch part {
		case .Value:    return av_current(ws, db, actor, av)
		case .Capacity: return av_max(ws, db, actor, av)
		case .Amount:   return av_amount(ws, db, actor, av)
		}
	}
	if f, ok := gamedb.form_by_editor_id(db, name); ok {
		if _, perk := gamedb.perk_of(db, f); perk {return perk_part(ws, db, actor, f, part)}
	}
	return 0
}

// perk_part is a perk read as an actor value: its value and amount the ranks held, its capacity
// the ranks its chain has.
@(private)
perk_part :: proc(ws: ^World_State, db: ^gamedb.DB, actor, perk: Form_ID, part: AV_Part) -> f32 {
	if part == .Capacity {return f32(gamedb.perk_ranks(db, perk))}
	return f32(perk_rank(ws, db, actor, perk))
}
