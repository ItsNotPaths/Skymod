package unit_tests

// The gameplay VM's limits: a script that takes too much memory fails alone, and a host call finds
// stack room for its arguments or does nothing.

import "core:c"
import "core:log"
import "core:testing"
import "../../src/ai"
import "../../src/gamedb"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/worldstate"
import lua "../../vendor/lua"

@(private = "file")
HEADROOM :: 256 * 1024

@(private = "file")
Fixture :: struct {
	reg: script.Registry,
	ws:  worldstate.World_State,
	db:  gamedb.DB,
	vm:  slua.VM,
}

@(private = "file")
setup :: proc(t: ^testing.T, f: ^Fixture) {
	script.init(&f.reg)
	worldstate.init(&f.ws)
	testing.expect(t, slua.init(&f.vm, &f.reg, script.Call{ws = &f.ws, db = &f.db}), "VM init")
}

@(private = "file")
teardown :: proc(t: ^testing.T, f: ^Fixture) {
	slua.destroy(&f.vm)
	testing.expect_value(t, slua.memory_used(&f.vm), 0)
	worldstate.destroy(&f.ws)
	script.destroy(&f.reg)
}

@(private = "file")
cap_memory :: proc(f: ^Fixture) {
	lua.gc(f.vm.L, .COLLECT)
	slua.set_memory_limit(&f.vm, slua.memory_used(&f.vm) + HEADROOM)
}

@(test)
test_lua_memory_cap_stops_a_runaway_script :: proc(t: ^testing.T) {
	f: Fixture
	setup(t, &f)
	defer teardown(t, &f)
	cap_memory(&f)

	testing.expect(t, slua.do_string(&f.vm, `
		local function hoard()
			local t = {}
			while true do t[#t + 1] = { string.rep("x", 1000) .. #t } end
		end
		local ok, err = pcall(hoard)
		assert(not ok and err == "not enough memory", err)
		ok, err = __run_handler("Test", "hoard", hoard)
		assert(not ok and err == "not enough memory", err)`), "the script gets a memory error")

	n, ok := slua.eval_int(&f.vm, "return 6 * 7")
	testing.expect(t, ok, "the VM still runs scripts")
	testing.expect_value(t, n, 42)
	testing.expect(t, slua.memory_used(&f.vm) <= f.vm.memory.limit)
}

// A mod may keep what it took. Then the host's own pushes find the VM full, outside any pcall.
@(test)
test_lua_host_calls_survive_a_full_vm :: proc(t: ^testing.T) {
	f: Fixture
	setup(t, &f)
	defer teardown(t, &f)
	cap_memory(&f)

	{
		context.logger = log.nil_logger() // the refusal is an error in the log
		testing.expect(t, !slua.do_string(&f.vm, `
			kept = {}
			while true do kept = { kept } end`), "the cap stops it")
		for i in 1 ..= 5000 {slua.send(&f.vm, script.Form_ID(0x1000 + i), "OnActivate", f.ws.player)}
	}

	testing.expect(t, slua.do_string(&f.vm, "kept = nil"), "the memory is given back")
	lua.gc(f.vm.L, .COLLECT)
	testing.expect(t, slua.do_string(&f.vm, "local t = {} for i = 1, 100 do t[i] = { i } end"), "scripts run again")
}

@(private = "file")
ADD_UP :: `
	local rt = require("skymod.rt")
	local C = rt.class("AddUp")
	function C.Procedure(actor, dt, ...)
		local sum = 0
		for i = 1, select("#", ...) do sum = sum + (select(i, ...)) end
		return "done", rt.vec3(select("#", ...), sum, 0)
	end`

@(private = "file")
numbers :: proc(n: int) -> []ai.Lua_Input {
	inputs := make([]ai.Lua_Input, n, context.temp_allocator)
	for &in_, i in inputs {in_ = i32(i + 1)}
	return inputs
}

@(test)
test_lua_host_call_passes_many_arguments :: proc(t: ^testing.T) {
	f: Fixture
	setup(t, &f)
	defer teardown(t, &f)
	testing.expect(t, slua.do_string(&f.vm, ADD_UP), "define AddUp")

	goal: ai.Goal
	testing.expect_value(t, slua.run_procedure(&f.vm, "AddUp", 0x14, 0.1, numbers(1000), &goal), ai.Status.Done)
	testing.expect_value(t, goal.point, [3]f32{1000, 500500, 0})
	testing.expect_value(t, lua.gettop(f.vm.L), 0)
}

// call_from_script is a native that calls back into Lua with more arguments than the memory cap has room for.
@(private = "file")
call_from_script :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^slua.VM)lua.touserdata(L, 1)
	context = vm.host_context
	top := lua.gettop(L)
	goal: ai.Goal
	status := slua.run_procedure(vm, "AddUp", 0x14, 0.1, numbers(50_000), &goal)
	lua.pushboolean(L, b32(status == .Failed && lua.gettop(L) == top))
	return 1
}

@(test)
test_lua_host_call_without_stack_room_is_skipped :: proc(t: ^testing.T) {
	f: Fixture
	setup(t, &f)
	defer teardown(t, &f)
	testing.expect(t, slua.do_string(&f.vm, ADD_UP), "define AddUp")
	lua.pushlightuserdata(f.vm.L, &f.vm)
	lua.setglobal(f.vm.L, "__vm")
	lua.pushcfunction(f.vm.L, call_from_script)
	lua.setglobal(f.vm.L, "__call_from_script")
	cap_memory(&f)

	testing.expect(t, slua.do_string(&f.vm, "assert(__call_from_script(__vm))"), "it fails and leaves the stack as it was")

	goal: ai.Goal
	testing.expect_value(t, slua.run_procedure(&f.vm, "AddUp", 0x14, 0.1, numbers(3), &goal), ai.Status.Done)
	testing.expect_value(t, goal.point, [3]f32{3, 6, 0})
}
