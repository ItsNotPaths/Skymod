package unit_tests

// Requirement tests for the layered text record store (src/recordstore).

import "core:fmt"
import "core:math/rand"
import "core:mem"
import "core:strings"
import "core:testing"
import rs "../../src/recordstore"

@(private = "file")
KINDS := []rs.Kind_Def {
	{
		name = "weapon",
		fields = {
			{name = "name", type = .String, required = true},
			{name = "damage", type = .Int, default_val = i64(10)},
			{name = "weight", type = .Float},
			{name = "magic", type = .Bool},
			{name = "template", type = .Ref},
			{name = "uv", type = .Vec2},
			{name = "grip", type = .Vec3},
			{name = "tint", type = .Vec4},
			{name = "tags", type = .Array},
			{name = "extra", type = .Object},
		},
	},
	{name = "topic", fields = {{name = "title", type = .String}}},
	{name = "line", parent_kind = "topic", ordered = true, fields = {{name = "say", type = .String}}},
	{name = "tab", ordered = true, fields = {{name = "label", type = .String}}},
	{name = "cell", fields = {{name = "title", type = .String}}},
	{
		name = "placed",
		parent_kind = "cell",
		fields = {{name = "base", type = .Ref, required = true}, {name = "pos", type = .Vec3}},
	},
}

// Runs the body with its own tracking allocator, and expects that nothing leaks.
@(private = "file")
no_leaks :: proc(t: ^testing.T, body: proc(t: ^testing.T, schema: ^rs.Schema), loc := #caller_location) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		schema, err := rs.compile_schema(KINDS)
		defer rs.destroy_schema(schema)
		testing.expect_value(t, err, rs.Schema_Error{}, loc)
		body(t, schema)
	}
	testing.expect_value(t, len(track.allocation_map), 0, loc)
	testing.expect_value(t, len(track.bad_free_array), 0, loc)
}

@(private = "file")
load :: proc(t: ^testing.T, s: ^rs.Store, mod: string, text: string, masters: []string = nil, loc := #caller_location) {
	err := rs.load_mod(s, mod, masters, {{name = "defs.jsonl", text = transmute([]byte)text}})
	testing.expectf(t, err == nil, "%s: %v", mod, err, loc = loc)
}

@(private = "file")
field :: proc(s: ^rs.Store, kind, name: string) -> rs.Field_ID {
	id, ok := rs.field_id(s.schema, rs.kind_id(s.schema, kind), name)
	assert(ok)
	return id
}

@(private = "file")
get :: proc(s: ^rs.Store, kind, id: string) -> ^rs.Record {
	return rs.get_record(s, rs.kind_id(s.schema, kind), id)
}

@(private = "file")
val :: proc(s: ^rs.Store, kind, id, name: string) -> rs.Value {
	return rs.field_val(get(s, kind, id), field(s, kind, name))
}

@(private = "file")
expect_ids :: proc(t: ^testing.T, it: rs.Record_Iter, want: string, loc := #caller_location) {
	it := it
	sb := strings.builder_make()
	defer strings.builder_destroy(&sb)
	for rec in rs.next_record(&it) {
		if strings.builder_len(sb) > 0 {
			strings.write_byte(&sb, ' ')
		}
		strings.write_string(&sb, rec.id)
	}
	testing.expect_value(t, strings.to_string(sb), want, loc)
}

@(private = "file")
expect_lines :: proc(t: ^testing.T, s: ^rs.Store, topic, want: string, loc := #caller_location) {
	expect_ids(t, rs.children_of(s, get(s, "topic", topic), rs.kind_id(s.schema, "line")), want, loc)
}

@(private = "file")
expect_conflicts :: proc(t: ^testing.T, s: ^rs.Store, want: ..rs.Conflict_Type, loc := #caller_location) {
	got := make([dynamic]rs.Conflict_Type)
	defer delete(got)
	for c in s.conflicts {
		append(&got, c.type)
	}
	testing.expectf(t, fmt.tprint(got[:]) == fmt.tprint(want), "conflicts %v, want %v", got[:], want, loc = loc)
}

@(test)
test_recordstore_schema :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		testing.expect_value(t, rs.kind_id(schema, "nope"), rs.Kind_ID(0))
		weapon := rs.kind_id(schema, "weapon")
		testing.expect(t, weapon != 0)
		damage, ok := rs.field_id(schema, weapon, "damage")
		testing.expect(t, ok && damage == 1)
		_, ok = rs.field_id(schema, weapon, "nope")
		testing.expect(t, !ok)
		line := schema.kinds[rs.kind_id(schema, "line")]
		testing.expect_value(t, line.parent_id, rs.kind_id(schema, "topic"))

		testing.expect(t, rs.valid_id("a-z_0.9/x"))
		for bad in ([]string{"", "Upper", "a b", "é", "a\"", "^"}) {
			testing.expectf(t, !rs.valid_id(bad), "%q is not an ID", bad)
		}

		Case :: struct {
			code: rs.Schema_Error_Code,
			defs: []rs.Kind_Def,
		}
		cases := []Case {
			{.Invalid_Name, {{name = "Weapon"}}},
			{.Invalid_Name, {{name = "a", fields = {{name = "x y", type = .Int}}}}},
			{.Duplicate_Kind, {{name = "a"}, {name = "a"}}},
			{.Duplicate_Field, {{name = "a", fields = {{name = "x", type = .Int}, {name = "x", type = .Int}}}}},
			{.Bad_Default, {{name = "a", fields = {{name = "x", type = .Int, default_val = "s"}}}}},
			{.Unknown_Parent, {{name = "a", parent_kind = "b"}}},
			{.Parent_Cycle, {{name = "a", parent_kind = "a"}}},
			{.Parent_Cycle, {{name = "c", parent_kind = "a"}, {name = "a", parent_kind = "b"}, {name = "b", parent_kind = "a"}}},
		}
		for c in cases {
			bad, err := rs.compile_schema(c.defs)
			testing.expect(t, bad == nil)
			testing.expect_value(t, err.code, c.code)
		}
		for reserved in ([]string{"op", "kind", "id", "parent", "after", "fields"}) {
			_, err := rs.compile_schema({{name = "a", fields = {{name = reserved, type = .Int}}}})
			testing.expect_value(t, err.code, rs.Schema_Error_Code.Reserved_Name)
		}
	})
}

@(test)
test_recordstore_strict_json :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		// Each text goes after `{"op":"patch","kind":"weapon","id":"a",`.
		Case :: struct {
			code: rs.Parse_Error_Code,
			text: string,
		}
		fields := []Case {
			{.None, `"tags":[[1]]}`},
			{.None, "\t\"damage\" : 1 , \"weight\":2 } \r"},
			{.None, `"weight":2,"damage":1}`},
			{.Too_Deep, `"tags":[[[[1]]]]}`},
			{.None, `"tags":[[[1]]]}`},
			{.Too_Deep, `"extra":{"a":{"b":{"c":{}}}}}`},
			{.Null, `"damage":null}`},
			{.Null, `"grip":null}`},
			{.Null, `"tags":[null]}`},
			{.Duplicate_Key, `"damage":1,"damage":2}`},
			{.Duplicate_Key, `"damage":1,"id":"b"}`},
			{.Duplicate_Key, `"extra":{"a":1,"a":2}}`},
			{.Comment, `"damage":1} // no`},
			{.Comment, `/* no */ "damage":1}`},
			{.Trailing_Comma, `"damage":1,}`},
			{.Trailing_Comma, `"tags":[1,]}`},
			{.Syntax, `"tags":[1 2]}`},
			{.Syntax, `"tags":[,1]}`},
			{.Syntax, `"damage":1`},
			{.Syntax, `"damage":1}}`},
			{.Syntax, `"magic":truex}`},
			{.Syntax, `damage:1}`},
			{.Unknown_Field, `"dmg":1}`},
			{.Type_Mismatch, `"damage":1.5}`},
			{.Type_Mismatch, `"damage":99999999999999999999}`},
			{.Type_Mismatch, `"damage":"1"}`},
			{.Type_Mismatch, `"name":1}`},
			{.Type_Mismatch, `"magic":0}`},
			{.Type_Mismatch, `"grip":[1,2]}`},
			{.Type_Mismatch, `"grip":[1,2,3,4]}`},
			{.Type_Mismatch, `"grip":[1,2,"3"]}`},
			{.Type_Mismatch, `"tags":{}}`},
			{.Type_Mismatch, `"extra":[]}`},
			{.Invalid_Id, `"template":"Iron Sword"}`},
			{.Bad_Number, `"damage":01}`},
			{.Bad_Number, `"damage":-}`},
			{.Bad_Number, `"weight":1.}`},
			{.Bad_Number, `"weight":1e}`},
			{.Bad_Number, `"weight":1e999}`},
			{.Bad_Number, `"grip":[1e39,0,0]}`},
			{.Syntax, `"weight":.5}`},
			{.Syntax, `"weight":+5}`},
			{.Bad_String, `"name":"\x"}`},
			{.Bad_String, `"name":"\ud800"}`},
			{.Bad_String, `"name":"\u12g4"}`},
			{.Bad_String, "\"name\":\"tab\there\"}"},
			{.Bad_String, `"name":"open}`},
			{.Bad_String, `"name":"\`},
		}
		for c in fields {
			line := strings.concatenate({`{"op":"patch","kind":"weapon","id":"a",`, c.text})
			defer delete(line)
			pack, err := rs.parse_jsonl(schema, transmute([]byte)line)
			defer rs.destroy_pack(&pack)
			testing.expectf(t, err.code == c.code, "%s: %v, want %v", line, err.code, c.code)
		}

		lines := []Case {
			{.None, `{"id":"a","kind":"weapon","op":"delete"}`},
			{.None, `{"op":"patch","kind":"line","id":"a","parent":"p","after":"^"}`},
			{.None, `{"op":"clear","kind":"weapon","id":"a","fields":["damage","name"]}`},
			{.Syntax, `[]`},
			{.Bad_Op, `{"op":"replace","kind":"weapon","id":"a"}`},
			{.Unknown_Kind, `{"op":"delete","kind":"sword","id":"a"}`},
			{.Invalid_Id, `{"op":"delete","kind":"weapon","id":"A"}`},
			{.Invalid_Id, `{"op":"delete","kind":"weapon","id":""}`},
			{.Missing_Key, `{"op":"delete","kind":"weapon"}`},
			{.Missing_Key, `{"kind":"weapon","id":"a"}`},
			{.Missing_Key, `{"op":"define","kind":"line","id":"a"}`},
			{.Missing_Key, `{"op":"clear","kind":"weapon","id":"a"}`},
			{.Unexpected_Key, `{"op":"define","kind":"weapon","id":"a","parent":"p"}`},
			{.Unexpected_Key, `{"op":"define","kind":"weapon","id":"a","after":"b"}`},
			{.Unexpected_Key, `{"op":"delete","kind":"weapon","id":"a","damage":1}`},
			{.Unexpected_Key, `{"op":"patch","kind":"weapon","id":"a","fields":["damage"]}`},
			{.Unexpected_Key, `{"op":"clear","kind":"weapon","id":"a","fields":["damage"],"weight":1}`},
			{.Unknown_Field, `{"op":"clear","kind":"weapon","id":"a","fields":["dmg"]}`},
			{.Duplicate_Key, `{"op":"clear","kind":"weapon","id":"a","fields":["damage","damage"]}`},
			{.Kind_Not_First, `{"op":"patch","damage":1,"kind":"weapon","id":"a"}`},
			{.Empty_Op, `{"op":"patch","kind":"weapon","id":"a"}`},
			{.Empty_Op, `{"op":"clear","kind":"weapon","id":"a","fields":[]}`},
		}
		for c in lines {
			pack, err := rs.parse_jsonl(schema, transmute([]byte)c.text)
			defer rs.destroy_pack(&pack)
			testing.expectf(t, err.code == c.code, "%s: %v, want %v", c.text, err.code, c.code)
		}

		_, err := rs.parse_jsonl(schema, transmute([]byte)string("\n\r\n{\"op\":nope}\n"))
		testing.expect_value(t, err, rs.Parse_Error{.Syntax, 3, 7})
	})
}

@(test)
test_recordstore_values :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		TEXT :: `{"op":"patch","kind":"weapon","id":"a","name":"plain é","template":"tab\tq\"\u00e9\ud83d\ude00"}`
		_, bad := rs.parse_jsonl(schema, transmute([]byte)string(TEXT))
		testing.expect_value(t, bad.code, rs.Parse_Error_Code.Invalid_Id)

		// Take gives the pack the caller's buffer, so a plain string points into it.
		text := strings.clone(
			`{"op":"patch","kind":"weapon","id":"a","name":"plain é","tags":["tab\tq\"\/\u00e9\ud83d\ude00"]}`,
		)
		pack, err := rs.parse_jsonl(schema, transmute([]byte)text, .Take)
		defer rs.destroy_pack(&pack)
		testing.expect_value(t, err.code, rs.Parse_Error_Code.None)
		name := rs.as_string(pack.ops[0].fields[0].val)
		testing.expect_value(t, name, "plain é")
		testing.expect(t, raw_data(name) == raw_data(text[strings.index(text, "plain"):]), "no copy")
		tags := rs.as_array(pack.ops[0].fields[1].val)
		testing.expect_value(t, rs.as_string(tags[0]), "tab\tq\"/é😀")

		Number :: struct {
			text: string,
			want: rs.Value,
		}
		numbers := []Number {
			{"0", i64(0)},
			{"-17", i64(-17)},
			{"9223372036854775807", max(i64)},
			{"-9223372036854775808", min(i64)},
			{"9223372036854775808", f64(9223372036854775808)},
			{"0.5", 0.5},
			{"-12.25", -12.25},
			{"123456.789", 123456.789},
			{"3.14159265358979", 3.14159265358979},
			{"0.0000000001", 1e-10},
			{"1e3", 1000.0},
			{"-2.5E-3", -0.0025},
			{"1.7976931348623157e308", max(f64)},
		}
		for n in numbers {
			line := fmt.aprintf(`{{"op":"patch","kind":"weapon","id":"a","tags":[%s]}}`, n.text)
			defer delete(line)
			numbers_pack, number_err := rs.parse_jsonl(schema, transmute([]byte)line)
			defer rs.destroy_pack(&numbers_pack)
			testing.expectf(t, number_err.code == .None, "%s: %v", n.text, number_err)
			got := rs.as_array(numbers_pack.ops[0].fields[0].val)[0]
			testing.expectf(t, rs.value_equal(got, n.want), "%s: %v, want %v", n.text, got, n.want)
		}

		testing.expect(t, !rs.value_equal(i64(1), 1.0))
		testing.expect(t, !rs.value_equal(nil, i64(0)))
		testing.expect(
			t,
			rs.value_equal([]rs.KV{{"a", i64(1)}, {"b", true}}, []rs.KV{{"b", true}, {"a", i64(1)}}),
			"object key order does not matter",
		)
	})
}

// Text in canonical form must survive parse + write byte for byte.
@(test)
test_recordstore_canonical_writer :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		SHUFFLED :: `{"op":"define","kind":"weapon","id":"a","extra":{"k":[1,2.0]},"tint":[0,0.1,1,1],"name":"q\"\\\n\u0001","weight":3}`
		CANONICAL ::
			`{"op":"define","kind":"weapon","id":"a","name":"q\"\\\n\u0001","weight":3.0,"tint":[0.0,0.1,1.0,1.0],"extra":{"k":[1,2.0]}}` +
			"\n" +
			`{"op":"patch","kind":"line","id":"l","parent":"p","after":"^","say":"hi"}` +
			"\n" +
			`{"op":"clear","kind":"weapon","id":"a","fields":["name","weight"]}` +
			"\n" +
			`{"op":"delete","kind":"weapon","id":"a"}` +
			"\n"
		rewrite :: proc(t: ^testing.T, schema: ^rs.Schema, text: string) -> string {
			pack, err := rs.parse_jsonl(schema, transmute([]byte)text)
			defer rs.destroy_pack(&pack)
			testing.expect_value(t, err.code, rs.Parse_Error_Code.None)
			sb := strings.builder_make()
			for op in pack.ops {
				rs.write_op(&sb, schema, op)
			}
			return strings.to_string(sb)
		}
		first := rewrite(t, schema, SHUFFLED)
		defer delete(first)
		testing.expect(t, strings.has_prefix(CANONICAL, first), first)
		all := rewrite(t, schema, CANONICAL)
		defer delete(all)
		testing.expect_value(t, all, CANONICAL)

		// Floats read back as the same number. Above 1e22, strconv.parse_f64 can miss the last bit.
		sb := strings.builder_make()
		defer strings.builder_destroy(&sb)
		wants := make([dynamic]rs.Value)
		defer delete(wants)
		strings.write_string(&sb, `{"op":"patch","kind":"weapon","id":"a","tags":[0.0`)
		for i in 0 ..< 2000 {
			f := transmute(f64)rand.uint64() if i % 2 == 0 else rand.float64_range(-1e5, 1e5)
			if !(abs(f) < 1e22) {
				continue
			}
			append(&wants, f)
			strings.write_byte(&sb, ',')
			rs.write_value(&sb, f)
		}
		strings.write_string(&sb, "]}")
		pack, err := rs.parse_jsonl(schema, sb.buf[:])
		defer rs.destroy_pack(&pack)
		testing.expect_value(t, err.code, rs.Parse_Error_Code.None)
		testing.expect(t, rs.value_equal(rs.as_array(pack.ops[0].fields[0].val)[1:], wants[:]))
	})
}

@(private = "file")
BASE :: `{"op":"define","kind":"weapon","id":"sword","name":"Sword","damage":7,"weight":9.5}
{"op":"define","kind":"weapon","id":"axe","name":"Axe"}
`

@(test)
test_recordstore_layered_merge :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		s := rs.make_store(schema)
		defer rs.destroy_store(s)
		load(t, s, "base", BASE)
		load(t, s, "sharp", `{"op":"patch","kind":"weapon","id":"sword","damage":12}`, {"base"})
		load(t, s, "light", `{"op":"patch","kind":"weapon","id":"sword","weight":4}`, {"base"})
		expect_conflicts(t, s)

		sword := get(s, "weapon", "sword")
		damage := field(s, "weapon", "damage")
		testing.expect_value(t, rs.field_string(sword, field(s, "weapon", "name")), "Sword")
		testing.expect_value(t, rs.field_int(sword, damage), 12)
		testing.expect_value(t, rs.field_float(sword, field(s, "weapon", "weight")), 4)
		testing.expect_value(t, rs.field_int(get(s, "weapon", "axe"), damage), 10)
		testing.expect(t, val(s, "weapon", "axe", "weight") == nil, "no value and no default")

		load(t, s, "sharper", `{"op":"patch","kind":"weapon","id":"sword","damage":20}`)
		expect_conflicts(t, s, .Field_Override)
		testing.expect_value(t, rs.field_int(sword, damage), 20)
		c := s.conflicts[0]
		testing.expect(t, c.id == "sword" && c.field == damage && c.mod == 3 && c.other == 1 && c.line == 1)
		testing.expect_value(t, c.source, "defs.jsonl")

		history := rs.field_history(s, sword, damage)
		defer delete(history)
		testing.expect_value(t, len(history), 3)
		testing.expect(t, history[0].mod == 0 && history[0].type == .Define && history[0].line == 1)
		testing.expect(t, history[1].mod == 1 && history[2].mod == 3 && history[2].type == .Patch)

		load(
			t,
			s,
			"clearer",
			`{"op":"clear","kind":"weapon","id":"sword","fields":["damage"]}
{"op":"clear","kind":"weapon","id":"axe","fields":["name"]}`,
		)
		expect_conflicts(t, s, .Field_Override, .Field_Override, .Required_Cleared)
		testing.expect_value(t, rs.field_int(sword, damage), 10)
		testing.expect(t, rs.value_equal(val(s, "weapon", "axe", "name"), "Axe"))
	})
}

@(test)
test_recordstore_define_and_delete :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		s := rs.make_store(schema)
		defer rs.destroy_store(s)
		load(t, s, "base", BASE)
		load(t, s, "remake", `{"op":"define","kind":"weapon","id":"sword","name":"New"}`)
		expect_conflicts(t, s, .Redefine)
		testing.expect(t, s.conflicts[0].other == 0 && s.conflicts[0].mod == 1)
		testing.expect(t, rs.value_equal(val(s, "weapon", "sword", "damage"), i64(10)), "define replaces all fields")

		load(t, s, "remover", `{"op":"delete","kind":"weapon","id":"sword"}`)
		weapon := rs.kind_id(schema, "weapon")
		testing.expect(t, get(s, "weapon", "sword") == nil)
		expect_ids(t, rs.iter_kind(s, weapon), "axe")
		mod, deleted := rs.deleted_by(rs.find_record(s, weapon, "sword"))
		testing.expect(t, deleted && mod == 2)

		load(
			t,
			s,
			"late",
			`{"op":"patch","kind":"weapon","id":"sword","damage":1}
{"op":"delete","kind":"weapon","id":"sword"}
{"op":"patch","kind":"weapon","id":"ghost","damage":1}
{"op":"delete","kind":"weapon","id":"ghost"}
{"op":"define","kind":"weapon","id":"unnamed"}`,
		)
		expect_conflicts(t, s, .Redefine, .Patch_Deleted, .Delete_Conflict, .Patch_Missing, .Delete_Missing, .Required_Missing)
		testing.expect_value(t, s.conflicts[1].other, 2)
		testing.expect(t, get(s, "weapon", "unnamed") == nil)

		load(t, s, "revive", `{"op":"define","kind":"weapon","id":"sword","name":"Back"}`)
		testing.expect_value(t, len(s.conflicts), 6)
		testing.expect(t, get(s, "weapon", "sword") != nil)
	})
}

@(test)
test_recordstore_load_errors :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		s := rs.make_store(schema)
		defer rs.destroy_store(s)
		err := rs.load_mod(s, "patch", {"base"}, {})
		testing.expect_value(t, err, rs.Mod_Error{.Missing_Master, "base"})
		load(t, s, "base", BASE)
		load(t, s, "patch", "", {"base"})
		err = rs.load_mod(s, "base", {}, {})
		testing.expect_value(t, err, rs.Mod_Error{.Duplicate_Mod, "base"})

		// One bad file rejects the whole mod.
		good := `{"op":"delete","kind":"weapon","id":"sword"}`
		err = rs.load_mod(
			s,
			"broken",
			{},
			{{"a.jsonl", transmute([]byte)good}, {"b.jsonl", transmute([]byte)string("\n{")}},
		)
		source_err, is_source := err.(rs.Source_Error)
		testing.expect(t, is_source && source_err.source == "b.jsonl" && source_err.line == 2)
		testing.expect(t, get(s, "weapon", "sword") != nil)
		testing.expect_value(t, len(s.mods), 2)
		load(t, s, "broken", good)
	})
}

@(test)
test_recordstore_parent_and_order :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		s := rs.make_store(schema)
		defer rs.destroy_store(s)
		// Children can come before their parent, and anchors before their target.
		load(
			t,
			s,
			"base",
			`{"op":"define","kind":"line","id":"c","parent":"hello","after":"b"}
{"op":"define","kind":"line","id":"a","parent":"hello"}
{"op":"define","kind":"line","id":"b","parent":"hello","after":"a"}
{"op":"define","kind":"line","id":"x","parent":"bye"}
{"op":"define","kind":"topic","id":"hello"}
{"op":"define","kind":"topic","id":"bye"}
{"op":"define","kind":"tab","id":"one"}
{"op":"define","kind":"tab","id":"two","after":"^"}`,
		)
		expect_conflicts(t, s)
		expect_lines(t, s, "hello", "a b c")
		expect_ids(t, rs.iter_kind(s, rs.kind_id(schema, "tab")), "two one")

		load(
			t,
			s,
			"mid",
			`{"op":"define","kind":"line","id":"m","parent":"hello","after":"a"}
{"op":"define","kind":"line","id":"end","parent":"hello"}`,
		)
		expect_lines(t, s, "hello", "a m b c end")

		load(
			t,
			s,
			"front",
			`{"op":"patch","kind":"line","id":"c","parent":"hello","after":"^"}
{"op":"patch","kind":"line","id":"b","parent":"hello","say":"keeps its position"}`,
		)
		expect_lines(t, s, "hello", "c a m b end")
		expect_conflicts(t, s)

		load(
			t,
			s,
			"messy",
			`{"op":"define","kind":"line","id":"lost","parent":"hello","after":"nope"}
{"op":"define","kind":"line","id":"other","parent":"hello","after":"x"}
{"op":"patch","kind":"line","id":"a","parent":"hello","after":"m"}
{"op":"patch","kind":"line","id":"m","parent":"hello","after":"a"}
{"op":"define","kind":"line","id":"orphan","parent":"nowhere"}
{"op":"patch","kind":"line","id":"a","parent":"bye","say":"x"}`,
		)
		expect_conflicts(t, s, .Parent_Mismatch, .Anchor_Missing, .Anchor_Missing, .Anchor_Cycle, .Parent_Missing)
		expect_lines(t, s, "hello", "c m a b end lost other")
		testing.expect(t, get(s, "line", "orphan") == nil)

		load(t, s, "cut", `{"op":"delete","kind":"topic","id":"hello"}`)
		testing.expect(t, get(s, "line", "a") == nil, "a deleted parent hides its children")
		expect_ids(t, rs.iter_kind(s, rs.kind_id(schema, "line")), "x")
	})
}

@(test)
test_recordstore_parallel_parse :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		LINES :: 20000
		BAD_LINE :: 15001
		sb := strings.builder_make()
		defer strings.builder_destroy(&sb)
		bad_at := 0
		for i in 1 ..= LINES {
			if i == BAD_LINE {
				bad_at = strings.builder_len(sb)
			}
			if i % 7 == 0 {
				strings.write_byte(&sb, '\n')
				continue
			}
			fmt.sbprintf(&sb, `{{"op":"define","kind":"weapon","id":"w%d","name":"n\t%d","damage":%d,"grip":[%d,0.5,1]}}`, i, i, i, i)
			strings.write_byte(&sb, '\n')
		}

		one, one_err := rs.parse_jsonl(schema, sb.buf[:])
		defer rs.destroy_pack(&one)
		many, many_err := rs.parse_jsonl_parallel(schema, sb.buf[:], 8)
		defer rs.destroy_pack(&many)
		testing.expect(t, one_err.code == .None && many_err.code == .None)
		testing.expect(t, len(many.arenas) > 4, "the test must use many chunks")
		testing.expect_value(t, len(one.ops), LINES - LINES / 7)
		testing.expect_value(t, len(many.ops), len(one.ops))
		for a, i in one.ops {
			b := many.ops[i]
			same := a.line == b.line && a.id == b.id && a.type == b.type && len(a.fields) == len(b.fields)
			for w, f in a.fields {
				same &&= w.field == b.fields[f].field && rs.value_equal(w.val, b.fields[f].val)
			}
			testing.expect_value(t, i64(a.line), rs.as_int(a.fields[1].val))
			if !testing.expectf(t, same, "op %d differs", i) {
				break
			}
		}

		sb.buf[bad_at] = '!'
		sb.buf[len(sb.buf) - 2] = '!'
		for threads in ([]int{1, 8}) {
			_, err := rs.parse_jsonl_parallel(schema, sb.buf[:], threads)
			testing.expect_value(t, err, rs.Parse_Error{.Syntax, BAD_LINE, 1})
		}
	})
}

@(test)
test_recordstore_cell_layer :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		s := rs.make_store(schema)
		defer rs.destroy_store(s)
		load(t, s, "base", BASE + `{"op":"define","kind":"cell","id":"inn","title":"Inn"}`)
		load(t, s, "decor", "")
		placed := rs.kind_id(schema, "placed")

		base_cell := `{"op":"define","kind":"placed","id":"r1","parent":"inn","base":"sword","pos":[1,2,3]}
{"op":"define","kind":"placed","id":"r2","parent":"inn","base":"axe"}`
		decor_cell := `{"op":"patch","kind":"placed","id":"r1","parent":"inn","pos":[4,5,6]}
{"op":"delete","kind":"placed","id":"r2","parent":"inn"}
{"op":"define","kind":"placed","id":"r3","parent":"inn","base":"axe"}
{"op":"patch","kind":"weapon","id":"axe","damage":99}`
		// The sources are in the wrong order on purpose. The mod order must win.
		layer, err := rs.load_cell_layer(
			s,
			{
				{"decor", {"cells/inn.jsonl", transmute([]byte)decor_cell}},
				{"base", {"cells/inn.jsonl", transmute([]byte)base_cell}},
			},
		)
		testing.expect(t, err == nil)
		expect_conflicts(t, layer)
		expect_ids(t, rs.iter_kind(layer, placed), "r1 r3")
		expect_ids(t, rs.children_of(layer, get(layer, "cell", "inn"), placed), "r1 r3")
		r1 := get(layer, "placed", "r1")
		testing.expect_value(t, rs.field_vec3(r1, field(s, "placed", "pos")), [3]f32{4, 5, 6})
		base_id := rs.field_string(r1, field(s, "placed", "base"))
		testing.expect(t, rs.value_equal(val(layer, "weapon", base_id, "damage"), i64(7)), "falls through to the base")
		testing.expect(t, rs.value_equal(val(layer, "weapon", "axe", "damage"), i64(99)))

		// The boot store stays the same, with the layer open and after it closes.
		for _ in 0 ..< 2 {
			testing.expect(t, rs.value_equal(val(s, "weapon", "axe", "damage"), i64(10)))
			testing.expect(t, get(s, "placed", "r1") == nil)
			expect_ids(t, rs.children_of(s, get(s, "cell", "inn"), placed), "")
			expect_conflicts(t, s)
			rs.destroy_cell_layer(layer)
			layer = nil
		}

		_, err = rs.load_cell_layer(s, {{"nope", {}}})
		testing.expect_value(t, err, rs.Mod_Error{.Unknown_Mod, "nope"})
		_, err = rs.load_cell_layer(s, {{"base", {"x", transmute([]byte)string("{")}}})
		testing.expect(t, err != nil)
	})
}

@(private = "file")
EDIT_BASE ::
	BASE +
	`{"op":"define","kind":"topic","id":"hello"}
{"op":"define","kind":"topic","id":"bye"}
{"op":"define","kind":"line","id":"a","parent":"hello","say":"A"}
{"op":"define","kind":"line","id":"b","parent":"hello","say":"B"}
{"op":"define","kind":"line","id":"c","parent":"hello","say":"C"}
{"op":"define","kind":"line","id":"d","parent":"hello","say":"D"}
{"op":"define","kind":"line","id":"z","parent":"bye","say":"Z"}
`

@(private = "file")
expect_emit :: proc(t: ^testing.T, s: ^rs.Store, want: string, loc := #caller_location) {
	sb := strings.builder_make()
	defer strings.builder_destroy(&sb)
	rs.emit_jsonl(s, &sb)
	testing.expect_value(t, strings.to_string(sb), want, loc)
}

// Loads the emitted text into a fresh store, and expects the same visible records in the same order.
@(private = "file")
expect_round_trip :: proc(t: ^testing.T, edited: ^rs.Store, base: string, loc := #caller_location) {
	sb := strings.builder_make()
	defer strings.builder_destroy(&sb)
	rs.emit_jsonl(edited, &sb)

	fresh := rs.make_store(edited.schema)
	defer rs.destroy_store(fresh)
	load(t, fresh, "base", base, loc = loc)
	load(t, fresh, "edit", strings.to_string(sb), {"base"}, loc)

	for kind in edited.schema.kinds[1:] {
		if kind.parent_id == 0 {
			expect_same(t, rs.iter_kind(edited, kind.id), rs.iter_kind(fresh, kind.id), loc)
			continue
		}
		parents := rs.iter_kind(edited, kind.parent_id)
		for parent in rs.next_record(&parents) {
			other := rs.get_record(fresh, kind.parent_id, parent.id)
			expect_same(t, rs.children_of(edited, parent, kind.id), rs.children_of(fresh, other, kind.id), loc)
		}
	}
}

@(private = "file")
expect_same :: proc(t: ^testing.T, a, b: rs.Record_Iter, loc := #caller_location) {
	a, b := a, b
	for {
		left, more_left := rs.next_record(&a)
		right, more_right := rs.next_record(&b)
		if !testing.expect_value(t, more_right, more_left, loc) || !more_left {
			return
		}
		testing.expect_value(t, right.id, left.id, loc)
		for _, i in left.vals {
			f := rs.Field_ID(i)
			testing.expect(t, rs.value_equal(rs.field_val(left, f), rs.field_val(right, f)), left.id, loc = loc)
		}
	}
}

@(test)
test_recordstore_edit_minimal_patch :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		s := rs.make_store(schema)
		defer rs.destroy_store(s)
		load(t, s, "base", EDIT_BASE)
		weapon := rs.kind_id(schema, "weapon")
		damage, weight := field(s, "weapon", "damage"), field(s, "weapon", "weight")
		testing.expect_value(t, rs.edit_set_field(s, weapon, "sword", damage, i64(30)), rs.Edit_Error.No_Edit)
		testing.expect_value(t, rs.begin_edit(s, "edit", {"nope"}), rs.Mod_Error{.Missing_Master, "nope"})
		testing.expect(t, rs.begin_edit(s, "edit", {"base"}) == nil)
		expect_emit(t, s, "")

		testing.expect_value(t, rs.edit_set_field(s, weapon, "sword", damage, i64(30)), rs.Edit_Error.None)
		testing.expect(t, rs.value_equal(val(s, "weapon", "sword", "damage"), i64(30)))
		expect_emit(t, s, `{"op":"patch","kind":"weapon","id":"sword","damage":30}` + "\n")
		expect_round_trip(t, s, EDIT_BASE)
		history := rs.field_history(s, get(s, "weapon", "sword"), damage)
		defer delete(history)
		testing.expect(t, len(history) == 2 && history[1].mod == 1 && history[1].type == .Patch)

		// The master value again: nothing is left to write.
		rs.edit_set_field(s, weapon, "sword", damage, i64(7))
		expect_emit(t, s, "")

		// Fields come out in schema order, not in edit order.
		rs.edit_set_field(s, weapon, "sword", field(s, "weapon", "tags"), []rs.Value{"x", i64(1), 2.0})
		rs.edit_set_field(s, weapon, "sword", damage, i64(8))
		testing.expect_value(t, rs.edit_clear_field(s, weapon, "sword", weight), rs.Edit_Error.None)
		expect_emit(
			t,
			s,
			`{"op":"patch","kind":"weapon","id":"sword","damage":8,"tags":["x",1,2.0]}
{"op":"clear","kind":"weapon","id":"sword","fields":["weight"]}
`,
		)
		expect_round_trip(t, s, EDIT_BASE)

		Case :: struct {
			got, want: rs.Edit_Error,
		}
		nan := transmute(f64)u64(0x7ff8_0000_0000_0000)
		cases := []Case {
			{rs.edit_set_field(s, 0, "sword", damage, i64(1)), .Unknown_Kind},
			{rs.edit_set_field(s, weapon, "ghost", damage, i64(1)), .Not_Found},
			{rs.edit_set_field(s, weapon, "sword", 99, i64(1)), .Unknown_Field},
			{rs.edit_set_field(s, weapon, "sword", damage, "1"), .Bad_Value},
			{rs.edit_set_field(s, weapon, "sword", damage, nil), .Bad_Value},
			{rs.edit_set_field(s, weapon, "sword", weight, nan), .Bad_Value},
			{rs.edit_clear_field(s, weapon, "sword", 0), .Required_Field},
			{rs.edit_define(s, weapon, "sword", {{0, "x"}}), .Already_Exists},
			{rs.edit_define(s, weapon, "New", {{0, "x"}}), .Invalid_Id},
			{rs.edit_define(s, weapon, "new", {}), .Required_Field},
			{rs.edit_define(s, weapon, "new", {{0, "x"}, {0, "y"}}), .Duplicate_Field},
			{rs.edit_define(s, weapon, "new", {{0, "x"}}, parent = "hello"), .Bad_Parent},
			{rs.edit_define(s, rs.kind_id(schema, "line"), "new", {}, parent = "nope"), .Bad_Parent},
			{rs.edit_reorder(s, weapon, "sword", rs.FIRST), .Bad_Anchor},
			{rs.edit_reorder(s, rs.kind_id(schema, "line"), "a", "z"), .Bad_Anchor},
		}
		for c, i in cases {
			testing.expectf(t, c.got == c.want, "case %d: %v, want %v", i, c.got, c.want)
		}
		err := rs.load_mod(s, "late", {}, {})
		testing.expect_value(t, err, rs.Mod_Error{.Edit_Active, "late"})
	})
}

@(test)
test_recordstore_edit_define_and_delete :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		s := rs.make_store(schema)
		defer rs.destroy_store(s)
		load(t, s, "base", EDIT_BASE)
		testing.expect(t, rs.begin_edit(s, "edit", {"base"}) == nil)
		weapon, line := rs.kind_id(schema, "weapon"), rs.kind_id(schema, "line")

		grip := rs.Field_Write{field(s, "weapon", "grip"), [3]f32{0.1, -44, 1e20}}
		testing.expect_value(t, rs.edit_define(s, weapon, "bow", {grip, {0, "Bow"}}), rs.Edit_Error.None)
		testing.expect_value(t, rs.edit_delete(s, weapon, "axe"), rs.Edit_Error.None)
		testing.expect(t, get(s, "weapon", "axe") == nil)
		expect_emit(
			t,
			s,
			`{"op":"define","kind":"weapon","id":"bow","name":"Bow","grip":[0.1,-44.0,1e+20]}
{"op":"delete","kind":"weapon","id":"axe"}
`,
		)
		expect_round_trip(t, s, EDIT_BASE)

		// A new record that is deleted again leaves nothing. A master record that comes back is a patch.
		rs.edit_delete(s, weapon, "bow")
		testing.expect_value(t, rs.edit_define(s, weapon, "axe", {{0, "Axe"}, {1, i64(3)}}), rs.Edit_Error.None)
		expect_emit(t, s, `{"op":"patch","kind":"weapon","id":"axe","damage":3}` + "\n")

		// A move to a different parent goes after the siblings that are already there.
		say := field(s, "line", "say")
		rs.edit_set_field(s, line, "a", say, "first touch")
		rs.edit_define(s, line, "y", {}, parent = "bye")
		rs.edit_delete(s, line, "a")
		testing.expect_value(t, rs.edit_define(s, line, "a", {{say, "moved"}}, parent = "bye"), rs.Edit_Error.None)
		expect_lines(t, s, "bye", "z y a")
		expect_lines(t, s, "hello", "b c d")
		expect_round_trip(t, s, EDIT_BASE)
	})
}

@(test)
test_recordstore_edit_reorder :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		s := rs.make_store(schema)
		defer rs.destroy_store(s)
		load(t, s, "base", EDIT_BASE)
		testing.expect(t, rs.begin_edit(s, "edit", {"base"}) == nil)
		line := rs.kind_id(schema, "line")

		testing.expect_value(t, rs.edit_reorder(s, line, "c", rs.FIRST), rs.Edit_Error.None)
		expect_lines(t, s, "hello", "c a b d")
		expect_emit(t, s, `{"op":"patch","kind":"line","id":"c","parent":"hello","after":"^"}` + "\n")
		rs.edit_reorder(s, line, "c", "b")
		expect_lines(t, s, "hello", "a b c d")
		expect_emit(t, s, "")

		// Two moves behind the same anchor, then the first one again.
		rs.edit_reorder(s, line, "d", "a")
		rs.edit_reorder(s, line, "c", "a")
		rs.edit_reorder(s, line, "d", "a")
		testing.expect_value(t, rs.edit_define(s, line, "new", {}, "hello", "d"), rs.Edit_Error.None)
		expect_lines(t, s, "hello", "a d new c b")
		expect_round_trip(t, s, EDIT_BASE)

		// Any sequence of edits must survive a reload.
		ids := []string{"a", "b", "c", "d", "new", "n2", "n3"}
		topics := []string{"hello", "bye"}
		for _ in 0 ..< 300 {
			id, anchor := rand.choice(ids), rand.choice(ids)
			switch rand.int_max(4) {
			case 0:
				rs.edit_delete(s, line, id)
			case 1:
				rs.edit_define(s, line, id, {}, rand.choice(topics))
			case 2:
				rs.edit_reorder(s, line, id, rs.FIRST)
			case 3:
				rs.edit_reorder(s, line, id, anchor)
			}
			expect_round_trip(t, s, EDIT_BASE)
		}
	})
}

@(test)
test_recordstore_edit_cell_layer :: proc(t: ^testing.T) {
	no_leaks(t, proc(t: ^testing.T, schema: ^rs.Schema) {
		s := rs.make_store(schema)
		defer rs.destroy_store(s)
		load(t, s, "base", BASE + `{"op":"define","kind":"cell","id":"inn"}`)
		testing.expect(t, rs.begin_edit(s, "edit", {"base"}) == nil)
		cell := `{"op":"define","kind":"placed","id":"r1","parent":"inn","base":"axe","pos":[1,2,3]}`
		layer, err := rs.load_cell_layer(s, {{"base", {"inn.jsonl", transmute([]byte)cell}}})
		defer rs.destroy_cell_layer(layer)
		testing.expect(t, err == nil)

		// The same mod can edit the definitions and the cell.
		testing.expect(t, rs.begin_edit(layer, "edit", {"base"}) == nil)
		placed := rs.kind_id(schema, "placed")
		moved := rs.edit_set_field(layer, placed, "r1", field(s, "placed", "pos"), [3]f32{4, 5, 6})
		testing.expect_value(t, moved, rs.Edit_Error.None)
		expect_emit(t, layer, `{"op":"patch","kind":"placed","id":"r1","parent":"inn","pos":[4.0,5.0,6.0]}` + "\n")
		expect_emit(t, s, "")
	})
}
