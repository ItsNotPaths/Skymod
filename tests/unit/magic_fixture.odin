package unit_tests

// Shared by the magic tests: an authored inklib mod, merged and loaded as the game does it.

import "core:fmt"
import "core:mem"
import "core:testing"
import "../../src/gamedb"
import ink "../../src/inklib/bindings"
import conv "../../src/installer/converters"
import slua "../../src/script/lua"
import "../../src/worldstate"

// set_records merges `mods`, each the JSON of its records, and gives them to the world. Every mod has the
// ones before it as masters: "m0", "m1", ... The state lives in the temp allocator.
set_records :: proc(t: ^testing.T, ws: ^worldstate.World_State, mods: ..string, loc := #caller_location) {
	cfg := conv.rpg_ink_config(256, 1024, 64 * mem.Kilobyte)
	memory := make([]u8, ink.state_size(&cfg) + 1 * mem.Megabyte, context.temp_allocator)
	state: ^ink.State
	testing.expect_value(t, ink.open(raw_data(memory), len(memory), &cfg, &state), ink.Result.Done, loc)
	testing.expect_value(t, ink.load_schema(state, conv.RPG_SCHEMA_JSON), ink.Result.Done, loc)
	masters := ""
	for records, i in mods {
		name := fmt.tprintf("m%d", i)
		json := fmt.tprintf(`{{"masters": [%s], "records": [%s]}}`, masters, records)
		r := ink.add_mod(state, name, json)
		testing.expectf(t, r == .Done, "%s: %v", name, r, loc = loc)
		masters = fmt.tprintf(`%s%s"%s"`, masters, ", " if i > 0 else "", name)
	}
	testing.expect_value(t, ink.merge(state), ink.Result.Done, loc)
	n: u32
	ink.problem_count(state, &n)
	for i in 0 ..< n {
		p: ^ink.Problem
		ink.problem_at(state, i, &p)
		testing.expectf(t, false, "line %d: %s %s: %s", p.line, p.kind, p.id, p.message, loc = loc)
	}
	ws.content.records = state
}

// load_records is set_records, then what a game start does with them.
load_records :: proc(t: ^testing.T, vm: ^slua.VM, mods: ..string, loc := #caller_location) {
	set_records(t, vm.ctx.ws, ..mods, loc = loc)
	worldstate.load_magic(vm.ctx.ws, vm.ctx.db)
	slua.bind_effect_behaviors(vm)
}

// form_of is the form of a record of `mods`.
form_of :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, kind, id: string) -> gamedb.Form_ID {
	form, _ := worldstate.form_by_name(ws, db, id, kind)
	return form
}
