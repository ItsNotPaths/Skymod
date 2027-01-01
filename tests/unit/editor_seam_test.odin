package unit_tests

// Requirement tests for the editor seam: a Creation Kit opens the records to read and write, sees each edit
// in the DB, the definitions and a live cell, saves its mod, and flies the same camera as the game. None of
// it needs the Game shell.

import "core:fmt"
import "core:log"
import "core:math"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "../../src/editor"
import "../../src/formid"
import "../../src/gamedb"
import ink "../../src/inklib/bindings"
import "../../src/records"
import "../../src/world"
import "../../src/worldstate"

@(private = "file")
BASE :: `{"masters": [], "records": [
	{"verb": "define", "kind": "magic_effect", "id": "burn", "name": "Burn", "resist_value": "FireResist",
	 "stat_mods": [{"stat": "Health", "detrimental": true}]},
	{"verb": "define", "kind": "spell", "id": "bolt", "name": "Bolt", "cost": 20, "shape": {"form": "projectile", "speed": 100},
	 "tags": ["tier.novice"], "effects": [{"effect": "burn", "magnitude": 5}]},
	{"verb": "define", "kind": "spell", "id": "dud", "name": "Dud", "cost": 1},
	{"verb": "define", "kind": "other_form", "id": "rock", "record_type": "STAT", "model": "rocks\\rock.nif"},
	{"verb": "define", "kind": "cell", "id": "room", "editor_id": "Room", "interior": true},
	{"verb": "define", "kind": "placement", "id": "room/rock", "cell": "room", "base": "rock", "pos": {"x": 1, "y": 2, "z": 3}},
	{"verb": "define", "kind": "worldspace", "id": "land", "editor_id": "Land"},
	{"verb": "define", "kind": "cell", "id": "lasting", "worldspace": "land"},
	{"verb": "define", "kind": "cell", "id": "field", "worldspace": "land", "has_grid": true, "gx": 1, "gy": 0},
	{"verb": "define", "kind": "placement", "id": "land/gate", "cell": "lasting", "base": "rock", "persistent": true, "pos": {"x": 5000, "y": 10, "z": 0}}
]}`

@(private = "file")
PATCH :: "my_patch"

@(private = "file")
open_base :: proc(t: ^testing.T, patch := "", loc := #caller_location) -> editor.Session {
	mods := []records.Mod_Text{{"base", BASE}, {PATCH, patch}}
	s, ok := editor.open_memory(mods if patch != "" else mods[:1], {{name = "Base.esm", self_slot = 0}}, PATCH)
	testing.expect(t, ok, "open the session", loc = loc)
	return s
}

@(private = "file")
done :: proc(t: ^testing.T, r: ink.Result, loc := #caller_location) {testing.expect_value(t, r, ink.Result.Done, loc)}

@(private = "file")
apply :: proc(t: ^testing.T, s: ^editor.Session, loc := #caller_location) {
	r, ok := editor.apply(s)
	testing.expectf(t, ok, "apply: %v", r, loc = loc)
}

// edit_magic adds the spell "chill" with its effect, makes "bolt" dearer and nameless, and deletes "dud".
@(private = "file")
edit_magic :: proc(t: ^testing.T, s: ^editor.Session, loc := #caller_location) {
	done(t, editor.define(s, "magic_effect", "frost"), loc)
	done(t, editor.set(s, "magic_effect", "frost", "resist_value", `"FrostResist"`), loc)
	done(t, editor.define(s, "effect_behavior", "frost_lua"), loc)
	done(t, editor.set(s, "effect_behavior", "frost_lua", "magic_effect", `"frost"`), loc)
	done(t, editor.set(s, "effect_behavior", "frost_lua", "behavior", `"test/frost"`), loc)
	done(t, editor.define(s, "spell", "chill"), loc)
	done(t, editor.set(s, "spell", "chill", "name", `"Chill"`), loc)
	done(t, editor.set(s, "spell", "chill", "effects", `[{"effect": "frost", "magnitude": 7, "duration": 2}]`), loc)
	done(t, editor.set(s, "spell", "bolt", "cost", "35"), loc)
	done(t, editor.clear(s, "spell", "bolt", "name"), loc)
	done(t, editor.delete_record(s, "spell", "dud"), loc)
}

// spell_at is a spell as the definitions and as the DB hold it.
@(private = "file")
spell_at :: proc(db: ^gamedb.DB, ws: ^worldstate.World_State, id: string) -> (def: worldstate.Spell_Def, record: gamedb.Spell, both: bool) {
	form := formid.lua_form("spell", id)
	defined, recorded: bool
	def, defined = ws.content.spell_defs[form]
	record, recorded = gamedb.spell_of(db, form)
	return def, record, defined && recorded
}

@(private = "file")
expect_edited :: proc(t: ^testing.T, db: ^gamedb.DB, ws: ^worldstate.World_State, loc := #caller_location) {
	frost := formid.lua_form("magic_effect", "frost")
	effect, defined := ws.content.effect_defs[frost]
	testing.expect(t, defined && effect.resist == "FrostResist", "the new effect is defined", loc = loc)
	testing.expect(t, len(effect.behaviors) == 1 && effect.behaviors[0].module == "test/frost", "with its behavior", loc = loc)
	_, recorded := gamedb.magic_effect_of(db, frost)
	testing.expect(t, recorded, "the DB has the new effect", loc = loc)

	chill, _, has_chill := spell_at(db, ws, "chill")
	testing.expect(t, has_chill && len(chill.entries) == 1 && chill.entries[0].effect == frost && chill.entries[0].m == 7, "the new spell applies it", loc = loc)

	bolt, bolt_record, has_bolt := spell_at(db, ws, "bolt")
	testing.expect(t, has_bolt && bolt.cost == 35 && bolt_record.info.cost == 35, "the base spell costs more", loc = loc)
	testing.expect(t, bolt.display == "" && gamedb.name_of(db, formid.lua_form("spell", "bolt")) == "", "its name is cleared", loc = loc)
	testing.expect(t, len(bolt.entries) == 1 && bolt.shape.speed == 100, "its other fields stay", loc = loc)

	dud := formid.lua_form("spell", "dud")
	_, in_db := gamedb.spell_of(db, dud)
	testing.expect(t, dud not_in ws.content.spell_defs && !in_db, "the deleted spell is gone", loc = loc)
}

@(test)
test_editor_seam_edit_and_reload :: proc(t: ^testing.T) {
	s := open_base(t)
	defer editor.close(&s)
	bolt, record, ok := spell_at(&s.db, &s.ws, "bolt")
	testing.expect(t, ok && bolt.cost == 20 && record.info.cost == 20 && bolt.display == "Bolt", "the base spell")
	_, _, has_dud := spell_at(&s.db, &s.ws, "dud")
	testing.expect(t, has_dud, "the spell to delete")

	edit_magic(t, &s)
	_, _, early := spell_at(&s.db, &s.ws, "chill")
	testing.expect(t, !early, "nothing changes before apply")
	apply(t, &s)
	expect_edited(t, &s.db, &s.ws)

	testing.expect(t, editor.set(&s, "spell", "bolt", "cost", `"dear"`) != .Done, "a value of the wrong type is refused")
	apply(t, &s)
	expect_edited(t, &s.db, &s.ws)
}

@(test)
test_editor_seam_roundtrip_write :: proc(t: ^testing.T) {
	s := open_base(t)
	defer editor.close(&s)
	edit_magic(t, &s)
	text, r := editor.write_active_mod(&s)
	defer delete(text)
	done(t, r)
	testing.expect(t, strings.contains(text, `"base"`) && !strings.contains(text, "rocks"), "the mod names its master and holds only its own edits")

	again := open_base(t, text)
	defer editor.close(&again)
	expect_edited(t, &again.db, &again.ws)
	rewritten, _ := editor.write_active_mod(&again, context.temp_allocator)
	testing.expect_value(t, rewritten, text)
}

@(private = "file")
mod_path :: proc(dir, mod: string) -> string {
	path, _ := filepath.join({dir, strings.concatenate({mod, ".json"}, context.temp_allocator)}, context.temp_allocator)
	return path
}

// base_dir makes a records folder with the base mod in it. The caller removes it.
@(private = "file")
base_dir :: proc(t: ^testing.T) -> string {
	dir, err := os.make_directory_temp("", "skymod_editor_seam_*", context.temp_allocator)
	if err != nil {testing.fail_now(t, "make the folder")}
	testing.expect(t, os.write_entire_file(mod_path(dir, "base"), transmute([]u8)string(BASE)) == nil, "write the base")
	return dir
}

@(test)
test_editor_seam_saves_to_a_records_folder :: proc(t: ^testing.T) {
	dir := base_dir(t)
	defer os.remove_all(dir)
	path := mod_path(dir, PATCH)
	{
		s, ok := editor.open({dir}, {}, PATCH)
		defer editor.close(&s)
		testing.expect(t, ok, "open a folder without the mod")
		edit_magic(t, &s)
		testing.expect(t, editor.save_active_mod(&s, path), "save")
	}
	{
		s, ok := editor.open({dir}, {}, PATCH)
		defer editor.close(&s)
		testing.expect(t, ok, "open the saved mod")
		expect_edited(t, &s.db, &s.ws)
	}

	// A mod that is there and does not load must not be replaced by an empty one.
	testing.expect(t, os.write_entire_file(path, transmute([]u8)string("{ broken")) == nil, "break the file")
	opened: bool
	{
		context.logger = log.nil_logger() // the refusal is an error in the log
		s: editor.Session
		s, opened = editor.open({dir}, {}, PATCH)
		editor.close(&s)
	}
	testing.expect(t, !opened, "a broken mod does not open for edits")
}

// edit_room adds the ref "room/rock2" and moves "room/rock".
@(private = "file")
edit_room :: proc(t: ^testing.T, s: ^editor.Session, loc := #caller_location) {
	done(t, editor.define(s, "placement", "room/rock2"), loc)
	done(t, editor.set(s, "placement", "room/rock2", "cell", `"room"`), loc)
	done(t, editor.set(s, "placement", "room/rock2", "base", `"rock"`), loc)
	done(t, editor.set(s, "placement", "room/rock2", "pos", `{"x": 7, "y": 8, "z": 9}`), loc)
	done(t, editor.set(s, "placement", "room/rock", "pos", `{"x": 10, "y": 20, "z": 30}`), loc)
}

@(private = "file")
expect_ref :: proc(t: ^testing.T, s: ^editor.Session, id: string, pos: [3]f32, loc := #caller_location) {
	r, c, ok := world.find_ref(&s.space, formid.lua_form("placement", id))
	testing.expectf(t, ok && c.cell == s.cell, "%s is in the live cell", id, loc = loc)
	if !ok {return}
	testing.expect_value(t, r.pos, pos, loc)
	testing.expect_value(t, [3]f32{r.world[0, 3], r.world[1, 3], r.world[2, 3]}, pos, loc)
}

@(test)
test_editor_seam_live_cell_refresh :: proc(t: ^testing.T) {
	s := open_base(t)
	defer editor.close(&s)
	room := formid.lua_form("cell", "room")
	c := editor.load_cell_space(&s, room)
	testing.expect(t, c != nil && len(c.refs) == 1, "the cell has its ref")
	expect_ref(t, &s, "room/rock", {1, 2, 3})

	edit_room(t, &s)
	apply(t, &s)
	expect_ref(t, &s, "room/rock", {10, 20, 30})
	expect_ref(t, &s, "room/rock2", {7, 8, 9})
	testing.expect_value(t, len(s.space.cells[room].refs), 2)

	done(t, editor.set(&s, "placement", "room/rock", "disabled", "true"))
	apply(t, &s)
	_, _, shown := world.find_ref(&s.space, formid.lua_form("placement", "room/rock"))
	testing.expect(t, !shown, "a disabled ref leaves the cell")
	expect_ref(t, &s, "room/rock2", {7, 8, 9})

	// An outdoor cell also shows the worldspace's persistent refs that stand in it.
	testing.expect_value(t, editor.load_cell(&s, formid.lua_form("cell", "field")), 1)
	testing.expect(t, room not_in s.space.cells, "one cell is live at a time")
	expect_ref(t, &s, "land/gate", {5000, 10, 0})
	done(t, editor.set(&s, "placement", "land/gate", "pos", `{"x": 6000, "y": 10, "z": 0}`))
	apply(t, &s)
	expect_ref(t, &s, "land/gate", {6000, 10, 0})

	done(t, editor.delete_record(&s, "cell", "field"))
	apply(t, &s)
	testing.expect(t, s.cell == 0 && len(s.space.cells) == 0, "a deleted cell is not live")
	testing.expect(t, editor.load_cell_space(&s, formid.lua_form("cell", "field")) == nil, "and does not load")
}

@(private = "file")
expect_world_edited :: proc(t: ^testing.T, db: ^gamedb.DB, loc := #caller_location) {
	room, has_room := gamedb.find_cell(db, "Room")
	testing.expect(t, has_room && room.interior && room.public, "the cell is public, and its other fields stay", loc = loc)
	rock := formid.lua_form("other_form", "rock")
	refs := [?]gamedb.Ref {
		{form_id = formid.lua_form("placement", "room/rock"), cell_form_id = room.form_id, base = rock, pos = {10, 20, 30}, scale = 1, count = 1, disabled = true},
		{form_id = formid.lua_form("placement", "room/rock2"), cell_form_id = room.form_id, base = rock, pos = {7, 8, 9}, rot = {0, 0, 1.5}, scale = 2, count = 1},
	}
	for want in refs {
		got, _ := gamedb.ref_by_formid(db, want.form_id)
		testing.expect_value(t, got, want, loc)
	}
	testing.expect_value(t, len(gamedb.refs_of(db, room.form_id)), len(refs), loc)

	_, has_gate := gamedb.ref_by_formid(db, formid.lua_form("placement", "land/gate"))
	_, has_field := gamedb.cell_by_formid(db, formid.lua_form("cell", "field"))
	testing.expect(t, !has_gate && !has_field, "the deleted ref and cell are gone", loc = loc)
}

@(test)
test_editor_seam_game_boots_the_saved_mod :: proc(t: ^testing.T) {
	dir := base_dir(t)
	defer os.remove_all(dir)
	{
		s, ok := editor.open({dir}, {}, PATCH)
		defer editor.close(&s)
		testing.expect(t, ok, "open the folder to edit")
		edit_magic(t, &s)
		edit_room(t, &s)
		done(t, editor.set(&s, "placement", "room/rock2", "rot", `{"x": 0, "y": 0, "z": 1.5}`))
		done(t, editor.set(&s, "placement", "room/rock2", "scale", "2"))
		done(t, editor.set(&s, "placement", "room/rock", "disabled", "true"))
		done(t, editor.set(&s, "cell", "room", "public", "true"))
		done(t, editor.delete_record(&s, "placement", "land/gate"))
		done(t, editor.delete_record(&s, "cell", "field"))
		apply(t, &s)
		expect_edited(t, &s.db, &s.ws)
		expect_world_edited(t, &s.db)
		testing.expect(t, editor.save_active_mod(&s, mod_path(dir, PATCH)), "save")
	}

	// Mirrors the game's boot (load_gamedb_mods and worldstate.load_magic).
	db := gamedb.open_plugins({})
	defer gamedb.destroy(&db)
	recs, opened := records.open_records({dir}, gamedb.plugin_order(&db))
	defer records.close_records(&recs)
	testing.expect(t, opened, "the game opens the folder")
	gamedb.load_all_records(&db, recs.state, recs.forms, recs.blobs_roots)
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	ws.content.records, ws.content.record_forms = recs.state, recs.forms
	worldstate.load_magic(&ws, &db)

	expect_edited(t, &db, &ws)
	expect_world_edited(t, &db)
}

@(private = "file")
near :: proc(a, b: [3]f32) -> bool {
	d := a - b
	return abs(d.x) < 1e-3 && abs(d.y) < 1e-3 && abs(d.z) < 1e-3
}

@(test)
test_editor_seam_camera :: proc(t: ^testing.T) {
	cam := world.Camera{pos = {10, 20, 30}}
	testing.expect(t, near(world.camera_forward(cam), {1, 0, 0}), "yaw 0 looks along +X")
	testing.expect(t, near(world.camera_forward({yaw = math.PI / 2}), {0, 1, 0}), "yaw turns to +Y")

	world.camera_fly(&cam, {1, 0, 0}, false, 0.5)
	testing.expect(t, near(cam.pos, {10 + world.MOVE_SPEED / 2, 20, 30}), "forward at the move speed")
	world.camera_fly(&cam, {0, 1, 1}, true, 0.5)
	step := world.MOVE_SPEED * world.FAST_MULT / 2
	testing.expect(t, near(cam.pos, {10 + world.MOVE_SPEED / 2, 20 - step, 30 + step}), "right is -Y, up is +Z, and faster")

	world.camera_look(&cam, {100, 1e6})
	testing.expect(t, cam.yaw < 0 && cam.pitch == -world.PITCH_LIMIT, "the mouse turns right, and stops short of straight down")

	// The ray through a point of the screen and the projection of the point it reaches must agree.
	cam = {pos = {10, 20, 30}, yaw = 0.7, pitch = -0.2}
	ASPECT :: f32(16.0 / 9.0)
	for ndc in ([][2]f32{{0, 0}, {0.5, -0.25}, {-0.9, 0.8}}) {
		origin, dir := world.camera_ray(cam, ASPECT, ndc)
		testing.expect_value(t, origin, cam.pos)
		at := origin + dir * 500
		clip := world.camera_view_proj(cam, ASPECT) * [4]f32{at.x, at.y, at.z, 1}
		testing.expect(t, near({clip.x / clip.w, clip.y / clip.w, 0}, {ndc.x, ndc.y, 0}), fmt.tprint("the ray hits", ndc))
		testing.expect(t, clip.w > 0 && clip.z > 0 && clip.z < clip.w, "in front of the camera, between near and far")
	}
}

@(test)
test_editor_seam_no_leaks :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		s := open_base(t)
		edit_magic(t, &s)
		apply(t, &s)
		editor.load_cell_space(&s, formid.lua_form("cell", "room"))
		done(t, editor.set(&s, "placement", "room/rock", "scale", "2"))
		apply(t, &s)
		editor.load_cell(&s, formid.lua_form("cell", "field"))
		text, r := editor.write_active_mod(&s)
		done(t, r)
		delete(text)
		editor.close(&s)
		editor.close(&s) // a closed session holds nothing
	}
	for _, leak in track.allocation_map {log.errorf("leaked %d bytes at %v", leak.size, leak.location)}
	testing.expect_value(t, len(track.allocation_map), 0)
	testing.expect_value(t, len(track.bad_free_array), 0)
}
