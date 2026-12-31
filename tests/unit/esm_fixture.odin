package unit_tests

// Shared by the record tests: small plugins built in memory, imported, and opened as the game does it.

import "core:fmt"
import "core:hash"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:testing"
import "../../src/formats/esm"
import ink "../../src/inklib/bindings"
import conv "../../src/installer/converters"

// --- building plugins (all temp-allocated) ---

raw :: proc(v: $T) -> []u8 {
	v := v
	return slice.clone(mem.ptr_to_bytes(&v), context.temp_allocator)
}

cat :: proc(parts: ..[]u8) -> []u8 {return slice.concatenate(parts, context.temp_allocator)}

zstr :: proc(s: string) -> []u8 {return cat(transmute([]u8)s, {0})}

sub :: proc(tag: string, data: ..[]u8) -> []u8 {
	body := cat(..data)
	return cat(transmute([]u8)tag, raw(u16(len(body))), body)
}

edid :: proc(name: string) -> []u8 {return sub("EDID", zstr(name))}

rec :: proc(type: string, id: u32, fields: ..[]u8) -> []u8 {return flagged(type, id, 0, ..fields)}

flagged :: proc(type: string, id, flags: u32, fields: ..[]u8) -> []u8 {
	body := cat(..fields)
	return cat(transmute([]u8)type, raw(u32(len(body))), raw(flags), raw(id), raw(u64(0)), body)
}

// compressed stores the fields in one uncompressed deflate block.
compressed :: proc(type: string, id: u32, fields: ..[]u8) -> []u8 {
	body := cat(..fields)
	n := u16(len(body))
	return flagged(type, id, esm.FLAG_COMPRESSED, raw(u32(n)), {0x78, 0x01, 0x01}, raw(n), raw(~n), body, raw(u32be(hash.adler32(body))))
}

grup :: proc(type: i32, label: u32, content: ..[]u8) -> []u8 {
	body := cat(..content)
	return cat(transmute([]u8)string("GRUP"), raw(u32(24 + len(body))), raw(label), raw(type), raw(u64(0)), body)
}

cell_children :: proc(cell: u32, persistent, temporary: []u8) -> []u8 {
	return grup(esm.GRUP_CELL_CHILDREN, cell, grup(esm.GRUP_CELL_PERSISTENT, cell, persistent), grup(esm.GRUP_CELL_TEMPORARY, cell, temporary))
}

plugin_file :: proc(masters: []string, content: ..[]u8) -> []u8 {return with_header(masters, 0, ..content)}

with_header :: proc(masters: []string, flags: u32, content: ..[]u8) -> []u8 {
	header := sub("HEDR", raw([3]u32{}))
	for m in masters {header = cat(header, sub("MAST", zstr(m)))}
	return cat(flagged("TES4", 0, flags, header), grup(esm.GRUP_TOP, 0, ..content))
}

misc :: proc(id: u32, name: string, value: i32 = 1) -> []u8 {return rec("MISC", id, edid(name), sub("DATA", raw(value), raw(f32(0.5))))}

ref :: proc(type: string, id, flags, base: u32, extra: ..[]u8) -> []u8 {
	return flagged(type, id, flags, sub("NAME", raw(base)), sub("DATA", raw([6]f32{1, 2, 3, 0, 0, 0})), cat(..extra))
}

info :: proc(id, previous: u32, extra: ..[]u8) -> []u8 {return rec("INFO", id, sub("PNAM", raw(previous)), cat(..extra))}

global_ctda :: proc(op: esm.Condition_Op, flags: esm.Condition_Flags, value: u32, param1: u32, run_on: esm.Condition_Run_On, reference: u32 = 0, param3: i32 = -1) -> []u8 {
	GET_GLOBAL_VALUE :: 74
	return sub("CTDA", raw(u32(op) << 5 | u32(transmute(u8)flags)), raw(value), raw(u32(GET_GLOBAL_VALUE)), raw(param1), raw(u32(0)), raw(run_on), raw(reference), raw(param3))
}

// --- running an import ---

Import_Fixture :: struct {
	root, data, out: string, // temp-allocated
	state:           ^ink.State,
	memory:          []u8,
}

start_import :: proc(t: ^testing.T, name: string, loc := #caller_location) -> (fx: Import_Fixture) {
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

finish_import :: proc(fx: ^Import_Fixture) {
	os.remove_all(fx.root)
	delete(fx.memory)
}

put_file :: proc(t: ^testing.T, fx: Import_Fixture, name: string, data: []u8, loc := #caller_location) {
	path, _ := filepath.join({fx.data, name}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(path, data) == nil, name, loc = loc)
}

out_file :: proc(t: ^testing.T, fx: Import_Fixture, name: string, loc := #caller_location) -> string {
	path, _ := filepath.join({fx.out, name}, context.temp_allocator)
	data, err := os.read_entire_file(path, context.temp_allocator)
	testing.expectf(t, err == nil, "read %s: %v", name, err, loc = loc)
	return string(data)
}

run_import :: proc(t: ^testing.T, fx: Import_Fixture, plugins: ..string, loc := #caller_location) -> conv.Import_Stats {
	stats, ok := conv.import_plugins(fx.data, plugins, fx.out)
	testing.expect(t, ok, "import", loc = loc)
	testing.expect_value(t, stats.plugins, len(plugins), loc)
	return stats
}

// put_authored writes <name>.json, a mod that somebody wrote by hand, in a records folder of its own.
put_authored :: proc(t: ^testing.T, fx: Import_Fixture, name, text: string, loc := #caller_location) {
	dir := authored_dir(fx)
	os.make_directory_all(dir)
	path, _ := filepath.join({dir, fmt.tprintf("%s.json", name)}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(path, transmute([]u8)text) == nil, name, loc = loc)
}

authored_dir :: proc(fx: Import_Fixture) -> string {
	dir, _ := filepath.join({fx.root, "authored"}, context.temp_allocator)
	return dir
}

// open_import opens the imported `plugins`, in that load order, and the authored mods.
open_import :: proc(t: ^testing.T, fx: Import_Fixture, plugins: ..string, loc := #caller_location) -> conv.Loaded_Records {
	order := make(map[string]u32, context.temp_allocator)
	for p, i in plugins {order[p] = u32(i)}
	records, opened := conv.open_records({fx.out, authored_dir(fx)}, order)
	testing.expect(t, opened, "open the records", loc = loc)
	return records
}
