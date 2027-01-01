package unit_tests

// Calls world.<Class>.<Fn> from Odin, as a script does, on a VM with the engine layer alone.

import "core:log"
import "core:strings"
import "core:testing"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/worldstate"
import lua "../../vendor/lua"

world_vm :: proc(t: ^testing.T, vm: ^slua.VM, ctx: script.Call, loc := #caller_location) {
	worldstate.sim_enter()
	testing.expect(t, slua.init_behaviors(vm, ctx), "VM init", loc = loc)
}

world_vm_destroy :: proc(vm: ^slua.VM) {
	slua.destroy(vm)
	worldstate.sim_leave()
}

// tell calls world.<class>.<fn>(self, args...). A global function has no receiver: pass 0.
tell :: proc(vm: ^slua.VM, class, fn: string, self: script.Form_ID, args: ..any, loc := #caller_location) {
	top := lua.gettop(vm.L)
	defer lua.settop(vm.L, top)
	call_verb(vm, class, fn, self, args, loc)
}

// ask is tell with an answer, which must have the Lua type of T. No form is 0.
ask :: proc(vm: ^slua.VM, $T: typeid, class, fn: string, self: script.Form_ID, args: ..any, loc := #caller_location) -> (answer: T) {
	L := vm.L
	top := lua.gettop(L)
	defer lua.settop(L, top)
	if !call_verb(vm, class, fn, self, args, loc) {return}
	typed: bool
	when T == bool {
		typed = lua.type(L, -1) == .BOOLEAN
		answer = bool(lua.toboolean(L, -1))
	} else when T == i32 {
		typed = bool(lua.isinteger(L, -1))
		answer = i32(lua.tointeger(L, -1))
	} else when T == f32 {
		typed = lua.type(L, -1) == .NUMBER
		answer = f32(lua.tonumber(L, -1))
	} else {
		answer, typed = slua.ref_form(L, -1)
		typed ||= lua.isnil(L, -1)
	}
	if !typed {log.errorf("world.%s.%s: the answer is no %v", class, fn, typeid_of(T), location = loc)}
	return
}

@(private = "file")
call_verb :: proc(vm: ^slua.VM, class, fn: string, self: script.Form_ID, args: []any, loc := #caller_location) -> bool {
	L := vm.L
	vm.host_context = context
	lua.getglobal(L, "require")
	lua.pushstring(L, "skymod.world")
	lua.call(L, 1, 1)
	for name in ([?]string{class, fn}) {
		lua.getfield(L, -1, strings.clone_to_cstring(name, context.temp_allocator))
		if lua.isnil(L, -1) {
			log.errorf("world.%s.%s: no %s", class, fn, name, location = loc)
			return false
		}
	}
	n := i32(len(args))
	if self != 0 {
		slua.push_ref(L, self)
		n += 1
	}
	for arg in args {
		switch v in arg {
		case script.Form_ID: slua.push_ref(L, v)
		case bool:           lua.pushboolean(L, b32(v))
		case int:            lua.pushinteger(L, lua.Integer(v))
		case i32:            lua.pushinteger(L, lua.Integer(v))
		case f32:            lua.pushnumber(L, lua.Number(v))
		case f64:            lua.pushnumber(L, lua.Number(v))
		case string:         lua.pushstring(L, strings.clone_to_cstring(v, context.temp_allocator))
		case:                log.panicf("world.%s.%s: no Lua value for %v", class, fn, arg, location = loc)
		}
	}
	if lua.pcall(L, n, 1, 0) != 0 {
		log.errorf("world.%s.%s: %s", class, fn, lua.tostring(L, -1), location = loc)
		return false
	}
	return true
}
