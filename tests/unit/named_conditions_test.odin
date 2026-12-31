package unit_tests

// Requirement tests for named conditions: predicate names, all/any/not trees, and the compilers for
// CTDA lists and inklib values.

import "core:fmt"
import "core:mem"
import "core:testing"
import "../../src/condfn"
import "../../src/conditions"
import "../../src/formats/esm"
import "../../src/formid"
import "../../src/gamedb"
import ink "../../src/inklib/bindings"
import "../../src/worldstate"

// GetGlobalValue(SWITCHES[i]) is the truth value of variable i.
@(private = "file")
SWITCHES := [4]gamedb.Form_ID{0xE1, 0xE2, 0xE3, 0xE4}

@(private = "file")
set_switches :: proc(ws: ^worldstate.World_State, bits: int) {
	for form, i in SWITCHES {worldstate.set_global(ws, form, f32(bits >> uint(i) & 1))}
}

@(private = "file")
switch_on :: proc(i: int, or_next := false) -> gamedb.Condition {
	return {function = 74, op = .Equal, value = 1, param1 = u64(SWITCHES[i]), flags = {.Or} if or_next else {}}
}

@(private = "file")
LEAF_FIELDS :: `
	{"name": "pred", "type": "text"},
	{"name": "op", "type": "choice", "choices": ["==", "!=", ">", ">=", "<", "<="]},
	{"name": "value", "type": "decimal"},
	{"name": "global", "type": "integer"},
	{"name": "run_on", "type": "choice", "choices": ["subject", "target", "reference", "combat_target",
		"linked_ref", "quest_alias", "package_data", "event_data"]},
	{"name": "ref", "type": "integer"},
	{"name": "param1", "type": "integer"},
	{"name": "param2", "type": "integer"},
	{"name": "param3", "type": "integer"},
	{"name": "text", "type": "text"},
	{"name": "swap", "type": "boolean"},
	{"name": "use_aliases", "type": "boolean"},
	{"name": "use_pack_data", "type": "boolean"},
	{"name": "negate", "type": "boolean"}`

// condition_loose has the types that a careless schema could give, and forms by record ID.
@(private = "file")
SCHEMA :: `{"structs": [
	{"name": "condition_leaf", "fields": [` + LEAF_FIELDS + `]},
	{"name": "condition_group", "fields": [
		{"name": "mode", "type": "choice", "choices": ["all", "any"]},
		{"name": "negate", "type": "boolean"},
		{"name": "items", "type": "condition_leaf", "many": true}]},
	{"name": "condition_expr", "fields": [` + LEAF_FIELDS + `,
		{"name": "mode", "type": "choice", "choices": ["all", "any"]},
		{"name": "groups", "type": "condition_group", "many": true},
		{"name": "items", "type": "condition_leaf", "many": true},
		{"name": "all", "type": "condition_group", "many": true},
		{"name": "any", "type": "condition_leaf", "many": true},
		{"name": "not", "type": "condition_group"}]},
	{"name": "condition_loose", "fields": [
		{"name": "pred", "type": "text"},
		{"name": "op", "type": "text"},
		{"name": "value", "type": "integer"},
		{"name": "run_on", "type": "text"},
		{"name": "global", "type": "text"},
		{"name": "ref", "type": "text"},
		{"name": "param1", "type": "text"},
		{"name": "param2", "type": "text"},
		{"name": "param3", "type": "text"},
		{"name": "swap", "type": "integer"},
		{"name": "negate", "type": "text"},
		{"name": "mode", "type": "text"},
		{"name": "items", "type": "condition_leaf", "many": true},
		{"name": "any", "type": "condition_leaf"}]}],
	"kinds": [{"name": "topic", "fields": [
		{"name": "conditions", "type": "condition_expr"},
		{"name": "condition_list", "type": "condition_expr", "many": true},
		{"name": "loose", "type": "condition_loose"},
		{"name": "numbers", "type": "integer", "many": true}]}]}`

// load_topic loads a mod with one topic that has one field. The state lives in the temp allocator.
@(private = "file")
load_topic :: proc(t: ^testing.T, field, json: string, loc := #caller_location) -> (state: ^ink.State, result: ink.Result) {
	cfg := ink.Config{mod_cap = 1, kind_cap = 8, record_cap = 8, entry_cap = 8, problem_cap = 4}
	memory := make([]u8, ink.state_size(&cfg) + 128 * mem.Kilobyte, context.temp_allocator)
	testing.expect_value(t, ink.open(raw_data(memory), len(memory), &cfg, &state), ink.Result.Done, loc)
	testing.expect_value(t, ink.load_schema(state, SCHEMA), ink.Result.Done, loc)
	mod := fmt.tprint(`{"masters":[],"records":[{"verb":"define","kind":"topic","id":"x","`, field, `":`, json, `}]}`, sep = "")
	return state, ink.add_mod(state, "m", mod)
}

@(private = "file")
parse_field :: proc(t: ^testing.T, field, json: string, loc := #caller_location) -> (value: ^ink.Value) {
	state, result := load_topic(t, field, json, loc)
	testing.expectf(t, result == .Done, "%s: %v", json, result, loc = loc)
	testing.expect_value(t, ink.merge(state), ink.Result.Done, loc)
	topic: ^ink.Record
	testing.expect_value(t, ink.find(state, "topic", "x", &topic), ink.Result.Done, loc)
	testing.expect_value(t, ink.field(topic, field, &value), ink.Result.Done, loc)
	return
}

@(private = "file")
parse :: proc(t: ^testing.T, json: string, loc := #caller_location) -> ^ink.Value {
	return parse_field(t, "condition_list" if json[0] == '[' else "conditions", json, loc)
}

@(private = "file")
holds_value :: proc(t: ^testing.T, ctx: ^conditions.Context, val: ^ink.Value, loc := #caller_location) -> bool {
	reg := conditions.default_registry()
	expr, err := conditions.compile_value(reg, val)
	defer conditions.destroy_compiled(&expr)
	testing.expect_value(t, err, "", loc)
	return conditions.eval_compiled(ctx, reg, expr)
}

@(private = "file")
holds :: proc(t: ^testing.T, ctx: ^conditions.Context, json: string, loc := #caller_location) -> bool {
	return holds_value(t, ctx, parse(t, json, loc), loc)
}

@(test)
test_named_cond_bridge :: proc(t: ^testing.T) {
	reg := conditions.make_registry()
	defer conditions.destroy_registry(reg)

	av, ok := conditions.pred_by_name(reg, "GetActorValue")
	testing.expect(t, ok && av != 0)
	opcode, has_opcode := conditions.pred_opcode(reg, av)
	testing.expect(t, has_opcode && opcode == 14, "GetActorValue is 14")
	stage, _ := conditions.pred_by_opcode(reg, 58)
	testing.expect_value(t, conditions.pred_name(reg, stage), "GetStage")
	folded, _ := conditions.pred_by_name(reg, "gETaCTORvALUE")
	testing.expect_value(t, folded, av)

	for f, i in esm.CONDITION_FUNCTIONS {
		if f.name == "" {continue}
		by_name, named := conditions.pred_by_name(reg, f.name)
		by_opcode, numbered := conditions.pred_by_opcode(reg, u16(i))
		testing.expectf(t, named && numbered && by_name == by_opcode, "%s <-> %d", f.name, i)
	}

	_, ok = conditions.pred_by_name(reg, "NoSuchThing")
	testing.expect(t, !ok, "an unknown name")
	_, ok = conditions.pred_by_opcode(reg, 9999)
	testing.expect(t, !ok, "an unknown opcode")
	_, ok = conditions.pred_by_opcode(reg, conditions.NO_OPCODE)
	testing.expect(t, !ok, "NO_OPCODE is no opcode")

	aura := conditions.register_lua_predicate(reg, "HasCustomAura")
	found, _ := conditions.pred_by_name(reg, "hascustomaura")
	testing.expect_value(t, found, aura)
	testing.expect_value(t, conditions.pred_name(reg, aura), "HasCustomAura")
	opcode, has_opcode = conditions.pred_opcode(reg, aura)
	testing.expect(t, !has_opcode && opcode == conditions.NO_OPCODE, "a Lua predicate has no opcode")
	testing.expect_value(t, conditions.register_lua_predicate(reg, "HasCustomAura"), aura)
	_, ok = conditions.pred_by_name(conditions.default_registry(), "HasCustomAura")
	testing.expect(t, !ok, "registries are separate")

	// Lua can fill in for a built-in the engine has no body for (GetScale, 24).
	scale, _ := conditions.pred_by_name(reg, "GetScale")
	testing.expect_value(t, conditions.register_lua_predicate(reg, "GetScale"), scale)
	opcode, _ = conditions.pred_opcode(reg, scale)
	testing.expect_value(t, opcode, 24)
}

// Every flag pattern of every list of up to four conditions, on every truth assignment.
@(test)
test_named_cond_ctda_or_runs :: proc(t: ^testing.T) {
	db: gamedb.DB
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	ctx := conditions.Context{db = &db, ws = &ws, subject = ws.player}
	reg := conditions.default_registry()

	for count in 0 ..= len(SWITCHES) {
		for flags in 0 ..< 1 << uint(count) {
			list: [len(SWITCHES)]gamedb.Condition
			for i in 0 ..< count {list[i] = switch_on(i, flags >> uint(i) & 1 != 0)}
			expr := conditions.compile_ctda(reg, list[:count])
			defer conditions.destroy_compiled(&expr)
			for bits in 0 ..< 1 << uint(count) {
				set_switches(&ws, bits)
				want := conditions.all(&ctx, list[:count])
				testing.expectf(t, conditions.eval_compiled(&ctx, reg, expr) == want, "count %d flags %b bits %b", count, flags, bits)
			}
		}
	}

	pairs := conditions.compile_ctda(reg, {switch_on(0, true), switch_on(1), switch_on(2, true), switch_on(3)})
	defer conditions.destroy_compiled(&pairs)
	for bits in 0 ..< 16 {
		set_switches(&ws, bits)
		testing.expect_value(t, conditions.eval_compiled(&ctx, reg, pairs), bits & 0b0011 != 0 && bits & 0b1100 != 0)
	}

	single := conditions.compile_ctda(reg, {switch_on(0)})
	defer conditions.destroy_compiled(&single)
	testing.expect_value(t, len(single.nodes), 1)
}

@(private = "file") A :: `{"pred":"GetGlobalValue","param1":225}`
@(private = "file") B :: `{"pred":"GetGlobalValue","param1":226}`
@(private = "file") C :: `{"pred":"GetGlobalValue","param1":227}`
@(private = "file") D :: `{"pred":"GetGlobalValue","param1":228}`
@(private = "file") NOT_A :: `{"pred":"GetGlobalValue","param1":225,"negate":true}`
@(private = "file") NOT_D :: `{"pred":"GetGlobalValue","param1":228,"negate":true}`

// Each expression is one record field, checked on every truth assignment.
@(test)
test_named_cond_grouping :: proc(t: ^testing.T) {
	db: gamedb.DB
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	ctx := conditions.Context{db = &db, ws = &ws, subject = ws.player}
	reg := conditions.default_registry()

	Case :: struct {
		json: string,
		want: proc(a, b, c, d: bool) -> bool,
	}
	cases := []Case {
		{`{"mode":"any","groups":[{"mode":"all","items":[` + A + `,` + B + `]},{"mode":"all","items":[` + C + `,` + NOT_D + `]}]}`,
			proc(a, b, c, d: bool) -> bool {return (a && b) || (c && !d)}},
		{`{"groups":[{"items":[` + A + `,` + B + `]},{"mode":"any","negate":true,"items":[` + C + `,` + D + `]}]}`,
			proc(a, b, c, d: bool) -> bool {return a && b && !(c || d)}},
		{`{"mode":"any","negate":true,"groups":[{"items":[` + A + `,` + B + `]},{"items":[` + C + `]}]}`,
			proc(a, b, c, d: bool) -> bool {return !((a && b) || c)}},
		{`{"mode":"any","negate":true,"items":[` + A + `,` + B + `]}`, proc(a, b, c, d: bool) -> bool {return !(a || b)}},
		{`{"negate":false,"items":[` + A + `,` + B + `]}`, proc(a, b, c, d: bool) -> bool {return a && b}},
		{`[` + A + `,{"mode":"any","items":[` + B + `,` + C + `]},` + NOT_D + `]`, proc(a, b, c, d: bool) -> bool {return a && (b || c) && !d}},
		{`{"all":[{"mode":"any","items":[` + A + `,` + B + `]},{"items":[` + C + `]}]}`, proc(a, b, c, d: bool) -> bool {return (a || b) && c}},
		{`{"any":[` + A + `,` + B + `]}`, proc(a, b, c, d: bool) -> bool {return a || b}},
		{`{"not":{"items":[` + A + `,` + B + `]}}`, proc(a, b, c, d: bool) -> bool {return !(a && b)}},
		{NOT_A, proc(a, b, c, d: bool) -> bool {return !a}},
	}
	for c in cases {
		expr, err := conditions.compile_value(reg, parse(t, c.json))
		defer conditions.destroy_compiled(&expr)
		testing.expect_value(t, err, "")
		for bits in 0 ..< 16 {
			set_switches(&ws, bits)
			want := c.want(bits & 1 != 0, bits & 2 != 0, bits & 4 != 0, bits & 8 != 0)
			testing.expectf(t, conditions.eval_compiled(&ctx, reg, expr) == want, "%s: %04b", c.json, bits)
		}
	}
	testing.expect(t, holds(t, &ctx, `{"all":[]}`), "an empty all passes")
	testing.expect(t, !holds(t, &ctx, `{"any":[]}`), "an empty any fails")
	testing.expect(t, holds_value(t, &ctx, nil), "a record without conditions passes")
}

// A leaf runs on the form its run_on names, and answers as the CTDA does.
@(test)
test_named_cond_run_on :: proc(t: ^testing.T) {
	SUBJECT, TARGET, REFERENCE, LINKED, ALIASED, EVENT, NOBODY :: 0xA01, 0xA02, 0xA03, 0xA04, 0xA05, 0xA06, 0xA07
	QUEST :: gamedb.Form_ID(0xC01)
	db: gamedb.DB
	defer delete(db.linked_refs)
	db.linked_refs[SUBJECT] = {{0, LINKED}}
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	worldstate.fill_alias(&ws, formid.alias_handle(QUEST, 2) or_else 0, ALIASED)
	event := worldstate.Story_Event{ref1 = EVENT}
	ctx := conditions.Context{db = &db, ws = &ws, subject = SUBJECT, target = TARGET, quest = QUEST, event = &event}
	reg := conditions.default_registry()

	Case :: struct {
		name:   string,
		run_on: esm.Condition_Run_On,
		param3: i32,
		form:   int, // 0 = the context cannot say, so any form passes
	}
	cases := []Case {
		{"subject", .Subject, -1, SUBJECT},
		{"target", .Target, -1, TARGET},
		{"reference", .Reference, -1, REFERENCE},
		{"combat_target", .CombatTarget, -1, TARGET},
		{"linked_ref", .LinkedRef, -1, LINKED},
		{"quest_alias", .QuestAlias, 2, ALIASED},
		{"package_data", .PackageData, -1, 0},
		{"event_data", .EventData, conditions.EVENT_ACTOR_1, EVENT},
	}
	for c in cases {
		for form in ([]int{SUBJECT, TARGET, REFERENCE, LINKED, ALIASED, EVENT, NOBODY}) {
			json := fmt.tprint(`{"pred":"GetIsReference","ref":`, REFERENCE, `,"run_on":"`, c.name, `","param1":`, form, `,"param3":`, c.param3, `}`, sep = "")
			want := c.form == 0 || c.form == form
			testing.expectf(t, holds(t, &ctx, json) == want, "%s", json)

			ctda := []gamedb.Condition{{function = 136, op = .Equal, value = 1, param1 = u64(form), param3 = c.param3, reference = REFERENCE, run_on = c.run_on}}
			expr := conditions.compile_ctda(reg, ctda)
			defer conditions.destroy_compiled(&expr)
			testing.expectf(t, conditions.eval_compiled(&ctx, reg, expr) == want && conditions.all(&ctx, ctda) == want, "CTDA: %s", json)
		}
	}
}

@(test)
test_named_cond_parameters :: proc(t: ^testing.T) {
	SUBJECT, TARGET :: gamedb.Form_ID(0xA01), gamedb.Form_ID(0xA02)
	QUEST, PACK :: gamedb.Form_ID(0xC01), gamedb.Form_ID(0xB01)
	db: gamedb.DB
	defer delete(db.packages)
	db.packages[PACK] = {inputs = {{index = 17, value = gamedb.Package_Target{kind = .SpecificRef, form = SUBJECT}}}}
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	worldstate.fill_alias(&ws, formid.alias_handle(QUEST, 2) or_else 0, SUBJECT)
	ctx := conditions.Context{db = &db, ws = &ws, subject = SUBJECT, target = TARGET, quest = QUEST, pack = PACK}

	testing.expect(t, holds(t, &ctx, `{"pred":"GetIsReference","param1":2562,"swap":true}`), "swap asks the target")
	testing.expect(t, !holds(t, &ctx, `{"pred":"GetIsReference","param1":2562,"swap":false}`), "no swap asks the subject")
	testing.expect(t, holds(t, &ctx, `{"pred":"GetIsReference","param1":2,"use_aliases":true}`), "alias 2 is the subject")
	testing.expect(t, !holds(t, &ctx, `{"pred":"GetIsReference","param1":3,"use_aliases":true}`), "alias 3 is empty")
	testing.expect(t, holds(t, &ctx, `{"pred":"GetIsReference","param1":17,"use_pack_data":true}`), "data slot 17 is the subject")
	ctx.subject = TARGET
	testing.expect(t, !holds(t, &ctx, `{"pred":"GetIsReference","param1":17,"use_pack_data":true}`), "and not the target")

	worldstate.set_global(&ws, SWITCHES[0], 5)
	Op_Case :: struct {
		op:                   string,
		below, equal, above:  bool, // 5 <op> 6, 5 <op> 5, 5 <op> 4
	}
	for c in ([]Op_Case{{"==", false, true, false}, {"!=", true, false, true}, {">", false, false, true}, {">=", false, true, true}, {"<", true, false, false}, {"<=", true, true, false}}) {
		for want, i in ([3]bool{c.below, c.equal, c.above}) {
			json := fmt.tprint(`{"pred":"GetGlobalValue","param1":225,"op":"`, c.op, `","value":`, 6 - i, `}`, sep = "")
			testing.expectf(t, holds(t, &ctx, json) == want, "%s", json)
		}
		worldstate.set_global(&ws, SWITCHES[1], 5)
		json := fmt.tprint(`{"pred":"GetGlobalValue","param1":225,"op":"`, c.op, `","global":226}`, sep = "")
		testing.expectf(t, holds(t, &ctx, json) == c.equal, "%s", json)
	}

	ctx.quest_vars.read = proc(data: rawptr, quest: gamedb.Form_ID, name: string) -> (f32, bool) {
		return 7 if quest == QUEST && name == "::done_var" else 0, true
	}
	testing.expect(t, holds(t, &ctx, `{"pred":"GetVMQuestVariable","param1":3073,"text":"::done_var","value":7}`), "the variable by name")
	testing.expect(t, !holds(t, &ctx, `{"pred":"GetVMQuestVariable","param1":3073,"text":"::other_var","value":7}`), "another variable")
}

@(test)
test_named_cond_compile_errors :: proc(t: ^testing.T) {
	db: gamedb.DB
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	ctx := conditions.Context{db = &db, ws = &ws, subject = ws.player}
	reg := conditions.default_registry()

	testing.expect(t, holds(t, &ctx, `{"pred":"NoSuchThing","value":3}`), "an unknown predicate passes")
	for json in ([]string {
		`{"pred":"GetStage","op":"=>"}`,
		`{"pred":"GetStage","run_on":"nobody"}`,
		`{"pred":"GetStage","value":"ten"}`,
		`{"pred":"GetStage","swap":1}`,
		`{"pred":"GetStage","parm1":1}`,
		`{"pred":"GetStage","param1":"some-quest"}`,
		`{"any":{"pred":"GetStage"}}`,
		`[{"pred":"GetStage"},5]`,
	}) {
		_, result := load_topic(t, "condition_list" if json[0] == '[' else "conditions", json)
		testing.expectf(t, result != .Done, "the schema must refuse %s", json)
	}

	Bad :: struct {
		field, json: string,
	}
	for bad in ([]Bad {
		{"loose", `{"pred":"GetStage","op":"=>"}`},
		{"loose", `{"pred":"GetStage","run_on":"nobody"}`},
		{"loose", `{"pred":"GetStage","param3":"ten"}`},
		{"loose", `{"pred":"GetStage","swap":1}`},
		{"loose", `{"pred":"GetStage","negate":"yes"}`},
		{"loose", `{"pred":"GetStage","param1":"some-quest"}`},
		{"loose", `{"mode":"some","items":[{"pred":"GetStage"}]}`},
		{"loose", `{"any":{"pred":"GetStage"}}`},
		{"conditions", `{"op":"=="}`},
		{"conditions", `{"pred":"GetStage","items":[{"pred":"GetStage"}]}`},
		{"conditions", `{"groups":[{"items":[{"pred":"GetStage"},{}]}]}`},
		{"numbers", `[5]`},
	}) {
		expr, err := conditions.compile_value(reg, parse_field(t, bad.field, bad.json))
		testing.expectf(t, err != "" && expr.nodes == nil, "%s must not compile", bad.json)
	}
}

@(test)
test_named_cond_record_ids :: proc(t: ^testing.T) {
	db: gamedb.DB
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	ctx := conditions.Context{db = &db, ws = &ws, subject = ws.player}
	reg := conditions.default_registry()
	worldstate.set_global(&ws, SWITCHES[0], 5)
	resolver := conditions.Form_Resolver {
		resolve = proc(data: rawptr, id: string) -> (gamedb.Form_ID, bool) {return SWITCHES[0], id == "core/door-open"},
	}

	for json in ([]string {
		`{"pred":"GetGlobalValue","param1":"core/door-open","value":5}`,
		`{"pred":"GetGlobalValue","param1":"core/door-open","global":"core/door-open"}`,
		`{"pred":"GetIsReference","param1":"core/door-open","run_on":"reference","ref":"core/door-open"}`,
	}) {
		expr, err := conditions.compile_value(reg, parse_field(t, "loose", json), resolver)
		defer conditions.destroy_compiled(&expr)
		testing.expect_value(t, err, "")
		testing.expectf(t, conditions.eval_compiled(&ctx, reg, expr), "%s", json)
	}

	param2, err := conditions.compile_value(reg, parse_field(t, "loose", `{"pred":"GetStage","param2":"core/door-open"}`), resolver)
	defer conditions.destroy_compiled(&param2)
	testing.expect(t, err == "" && param2.nodes[0].leaf.param2 == u64(SWITCHES[0]), "param2 takes a record ID")

	_, err = conditions.compile_value(reg, parse_field(t, "loose", `{"pred":"GetStage","param1":"core/no-such"}`), resolver)
	testing.expect(t, err != "", "an unknown record ID")
}

@(test)
test_named_cond_lua_predicate :: proc(t: ^testing.T) {
	db: gamedb.DB
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	reg := conditions.make_registry()
	defer conditions.destroy_registry(reg)
	conditions.register_lua_predicate(reg, "HasCustomAura")
	expr, err := conditions.compile_value(reg, parse(t, `{"pred":"hascustomaura","op":">=","value":3,"run_on":"target","param1":11,"param2":12,"param3":13,"text":"fire"}`))
	defer conditions.destroy_compiled(&expr)
	testing.expect_value(t, err, "")

	ctx := conditions.Context{db = &db, ws = &ws, subject = ws.player, target = 0xA02}
	testing.expect(t, conditions.eval_compiled(&ctx, reg, expr), "with no Lua VM it passes")

	Aura :: struct {
		strength: f32,
		known:    bool,
		calls:    int,
	}
	aura := Aura{strength = 3, known = true}
	ctx.lua_pred = {&aura, proc(data: rawptr, name: string, on: gamedb.Form_ID, param1, param2: u64, param3: i32, text: string) -> (f32, bool) {
		aura := (^Aura)(data)
		if name == "HasCustomAura" && on == 0xA02 && param1 == 11 && param2 == 12 && param3 == 13 && text == "fire" {aura.calls += 1}
		return aura.strength, aura.known
	}}
	testing.expect(t, conditions.eval_compiled(&ctx, reg, expr), "3 >= 3")
	aura.strength = 2
	testing.expect(t, !conditions.eval_compiled(&ctx, reg, expr), "2 is below 3")
	aura.known = false
	testing.expect(t, conditions.eval_compiled(&ctx, reg, expr), "no answer passes")
	testing.expect_value(t, aura.calls, 3)
}

// The hook stays for the whole run, because tests run in parallel and share conditions.table. It
// answers one HasPerk that no other test asks, and an opcode the engine does not have.
@(private = "file")
PLUGIN_PERK :: 0xFEED_0001
@(private = "file")
PLUGIN_OPCODE :: 4711

@(init, private = "file")
install_plugin_hook :: proc "contextless" () {
	conditions.table.eval = proc "c" (h: ^condfn.Host, c: condfn.Call) -> condfn.Answer {
		return {1, (c.function == 448 && c.param1 == PLUGIN_PERK) || c.function == PLUGIN_OPCODE}
	}
}

@(test)
test_named_cond_plugin_seam :: proc(t: ^testing.T) {
	db: gamedb.DB
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	ctx := conditions.Context{db = &db, ws = &ws, subject = ws.player}
	reg := conditions.default_registry()

	testing.expect(t, conditions.test(&ctx, {function = 448, value = 1, param1 = PLUGIN_PERK}), "the plugin answers the CTDA")
	testing.expect(t, holds(t, &ctx, fmt.tprint(`{"pred":"HasPerk","param1":`, PLUGIN_PERK, `}`, sep = "")), "and the named condition")
	testing.expect(t, !holds(t, &ctx, `{"pred":"HasPerk","param1":161}`), "the engine answers the rest")

	for value in ([]f32{0, 1}) {
		own := conditions.compile_ctda(reg, {{function = PLUGIN_OPCODE, value = value}})
		defer conditions.destroy_compiled(&own)
		testing.expect_value(t, conditions.eval_compiled(&ctx, reg, own), value == 1)
	}
}

@(test)
test_named_cond_no_allocations :: proc(t: ^testing.T) {
	db: gamedb.DB
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	set_switches(&ws, 0b0010)
	val := parse(t, `{"mode":"any","groups":[
		{"items":[{"pred":"GetGlobalValue","param1":225},{"pred":"HasPerk","param1":161}]},
		{"items":[{"pred":"Aura","negate":true},{"pred":"NoSuchThing"}]}]}`)
	bad := parse(t, `[{"pred":"Aura"},{}]`)
	ctda := []gamedb.Condition{switch_on(0, true), switch_on(1), switch_on(1)}

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		reg := conditions.make_registry()
		defer conditions.destroy_registry(reg)
		conditions.register_lua_predicate(reg, "Aura")
		from_value, _ := conditions.compile_value(reg, val)
		defer conditions.destroy_compiled(&from_value)
		from_ctda := conditions.compile_ctda(reg, ctda)
		defer conditions.destroy_compiled(&from_ctda)
		_, err := conditions.compile_value(reg, bad)
		testing.expect(t, err != "")

		ctx := conditions.Context{db = &db, ws = &ws, subject = ws.player}
		ctx.lua_pred.eval = proc(data: rawptr, name: string, on: gamedb.Form_ID, param1, param2: u64, param3: i32, text: string) -> (f32, bool) {return 0, true}
		before := track.total_allocation_count
		passed := 0
		{
			context.temp_allocator = context.allocator
			for _ in 0 ..< 1000 {
				if conditions.eval_compiled(&ctx, reg, from_value) && conditions.eval_compiled(&ctx, reg, from_ctda) {passed += 1}
			}
		}
		testing.expect_value(t, passed, 1000)
		testing.expect_value(t, track.total_allocation_count, before)
	}
	testing.expect_value(t, len(track.allocation_map), 0)
	testing.expect_value(t, len(track.bad_free_array), 0)
}
