package unit_tests

// Requirement tests for the world of the inklib records: what a plugin says about a worldspace, a cell, a
// placement or the weather is what gamedb answers once the plugin is imported, and mods change it side by side.

import "core:fmt"
import "core:log"
import "core:mem"
import "core:slice"
import "core:strings"
import "core:testing"
import "../../src/formats/esm"
import "../../src/gamedb"
import conv "../../src/installer/converters"

@(private = "file")
Form :: enum u32 {
	Land = 0x801, // worldspace
	Old_Land,
	Lasting, // the worldspace's persistent cell
	Field,
	Coast,
	Room,
	Rock,
	Hero,
	Trap,
	Key,
	Chain, // keyword
	Hour, // global
	Boss, // location ref type
	Guard, // location ref type
	Hold,
	Town,
	Zone,
	Rain,
	Snow,
	Climate,
	Region,
	Plain_Region,
	Dirt,
	Dirt_Set,
	Weeds,
	Look_Day,
	Look_Night,
	River, // water type
	Echo, // acoustic space
	Tune, // music
	Owner,
	Door_Ref,
	Rock_Ref,
	Chest_Ref,
	Hero_Ref,
	Trap_Ref,
	Marker_Ref,
	Field_Land,
	Field_Nav,
	Room_Nav,
	Nav_Index,
}

SLOT_1 :: 1 << 32 // the forms of the second plugin
PLAYER_REF :: 0x14

@(private = "file")
PATCH_DIRT :: 0x0100_0900

@(private = "file")
PATCH_NAV :: 0x0100_0901

@(private = "file")
id_of :: proc(f: Form) -> gamedb.Form_ID {return gamedb.Form_ID(f)}

@(private = "file")
link :: proc(tag: string, forms: ..Form) -> []u8 {return sub(tag, slice.to_bytes(forms))}

@(private = "file")
record :: proc(type: string, form: Form, fields: ..[]u8) -> []u8 {return rec(type, u32(form), edid(fmt.tprintf("Test%v", form)), cat(..fields))}

@(private = "file")
placed :: proc(type: string, form: Form, flags: u32, base: Form, extra: ..[]u8) -> []u8 {return ref(type, u32(form), flags, u32(base), ..extra)}

@(private = "file")
chance :: proc(weather: Form, percent: i32, global: u32 = 0) -> []u8 {return cat(raw(weather), raw(percent), raw(global))}

// land_layers has base texture `ltex` on the south-west quadrant, a slope of 1 for each row, and `painted` at its corner.
@(private = "file")
land_layers :: proc(ltex, painted: u32, height: f32) -> []u8 {
	slope := make([]u8, esm.LAND_GRID * esm.LAND_GRID + 3, context.temp_allocator)
	for y in 1 ..< esm.LAND_GRID {slope[y * esm.LAND_GRID] = 1}
	return cat(sub("VHGT", raw(height), slope), sub("BTXT", raw(ltex), raw(u32(0))),
		sub("ATXT", raw(painted), raw(u32(0))), sub("VTXT", raw(u32(0)), raw(f32(1))))
}

// triangle is a navmesh with one triangle, a portal to `other` and a door.
@(private = "file")
triangle :: proc(other, door: u32) -> []u8 {
	return sub("NVNM", raw([4]u32{12, 0, 0, 0}),
		raw(u32(3)), raw([3][3]f32{{0, 0, 5}, {10, 0, 5}, {0, 10, 5}}),
		raw(u32(1)), raw([8]u16{0, 1, 2, 0, 0xFFFF, 0xFFFF, 1, 0}),
		raw(u32(1)), raw(u32(0)), raw(other), raw(u16(7)),
		raw(u32(1)), raw(u16(0)), raw(u32(0)), raw(door))
}

@(private = "file")
nav_entry :: proc(navmesh, other, door, world: u32, grid: [2]i16) -> []u8 {
	return sub("NVMI", raw(navmesh), raw(u32(0)), raw([4]f32{4, 5, 6, 0}), raw([2]u32{1, other}), raw(u32(0)), raw([3]u32{1, 0, door}),
		{0}, raw([2]u32{0, world}), raw([2]i16{grid.y, grid.x}))
}

@(private = "file")
world_plugin :: proc() -> []u8 {
	fog := raw([8]f32{100, 9000, 50, 4000, 0.5, 0.25, 0.9, 0.8})
	rain := make([]u8, 19, context.temp_allocator)
	copy(rain, []u8{40, 0, 0, 9, 8, 7, 1, 2, 3, 4, 5, esm.WTHR_RAINY, 200, 100, 50, 0, 0, 90, 30})
	colors := make([]u8, 17 * 16, context.temp_allocator)
	for &c, i in colors {c = u8(i)}
	field_refs := cat(
		placed("REFR", .Rock_Ref, gamedb.REFR_NO_RESPAWN, .Rock, sub("XSCL", raw(f32(1.5))), sub("XCNT", raw(i32(4))),
			sub("XESP", raw(Form.Marker_Ref), raw(u32(1))), sub("XLKR", raw(Form.Chain), raw(Form.Marker_Ref)), sub("XLKR", raw(u32(0)), raw(Form.Door_Ref)),
			sub("XPRM", raw([3]f32{64, 32, 16}), raw([4]f32{}), raw(esm.Primitive_Kind.Box))),
		placed("ACHR", .Hero_Ref, gamedb.ACHR_STARTS_DEAD | gamedb.REFR_INITIALLY_DISABLED, .Hero,
			sub("XLCM", raw(u32(esm.LEVEL_MOD_HARD))), link("XEZN", .Zone), sub("XPRD", raw(f32(12.5))),
			sub("XLKR", raw(u32(0)), raw(u32(PLAYER_REF)))),
		placed("PHZD", .Trap_Ref, 0, .Trap))
	return plugin_file({},
		misc(u32(Form.Rock), "TestRock"), record("KEYM", .Key), record("HAZD", .Trap), record("KYWD", .Chain), record("LCRT", .Boss), record("LCRT", .Guard),
		record("WATR", .River), record("ASPC", .Echo), record("MUSC", .Tune), record("IMGS", .Look_Day), record("IMGS", .Look_Night),
		record("GLOB", .Hour, sub("FNAM", {'f'}), sub("FLTV", raw(f32(1)))), record("FACT", .Owner),
		record("NPC_", .Hero, sub("ACBS", raw(u32(esm.ACBS_UNIQUE)), raw([5]u32{}))),
		record("LCTN", .Hold, sub("CNAM", raw(u32(0x00FF8040)))),
		record("LCTN", .Town, sub("FULL", zstr("Town")), link("PNAM", .Hold),
			link("LCSR", .Boss, .Hero_Ref, .Field, .Field, .Guard, .Rock_Ref, .Field, .Field)),
		record("ECZN", .Zone, sub("DATA", raw(u32(0)), raw(Form.Town), {0, 5, 2, 30})),
		record("WTHR", .Rain, sub("DATA", rain), sub("FNAM", fog), sub("NAM0", colors), link("IMSP", .Look_Day, .Look_Day, .Look_Day, .Look_Night)),
		record("WTHR", .Snow, sub("IMSP", raw([4]Form{Form(0), .Look_Day, Form(0), .Look_Night}))),
		record("CLMT", .Climate, sub("WLST", chance(.Rain, 70), chance(.Snow, 30, u32(Form.Hour)))),
		record("REGN", .Region, link("WNAM", .Land), sub("RDAT", raw(u32(esm.REGN_WEATHER)), {1, 60, 0, 0}), sub("RDWT", chance(.Snow, 100))),
		record("REGN", .Plain_Region, link("WNAM", .Land)),
		record("LTEX", .Dirt, link("TNAM", .Dirt_Set), link("GNAM", .Weeds)),
		record("TXST", .Dirt_Set, sub("TX00", zstr("land\\dirt.dds"))),
		record("GRAS", .Weeds, sub("MODL", zstr("plants\\weeds.nif")), sub("DATA", {33, 0, 0, 0})),
		record("NAVI", .Nav_Index,
			nav_entry(u32(Form.Field_Nav), u32(Form.Room_Nav), u32(Form.Door_Ref), u32(Form.Land), {3, -2})),
		record("WRLD", .Old_Land, link("CNAM", .Climate)),
		record("WRLD", .Land, link("WNAM", .Old_Land), sub("PNAM", raw(u16(esm.WRLD_USE_PARENT_CLIMATE))), link("XLCN", .Hold), link("ZNAM", .Tune),
			sub("DNAM", raw([2]f32{-27000, -14000}))),
		grup(esm.GRUP_WORLD_CHILDREN, u32(Form.Land),
			record("CELL", .Lasting, sub("DATA", {0, 0}), sub("XCLC", raw([3]i32{0, 0, 0}))),
			cell_children(u32(Form.Lasting), placed("REFR", .Marker_Ref, 0x400, .Rock), nil),
			record("CELL", .Field, sub("DATA", {0, 0}), sub("XCLC", raw([3]i32{3, -2, 0})), sub("XCLW", raw(esm.WATER_NONE)), link("XCWT", .River),
				link("XLCN", .Town), link("XEZN", .Zone), link("XOWN", .Owner), link("XCMO", .Tune), link("XCLR", .Region, .Plain_Region)),
			cell_children(u32(Form.Field), nil, cat(field_refs,
				compressed("LAND", u32(Form.Field_Land), land_layers(u32(Form.Dirt), u32(Form.Dirt), 20)),
				rec("NAVM", u32(Form.Field_Nav), triangle(u32(Form.Room_Nav), u32(Form.Door_Ref))))),
			record("CELL", .Coast, sub("DATA", {0, 0}), sub("XCLC", raw([3]i32{0, 0, 0})), sub("XCLW", raw(f32(150))))),
		record("CELL", .Room, sub("FULL", zstr("The Room")), sub("DATA", raw(u16(esm.CELL_INTERIOR | esm.CELL_PUBLIC))), link("XCAS", .Echo)),
		cell_children(u32(Form.Room),
			placed("REFR", .Door_Ref, 0x400, .Rock, sub("XTEL", raw(Form.Rock_Ref), raw([6]f32{7, 8, 9, 0, 0, 2}), raw(u32(1)))),
			cat(placed("REFR", .Chest_Ref, 0, .Rock, sub("XLOC", {50, 0, 0, 0}, raw(Form.Key), raw([3]u32{4, 0, 0})), link("XOWN", .Owner),
					sub("XAPR", raw(Form.Marker_Ref), raw(f32(0))), sub("XAPR", raw(Form.Door_Ref), raw(f32(1)))),
				rec("NAVM", u32(Form.Room_Nav), triangle(u32(Form.Field_Nav), u32(Form.Door_Ref))))))
}

// open_world opens every record of the imported `plugins` and of the authored mods.
@(private = "file")
open_world :: proc(t: ^testing.T, fx: Import_Fixture, plugins: ..string, loc := #caller_location) -> conv.Loaded_Records {
	order := make(map[string]u32, context.temp_allocator)
	for p, i in plugins {order[p] = u32(i)}
	records, opened := conv.open_full_records({fx.out, authored_dir(fx)}, order)
	testing.expect(t, opened, "open the records", loc = loc)
	return records
}

// load_world loads them into an empty DB.
@(private = "file")
load_world :: proc(t: ^testing.T, fx: Import_Fixture, plugins: ..string, loc := #caller_location) -> (db: gamedb.DB) {
	records := open_world(t, fx, ..plugins, loc = loc)
	defer conv.close_records(&records) // the DB keeps no view of them
	gamedb.load_boot_records(&db, records.state, records.forms)
	gamedb.load_world_cells(&db, records.state, records.forms, fx.out)
	return
}

@(private = "file")
start_world :: proc(t: ^testing.T, name: string) -> (fx: Import_Fixture) {
	fx = start_import(t, name)
	put_file(t, fx, "World.esm", world_plugin())
	run_import(t, fx, "World.esm")
	return
}

@(private = "file")
expect_forms :: proc(t: ^testing.T, got: []gamedb.Form_ID, want: ..Form, loc := #caller_location) {
	same := len(got) == len(want)
	for f, i in want {same = same && got[i] == id_of(f)}
	testing.expectf(t, same, "got %x, want %v", got, want, loc = loc)
}

@(private = "file")
ref_ids :: proc(refs: [dynamic]gamedb.Ref) -> []gamedb.Form_ID {
	out := make([]gamedb.Form_ID, len(refs), context.temp_allocator)
	for r, i in refs {out[i] = r.form_id}
	slice.sort(out)
	return out
}

@(test)
test_records_world_and_cells_keep_what_the_plugin_says :: proc(t: ^testing.T) {
	fx := start_world(t, "world_cells")
	defer finish_import(&fx)
	db := load_world(t, fx, "world.esm")
	defer gamedb.destroy(&db)

	land := id_of(.Land)
	testing.expect_value(t, db.worlds[land], "TestLand")
	testing.expect_value(t, db.world_by_edid["testland"], land)
	testing.expect_value(t, db.world_water[land], -14000)
	testing.expect_value(t, db.world_location[land], id_of(.Hold))
	testing.expect_value(t, db.world_music[land], id_of(.Tune))
	testing.expect_value(t, gamedb.world_climate(&db, land), id_of(.Climate))
	testing.expect_value(t, db.world_persist[land], id_of(.Lasting))
	testing.expect_value(t, len(db.world_cells[land]), 3)

	field := db.cells[id_of(.Field)]
	testing.expect(t, !field.interior && field.has_grid && field.gx == 3 && field.gy == -2, "grid")
	testing.expect_value(t, field.world_form_id, land)
	testing.expect_value(t, field.water_height, -14000) // the worldspace's
	testing.expect_value(t, field.water_type, id_of(.River))
	testing.expect_value(t, field.location, id_of(.Town))
	testing.expect_value(t, field.zone, id_of(.Zone))
	testing.expect_value(t, field.music, id_of(.Tune))
	testing.expect_value(t, db.owners[id_of(.Field)], id_of(.Owner))
	expect_forms(t, gamedb.cell_regions(&db, id_of(.Field)), .Region, .Plain_Region)
	testing.expect_value(t, db.cells[id_of(.Coast)].water_height, 150)

	// The persistent cell says 0,0 as well: the square is the ordinary cell's.
	testing.expect_value(t, db.cell_at_grid[{land, 0, 0}], id_of(.Coast))
	testing.expect_value(t, db.cell_at_grid[{land, 3, -2}], id_of(.Field))

	room := db.cells[id_of(.Room)]
	testing.expect(t, room.interior && room.public && !room.has_grid && room.world_form_id == 0, "interior")
	testing.expect_value(t, room.water_height, esm.WATER_NONE)
	testing.expect_value(t, room.acoustic, id_of(.Echo))
	testing.expect_value(t, db.cell_by_edid["testroom"], id_of(.Room))
	testing.expect_value(t, db.names[id_of(.Room)], "The Room")
}

@(test)
test_records_placements_keep_what_the_plugin_says :: proc(t: ^testing.T) {
	fx := start_world(t, "world_refs")
	defer finish_import(&fx)
	db := load_world(t, fx, "world.esm")
	defer gamedb.destroy(&db)

	expect_forms(t, ref_ids(db.cell_refs[id_of(.Field)]), .Rock_Ref)
	expect_forms(t, ref_ids(db.actor_refs[id_of(.Field)]), .Hero_Ref)
	expect_forms(t, db.placed_hazards[:], .Trap_Ref)

	rock := db.ref_by_id[id_of(.Rock_Ref)]
	testing.expect_value(t, rock.base, id_of(.Rock))
	testing.expect_value(t, rock.cell_form_id, id_of(.Field))
	testing.expect_value(t, rock.pos, [3]f32{1, 2, 3})
	testing.expect_value(t, rock.scale, 1.5)
	testing.expect_value(t, rock.count, 4)
	testing.expect(t, rock.no_respawn && !rock.persistent && !rock.disabled && !rock.has_tp, "flags")
	testing.expect(t, rock.enable_parent == id_of(.Marker_Ref) && rock.enable_opposite, "enable parent")
	testing.expect(t, db.enable_parents[id_of(.Marker_Ref)], "the parent knows it is one")
	links := db.linked_refs[id_of(.Rock_Ref)]
	testing.expect(t, slice.equal(links, []gamedb.Linked_Ref{{id_of(.Chain), id_of(.Marker_Ref)}, {0, id_of(.Door_Ref)}}), "linked refs")
	expect_forms(t, db.linked_children[id_of(.Door_Ref)][:], .Rock_Ref) // the default link only
	testing.expect_value(t, db.triggers[id_of(.Rock_Ref)], esm.Primitive{{64, 32, 16}, .Box})

	hero := db.ref_by_id[id_of(.Hero_Ref)]
	testing.expect(t, hero.starts_dead && hero.disabled, "a disabled corpse")
	testing.expect_value(t, db.level_mods[id_of(.Hero_Ref)], esm.LEVEL_MOD_HARD)
	testing.expect_value(t, db.ref_zones[id_of(.Hero_Ref)], id_of(.Zone))
	testing.expect_value(t, db.patrol_idles[id_of(.Hero_Ref)], 12.5)
	testing.expect_value(t, db.unique_refs[id_of(.Hero)], id_of(.Hero_Ref))
	testing.expect_value(t, db.linked_refs[id_of(.Hero_Ref)][0].ref, PLAYER_REF) // it has no record

	door := db.ref_by_id[id_of(.Door_Ref)]
	testing.expect(t, door.has_tp && door.persistent, "a persistent door")
	testing.expect_value(t, door.teleport, esm.Teleport{id_of(.Rock_Ref), {7, 8, 9}, {0, 0, 2}})
	testing.expect_value(t, db.locks[id_of(.Chest_Ref)], esm.Lock_Data{level = 50, flags = 4, key = id_of(.Key)})
	testing.expect_value(t, db.owners[id_of(.Chest_Ref)], id_of(.Owner))
	expect_forms(t, db.activate_parents[id_of(.Chest_Ref)], .Marker_Ref, .Door_Ref)
	expect_forms(t, db.persistent_refs, .Door_Ref, .Marker_Ref)
	testing.expect_value(t, len(db.search_by_base[id_of(.Rock)]), 2)
}

@(test)
test_records_places_and_weather_keep_what_the_plugin_says :: proc(t: ^testing.T) {
	fx := start_world(t, "world_weather")
	defer finish_import(&fx)
	db := load_world(t, fx, "world.esm")
	defer gamedb.destroy(&db)

	hold, town := db.locations[id_of(.Hold)], db.locations[id_of(.Town)]
	testing.expect(t, hold.has_marker_color && hold.marker_color == 0x00FF8040, "marker color")
	testing.expect(t, !town.has_marker_color && town.parent == id_of(.Hold), "parent")
	testing.expect_value(t, db.names[id_of(.Town)], "Town")
	expect_forms(t, db.ref_types[id_of(.Hero_Ref)][:], .Boss)
	expect_forms(t, db.ref_types[id_of(.Rock_Ref)][:], .Guard)
	expect_forms(t, db.search_by_type[id_of(.Boss)][:], .Hero_Ref)
	testing.expect_value(t, db.zones[id_of(.Zone)], gamedb.Zone{id_of(.Town), 5, 30, 2})

	rain := db.weathers[id_of(.Rain)]
	testing.expect_value(t, rain.info, esm.Weather_Info {
		wind_speed = 40, trans_delta = 9, sun_glare = 8, sun_damage = 7,
		precip_begin_fade_in = 1, precip_end_fade_out = 2, thunder_begin_fade_in = 3, thunder_end_fade_out = 4, thunder_frequency = 5,
		flags = esm.WTHR_RAINY, lightning_color = {200, 100, 50}, wind_direction = 90, wind_direction_range = 30,
	})
	testing.expect(t, rain.has_fog, "fog")
	testing.expect_value(t, rain.fog, esm.Weather_Fog{100, 9000, 50, 4000, 0.5, 0.25, 0.9, 0.8})
	testing.expect_value(t, rain.color_rows, 17)
	testing.expect_value(t, rain.colors[4][1], [4]u8{68, 69, 70, 71})
	testing.expect_value(t, rain.colors[16][3], [4]u8{12, 13, 14, 15}) // 268 and on, as bytes
	expect_forms(t, rain.imagespaces[:], .Look_Day, .Look_Day, .Look_Day, .Look_Night)
	snow := db.weathers[id_of(.Snow)]
	testing.expect(t, !snow.has_fog && snow.color_rows == 0, "unset fog and colors")
	expect_forms(t, snow.imagespaces[:], Form(0), .Look_Day, Form(0), .Look_Night) // each keeps its time of day

	climate := gamedb.climate_weathers(&db, id_of(.Climate))
	testing.expect(t, slice.equal(climate, []gamedb.Weather_Chance{{id_of(.Rain), 70, 0}, {id_of(.Snow), 30, id_of(.Hour)}}), "climate")
	region, has_weather := gamedb.region_weather(&db, id_of(.Region))
	testing.expect(t, has_weather && region.override && region.priority == 60, "region weather")
	testing.expect(t, slice.equal(region.weathers, []gamedb.Weather_Chance{{id_of(.Snow), 100, 0}}), "region chances")
	_, has_weather = gamedb.region_weather(&db, id_of(.Plain_Region))
	testing.expect(t, !has_weather, "a region with no weather block")

	testing.expect_value(t, db.ltex_txst[id_of(.Dirt)], id_of(.Dirt_Set))
	testing.expect_value(t, db.ltex_grass[id_of(.Dirt)], id_of(.Weeds))
	testing.expect_value(t, db.txst_diffuse[id_of(.Dirt_Set)], "land\\dirt.dds")
	testing.expect_value(t, db.grasses[id_of(.Weeds)], gamedb.Grass{"plants\\weeds.nif", 33})
}

@(test)
test_records_geometry_names_the_forms_of_its_plugin :: proc(t: ^testing.T) {
	fx := start_world(t, "world_geometry")
	defer finish_import(&fx)
	field, room := id_of(.Field), id_of(.Room)
	{
		db := load_world(t, fx, "world.esm")
		defer gamedb.destroy(&db)
		heights := db.cell_heights[field]
		testing.expect_value(t, len(heights), esm.LAND_GRID * esm.LAND_GRID)
		testing.expect(t, heights[0] == 20 && heights[len(heights) - 1] == 52, "heights")
		testing.expect_value(t, db.cell_base_tex[field], [4]gamedb.Form_ID{0 = id_of(.Dirt)})

		meshes := gamedb.navmeshes_in(&db, field)
		testing.expect_value(t, len(meshes), 1)
		testing.expect_value(t, meshes[0].form, id_of(.Field_Nav))
		testing.expect(t, len(meshes[0].verts) == 3 && len(meshes[0].tris) == 1, "one triangle")
		testing.expect_value(t, meshes[0].edge_links[0], esm.Nav_Edge_Link{id_of(.Room_Nav), 7, .Portal})
		testing.expect_value(t, meshes[0].door_links[0].door, id_of(.Door_Ref))
		testing.expect_value(t, db.navmesh_cell[id_of(.Room_Nav)], room)

		entry := db.nav_index[id_of(.Field_Nav)]
		testing.expect(t, entry.world == id_of(.Land) && entry.grid == {3, -2}, "the index has the grid square")
		expect_forms(t, entry.edge_links, .Room_Nav)
		expect_forms(t, entry.door_links, .Door_Ref)
	}

	// The same high byte means other plugins in the second plugin's blobs.
	put_file(t, fx, "Patch.esp", plugin_file({"World.esm"},
		rec("LTEX", PATCH_DIRT, edid("Sand")),
		grup(esm.GRUP_WORLD_CHILDREN, u32(Form.Land), cell_children(u32(Form.Field), nil, cat(
			rec("LAND", u32(Form.Field_Land), land_layers(u32(Form.Dirt), PATCH_DIRT, 90)),
			rec("NAVM", PATCH_NAV, triangle(u32(Form.Field_Nav), u32(Form.Door_Ref))))))))
	run_import(t, fx, "World.esm", "Patch.esp")
	db := load_world(t, fx, "world.esm", "patch.esp")
	defer gamedb.destroy(&db)
	testing.expect_value(t, db.cell_heights[field][0], 90)
	testing.expect_value(t, db.cell_base_tex[field][0], id_of(.Dirt))
	testing.expect_value(t, db.cell_dominant[field][0], SLOT_1 | 0x900)
	testing.expect_value(t, db.cell_dominant[field][1], id_of(.Dirt))
	testing.expect_value(t, len(gamedb.navmeshes_in(&db, field)), 2)
	added, found := gamedb.navmesh_of(&db, SLOT_1 | 0x901)
	testing.expect(t, found && added.edge_links[0].navmesh == id_of(.Field_Nav), "the added navmesh links to its master's")
}

@(private = "file")
AUTHORED :: `{"masters": ["world"], "records": [
	{"verb": "define", "kind": "placement", "id": "camp/stone", "cell": "world/testfield", "base": "world/testrock", "ref_kind": "refr",
		"pos": {"x": 10, "y": 20, "z": 30}, "linked_refs": [{"ref": "camp/post"}]},
	{"verb": "patch", "kind": "placement", "id": "ROCK_REF", "disabled": true, "pos": {"x": 5, "y": 6, "z": 7}},
	{"verb": "define", "kind": "cell", "id": "camp/tent", "editor_id": "CampTent", "name": "Tent", "interior": true, "location": "world/testtown"},
	{"verb": "define", "kind": "placement", "id": "camp/post", "cell": "camp/tent", "base": "world/testrock", "ref_kind": "refr", "persistent": true,
		"pos": {"x": 0, "y": 0, "z": 1}, "teleport_dest": "camp/stone"}
]}`

@(private = "file")
put_camp :: proc(t: ^testing.T, fx: Import_Fixture) {
	text, _ := strings.replace(AUTHORED, "ROCK_REF", fmt.tprintf("world/%06x", u32(Form.Rock_Ref)), 1, context.temp_allocator)
	put_authored(t, fx, "camp", text)
}

@(test)
test_records_mods_change_one_world :: proc(t: ^testing.T) {
	fx := start_world(t, "world_mods")
	defer finish_import(&fx)
	put_camp(t, fx)
	db := load_world(t, fx, "world.esm")
	defer gamedb.destroy(&db)

	tent, named := db.cell_by_edid["camptent"]
	testing.expect(t, named && db.cells[tent].interior, "a cell with no plugin behind it")
	testing.expect_value(t, db.names[tent], "Tent")
	testing.expect_value(t, db.cells[tent].location, id_of(.Town))
	testing.expect_value(t, db.cells[tent].water_height, esm.WATER_NONE)
	testing.expect_value(t, len(db.cell_refs[tent]), 1)

	field := db.cell_refs[id_of(.Field)]
	testing.expect_value(t, len(field), 2)
	stone: gamedb.Ref
	for r in field {if r.form_id != id_of(.Rock_Ref) {stone = r}}
	testing.expect_value(t, stone.pos, [3]f32{10, 20, 30})
	testing.expect_value(t, stone.scale, 1)
	testing.expect_value(t, stone.count, 1)
	post := db.cell_refs[tent][0]
	testing.expect(t, post.has_tp && post.teleport.door == stone.form_id, "a door to the other cell")
	testing.expect(t, slice.contains(db.persistent_refs, post.form_id), "an alias search finds it")
	testing.expect_value(t, db.linked_refs[stone.form_id][0].ref, post.form_id)

	rock := db.ref_by_id[id_of(.Rock_Ref)]
	testing.expect(t, rock.disabled && rock.pos == {5, 6, 7}, "the patch wins")
	testing.expect(t, rock.scale == 1.5 && rock.enable_opposite, "the rest is the plugin's")
}

@(test)
test_records_world_loads_again_without_leaks :: proc(t: ^testing.T) {
	fx := start_world(t, "world_leaks")
	defer finish_import(&fx)
	put_camp(t, fx)
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		records := open_world(t, fx, "world.esm")
		defer conv.close_records(&records)
		db: gamedb.DB
		defer gamedb.destroy(&db)
		gamedb.load_boot_records(&db, records.state, records.forms)
		gamedb.load_world_cells(&db, records.state, records.forms, fx.out)
		cells, refs, meshes := len(db.cells), len(db.ref_by_id), len(db.navmesh_cell)
		gamedb.load_world_cells(&db, records.state, records.forms, fx.out)
		testing.expect(t, len(db.cells) == cells && len(db.ref_by_id) == refs && len(db.navmesh_cell) == meshes, "the second load replaces the first")
		testing.expect_value(t, len(db.cell_refs[id_of(.Field)]), 2)
	}
	for _, leak in track.allocation_map {log.errorf("leaked %d bytes at %v", leak.size, leak.location)}
	testing.expect_value(t, len(track.allocation_map), 0)
	testing.expect_value(t, len(track.bad_free_array), 0)
}
