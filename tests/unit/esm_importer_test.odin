package unit_tests

// Requirement tests for the plugin importer: what inklib must hold after small plugins, built here, are
// imported and merged.

import "core:fmt"
import "core:hash"
import "core:log"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:testing"
import "core:unicode/utf8"
import "../../src/conditions"
import "../../src/formats/esm"
import "../../src/gamedb"
import ink "../../src/inklib/bindings"
import conv "../../src/installer/converters"

// --- building plugins (all temp-allocated) ---

@(private = "file")
raw :: proc(v: $T) -> []u8 {
	v := v
	return slice.clone(mem.ptr_to_bytes(&v), context.temp_allocator)
}

@(private = "file")
cat :: proc(parts: ..[]u8) -> []u8 {return slice.concatenate(parts, context.temp_allocator)}

@(private = "file")
zstr :: proc(s: string) -> []u8 {return cat(transmute([]u8)s, {0})}

@(private = "file")
sub :: proc(tag: string, data: ..[]u8) -> []u8 {
	body := cat(..data)
	return cat(transmute([]u8)tag, raw(u16(len(body))), body)
}

@(private = "file")
edid :: proc(name: string) -> []u8 {return sub("EDID", zstr(name))}

@(private = "file")
rec :: proc(type: string, id: u32, fields: ..[]u8) -> []u8 {return flagged(type, id, 0, ..fields)}

@(private = "file")
flagged :: proc(type: string, id, flags: u32, fields: ..[]u8) -> []u8 {
	body := cat(..fields)
	return cat(transmute([]u8)type, raw(u32(len(body))), raw(flags), raw(id), raw(u64(0)), body)
}

// compressed stores the fields in one uncompressed deflate block.
@(private = "file")
compressed :: proc(type: string, id: u32, fields: ..[]u8) -> []u8 {
	body := cat(..fields)
	n := u16(len(body))
	return flagged(type, id, esm.FLAG_COMPRESSED, raw(u32(n)), {0x78, 0x01, 0x01}, raw(n), raw(~n), body, raw(u32be(hash.adler32(body))))
}

@(private = "file")
grup :: proc(type: i32, label: u32, content: ..[]u8) -> []u8 {
	body := cat(..content)
	return cat(transmute([]u8)string("GRUP"), raw(u32(24 + len(body))), raw(label), raw(type), raw(u64(0)), body)
}

@(private = "file")
cell_children :: proc(cell: u32, persistent, temporary: []u8) -> []u8 {
	return grup(esm.GRUP_CELL_CHILDREN, cell, grup(esm.GRUP_CELL_PERSISTENT, cell, persistent), grup(esm.GRUP_CELL_TEMPORARY, cell, temporary))
}

@(private = "file")
plugin :: proc(masters: []string, content: ..[]u8) -> []u8 {return with_header(masters, 0, ..content)}

@(private = "file")
with_header :: proc(masters: []string, flags: u32, content: ..[]u8) -> []u8 {
	header := sub("HEDR", raw([3]u32{}))
	for m in masters {header = cat(header, sub("MAST", zstr(m)))}
	return cat(flagged("TES4", 0, flags, header), grup(esm.GRUP_TOP, 0, ..content))
}

@(private = "file")
misc :: proc(id: u32, name: string, value: i32 = 1) -> []u8 {return rec("MISC", id, edid(name), sub("DATA", raw(value), raw(f32(0.5))))}

@(private = "file")
ref :: proc(type: string, id, flags, base: u32, extra: ..[]u8) -> []u8 {
	return flagged(type, id, flags, sub("NAME", raw(base)), sub("DATA", raw([6]f32{1, 2, 3, 0, 0, 0})), cat(..extra))
}

@(private = "file")
info :: proc(id, previous: u32, extra: ..[]u8) -> []u8 {return rec("INFO", id, sub("PNAM", raw(previous)), cat(..extra))}

@(private = "file")
ctda :: proc(op: esm.Condition_Op, flags: esm.Condition_Flags, value: u32, param1: u32, run_on: esm.Condition_Run_On, reference: u32 = 0, param3: i32 = -1) -> []u8 {
	GET_GLOBAL_VALUE :: 74
	return sub("CTDA", raw(u32(op) << 5 | u32(transmute(u8)flags)), raw(value), raw(u32(GET_GLOBAL_VALUE)), raw(param1), raw(u32(0)), raw(run_on), raw(reference), raw(param3))
}

// --- running an import ---

@(private = "file")
Fixture :: struct {
	root, data, out: string, // temp-allocated
	state:           ^ink.State,
	memory:          []u8,
}

@(private = "file")
start :: proc(t: ^testing.T, name: string, loc := #caller_location) -> (fx: Fixture) {
	base, err := os.temp_dir(context.temp_allocator)
	testing.expect(t, err == nil, "temp dir", loc = loc)
	fx.root, _ = filepath.join({base, fmt.tprintf("skymod_importer_%s", name)}, context.temp_allocator)
	fx.data, _ = filepath.join({fx.root, "Data"}, context.temp_allocator)
	fx.out, _ = filepath.join({fx.root, "records"}, context.temp_allocator)
	os.remove_all(fx.root)
	strings_dir, _ := filepath.join({fx.data, "Strings"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(strings_dir) == nil, "make the data folder", loc = loc)
	return
}

@(private = "file")
finish :: proc(fx: ^Fixture) {
	os.remove_all(fx.root)
	delete(fx.memory)
}

@(private = "file")
put_file :: proc(t: ^testing.T, fx: Fixture, name: string, data: []u8, loc := #caller_location) {
	path, _ := filepath.join({fx.data, name}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(path, data) == nil, name, loc = loc)
}

@(private = "file")
out_file :: proc(t: ^testing.T, fx: Fixture, name: string, loc := #caller_location) -> string {
	path, _ := filepath.join({fx.out, name}, context.temp_allocator)
	data, err := os.read_entire_file(path, context.temp_allocator)
	testing.expectf(t, err == nil, "read %s: %v", name, err, loc = loc)
	return string(data)
}

@(private = "file")
run :: proc(t: ^testing.T, fx: Fixture, plugins: ..string, loc := #caller_location) -> conv.Import_Stats {
	stats, ok := conv.import_plugins(fx.data, plugins, fx.out)
	testing.expect(t, ok, "import", loc = loc)
	testing.expect_value(t, stats.plugins, len(plugins), loc)
	return stats
}

// load merges <mod>.json of each mod in a new state. No mod may have a problem or a conflict.
@(private = "file")
load :: proc(t: ^testing.T, fx: ^Fixture, mods: ..string, loc := #caller_location) {
	delete(fx.memory)
	cfg := conv.rpg_ink_config(1024, 1024, mem.Megabyte)
	fx.memory = make([]u8, ink.state_size(&cfg) + 4 * mem.Megabyte)
	testing.expect_value(t, ink.open(raw_data(fx.memory), len(fx.memory), &cfg, &fx.state), ink.Result.Done, loc)
	testing.expect_value(t, ink.load_schema(fx.state, conv.RPG_SCHEMA_JSON), ink.Result.Done, loc)
	for mod in mods {
		text := out_file(t, fx^, fmt.tprintf("%s.json", mod), loc)
		testing.expect_value(t, ink.add_mod(fx.state, mod, text), ink.Result.Done, loc)
	}
	testing.expect_value(t, ink.sort(fx.state), ink.Result.Done, loc)
	testing.expect_value(t, ink.merge(fx.state), ink.Result.Done, loc)
	problems, conflicts: u32
	ink.problem_count(fx.state, &problems)
	ink.conflict_count(fx.state, &conflicts)
	for i in 0 ..< problems {
		p: ^ink.Problem
		if ink.problem_at(fx.state, i, &p) == .Done {log.errorf("%s %s: %s", p.kind, p.id, p.message, location = loc)}
	}
	testing.expect_value(t, problems, 0, loc)
	testing.expect_value(t, conflicts, 0, loc)
}

// --- reading the merged view ---

@(private = "file")
find :: proc(t: ^testing.T, fx: Fixture, kind, id: string, loc := #caller_location) -> (r: ^ink.Record) {
	testing.expectf(t, ink.find(fx.state, kind, id, &r) == .Done, "no %s %s", kind, id, loc = loc)
	return
}

// value_at follows a path such as "conditions.groups.0.mode"; nil when a step is unset.
@(private = "file")
value_at :: proc(r: ^ink.Record, path: string) -> (v: ^ink.Value) {
	if r == nil {return}
	for step, i in strings.split(path, ".", context.temp_allocator) {
		next: ^ink.Value
		if i == 0 {
			ink.field(r, step, &next)
		} else if index, is_index := strconv.parse_uint(step); is_index {
			ink.list_item(v, u32(index), &next)
		} else {
			ink.struct_field(v, step, &next)
		}
		if next == nil {return nil}
		v = next
	}
	return
}

@(private = "file")
as_text :: proc(v: ^ink.Value) -> string {
	if v == nil {return "unset"}
	text: string
	whole: i64
	decimal: f64
	truth: bool
	count: u32
	switch ink.value_type(v) {
	case .Text:
		ink.text(v, &text)
	case .Integer:
		ink.integer(v, &whole)
		text = fmt.tprint(whole)
	case .Decimal:
		ink.decimal(v, &decimal)
		text = fmt.tprint(decimal)
	case .Boolean:
		ink.boolean(v, &truth)
		text = fmt.tprint(truth)
	case .List:
		ink.list_length(v, &count)
		text = fmt.tprintf("%d items", count)
	case .Struct:
		text = "struct"
	}
	return text
}

@(private = "file")
expect :: proc(t: ^testing.T, fx: Fixture, kind, id, path, want: string, loc := #caller_location) {
	got := as_text(value_at(find(t, fx, kind, id, loc), path))
	testing.expectf(t, got == want, "%s %s %s: got %q, want %q", kind, id, path, got, want, loc = loc)
}

// children is `field` of each living child, in merged order; "id" is its id.
@(private = "file")
children :: proc(t: ^testing.T, fx: Fixture, kind, id, child_kind, field: string, loc := #caller_location) -> []string {
	parent := find(t, fx, kind, id, loc)
	out := make([dynamic]string, context.temp_allocator)
	count: u32
	if parent != nil {ink.child_count(parent, child_kind, &count)}
	for i in 0 ..< count {
		child: ^ink.Record
		ink.child_at(parent, child_kind, i, &child)
		if ink.record_status(child) == .Deleted {continue}
		append(&out, ink.record_id(child) if field == "id" else as_text(value_at(child, field)))
	}
	return out[:]
}

@(private = "file")
expect_set :: proc(t: ^testing.T, got: []string, want: ..string, loc := #caller_location) {
	slice.sort(got)
	slice.sort(want)
	testing.expectf(t, slice.equal(got, want), "got %v, want %v", got, want, loc = loc)
}

@(private = "file")
expect_order :: proc(t: ^testing.T, got: []string, before, after: string, loc := #caller_location) {
	a, a_found := slice.linear_search(got, before)
	b, b_found := slice.linear_search(got, after)
	testing.expectf(t, a_found && b_found && a < b, "%q must come before %q in %v", before, after, got, loc = loc)
}

// --- lists ---

@(private = "file")
IRON :: 0x801
@(private = "file")
GOLD :: 0x802
@(private = "file")
GEM :: 0x803

@(private = "file")
loot :: proc(items: ..u32) -> []u8 {
	b := edid("Loot")
	for item in items {b = cat(b, sub("LVLO", raw(u32(1)), raw(item), raw(u32(1))))}
	return rec("LVLI", 0x810, b)
}

@(private = "file")
chest :: proc(items: ..u32) -> []u8 {
	b := edid("Chest")
	for item in items {b = cat(b, sub("CNTO", raw(item), raw(i32(2))))}
	return rec("CONT", 0x811, b)
}

@(private = "file")
form_set :: proc(items: ..u32) -> []u8 {
	b := edid("Set")
	for item in items {b = cat(b, sub("LNAM", raw(item)))}
	return rec("FLST", 0x812, b)
}

// quest has one stage, objective and alias for each number.
@(private = "file")
quest :: proc(numbers: ..u16) -> []u8 {
	b := edid("Quest")
	for n in numbers {b = cat(b, sub("INDX", raw(n), raw(u16(0))), sub("QSDT", {0}), sub("CNAM", zstr(fmt.tprintf("log %d", n))))}
	for n in numbers {b = cat(b, sub("QOBJ", raw(n)), sub("NNAM", zstr(fmt.tprintf("goal %d", n))))}
	for n in numbers {b = cat(b, sub("ALST", raw(u32(n))), sub("ALID", zstr(fmt.tprintf("Alias%d", n))), sub("ALED"))}
	return rec("QUST", 0x813, b)
}

@(private = "file")
topic :: proc(infos: ..[]u8) -> []u8 {return grup(esm.GRUP_TOPIC_CHILDREN, 0x814, ..infos)}

// put_list_mods writes a base and two mods that each add to every kind of list in it.
@(private = "file")
put_list_mods :: proc(t: ^testing.T, fx: Fixture) {
	put_file(t, fx, "Base.esm", plugin({}, misc(IRON, "Iron"), misc(GOLD, "Gold"), misc(GEM, "Gem"),
		loot(IRON, IRON), chest(IRON), form_set(IRON, GOLD), quest(10),
		rec("DIAL", 0x814, edid("Topic")), topic(info(0x815, 0), info(0x816, 0x815))))
	put_file(t, fx, "A.esp", plugin({"Base.esm"},
		loot(IRON, IRON, IRON, GEM), chest(IRON, GEM), form_set(IRON, GOLD, GEM), quest(10, 20), topic(info(0x0100_0900, 0x816))))
	put_file(t, fx, "B.esp", plugin({"Base.esm"},
		loot(IRON, IRON, GOLD), chest(IRON, GOLD), form_set(IRON, GOLD, IRON), quest(10, 30), topic(info(0x0100_0900, 0x815))))
}

@(test)
test_importer_mods_add_to_the_same_lists :: proc(t: ^testing.T) {
	fx := start(t, "lists")
	defer finish(&fx)
	put_list_mods(t, fx)
	run(t, fx, "B.esp", "A.esp", "Base.esm") // the masters decide the order
	load(t, &fx, "base", "a", "b")

	expect_set(t, children(t, fx, "leveled_list", "base/loot", "leveled_entry", "item"), "base/iron", "base/iron", "base/iron", "base/gem", "base/gold")
	expect_set(t, children(t, fx, "container", "base/chest", "container_entry", "item"), "base/iron", "base/gem", "base/gold")
	expect_set(t, children(t, fx, "quest", "base/quest", "quest_stage", "log"), "log 10", "log 20", "log 30")
	expect_set(t, children(t, fx, "quest", "base/quest", "quest_objective", "text"), "goal 10", "goal 20", "goal 30")
	expect_set(t, children(t, fx, "quest", "base/quest", "quest_alias", "name"), "Alias10", "Alias20", "Alias30")

	members := children(t, fx, "form_list", "base/set", "form_list_entry", "member")
	testing.expect_value(t, len(members), 4)
	testing.expect(t, slice.equal(members[:min(2, len(members))], []string{"base/iron", "base/gold"}), "the master's members stay first")
	expect_set(t, members, "base/iron", "base/gold", "base/gem", "base/iron")

	lines := children(t, fx, "dialogue_topic", "base/topic", "dialogue_info", "id")
	testing.expect_value(t, len(lines), 4)
	expect_order(t, lines, "base/000815", "base/000816")
	expect_order(t, lines, "base/000816", "a/000900")
	expect_order(t, lines, "base/000815", "b/000900")
}

// A patch that has both mods as masters holds the entries of both already: none may come twice, and
// one that it leaves out must go.
@(test)
test_importer_patch_of_two_mods_keeps_one_of_each_entry :: proc(t: ^testing.T) {
	fx := start(t, "list_patch")
	defer finish(&fx)
	put_list_mods(t, fx)
	put_file(t, fx, "Patch.esp", plugin({"Base.esm", "A.esp", "B.esp"},
		loot(IRON, IRON, IRON, GEM, GOLD), chest(IRON, GOLD), form_set(IRON, GOLD, GEM, IRON), quest(10, 20, 30)))
	run(t, fx, "Base.esm", "A.esp", "B.esp", "Patch.esp")
	load(t, &fx, "base", "a", "b", "patch")

	expect_set(t, children(t, fx, "leveled_list", "base/loot", "leveled_entry", "item"), "base/iron", "base/iron", "base/iron", "base/gem", "base/gold")
	expect_set(t, children(t, fx, "container", "base/chest", "container_entry", "item"), "base/iron", "base/gold")
	expect_set(t, children(t, fx, "quest", "base/quest", "quest_stage", "log"), "log 10", "log 20", "log 30")
	members := children(t, fx, "form_list", "base/set", "form_list_entry", "member")
	testing.expectf(t, slice.equal(members, []string{"base/iron", "base/gold", "base/gem", "base/iron"}), "the patch orders the list: %v", members)
}

// --- GRUP context ---

@(test)
test_importer_writes_grup_context :: proc(t: ^testing.T) {
	fx := start(t, "grup")
	defer finish(&fx)
	put_file(t, fx, "Base.esm", plugin({}, misc(IRON, "Iron"),
		rec("CELL", 0x820, edid("Room"), sub("DATA", {1, 0})),
		cell_children(0x820, cat(ref("REFR", 0x821, 0, IRON), ref("ACHR", 0x822, 0, IRON)), ref("REFR", 0x823, 0, IRON)),
		rec("CELL", 0x824, edid("Empty"), sub("DATA", {1, 0})),
		rec("DIAL", 0x814, edid("Topic")), topic(info(0x815, 0), info(0x816, 0x815), info(0x817, 0x816))))
	put_file(t, fx, "Cut.esp", plugin({"Base.esm"}, topic(flagged("INFO", 0x816, gamedb.REFR_DELETED))))
	run(t, fx, "Base.esm", "Cut.esp")

	load(t, &fx, "base")
	for id in ([]string{"base/000821", "base/000822", "base/000823"}) {expect(t, fx, "placement", id, "cell", "base/room")}
	expect(t, fx, "placement", "base/000821", "persistent", "true")
	expect(t, fx, "placement", "base/000822", "persistent", "true")
	expect(t, fx, "placement", "base/000822", "ref_kind", "achr")
	expect(t, fx, "placement", "base/000823", "persistent", "false")
	expect(t, fx, "cell", "base/empty", "interior", "true") // no GRUP of its own
	expect(t, fx, "cell", "base/empty", "land_blob", "unset")
	expect(t, fx, "dialogue_info", "base/000817", "dialogue_topic", "base/topic")
	expect(t, fx, "dialogue_info", "base/000815", "after", "unset")
	expect(t, fx, "dialogue_info", "base/000817", "after", "base/000816")

	load(t, &fx, "base", "cut")
	expect(t, fx, "dialogue_info", "base/000817", "after", "base/000815") // past the deleted line
	expect_set(t, children(t, fx, "dialogue_topic", "base/topic", "dialogue_info", "id"), "base/000815", "base/000817")
}

// --- geometry ---

@(test)
test_importer_keeps_geometry_in_blobs :: proc(t: ^testing.T) {
	fx := start(t, "geometry")
	defer finish(&fx)
	land, override := sub("VHGT", {1, 2, 3, 4}), sub("VHGT", {9, 9, 9, 9})
	navm, added := sub("NVNM", {5, 6}), sub("NVNM", {7, 8})
	in_world :: proc(content: ..[]u8) -> []u8 {return grup(esm.GRUP_WORLD_CHILDREN, 0x830, ..content)}
	put_file(t, fx, "Base.esm", plugin({}, rec("WRLD", 0x830, edid("World")),
		in_world(rec("CELL", 0x831, edid("Field"), sub("DATA", {0, 0}), sub("XCLC", raw([2]i32{3, -2}))),
			cell_children(0x831, nil, cat(compressed("LAND", 0x832, land), rec("NAVM", 0x833, navm))))))
	put_file(t, fx, "Dig.esp", plugin({"Base.esm"},
		in_world(cell_children(0x831, nil, cat(rec("LAND", 0x832, override), rec("NAVM", 0x0100_0900, added))))))
	stats := run(t, fx, "Base.esm", "Dig.esp")
	testing.expect_value(t, stats.blobs, 4)

	load(t, &fx, "base")
	expect(t, fx, "cell", "base/field", "worldspace", "base/world")
	expect(t, fx, "cell", "base/field", "gy", "-2")
	expect_blob(t, fx, "land_blob", land)
	expect_blob(t, fx, "navm_blobs.0", navm)
	expect(t, fx, "cell", "base/field", "navm_blobs", "1 items")

	load(t, &fx, "base", "dig")
	expect_blob(t, fx, "land_blob", override)
	expect_blob(t, fx, "navm_blobs.0", navm)
	expect_blob(t, fx, "navm_blobs.1", added)

	// The base's own file is not touched by the override.
	testing.expect(t, strings.contains(out_file(t, fx, "base.json"), "blobs/base/"), "blobs are under their mod")
	testing.expect(t, strings.contains(out_file(t, fx, "dig.json"), "blobs/dig/"), "an override has its own blob")
}

@(private = "file")
expect_blob :: proc(t: ^testing.T, fx: Fixture, path: string, want: []u8, loc := #caller_location) {
	file := as_text(value_at(find(t, fx, "cell", "base/field", loc), path))
	testing.expectf(t, out_file(t, fx, file, loc) == string(want), "%s: wrong bytes in %s", path, file, loc = loc)
}

// --- text ---

@(private = "file")
string_table :: proc(id: u32, text: string, lengthed: bool) -> []u8 {
	data := zstr(text)
	if lengthed {data = cat(raw(u32(len(data))), data)}
	return cat(raw(u32(1)), raw(u32(len(data))), raw(id), raw(u32(0)), data)
}

@(test)
test_importer_resolves_localized_text_to_utf8 :: proc(t: ^testing.T) {
	fx := start(t, "strings")
	defer finish(&fx)
	put_file(t, fx, "Base.esm", with_header({}, esm.FLAG_LOCALIZED,
		rec("WEAP", 0x840, edid("Blade"), sub("FULL", raw(u32(1))), sub("DESC", raw(u32(2)))),
		rec("DIAL", 0x814, edid("Topic")), topic(info(0x815, 0, sub("NAM1", raw(u32(3)))))))
	put_file(t, fx, "Strings/Base_English.STRINGS", string_table(1, "Caf\xe9 \x93Blade\x94", false))
	put_file(t, fx, "Strings/Base_English.DLSTRINGS", string_table(2, "Déjà vu", true)) // UTF-8 already
	put_file(t, fx, "Strings/Base_English.ILSTRINGS", string_table(3, "It\x92s \"new\"\n", true))
	stats := run(t, fx, "Base.esm")
	testing.expect_value(t, stats.lost_text, 0)
	testing.expect(t, utf8.valid_string(out_file(t, fx, "base.json")), "the mod file is UTF-8")

	load(t, &fx, "base")
	expect(t, fx, "weapon", "base/blade", "name", "Café “Blade”")
	expect(t, fx, "weapon", "base/blade", "description", "Déjà vu")
	expect(t, fx, "dialogue_info", "base/000815", "responses.0", "It’s \"new\"\n")
}

// --- ids ---

@(test)
test_importer_ids_are_stable_and_unique :: proc(t: ^testing.T) {
	fx := start(t, "ids")
	defer finish(&fx)
	put_file(t, fx, "Base.esm", plugin({},
		misc(0x840, "Twin"), misc(0x841, "Twin"), rec("WEAP", 0x842, edid("TWIN")), // the same name, in two kinds
		rec("CELL", 0x820, edid("Room"), sub("DATA", {1, 0})), cell_children(0x820, ref("REFR", 0x843, 0, 0x841), nil),
		rec("CLAS", 0x844, edid("Mage")))) // the schema has no kind for it
	put_file(t, fx, "Dep.esp", plugin({"Base.esm"}, misc(0x841, "Twin", 77),
		rec("FLST", 0x0100_0900, edid("Uses"), sub("LNAM", raw(u32(0x842))), sub("LNAM", raw(u32(0x844))), sub("LNAM", raw(u32(0x0100_0900))))))
	run(t, fx, "Base.esm")

	path, _ := filepath.join({fx.out, "base.ids"}, context.temp_allocator)
	ids, ok := conv.load_id_map(path)
	defer conv.destroy_id_map(&ids)
	testing.expect(t, ok, "load base.ids")
	testing.expect_value(t, len(ids.forms), 6)
	testing.expect_value(t, ids.forms[0x840], conv.Ink_Id{"other_form", "base/twin"})
	testing.expect_value(t, ids.forms[0x841], conv.Ink_Id{"other_form", "base/twin_000841"})
	testing.expect_value(t, ids.forms[0x842], conv.Ink_Id{"weapon", "base/twin_000842"})
	testing.expect_value(t, ids.forms[0x843], conv.Ink_Id{"placement", "base/000843"})
	testing.expect_value(t, ids.forms[0x844], conv.Ink_Id{"clas", "base/mage"})

	// Only the master's .ids is left: a dependent still finds its forms.
	master, _ := filepath.join({fx.data, "Base.esm"}, context.temp_allocator)
	os.remove(master)
	run(t, fx, "Dep.esp")
	load(t, &fx, "base", "dep")
	expect(t, fx, "other_form", "base/twin_000841", "value", "77")
	expect(t, fx, "other_form", "base/twin", "value", "1")
	members := children(t, fx, "form_list", "dep/uses", "form_list_entry", "member")
	testing.expectf(t, slice.equal(members, []string{"base/twin_000842", "base/mage", "dep/uses"}), "got %v", members)
}

// --- disabled and deleted ---

@(test)
test_importer_disabled_is_not_deleted :: proc(t: ^testing.T) {
	fx := start(t, "disabled")
	defer finish(&fx)
	xesp :: proc(parent, flags: u32) -> []u8 {return sub("XESP", raw(parent), raw(flags))}
	put_file(t, fx, "Base.esm", plugin({}, misc(IRON, "Iron"), rec("CELL", 0x820, edid("Room"), sub("DATA", {1, 0})),
		cell_children(0x820, cat(ref("REFR", 0x821, 0, IRON), ref("REFR", 0x822, 0, IRON), ref("REFR", 0x823, 0, IRON)), nil)))
	put_file(t, fx, "Mod.esp", plugin({"Base.esm"}, cell_children(0x820, cat(
		ref("REFR", 0x822, gamedb.REFR_INITIALLY_DISABLED, IRON, xesp(0x821, esm.XESP_OPPOSITE)),
		flagged("REFR", 0x823, gamedb.REFR_DELETED)), nil)))
	run(t, fx, "Base.esm", "Mod.esp")
	load(t, &fx, "base", "mod")

	testing.expect_value(t, ink.record_status(find(t, fx, "placement", "base/000822")), ink.Record_State.Present)
	expect(t, fx, "placement", "base/000822", "disabled", "true")
	expect(t, fx, "placement", "base/000822", "enable_parent", "base/000821")
	expect(t, fx, "placement", "base/000822", "enable_opposite", "true")
	expect(t, fx, "placement", "base/000821", "disabled", "unset")
	testing.expect_value(t, ink.record_status(find(t, fx, "placement", "base/000823")), ink.Record_State.Deleted)
	testing.expect_value(t, strings.count(out_file(t, fx, "mod.json"), `"verb": "delete"`), 1)
}

// --- quirks ---

@(test)
test_importer_or_runs_become_groups :: proc(t: ^testing.T) {
	fx := start(t, "conditions")
	defer finish(&fx)
	SWITCH, MARKER :: 0x850, 0x851
	one := transmute(u32)f32(1)
	recipe := cat(edid("Recipe"),
		ctda(.Equal, {.Or}, one, SWITCH, .Subject), ctda(.Less, {.Or, .Swap}, one, SWITCH, .Target), ctda(.Greater, {}, one, SWITCH, .Reference, MARKER),
		ctda(.NotEqual, {.Use_Global}, MARKER, SWITCH, .CombatTarget),
		ctda(.Equal, {.Or}, one, SWITCH, .LinkedRef), ctda(.Equal, {}, one, SWITCH, .QuestAlias, 0, 4),
		ctda(.LessOrEqual, {}, one, SWITCH, .PackageData), ctda(.GreaterOrEqual, {.Or}, one, SWITCH, .EventData, 0, 0x3152)) // the last Or has nothing to join
	put_file(t, fx, "Base.esm", plugin({}, rec("GLOB", SWITCH, edid("Switch")), rec("GLOB", MARKER, edid("Marker")), rec("COBJ", 0x852, recipe)))
	run(t, fx, "Base.esm")
	load(t, &fx, "base")

	resolve :: proc(data: rawptr, id: string) -> (gamedb.Form_ID, bool) {
		switch id {
		case "base/switch": return SWITCH, true
		case "base/marker": return MARKER, true
		}
		return 0, false
	}
	expr, err := conditions.compile_value(conditions.default_registry(), value_at(find(t, fx, "recipe", "base/recipe"), "conditions"), {resolve = resolve})
	defer conditions.destroy_compiled(&expr)
	testing.expect_value(t, err, "")
	if err != "" || len(expr.nodes) == 0 {return}
	root := expr.nodes[0]
	testing.expect_value(t, root.kind, conditions.Node_Kind.All)
	sizes: [dynamic; 8]u32
	leaves: [dynamic; 8]conditions.Leaf
	for group in expr.nodes[root.first_child:][:root.count] {
		testing.expect_value(t, group.kind, conditions.Node_Kind.Any)
		append(&sizes, group.count)
		for node in expr.nodes[group.first_child:][:group.count] {append(&leaves, node.leaf)}
	}
	testing.expectf(t, slice.equal(sizes[:], []u32{3, 1, 2, 1, 1}), "OR runs: %v", sizes)
	testing.expect_value(t, len(leaves), len(esm.Condition_Run_On))
	if len(leaves) != len(esm.Condition_Run_On) {return}
	for leaf, i in leaves {
		testing.expect_value(t, leaf.run_on, esm.Condition_Run_On(i))
		testing.expect_value(t, leaf.function, 74)
		testing.expect_value(t, leaf.param1, SWITCH)
	}
	testing.expect(t, leaves[1].op == .Less && .Swap in leaves[1].flags, "operator and swap")
	testing.expect_value(t, leaves[2].reference, MARKER)
	testing.expect(t, .Use_Global in leaves[3].flags && leaves[3].global == MARKER, "compares with a global")
	testing.expect_value(t, leaves[5].param3, 4)
	testing.expect_value(t, leaves[7].param3, 0x3152)
}

@(private = "file")
vmad_text :: proc(s: string) -> []u8 {return cat(raw(u16(len(s))), transmute([]u8)s)}

@(private = "file")
vmad_script :: proc(name: string, props: ..[]u8) -> []u8 {return cat(vmad_text(name), {0}, raw(u16(len(props))), cat(..props))}

@(private = "file")
vmad_prop :: proc(name: string, kind: esm.Prop_Kind, value: ..[]u8) -> []u8 {return cat(vmad_text(name), {u8(kind), 1}, cat(..value))}

@(test)
test_importer_keeps_scripts :: proc(t: ^testing.T) {
	fx := start(t, "scripts")
	defer finish(&fx)
	object :: proc(form: u32, alias: i16) -> []u8 {return cat(raw(u16(0)), raw(alias), raw(form))}
	head := cat(raw(i16(5)), raw(i16(2)), raw(u16(1))) // version, object format, one script
	script := vmad_script("Trap",
		vmad_prop("Target", .Object, object(IRON, -1)), vmad_prop("Owner", .Object, object(0x813, 3)), vmad_prop("Label", .String, vmad_text("a \"b\"")),
		vmad_prop("Count", .Int, raw(i32(-7))), vmad_prop("Speed", .Float, raw(f32(1.5))), vmad_prop("Armed", .Bool, {1}),
		vmad_prop("Spots", .Object_Array, raw(u32(2)), object(IRON, -1), object(0x813, 3)))
	alias_tail := cat({2}, raw(u16(0)), vmad_text(""), raw(u16(1)), object(0x813, 3), head, vmad_script("AliasScript"))
	put_file(t, fx, "Base.esm", plugin({}, misc(IRON, "Iron"),
		rec("ACTI", 0x860, edid("Lever"), sub("VMAD", head, script)),
		rec("QUST", 0x813, edid("Quest"), sub("VMAD", head, vmad_script("QuestScript"), alias_tail), sub("ALST", raw(u32(3))), sub("ALID", zstr("Hero")), sub("ALED"))))
	run(t, fx, "Base.esm")
	load(t, &fx, "base")

	expect(t, fx, "other_form", "base/lever", "scripts.0.name", "Trap")
	for want, i in ([][3]string {
			{"Target", "val_ref", "base/iron"},
			{"Owner", "val_ref", "base/quest"},
			{"Label", "val_text", "a \"b\""},
			{"Count", "val_int", "-7"},
			{"Speed", "val_float", "1.5"},
			{"Armed", "val_bool", "true"},
			{"Spots", "val_list.1", "base/quest#3"},
		}) {
		prop := fmt.tprintf("scripts.0.props.%d", i)
		expect(t, fx, "other_form", "base/lever", fmt.tprintf("%s.name", prop), want[0])
		expect(t, fx, "other_form", "base/lever", fmt.tprintf("%s.%s", prop, want[1]), want[2])
	}
	expect(t, fx, "other_form", "base/lever", "scripts.0.props.1.val_int", "3") // the alias
	expect(t, fx, "quest", "base/quest", "scripts.0.name", "QuestScript")
	expect(t, fx, "quest_alias", "base/quest/3", "scripts.0.name", "AliasScript")
}

@(test)
test_importer_counts_perk_ranks_by_their_chain :: proc(t: ^testing.T) {
	fx := start(t, "perks")
	defer finish(&fx)
	perk :: proc(id: u32, name: string, next: u32) -> []u8 {
		return rec("PERK", id, edid(name), sub("DATA", {0, 0, 1, 1, 0}), sub("NNAM", raw(next))) // each says one rank
	}
	put_file(t, fx, "Base.esm", plugin({}, perk(0x870, "Rank1", 0x871), perk(0x871, "Rank2", 0)))
	put_file(t, fx, "More.esp", plugin({"Base.esm"}, perk(0x871, "Rank2", 0x0100_0900), perk(0x0100_0900, "Rank3", 0)))
	run(t, fx, "Base.esm", "More.esp")

	load(t, &fx, "base")
	expect(t, fx, "perk", "base/rank1", "rank_count", "2")
	load(t, &fx, "base", "more")
	expect(t, fx, "perk", "base/rank1", "rank_count", "3") // a mod made the chain longer
	expect(t, fx, "perk", "base/rank2", "rank_count", "2")
	expect(t, fx, "perk", "more/rank3", "rank_count", "1")
}

// --- memory ---

@(test)
test_importer_frees_what_it_allocates :: proc(t: ^testing.T) {
	fx := start(t, "memory")
	defer finish(&fx)
	put_file(t, fx, "Base.esm", plugin({}, compressed("MISC", IRON, edid("Iron"), sub("DATA", raw(i32(9)), raw(f32(1))))))

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		run(t, fx, "Base.esm")
		path, _ := filepath.join({fx.out, "base.ids"}, context.temp_allocator)
		ids, ok := conv.load_id_map(path)
		testing.expect(t, ok && len(ids.forms) == 1, "load base.ids")
		conv.destroy_id_map(&ids)
	}
	testing.expect_value(t, len(track.allocation_map), 0)
	testing.expect_value(t, len(track.bad_free_array), 0)

	load(t, &fx, "base")
	expect(t, fx, "other_form", "base/iron", "value", "9") // inflated
}

// A caller that gives an arena for one record must not find the inflated bytes in its own allocator.
@(test)
test_inflated_fields_use_the_given_allocator :: proc(t: ^testing.T) {
	body := edid("Iron")
	stored := compressed("MISC", IRON, body)
	record := esm.Record{type = "MISC", flags = esm.FLAG_COMPRESSED, data = stored[esm.REC_HEADER:]}

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	context.allocator = mem.tracking_allocator(&track)
	fields, inflated, ok := esm.fields(record, context.temp_allocator)
	testing.expect(t, ok && slice.equal(inflated, body), "inflates")
	testing.expect_value(t, esm.editor_id(fields), "Iron")
	testing.expect_value(t, track.total_allocation_count, 0)
}
