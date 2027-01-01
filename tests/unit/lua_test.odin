package unit_tests

// Lua front-end round-trip: a Lua chunk's call to a native writes the worldstate overlay (args-in), and a
// returned Form_ID comes back into Lua (result-out).
// Hermetic + synthetic: empty baseline DB, no game files.

import "core:testing"
import "../../src/gamedb"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/worldstate"
import "../../src/formid"

@(test)
test_lua_args_in_to_overlay :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB

	form := script.Form_ID(0x0003_3333)
	worldstate.sim_enter()
	defer worldstate.sim_leave()
	vm: slua.VM
	ok := slua.init(&vm, script.Call{ws = &ws, db = &db})
	defer slua.destroy(&vm)
	testing.expect(t, ok, "VM init + prelude ran")

	ran := slua.do_string(&vm, `ObjectReference.SetScale(ref(0x33333), 2.5)
		assert(native_call("ObjectReference", "GetScale", ref(0x33333)) == 2.5)`)
	testing.expect(t, ran, "lua chunk ran")

	d, found := worldstate.get(&ws, form)
	testing.expect(t, found, "scale delta written from lua")
	testing.expect(t, .Scaled in d.live, "Scaled field live")
	testing.expect_value(t, d.scale, f32(2.5))
}

@(test)
test_lua_result_out :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB

	worldstate.sim_enter()
	defer worldstate.sim_leave()
	vm: slua.VM
	ok := slua.init(&vm, script.Call{ws = &ws, db = &db})
	defer slua.destroy(&vm)
	testing.expect(t, ok, "VM init")

	// Game.GetPlayer() returns the player form; per decision #1 it surfaces as a REF
	// userdata (not a bare integer), whose Form_ID round-trips back equal to PLAYER.
	p, got := slua.eval_form(&vm, "return Game.GetPlayer()")
	testing.expect(t, got, "got a ref result")
	testing.expect_value(t, p, formid.PLAYER)

	// A bare integer result is NOT a ref (guards the contract: ints are rejected).
	_, isref := slua.eval_form(&vm, "return 0x14")
	testing.expect(t, !isref, "a plain integer is not a ref")
}
