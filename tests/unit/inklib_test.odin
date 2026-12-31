package unit_tests

// End-to-end tests of the inklib bindings: every value here crosses the C ABI. The merge rules
// themselves are tested in tests/inklib.

import "core:mem"
import "core:testing"
import ink "../../src/inklib/bindings"

@(private = "file")
SCHEMA :: `{
	"structs": [{"name": "condition", "fields": [
		{"name": "variable", "type": "reference", "kind": "variable"},
		{"name": "value", "type": "integer"}]}],
	"kinds": [
		{"name": "variable", "fields": []},
		{"name": "npc", "fields": [
			{"name": "name", "type": "text", "required": true},
			{"name": "speed", "type": "decimal"},
			{"name": "alive", "type": "boolean"}]},
		{"name": "topic", "parent": "npc", "ordered": true, "fields": [
			{"name": "say", "type": "text"},
			{"name": "conditions", "type": "condition", "many": true}]}]}`

@(private = "file")
BASE :: `{"masters": [], "records": [
	{"verb": "define", "kind": "variable", "id": "quest"},
	{"verb": "define", "kind": "npc", "id": "dave", "name": "Dáve", "speed": 1.5, "alive": true},
	{"verb": "define", "kind": "topic", "id": "dave/job", "npc": "dave", "after": "dave/hi", "say": "Work."},
	{"verb": "define", "kind": "topic", "id": "dave/hi", "npc": "dave", "say": "Hi.",
	 "conditions": [{"variable": "quest", "value": -3}]}]}`

@(private = "file")
PATCH :: `{"masters": ["base"], "about": {"author": "me"}, "records": [
	{"verb": "patch", "kind": "topic", "id": "dave/hi", "say": "Hello."},
	{"verb": "patch", "kind": "npc", "id": "dave", "clear": ["speed"]}]}`

@(private = "file")
ok :: proc(t: ^testing.T, result: ink.Result, loc := #caller_location) {
	testing.expect_value(t, result, ink.Result.Done, loc)
}

// open_state makes a small state in one block. The caller frees the block.
@(private = "file")
open_state :: proc(t: ^testing.T, loc := #caller_location) -> (state: ^ink.State, memory: []u8) {
	cfg := ink.Config {
		mod_cap     = 8,
		record_cap  = 256,
		entry_cap   = 256,
		problem_cap = 16,
	}
	memory = make([]u8, ink.state_size(&cfg) + 256 * mem.Kilobyte)
	ok(t, ink.open(raw_data(memory), len(memory), &cfg, &state), loc)
	ok(t, ink.load_schema(state, SCHEMA), loc)
	return
}

@(private = "file")
find :: proc(t: ^testing.T, state: ^ink.State, kind, id: string, loc := #caller_location) -> (record: ^ink.Record) {
	ok(t, ink.find(state, kind, id, &record), loc)
	return
}

@(private = "file")
text_of :: proc(t: ^testing.T, record: ^ink.Record, field: string, loc := #caller_location) -> (text: string) {
	value: ^ink.Value
	ok(t, ink.field(record, field, &value), loc)
	ok(t, ink.text(value, &text), loc)
	return
}

// written returns the merged view, or one mod, as JSON. The caller frees it.
@(private = "file")
written :: proc(t: ^testing.T, state: ^ink.State, mod: ^ink.Mod = nil, loc := #caller_location) -> string {
	write :: proc(state: ^ink.State, mod: ^ink.Mod, out: []u8, length: ^uint) -> ink.Result {
		if mod == nil {return ink.write_merged(state, raw_data(out), len(out), length)}
		return ink.write_mod(state, mod, raw_data(out), len(out), length)
	}
	length: uint
	testing.expect_value(t, write(state, mod, nil, &length), ink.Result.Full, loc)
	out := make([]u8, length)
	ok(t, write(state, mod, out, &length), loc)
	return string(out)
}

@(private = "file")
expect_no_problems :: proc(t: ^testing.T, state: ^ink.State, loc := #caller_location) {
	count: u32
	ok(t, ink.problem_count(state, &count), loc)
	testing.expect_value(t, count, 0, loc)
}

// load_both adds the patch before its master, sorts and merges.
@(private = "file")
load_both :: proc(t: ^testing.T, state: ^ink.State) -> (base, patch: ^ink.Mod) {
	ok(t, ink.add_mod(state, "patch", PATCH, &patch))
	ok(t, ink.add_mod(state, "base", BASE, &base))
	testing.expect_value(t, ink.merge(state), ink.Result.Order)
	ok(t, ink.sort(state))
	ok(t, ink.merge(state))
	expect_no_problems(t, state)
	return
}

@(test)
test_inklib_default_config :: proc(t: ^testing.T) {
	expected := ink.Config{256, 32, 16 * mem.Megabyte, 64, 64, 65536, 262144, 32, 128, 1024, 0}
	testing.expect_value(t, ink.default_config(), expected)
	testing.expect_value(t, ink.state_size(), ink.state_size(&expected))
	testing.expect_value(t, ink.str_from_cstr("abc"), "abc")
}

@(test)
test_inklib_reads_merged_view :: proc(t: ^testing.T) {
	state, memory := open_state(t)
	defer delete(memory)
	base, patch := load_both(t, state)

	count: u32
	first: ^ink.Mod
	name, about: string
	ok(t, ink.mod_count(state, &count))
	ok(t, ink.mod_at(state, 0, &first))
	testing.expect(t, count == 2 && first == base)
	testing.expect_value(t, ink.mod_name(patch), "patch")
	ok(t, ink.master_at(patch, 0, &name))
	ok(t, ink.about(patch, &about))
	testing.expect_value(t, name, "base")
	testing.expect_value(t, about, `{"author": "me"}`)

	dave := find(t, state, "npc", "dave")
	value: ^ink.Value
	field_state: ink.Field_State
	source: ^ink.Mod
	alive: bool
	testing.expect_value(t, text_of(t, dave, "name"), "Dáve")
	ok(t, ink.field(dave, "speed", &value, &field_state, &source))
	testing.expect(t, value == nil && field_state == .Cleared && source == patch)
	ok(t, ink.field(dave, "alive", &value))
	ok(t, ink.boolean(value, &alive))
	testing.expect(t, alive && ink.record_status(dave) == .Present && ink.record_source(dave) == base)

	child: ^ink.Record
	ok(t, ink.child_count(dave, "topic", &count))
	testing.expect_value(t, count, 2)
	for id, i in ([]string{"dave/hi", "dave/job"}) {
		ok(t, ink.child_at(dave, "topic", u32(i), &child))
		testing.expect_value(t, ink.record_id(child), id)
		testing.expect_value(t, ink.record_kind(child), "topic")
	}

	hi := find(t, state, "topic", "dave/hi")
	item, number_value: ^ink.Value
	number: i64
	ok(t, ink.field(hi, "conditions", &value))
	ok(t, ink.list_length(value, &count))
	ok(t, ink.list_item(value, 0, &item))
	ok(t, ink.struct_field(item, "value", &number_value))
	ok(t, ink.integer(number_value, &number))
	testing.expect(t, count == 1 && ink.value_type(item) == .Struct && number == -3)

	referrer: ink.Referrer
	quest := find(t, state, "variable", "quest")
	ok(t, ink.referrer_count(state, quest, &count))
	ok(t, ink.referrer_at(state, quest, 0, &referrer))
	testing.expect(t, count == 1 && referrer.record == hi && referrer.field == "conditions")

	step: ink.Step
	said: string
	ok(t, ink.history_count(hi, "say", &count))
	ok(t, ink.history_at(hi, "say", 1, &step))
	ok(t, ink.text(step.value, &said))
	testing.expect(t, count == 2 && step.mod == patch && step.verb == .Patch && step.state == .Set && said == "Hello.")

	conflict: ink.Conflict
	ok(t, ink.add_mod(state, "third", `{"masters": ["base"], "records": [
		{"verb": "patch", "kind": "topic", "id": "dave/hi", "say": "Hey."}]}`))
	ok(t, ink.merge(state))
	ok(t, ink.conflict_count(state, &count))
	ok(t, ink.conflict_at(state, 0, &conflict))
	testing.expect(t, count == 1 && conflict.field == "say" && ink.record_id(conflict.record) == "dave/hi")
}

@(test)
test_inklib_problem_crosses_ffi :: proc(t: ^testing.T) {
	state, memory := open_state(t)
	defer delete(memory)
	testing.expect_value(t, ink.add_mod(state, "bad", "{\"masters\": [], \"records\": [\n{\"verb\": \"define\", \"kind\": \"npc\", \"id\": \"x\", \"name\": 1}]}"), ink.Result.Mismatch)
	problem: ^ink.Problem
	ok(t, ink.problem_at(state, 0, &problem))
	testing.expect_value(t, problem.line, 2)
	testing.expect_value(t, ink.mod_name(problem.mod), "bad")
	testing.expect_value(t, problem.kind, "npc")
	testing.expect_value(t, problem.id, "x")
	testing.expect_value(t, problem.message, "field 'name' wants a string")
}

@(test)
test_inklib_edits_round_trip :: proc(t: ^testing.T) {
	state, memory := open_state(t)
	defer delete(memory)
	base, patch := load_both(t, state)

	ok(t, ink.set(state, patch, "npc", "dave", "speed", "2.25"))
	ok(t, ink.set(state, patch, "topic", "dave/job", "say", `"Dig."`))
	ok(t, ink.clear(state, patch, "topic", "dave/job", "after"))
	ok(t, ink.release(state, patch, "topic", "dave/hi", "say"))
	ok(t, ink.define(state, patch, "npc", "eve"))
	ok(t, ink.set(state, patch, "npc", "eve", "name", `"Eve"`))
	ok(t, ink.rename(state, patch, "npc", "eve", "eva"))
	testing.expect_value(t, ink.set(state, patch, "npc", "dave", "speed", `"fast"`), ink.Result.Mismatch)

	verb: ink.Verb
	present: bool
	testing.expect_value(t, ink.entry(patch, "topic", "dave/hi", &verb), ink.Result.Missing)
	ok(t, ink.entry(patch, "npc", "eva", &verb))
	ok(t, ink.entry_has_field(patch, "topic", "dave/job", "after", &present))
	testing.expect(t, verb == .Define && present)
	names := [?]string{"base"}
	ok(t, ink.set_masters(state, patch, raw_data(&names), len(names)))
	ok(t, ink.set_about(state, patch, `{"v": 2}`))

	ok(t, ink.merge(state))
	expect_no_problems(t, state)
	speed: ^ink.Value
	number: f64
	ok(t, ink.field(find(t, state, "npc", "dave"), "speed", &speed))
	ok(t, ink.decimal(speed, &number))
	testing.expect_value(t, number, 2.25)
	testing.expect_value(t, text_of(t, find(t, state, "topic", "dave/hi"), "say"), "Hi.")
	testing.expect_value(t, text_of(t, find(t, state, "npc", "eva"), "name"), "Eve")

	merged, base_text, patch_text := written(t, state), written(t, state, base), written(t, state, patch)
	defer {delete(merged);delete(base_text);delete(patch_text)}

	// Both mods, saved and loaded in a new state, give the same view.
	again, again_memory := open_state(t)
	defer delete(again_memory)
	ok(t, ink.add_mod(again, "base", base_text))
	ok(t, ink.add_mod(again, "patch", patch_text))
	ok(t, ink.merge(again))
	expect_no_problems(t, again)
	merged_again := written(t, again)
	defer delete(merged_again)
	testing.expect_value(t, merged_again, merged)

	// So does the merged output as one mod.
	ink.reset(again)
	ok(t, ink.add_mod(again, "merged", merged))
	ok(t, ink.merge(again))
	expect_no_problems(t, again)
	from_merged := written(t, again)
	defer delete(from_merged)
	testing.expect_value(t, from_merged, merged)
}
