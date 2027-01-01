package unit_tests

// A whole game in a few hundred bytes: a plugin, a mesh, a texture and a script, all made here. They go
// through the import, the load, the script VM and a save, as the files of a real game do.

import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:testing"
import "../../src/assetdb"
import "../../src/formats/esm"
import "../../src/formats/nif"
import "../../src/formats/pex"
import "../../src/gamedb"
import conv "../../src/installer/converters"
import "../../src/render"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/transpile"
import "../../src/vfs"
import "../../src/worldstate"

@(private = "file")
Form :: enum u32 {
	Marker = 0x801, // GLOB
	Crate, // STAT
	Cell,
	Crate_Ref,
	Quest,
}

@(private = "file")
id_of :: proc(f: Form) -> gamedb.Form_ID {return gamedb.Form_ID(f)}

@(private = "file") PLUGIN :: "SynthBase.esm"
@(private = "file") MODEL :: "synth\\crate.nif" // a MODL path starts in meshes\
@(private = "file") TEXTURE :: "textures\\synth\\crate.dds"
@(private = "file") CRATE_POS :: [3]f32{100, 200, 300}
@(private = "file") MOVED_POS :: [3]f32{110, 220, 330}

// --- the fixture's files (all temp-allocated) ---

@(private = "file")
Synth_File :: struct {
	path: string, // in Data
	data: []u8,
}

@(private = "file")
synth_files :: proc() -> [5]Synth_File {
	return {
		{PLUGIN, synth_plugin()},
		{"meshes/synth/crate.nif", synth_nif()},
		{"textures/synth/crate.dds", synth_dds()},
		{"Scripts/SynthQuestScript.pex", quest_pex()},
		{"Scripts/GlobalVariable.pex", global_pex()},
	}
}

@(private = "file")
synth_plugin :: proc() -> []u8 {
	wide :: proc(s: string) -> []u8 {return cat(raw(u16(len(s))), transmute([]u8)s)}
	marker := cat(wide("gMarker"), {u8(esm.Prop_Kind.Object), 1}, raw([2]i16{0, -1}), raw(Form.Marker))
	vmad := sub("VMAD", raw([3]i16{5, 2, 1}), wide("SynthQuestScript"), {0}, raw(u16(1)), marker)
	return plugin_file({},
		rec("GLOB", u32(Form.Marker), edid("SynthMarker"), sub("FNAM", {'f'}), sub("FLTV", raw(f32(1)))),
		rec("STAT", u32(Form.Crate), edid("SynthCrate"), sub("MODL", zstr(MODEL))),
		rec("QUST", u32(Form.Quest), edid("SynthQuest"), vmad, sub("DNAM", {1, 0, 0, 0})), // starts with the game
		rec("CELL", u32(Form.Cell), edid("SynthCell"), sub("DATA", raw(u16(esm.CELL_INTERIOR)))),
		cell_children(u32(Form.Cell), nil,
			rec("REFR", u32(Form.Crate_Ref), sub("NAME", raw(Form.Crate)), sub("DATA", raw(CRATE_POS), raw([3]f32{})))))
}

@(private = "file")
synth_dds :: proc() -> []u8 {
	header := [32]u32{
		0  = 0x20534444, // "DDS "
		1  = 124,
		2  = 0x81007, // caps, height, width, pixel format, linear size
		3  = 4, // height
		4  = 4, // width
		5  = 8, // bytes in the top mip
		7  = 1, // mips
		19 = 32,
		20 = 4, // has a FourCC
		21 = 0x31545844, // "DXT1"
		27 = 0x1000, // a texture
	}
	return cat(raw(header), raw([2]u16{0xF800, 0x001F}), raw(u32(0))) // one red block
}

@(private = "file")
synth_nif :: proc() -> []u8 {
	sized :: proc(s: string) -> []u8 {return cat(raw(u32(len(s))), transmute([]u8)s)}
	// av_object is the head of a node or a shape, named by string 0, with no transform.
	av_object :: proc() -> []u8 {
		return cat(raw([4]i32{0, 0, -1, 14}), raw([3]f32{}), raw([9]f32{1, 0, 0, 0, 1, 0, 0, 0, 1}), raw(f32(1)), raw(i32(-1)))
	}
	NAME :: "Crate"
	blocks := [?]struct {type: string, data: []u8} {
		{"NiNode", cat(av_object(), raw([3]i32{1, 1, 0}))}, // one child, block 1; no effects
		{"NiTriShape", cat(av_object(), raw([4]i32{2, -1, 0, -1}), {0}, raw([2]i32{3, -1}))}, // data 2, shader 3
		{"NiTriShapeData", cat(
			raw(i32(0)), raw(u16(3)), {0, 0},
			{1}, raw([3][3]f32{{0, 0, 0}, {10, 0, 0}, {0, 10, 0}}),
			raw(u16(1)), raw(u32(0)), // one UV set
			{1}, raw([3][3]f32{{0, 0, 1}, {0, 0, 1}, {0, 0, 1}}),
			raw([4]f32{5, 5, 0, 8}), {0}, // bounding sphere, no colors
			raw([3][2]f32{{0, 0}, {1, 0}, {0, 1}}),
			raw(u16(0)), raw(i32(-1)),
			raw(u16(1)), raw(u32(3)), {1}, raw([3]u16{0, 1, 2}), raw(u16(0)))},
		{"BSLightingShaderProperty", cat(
			raw([6]i32{0, -1, 0, -1, 0, 0}), raw([4]f32{0, 0, 1, 1}), raw(i32(4)), // texture set 4
			raw([4]f32{0, 0, 0, 1}), raw(u32(3)), raw([3]f32{1, 0, 80}), raw([4]f32{1, 1, 1, 1}), raw([2]f32{0.3, 2}))},
		{"BSShaderTextureSet", cat(raw(u32(9)), sized(TEXTURE), raw([8]u32{}))},
	}
	types, indices, sizes, bodies: []u8
	for b, i in blocks {
		types = cat(types, sized(b.type))
		indices = cat(indices, raw(u16(i)))
		sizes = cat(sizes, raw(u32(len(b.data))))
		bodies = cat(bodies, b.data)
	}
	return cat(
		transmute([]u8)string("Gamebryo File Format, Version 20.2.0.7\n"),
		raw(u32(nif.VERSION_LE)), {1}, raw([3]u32{12, len(blocks), nif.BS_VERSION_LE}), {0, 0, 0},
		raw(u16(len(blocks))), types, indices, sizes,
		raw([2]u32{1, len(NAME)}), sized(NAME), raw(u32(0)),
		bodies,
		raw([2]u32{1, 0})) // one root, block 0
}

// PEX_NAMES is the string table of both scripts.
@(private = "file", rodata)
PEX_NAMES := []string{
	"", "None", "Int", "Float", "self", "::NoneVar",
	"GlobalVariable", "Form", "SetValue", "afNewValue",
	"SynthQuestScript", "Quest", "OnInit", "counter", "::counter_var", "gMarker", "::gMarker_var",
}

@(private = "file")
name :: proc(names: ..string) -> (out: []u8) {
	for n in names {
		at, found := slice.linear_search(PEX_NAMES, n)
		assert(found, n)
		out = cat(out, raw(u16be(at)))
	}
	return
}

@(private = "file")
ident :: proc(s: string) -> []u8 {return cat({u8(pex.Value_Kind.Identifier)}, name(s))}

@(private = "file")
int_value :: proc(v: i32be) -> []u8 {return cat({u8(pex.Value_Kind.Integer)}, raw(v))}

@(private = "file")
counted :: proc(items: ..[]u8) -> []u8 {return cat(raw(u16be(len(items))), cat(..items))}

@(private = "file")
pex_function :: proc(title: string, flags: u8, params, locals, instructions: []u8) -> []u8 {
	return cat(name(title, "None", ""), raw(u32be(0)), {flags}, params, locals, instructions)
}

// pex_file is one script with one state.
@(private = "file")
pex_file :: proc(class, parent: string, variables, properties, functions: []u8) -> []u8 {
	wide :: proc(s: string) -> []u8 {return cat(raw(u16be(len(s))), transmute([]u8)s)}
	table: []u8
	for n in PEX_NAMES {table = cat(table, wide(n))}
	object := cat(name(parent, ""), raw(u32be(0)), name(""), variables, properties, counted(cat(name(""), functions)))
	return cat(
		raw(u32be(pex.MAGIC)), {3, 1}, raw(u16be(1)), raw(u64be(0)), wide("synth.psc"), wide(""), wide(""),
		raw(u16be(len(PEX_NAMES))), table,
		{0}, counted(), // no debug data, no user flags
		counted(cat(name(class), raw(u32be(4 + len(object))), object)))
}

// quest_pex is:
//   Event OnInit()
//     gMarker.SetValue(42.0)
//     counter = counter + 7     ; a second OnInit would show
//   EndEvent
@(private = "file")
quest_pex :: proc() -> []u8 {
	AUTO :: 7 // read, write, backed by a variable
	set_marker := cat({u8(pex.Opcode.CallMethod)}, ident("SetValue"), ident("::gMarker_var"), ident("::NoneVar"),
		int_value(1), {u8(pex.Value_Kind.Float)}, raw(f32be(42)))
	count := cat({u8(pex.Opcode.IAdd)}, ident("::counter_var"), ident("::counter_var"), int_value(7))
	return pex_file("SynthQuestScript", "Quest",
		variables = counted(
			cat(name("::counter_var", "Int"), raw(u32be(0)), int_value(0)),
			cat(name("::gMarker_var", "GlobalVariable"), raw(u32be(0)), {u8(pex.Value_Kind.Null)})),
		properties = counted(
			cat(name("counter", "Int", ""), raw(u32be(0)), {AUTO}, name("::counter_var")),
			cat(name("gMarker", "GlobalVariable", ""), raw(u32be(0)), {AUTO}, name("::gMarker_var"))),
		functions = counted(pex_function("OnInit", 0, counted(), counted(name("::NoneVar", "None")), counted(set_marker, count))))
}

// global_pex declares the engine's SetValue, which is what lets the transpiler call it directly.
@(private = "file")
global_pex :: proc() -> []u8 {
	NATIVE :: 2
	return pex_file("GlobalVariable", "Form", counted(), counted(),
		counted(pex_function("SetValue", NATIVE, counted(name("afNewValue", "Float")), counted(), counted())))
}

// --- the stages ---

@(private = "file")
expect_records :: proc(t: ^testing.T, db: ^gamedb.DB) {
	for want in ([]struct {edid: string, form: Form} {{"SynthMarker", .Marker}, {"SynthCrate", .Crate}, {"SynthQuest", .Quest}}) {
		form, found := gamedb.form_by_editor_id(db, want.edid)
		testing.expectf(t, found && form == id_of(want.form), "%s is %x", want.edid, form)
	}
	marker, _ := gamedb.global_value(db, id_of(.Marker))
	testing.expect_value(t, marker, 1)
	model, _ := gamedb.model_of(db, id_of(.Crate))
	testing.expect_value(t, model, MODEL)

	testing.expect_value(t, db.cell_by_edid["synthcell"], id_of(.Cell))
	testing.expect(t, db.cells[id_of(.Cell)].interior, "an interior")
	crate := db.ref_by_id[id_of(.Crate_Ref)]
	testing.expect(t, crate.base == id_of(.Crate) && crate.cell_form_id == id_of(.Cell) && crate.pos == CRATE_POS, "the placed crate")

	testing.expect(t, gamedb.quest_start_game_enabled(db, id_of(.Quest)), "the quest starts with the game")
	scripts := gamedb.form_scripts(db, id_of(.Quest))
	if !testing.expect(t, len(scripts) == 1 && len(scripts[0].props) == 1, "one script with one property") {return}
	testing.expect_value(t, scripts[0].name, "SynthQuestScript")
	testing.expect_value(t, scripts[0].props[0].name, "gMarker")
	testing.expect_value(t, scripts[0].props[0].value.(esm.Prop_Object), esm.Prop_Object{id_of(.Marker), -1})
}

@(private = "file")
expect_model :: proc(t: ^testing.T, v: ^vfs.VFS, db: ^gamedb.DB) {
	path, _ := gamedb.model_of(db, id_of(.Crate))
	cpu := assetdb.decode_model(v, path, 0)
	defer assetdb.free_cpu_model(cpu)
	if !testing.expect(t, cpu.ok && len(cpu.shapes) == 1, "one shape") {return}
	shape := cpu.shapes[0]
	testing.expect_value(t, len(shape.verts), 3)
	testing.expect(t, slice.equal(shape.indices, []u16{0, 1, 2}), "one triangle")
	testing.expect_value(t, shape.diffuse_path, TEXTURE)
	testing.expect(t, shape.diffuse.ok && shape.diffuse.format == render.Tex_Format.BC1, "a BC1 texture")
	if !testing.expect_value(t, len(shape.diffuse.mips), 1) {return}
	mip := shape.diffuse.mips[0]
	testing.expect(t, mip.width == 4 && mip.height == 4 && len(mip.data) == 8, "one 4x4 block")
}

// convert_script transpiles the quest's script into `dir`.
@(private = "file")
convert_script :: proc(t: ^testing.T, v: ^vfs.VFS, dir: string) {
	files: [2]pex.Pex
	defer for &p in files {pex.destroy(&p)}
	index: transpile.Class_Index
	transpile.index_init(&index)
	defer transpile.index_destroy(&index)
	for path, i in ([2]string{"Scripts\\SynthQuestScript.pex", "Scripts\\GlobalVariable.pex"}) {
		data, found := vfs.read(v, path, context.temp_allocator)
		testing.expect(t, found, path)
		parsed: bool
		files[i], parsed = pex.parse(data)
		testing.expect(t, parsed, path)
		transpile.index_add(&index, &files[i])
	}
	transpile.index_finalize(&index)

	source, stats := transpile.transpile(&files[0], {index = &index})
	defer delete(source)
	testing.expectf(t, strings.contains(source, "world.GlobalVariable.SetValue("), "no direct call in:\n%s", source)
	testing.expect(t, stats.direct_calls == 1 && stats.script_calls == 0, "only direct calls")
	testing.expect(t, os.make_directory_all(dir) == nil, "make the scripts folder")
	path, _ := filepath.join({dir, "synthquestscript.lua"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(path, transmute([]u8)source) == nil, "write the script")
}

// Session is one run of the game. The VM points into it, so it never moves.
@(private = "file")
Session :: struct {
	ws: worldstate.World_State,
	vm: slua.VM,
}

@(private = "file")
session_open :: proc(t: ^testing.T, s: ^Session, db: ^gamedb.DB, records: ^conv.Loaded_Records, scripts_dir: string) {
	worldstate.init(&s.ws)
	worldstate.set_records(&s.ws.content, records.state, records.forms)
	testing.expect(t, slua.init(&s.vm, script.Call{ws = &s.ws, db = db}), "VM init")
	slua.set_script_dirs(&s.vm, {scripts_dir})
}

@(private = "file")
session_close :: proc(s: ^Session) {
	slua.destroy(&s.vm)
	worldstate.destroy(&s.ws)
}

@(private = "file")
session_tick :: proc(s: ^Session, db: ^gamedb.DB) {
	DT :: 1.0 / 60
	transitions: slua.Transitions
	defer slua.transitions_destroy(&transitions)
	cells := []gamedb.Form_ID{id_of(.Cell)}
	slua.tick_begin(&s.vm, db, &s.ws, &transitions, cells, cells, DT)
	slua.tick_end(&s.vm, DT)
}

// expect_played checks what one OnInit and the moved crate leave behind.
@(private = "file")
expect_played :: proc(t: ^testing.T, s: ^Session, db: ^gamedb.DB, loc := #caller_location) {
	testing.expect_value(t, worldstate.global_value(&s.ws, db, id_of(.Marker)), 42, loc)
	counter, found := slua.quest_var(&s.vm, id_of(.Quest), "::counter_var")
	testing.expect(t, found, "the quest has its script", loc = loc)
	testing.expect_value(t, counter, 7, loc)
	crate, changed := worldstate.get(&s.ws, id_of(.Crate_Ref))
	testing.expect(t, changed && crate.live == {.Moved, .Disabled} && crate.disabled, "the crate's changes", loc = loc)
	testing.expect(t, crate.cell == id_of(.Cell) && crate.pos == MOVED_POS, "the crate's place", loc = loc)
}

@(private = "file")
play_and_save :: proc(t: ^testing.T, s: ^Session, db: ^gamedb.DB, path: string, bridge: ^worldstate.Form_Bridge) {
	testing.expect_value(t, slua.start_game(&s.vm, db), 1)
	session_tick(s, db)
	world := matrix[4, 4]f32{
		1, 0, 0, MOVED_POS.x,
		0, 1, 0, MOVED_POS.y,
		0, 0, 1, MOVED_POS.z,
		0, 0, 0, 1,
	}
	worldstate.set_moved(&s.ws, id_of(.Crate_Ref), id_of(.Cell), world, MOVED_POS)
	worldstate.set_disabled(&s.ws, id_of(.Crate_Ref), id_of(.Cell), true)
	expect_played(t, s, db)
	slua.save_scripts(&s.vm)
	testing.expect(t, worldstate.save_to_file(&s.ws, path, {save_number = 1}, bridge), "save")
}

@(private = "file")
load_and_check :: proc(t: ^testing.T, s: ^Session, db: ^gamedb.DB, path: string, bridge: ^worldstate.Form_Bridge) {
	manifest, loaded := worldstate.load_from_file(&s.ws, path, bridge)
	testing.expect(t, loaded && manifest.schema_version == 4 && manifest.save_number == 1, "load")
	testing.expect_value(t, len(s.ws.missing_mods), 0)
	// Both come from the file: no script has run in this VM yet.
	testing.expect_value(t, worldstate.global_value(&s.ws, db, id_of(.Marker)), 42)
	testing.expect(t, id_of(.Quest) in s.ws.script_state, "the save knows that OnInit ran")

	testing.expect_value(t, slua.reload_scripts(&s.vm, db), 1)
	expect_played(t, s, db)
	session_tick(s, db)
	expect_played(t, s, db)
}

@(private = "file")
run_pipeline :: proc(t: ^testing.T) {
	fx := start_import(t, "synthetic_pipeline")
	defer finish_import(&fx)
	for dir in ([]string{"meshes/synth", "textures/synth", "Scripts"}) {
		path, _ := filepath.join({fx.data, dir}, context.temp_allocator)
		testing.expect(t, os.make_directory_all(path) == nil, dir)
	}
	for file in synth_files() {put_file(t, fx, file.path, file.data)}

	stats := run_import(t, fx, PLUGIN)
	testing.expect(t, stats.records > 0 && stats.skipped == 0, "every record is imported")
	records := open_import(t, fx, "synthbase.esm")
	defer conv.close_records(&records)
	db: gamedb.DB
	defer gamedb.destroy(&db)
	gamedb.load_all_records(&db, records.state, records.forms, records.blobs_roots)
	expect_records(t, &db)

	v: vfs.VFS
	defer vfs.destroy(&v)
	vfs.mount_loose(&v, fx.data)
	expect_model(t, &v, &db)
	scripts_dir, _ := filepath.join({fx.root, "scripts"}, context.temp_allocator)
	convert_script(t, &v, scripts_dir)

	worldstate.sim_enter()
	defer worldstate.sim_leave()
	save_path, _ := filepath.join({fx.root, "synth.skysave"}, context.temp_allocator)
	bridge := worldstate.Form_Bridge {
		user     = &db,
		identify = proc(user: rawptr, slot: u32) -> (uuid, filename: string, ok: bool) {return "uuid-synth", PLUGIN, slot == 0},
		resolve  = proc(user: rawptr, uuid, filename: string) -> (slot: u32, ok: bool) {return 0, uuid == "uuid-synth"},
		exists   = proc(user: rawptr, form: gamedb.Form_ID) -> bool {return gamedb.form_exists(cast(^gamedb.DB)user, form)},
	}
	{
		played: Session
		session_open(t, &played, &db, &records, scripts_dir)
		defer session_close(&played)
		play_and_save(t, &played, &db, save_path, &bridge)
	}
	loaded: Session
	session_open(t, &loaded, &db, &records, scripts_dir)
	defer session_close(&loaded)
	load_and_check(t, &loaded, &db, save_path, &bridge)
}

@(test)
test_synthetic_ci_full_pipeline :: proc(t: ^testing.T) {
	again := synth_files()
	for file, i in synth_files() {testing.expectf(t, slice.equal(file.data, again[i].data), "%s differs between builds", file.path)}

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	track.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array
	{
		context.allocator = mem.tracking_allocator(&track)
		run_pipeline(t)
	}
	for _, leak in track.allocation_map {testing.expectf(t, false, "%v leaked %d bytes", leak.location, leak.size)}
	testing.expect_value(t, len(track.bad_free_array), 0)
}
