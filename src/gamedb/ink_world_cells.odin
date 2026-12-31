package gamedb

// Loads the worldspaces, cells, placements, locations, weather and terrain of the merged inklib records, in
// place of what the plugins' walk indexed. The geometry of a cell is in blobs: LAND and NAVM subrecords as a
// plugin stores them.

import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "../formats/esm"
import ink "../inklib/bindings"

// Files of a mod's blob folder (BLOB_DIR/<mod>).
BLOB_DIR :: "blobs"
BLOB_PLUGINS :: "plugins.txt" // plugin file names, one per line: the high byte of a form id in a blob is a line; the last is the mod's own
BLOB_NAV_INDEX :: "index.navi"

@(private = "file", rodata)
LOADERS := [?]Kind_Loader {
	{"worldspace", .Unknown, {}, load_worldspace},
	{"cell", .Cell_, {.Name}, load_cell},
	{"placement", .Unknown, {.Name}, load_placement},
	{"location", .Location, {.Name, .Keywords}, load_location},
	{"encounter_zone", .Unknown, {}, load_encounter_zone},
	{"weather", .Weather, {}, load_weather},
	{"climate", .Unknown, {}, load_climate},
	{"region", .Unknown, {}, load_region},
	{"land_texture", .Unknown, {}, load_land_texture},
	{"texture_set", .Unknown, {}, load_texture_set},
	{"grass", .Unknown, {}, load_grass},
}

// load_world_cells fills the DB from `state` (load_records). `blobs_root` is the records folder that the blob
// paths start from; without it no cell has terrain or navmeshes. Call it after the actors, the leveled lists
// and the quests are loaded: the search indexes read them.
load_world_cells :: proc(db: ^DB, state: ^ink.State, forms: map[string]string, blobs_root := "") {
	load_records(db, state, forms, fill_world_cells, blobs_root = blobs_root)
}

@(private = "file")
fill_world_cells :: proc(l: ^Links) {
	drop_world_cells(l.db)
	open_blobs(l)
	load_kinds(l, LOADERS[:])
	index_grid(l.db)
	add_player_ref(l.db)
	index_alias_targets(l.db)
}

// ── worldspaces and cells ────────────────────────────────────────────────────

@(private = "file")
load_worldspace :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	db := l.db
	edid := ink.as_text(ink.get(r, "editor_id"))
	put(db, &db.worlds, form, strings.clone(edid, db.allocator))
	put_first_edid(db, &db.world_by_edid, form, edid)
	if h, ok := ink.number(ink.get(r, "water_height")); ok {db.world_water[form] = h}
	set_link(l, &db.world_location, form, r, "location", "location")
	set_link(l, &db.world_music, form, r, "music")
	climate := World_Climate{climate = link_of(l, r, "climate", "climate"), parent = link_of(l, r, "parent_world", "worldspace")}
	climate.parent_climate = climate.parent != 0 && bool_of(r, "parent_climate")
	db.world_climates[form] = climate
}

@(private = "file")
load_cell :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	db := l.db
	cell := Cell {
		form_id       = form,
		editor_id     = own_text(l, r, "editor_id"),
		interior      = bool_of(r, "interior"),
		public        = bool_of(r, "public"),
		world_form_id = link_of(l, r, "worldspace", "worldspace"),
		has_grid      = bool_of(r, "has_grid"),
		gx            = int_of(r, "gx", i32),
		gy            = int_of(r, "gy", i32),
		water_height  = number_of(r, "water_height", esm.WATER_NONE),
		water_type    = link_of(l, r, "water_type"),
		location      = link_of(l, r, "location", "location"),
		zone          = link_of(l, r, "zone", "encounter_zone"),
		acoustic      = link_of(l, r, "acoustic"),
		music         = link_of(l, r, "music"),
	}
	put(db, &db.cells, form, cell)
	put_first_edid(db, &db.cell_by_edid, form, cell.editor_id)
	set_link(l, &db.owners, form, r, "owner")
	if regions := link_list(l, ink.get(r, "regions"), "region"); regions != nil {put(db, &db.cell_regions, form, regions)}
	if cell.world_form_id != 0 {append_to(db, &db.world_cells, cell.world_form_id, form)}

	if l.blobs_root == "" {return}
	if fl, fm, ok := read_blob(l, ink.as_text(ink.get(r, "land_blob"))); ok {put_land(db, form, fl, fm)}
	for v in ink.items(ink.get(r, "navm_blobs")) {
		path := ink.as_text(v)
		if fl, fm, ok := read_blob(l, path); ok {add_navmesh(db, blob_form(path, fm), form, fl, fm)}
	}
}

// index_grid finds the cell of each grid square. A worldspace's persistent cell also says 0,0: it gives way.
@(private = "file")
index_grid :: proc(db: ^DB) {
	for world, cells in db.world_cells {
		persistent := db.world_persist[world]
		for id in cells {
			c := db.cells[id]
			if !c.has_grid {continue}
			key := Grid_Key{world, c.gx, c.gy}
			if id != persistent || key not_in db.cell_at_grid {db.cell_at_grid[key] = id}
		}
	}
}

// ── placements ───────────────────────────────────────────────────────────────

@(private = "file")
load_placement :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	db := l.db
	cell, known := db.cells[link_of(l, r, "cell", "cell")]
	if !known {return}
	ref := Ref {
		form_id         = form,
		cell_form_id    = cell.form_id,
		base            = link_of(l, r, "base"),
		pos             = vec3_of(r, "pos"),
		rot             = vec3_of(r, "rot"),
		scale           = number_of(r, "scale", 1),
		count           = int_of(r, "count", i32, 1),
		teleport        = {link_of(l, r, "teleport_dest", "placement"), vec3_of(r, "teleport_pos"), vec3_of(r, "teleport_rot")},
		has_tp          = ink.get(r, "teleport_dest") != nil,
		disabled        = bool_of(r, "disabled"),
		persistent      = bool_of(r, "persistent"),
		no_respawn      = bool_of(r, "no_respawn"),
		starts_dead     = bool_of(r, "starts_dead"),
		enable_parent   = link_of(l, r, "enable_parent", "placement"),
		enable_opposite = bool_of(r, "enable_opposite"),
	}
	switch ink.as_text(ink.get(r, "ref_kind")) {
	case "achr": append_to(db, &db.actor_refs, cell.form_id, ref)
	case "phzd": append(&db.placed_hazards, form)
	case:        append_to(db, &db.cell_refs, cell.form_id, ref)
	}
	db.ref_by_id[form] = ref
	if ref.enable_parent != 0 {db.enable_parents[ref.enable_parent] = true}
	if world := cell.world_form_id; world != 0 && ref.persistent && world not_in db.world_persist {db.world_persist[world] = cell.form_id}

	set_link(l, &db.ref_zones, form, r, "zone", "encounter_zone")
	set_link(l, &db.owners, form, r, "owner")
	if level := ink.get(r, "level_mod"); level != nil {db.level_mods[form] = u8(ink.as_int(level))}
	if seconds, ok := ink.number(ink.get(r, "patrol_idle")); ok {db.patrol_idles[form] = seconds}
	if parents := link_list(l, ink.get(r, "activate_parents"), "placement"); parents != nil {put(db, &db.activate_parents, form, parents)}
	if links := ink.items(ink.get(r, "linked_refs")); len(links) > 0 {
		put(db, &db.linked_refs, form, read_each(l, links, proc(l: ^Links, v: ^ink.Value) -> Linked_Ref {
			return {link_of(l, v, "keyword", "keyword"), link_of(l, v, "ref", "placement")}
		}))
	}
	if box := ink.get(r, "trigger"); box != nil {
		shape := ink.as_choice(ink.get(box, "shape"), &esm.PRIMITIVE_KIND_NAMES)
		if shape == .Box || shape == .Sphere {
			db.triggers[form] = {{number_of(box, "half_x"), number_of(box, "half_y"), number_of(box, "half_z")}, shape}
		}
	}
	if lock := ink.get(r, "lock"); lock != nil {
		db.locks[form] = {level = int_of(lock, "level", u8), flags = int_of(lock, "flags", u8), key = link_of(l, lock, "key")}
	}
}

// ── locations, zones and weather ─────────────────────────────────────────────

@(private = "file")
load_location :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	put(l.db, &l.db.locations, form, Location {
		parent           = link_of(l, r, "parent_location", "location"),
		crime_faction    = link_of(l, r, "crime_faction", "faction"),
		marker_color     = int_of(r, "marker_color", u32),
		has_marker_color = bool_of(r, "has_marker_color"),
		special_refs     = read_each(l, ink.items(ink.get(r, "special_refs")), proc(l: ^Links, v: ^ink.Value) -> Special_Ref {
			return {link_of(l, v, "ref_type"), link_of(l, v, "ref", "placement")}
		}),
	})
}

@(private = "file")
load_encounter_zone :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	l.db.zones[form] = {link_of(l, r, "location", "location"), int_of(r, "min_level", i32), int_of(r, "max_level", i32), int_of(r, "flags", u8)}
}

@(private = "file")
load_weather :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	w := Weather {
		info    = {
			flags                 = int_of(r, "flags", u8),
			wind_speed            = int_of(r, "wind_speed", u8),
			trans_delta           = int_of(r, "trans_delta", u8),
			sun_glare             = int_of(r, "sun_glare", u8),
			sun_damage            = int_of(r, "sun_damage", u8),
			precip_begin_fade_in  = int_of(r, "precip_begin_fade_in", u8),
			precip_end_fade_out   = int_of(r, "precip_end_fade_out", u8),
			thunder_begin_fade_in = int_of(r, "thunder_begin_fade_in", u8),
			thunder_end_fade_out  = int_of(r, "thunder_end_fade_out", u8),
			thunder_frequency     = int_of(r, "thunder_freq", u8),
			wind_direction        = int_of(r, "wind_dir", u8),
			wind_direction_range  = int_of(r, "wind_dir_range", u8),
		},
		has_fog = bool_of(r, "has_fog"),
		fog     = {
			day_near    = number_of(r, "fog_day_near"),
			day_far     = number_of(r, "fog_day_far"),
			night_near  = number_of(r, "fog_night_near"),
			night_far   = number_of(r, "fog_night_far"),
			day_power   = number_of(r, "fog_day_pow"),
			night_power = number_of(r, "fog_night_pow"),
			day_max     = number_of(r, "fog_day_max"),
			night_max   = number_of(r, "fog_night_max"),
		},
	}
	bytes_of(r, "lightning_color", w.info.lightning_color[:])
	colors := (^[size_of(w.colors)]u8)(&w.colors)
	bytes_of(r, "colors", colors[:])
	w.color_rows = min(len(ink.items(ink.get(r, "colors"))) / size_of(w.colors[0]), esm.WTHR_COLOR_ROWS_MAX)
	for v, i in ink.items(ink.get(r, "imagespaces")) {
		if i < len(w.imagespaces) {w.imagespaces[i] = link(l, v)}
	}
	l.db.weathers[form] = w
}

@(private = "file")
load_climate :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {put(l.db, &l.db.climates, form, chances_of(l, r))}

// load_region: only a region with a priority has a weather block.
@(private = "file")
load_region :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	if ink.get(r, "priority") == nil {return}
	put(l.db, &l.db.region_weathers, form, Region_Weather{bool_of(r, "override"), int_of(r, "priority", u8), chances_of(l, r)})
}

@(private = "file")
chances_of :: proc(l: ^Links, r: ^ink.Record) -> []Weather_Chance {
	return read_each(l, ink.items(ink.get(r, "weathers")), proc(l: ^Links, v: ^ink.Value) -> Weather_Chance {
		return {link_of(l, v, "weather", "weather"), int_of(v, "chance", i32), link_of(l, v, "global", "global")}
	})
}

// ── landscape ────────────────────────────────────────────────────────────────

@(private = "file")
load_land_texture :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	set_link(l, &l.db.ltex_txst, form, r, "texture_set", "texture_set")
	set_link(l, &l.db.ltex_grass, form, r, "grass", "grass")
}

@(private = "file")
load_texture_set :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	if path := own_text(l, r, "diffuse"); path != "" {put(l.db, &l.db.txst_diffuse, form, path)}
}

@(private = "file")
load_grass :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	if model := own_text(l, r, "model"); model != "" {put(l.db, &l.db.grasses, form, Grass{model, int_of(r, "density", u8)})}
}

// ── blobs ────────────────────────────────────────────────────────────────────

// open_blobs reads each mod's BLOB_PLUGINS, and merges the navmesh indexes in load order.
@(private = "file")
open_blobs :: proc(l: ^Links) {
	if l.blobs_root == "" {return}
	l.blob_maps = make(map[string]esm.Form_Map, context.temp_allocator)
	count: u32
	ink.mod_count(l.state, &count)
	for i in 0 ..< count {
		mod: ^ink.Mod
		if ink.mod_at(l.state, i, &mod) != .Done {continue}
		name := ink.mod_name(mod)
		dir, _ := filepath.join({l.blobs_root, BLOB_DIR, name}, context.temp_allocator)
		plugins, _ := filepath.join({dir, BLOB_PLUGINS}, context.temp_allocator)
		text, err := os.read_entire_file(plugins, context.temp_allocator)
		if err != nil {continue} // a mod with no geometry
		l.blob_maps[name] = blob_map(l.db, string(text))

		index := strings.join({BLOB_DIR, name, BLOB_NAV_INDEX}, "/", context.temp_allocator)
		if !os.exists(blob_file(l, index)) {continue}
		if fl, fm, ok := read_blob(l, index); ok {merge_nav_index(l.db, fl, fm)}
	}
}

@(private = "file")
blob_map :: proc(db: ^DB, plugins: string) -> (fm: esm.Form_Map) {
	names := strings.split_lines(strings.trim_space(plugins), context.temp_allocator)
	for &slot, i in fm.slot { // past the masters, a high byte means the plugin itself
		name := strings.to_lower(names[min(i, len(names) - 1)], context.temp_allocator)
		slot = db.plugin_slots[name] or_else esm.INVALID_SLOT
	}
	return
}

// blob_form is the form of a blob's record: its file name is the form id as the plugin stores it.
@(private = "file")
blob_form :: proc(path: string, fm: ^esm.Form_Map) -> Form_ID {
	raw, _ := strconv.parse_uint(filepath.stem(path), 16)
	return esm.remap_form(fm, u32(raw))
}

@(private = "file")
blob_file :: proc(l: ^Links, path: string) -> string {
	file, _ := filepath.join({l.blobs_root, path}, context.temp_allocator)
	return file
}

// read_blob reads the subrecords in a blob, and the map for the form ids in them. The bytes are temporary.
@(private = "file")
read_blob :: proc(l: ^Links, path: string) -> (fl: []esm.Field, fm: ^esm.Form_Map, ok: bool) {
	if path == "" {return}
	mod, _, _ := strings.partition(strings.trim_prefix(path, BLOB_DIR + "/"), "/")
	fm, ok = &l.blob_maps[mod]
	data, err := os.read_entire_file(blob_file(l, path), context.temp_allocator)
	if !ok || err != nil {
		log.warnf("records: cannot read the blob %q", path)
		return nil, nil, false
	}
	fl, _, ok = esm.fields({data = data}, context.temp_allocator)
	return
}
