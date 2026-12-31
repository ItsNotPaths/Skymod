package unit_tests

import "core:testing"
import "../../src/gamedb"
import "../../src/worldstate"

// Scripts read an actor by name (<actor>.av.<Name>.<part>): an actor value's parts, a perk as the ranks held
// of the ranks it has, and Level. A form goes by its editor id or its plugin's file.
@(test)
test_named_reads :: proc(t: ^testing.T) {
	ACTOR, RANK1, RANK2 :: gamedb.Form_ID(0x700), gamedb.Form_ID(0x903), gamedb.Form_ID(0x904)
	db: gamedb.DB
	db.form_by_edid = make(map[string]gamedb.Form_ID, context.temp_allocator)
	db.form_by_edid["armsman00"] = RANK1
	db.plugin_slots = make(map[string]u32, context.temp_allocator)
	db.plugin_slots["dawnguard.esm"] = 2
	db.perks = make(map[gamedb.Form_ID]gamedb.Perk, context.temp_allocator)
	db.perks[RANK1] = {next_rank = RANK2}
	db.perks[RANK2] = {}
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	read :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, name: string, part: worldstate.AV_Part) -> f32 {
		return worldstate.av_part(ws, db, ACTOR, name, part)
	}

	worldstate.av_set_base(&ws, ACTOR, "Health", 100)
	worldstate.av_damage(&ws, &db, ACTOR, "Health", 30)
	testing.expect(t, read(&ws, &db, "Health", .Value) == 70 && read(&ws, &db, "Health", .Capacity) == 100, "an actor value")
	worldstate.perk_add(&ws, ACTOR, RANK1)
	testing.expect(t, read(&ws, &db, "Armsman00", .Value) == 1 && read(&ws, &db, "Armsman00", .Capacity) == 2, "a perk: ranks held of its chain")
	testing.expect(t, read(&ws, &db, "Level", .Value) >= 1 && read(&ws, &db, "NoSuchName", .Value) == 0, "Level, and an unknown name")

	form, ok := worldstate.form_by_name(&ws, &db, "Dawnguard.esm:012FCD")
	testing.expect(t, ok && form == 0x2_0001_2FCD, "a plugin's form")
	form, ok = worldstate.form_by_name(&ws, &db, "ARMSMAN00")
	testing.expect(t, ok && form == RANK1, "an editor id, in any case")
	_, ok = worldstate.form_by_name(&ws, &db, "nothing")
	testing.expect(t, !ok, "no such name")
}
