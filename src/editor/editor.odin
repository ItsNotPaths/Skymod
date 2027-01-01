package editor

// An editing session: the merged records open read/write, what the game would make of them, and one live
// cell. It has no sim, no scripts and no UI. It imports engine libraries only (build/test.sh checks this).
// An edit changes the active mod alone; apply shows it in `db`, `ws.content` and the live cell.
// (hole editor-shared-layers :tags (arch records world) :sev gap) guard against editor drift (like OpenMW-CS duplicating apps/openmw): bind any future Creation Kit GUI directly to editor.Session, records, and world.render_viewport, and add an end-to-end edit -> save JSON -> boot game Content_DB round-trip test alongside build/test.sh's editor-seam import check.

import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "../collisions"
import "../gamedb"
import ink "../inklib/bindings"
import "../records"
import "../render"
import "../vfs"
import "../world"
import "../worldstate"

Session :: struct {
	recs:      records.Loaded_Records,
	active:    ^ink.Mod, // the mod that takes the edits
	plugins:   []gamedb.Loaded_Plugin, // owned: only the name and the slot of each
	db:        gamedb.DB,
	ws:        worldstate.World_State, // only its content is used
	space:     world.Space, // valid when has_space
	scene:     world.Scene, // valid when has_scene
	has_space: bool,
	has_scene: bool,
	cell:      gamedb.Form_ID, // the live cell; 0 = none
}

// ── open and close ───────────────────────────────────────────────────────────

// open opens the mods of `dirs` (records.open_records) to edit `active_mod`, which it makes when no file
// has that name.
open :: proc(dirs: []string, plugins: []gamedb.Loaded_Plugin, active_mod: string) -> (s: Session, ok: bool) {
	on_disk := false
	for dir in dirs {
		path, _ := filepath.join({dir, strings.concatenate({active_mod, ".json"}, context.temp_allocator)}, context.temp_allocator)
		on_disk ||= os.exists(path)
	}
	init(&s, plugins)
	s.recs, ok = records.open_records_editable(dirs, gamedb.plugin_order(&s.db))
	ok = ok && start(&s, active_mod, on_disk)
	if !ok {close(&s)}
	return
}

// open_memory is open for mods that are not files.
open_memory :: proc(mods: []records.Mod_Text, plugins: []gamedb.Loaded_Plugin, active_mod: string) -> (s: Session, ok: bool) {
	given := false
	for mod in mods {given ||= mod.name == active_mod}
	init(&s, plugins)
	s.recs, ok = records.open_memory_editable(mods)
	ok = ok && start(&s, active_mod, given)
	if !ok {close(&s)}
	return
}

close :: proc(s: ^Session) {
	if s.has_scene {world.scene_destroy(&s.scene)}
	if s.has_space {world.space_destroy(&s.space)}
	worldstate.destroy(&s.ws)
	gamedb.destroy(&s.db)
	for p in s.plugins {delete(p.name)}
	delete(s.plugins)
	records.close_records(&s.recs)
	s^ = {}
}

@(private = "file")
init :: proc(s: ^Session, plugins: []gamedb.Loaded_Plugin) {
	s.plugins = make([]gamedb.Loaded_Plugin, len(plugins))
	for p, i in plugins {s.plugins[i] = {name = strings.clone(p.name), self_slot = p.self_slot}}
	s.db = gamedb.open_plugins(s.plugins)
	worldstate.init(&s.ws)
}

// start finds or makes the active mod, and loads the records. `exists`: a mod with that name was there to
// load. If it did not load, a new mod in its place would overwrite it at the next save.
@(private = "file")
start :: proc(s: ^Session, active_mod: string, exists: bool) -> bool {
	s.active = find_mod(s.recs.state, active_mod)
	if s.active == nil {
		if exists {
			log.errorf("editor: the mod %s exists but is not loaded", active_mod)
			return false
		}
		r: ink.Result
		if s.active, r = make_mod(s.recs.state, active_mod); r != .Done {
			log.errorf("editor: cannot make the mod %s: %v", active_mod, r)
			return false
		}
	}
	reload(s)
	return true
}

@(private = "file")
find_mod :: proc(state: ^ink.State, name: string) -> ^ink.Mod {
	count: u32
	ink.mod_count(state, &count)
	for i in 0 ..< count {
		mod: ^ink.Mod
		if ink.mod_at(state, i, &mod) == .Done && ink.mod_name(mod) == name {return mod}
	}
	return nil
}

// make_mod adds an empty mod after all the others, with all of them as its masters.
@(private = "file")
make_mod :: proc(state: ^ink.State, name: string) -> (mod: ^ink.Mod, r: ink.Result) {
	count: u32
	ink.mod_count(state, &count)
	masters := make([]string, count, context.temp_allocator)
	for &master, i in masters {
		m: ^ink.Mod
		ink.mod_at(state, u32(i), &m)
		master = ink.mod_name(m)
	}
	if r = ink.new_mod(state, name, &mod); r != .Done {return}
	if r = ink.set_masters(state, mod, raw_data(masters), count); r != .Done {return}
	return mod, ink.merge(state)
}

// ── edits ────────────────────────────────────────────────────────────────────

define :: proc(s: ^Session, kind, id: string) -> ink.Result {return ink.define(s.recs.state, s.active, kind, id)}

delete_record :: proc(s: ^Session, kind, id: string) -> ink.Result {return ink.delete(s.recs.state, s.active, kind, id)}

set :: proc(s: ^Session, kind, id, field, json: string) -> ink.Result {return ink.set(s.recs.state, s.active, kind, id, field, json)}

clear :: proc(s: ^Session, kind, id, field: string) -> ink.Result {return ink.clear(s.recs.state, s.active, kind, id, field)}

// apply merges the edits and loads everything again. When the merge fails, what was loaded stays.
apply :: proc(s: ^Session) -> (res: ink.Result, ok: bool) {
	if res = ink.merge(s.recs.state); res != .Done {return res, false}
	reload(s)
	if s.cell != 0 {load_cell(s, s.cell)}
	return .Done, true
}

@(private = "file")
reload :: proc(s: ^Session) {
	gamedb.destroy(&s.db)
	s.db = gamedb.open_plugins(s.plugins)
	gamedb.load_all_records(&s.db, s.recs.state, s.recs.forms, s.recs.blobs_roots)
	s.ws.content.records, s.ws.content.record_forms = s.recs.state, s.recs.forms
	worldstate.reset_content(&s.ws.content)
	worldstate.load_magic(&s.ws, &s.db)
}

write_active_mod :: proc(s: ^Session, allocator := context.allocator) -> (string, ink.Result) {
	return records.write_mod_json(s.recs.state, s.active, allocator)
}

// save_active_mod writes the mod to <path>.tmp, then renames it: a failed write leaves the old file.
save_active_mod :: proc(s: ^Session, path: string) -> bool {
	text, r := write_active_mod(s, context.temp_allocator)
	if r != .Done {
		log.errorf("editor: cannot write the active mod: %v", r)
		return false
	}
	tmp := strings.concatenate({path, ".tmp"}, context.temp_allocator)
	err := os.write_entire_file(tmp, transmute([]u8)text)
	if err == nil {err = os.rename(tmp, path)}
	if err != nil {log.errorf("editor: cannot save %s: %v", path, err)}
	return err == nil
}

// ── the live cell ────────────────────────────────────────────────────────────

// load_cell_space makes `cell` the live cell, with no GPU; nil when there is no such cell. The result is good
// until the next load or apply.
load_cell_space :: proc(s: ^Session, cell: gamedb.Form_ID) -> ^world.Sim_Cell {
	if !enter_cell(s, cell) {return nil}
	return world.add_cell(&s.space, &s.db, cell)
}

// attach_viewport gives the session a scene to draw, with the live cell in it.
attach_viewport :: proc(s: ^Session, r: ^render.Renderer, v: ^vfs.VFS, col: ^collisions.Store = nil) {
	if s.has_scene {world.scene_destroy(&s.scene)}
	s.scene, s.has_scene = world.scene_init(r, v, col), true
	if s.cell != 0 {load_cell(s, s.cell)}
}

// load_cell makes `cell` the live cell, in the scene too when there is one. Returns how many refs it has.
load_cell :: proc(s: ^Session, cell: gamedb.Form_ID) -> int {
	if !enter_cell(s, cell) {return 0}
	if s.has_scene {return world.load_cell(&s.scene, &s.space, &s.db, cell)}
	return len(world.add_cell(&s.space, &s.db, cell).refs)
}

// render_viewport needs attach_viewport first.
render_viewport :: proc(s: ^Session, r: ^render.Renderer, cam: world.Camera, opts: world.Viewport_Options = {}) {
	opts := opts
	if opts.db == nil {opts.db = &s.db}
	world.render_viewport(&s.scene, r, cam, opts)
}

// enter_cell drops the live cell and gets the space ready for `cell`; false when the records have no such cell.
@(private = "file")
enter_cell :: proc(s: ^Session, cell: gamedb.Form_ID) -> bool {
	if !s.has_space {
		world.space_init(&s.space, nil, nil, nil, false) // no physics, and no save over the records
		s.has_space = true
	}
	world.remove_cell(&s.space, s.cell)
	resize(&s.space.loaded, 0) // no script phase takes these
	if s.has_scene {world.unload_chunk(&s.scene, s.cell)}
	s.cell = 0
	found := gamedb.cell_by_formid(&s.db, cell) or_return
	world.index_persistent(&s.space, &s.db, found.world_form_id)
	s.cell = cell
	return true
}
