package script_lua

// The Papyrus compatibility layer of a VM, which `init` adds to the engine's (lua.odin): methods on
// refs, script instances as refs, native_call, the class globals, and skymod.rt with skymod.params (rt.odin).
//
// Papyrus None is nil. Converted scripts test a receiver before a call (src/transpile), because vanilla
// Papyrus skips a call on None; in hand-written Lua such a call is an error.
// (hole patches-procedural-api :tags (arch script) :sev gap :needs world-api-unify) migrate the 473 .patch.lua files (7,562 obj:Method sites) and 13 src/script/effects files (45 sites) from Ref.__index OOP calls and params.lua shims to procedural world.* verbs, then remove Ref.__index and params.lua.

import "core:c"
import lua "../../../vendor/lua"
import script ".."
import "../../gamedb"

// PAPYRUS_PRELUDE installs class proxies so modder Lua reads `Class.Fn(args)` rather than
// the raw native_call primitive.
@(private = "file")
PAPYRUS_PRELUDE :: `
local function make_class(name)
  return setmetatable({}, { __index = function(_, fn)
    return function(...) return native_call(name, fn, ...) end
  end })
end
for _, n in ipairs({"Debug","Game","Utility","ObjectReference","Actor","Form"}) do
  _G[n] = make_class(n)
end
`

@(private)
setup_papyrus :: proc(vm: ^VM, reg: ^script.Registry) -> bool {
	if reg == nil {return false}
	vm.reg = reg
	L := vm.L

	lua.getfield(L, lua.REGISTRYINDEX, REF_MT)
	lua.pushlightuserdata(L, vm)
	lua.pushcclosure(L, ref_index, 1)
	lua.setfield(L, -2, "__index")
	lua.pop(L, 1)

	lua.pushlightuserdata(L, vm)
	lua.pushcclosure(L, dispatch, 1)
	lua.setglobal(L, "native_call")
	return setup_rt(vm) && do_string(vm, PAPYRUS_PRELUDE)
}

// ── natives ──────────────────────────────────────────────────────────────────

// dispatch is the C closure behind `native_call(class, fn, ...)`. Upvalue 1 = ^VM.
@(private = "file")
dispatch :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context

	n := lua.gettop(L)
	if n < 2 {
		lua.L_error(L, "native_call(class, fn, ...) needs class and fn")
		return 0
	}
	class := to_string(L, 1)
	fn := to_string(L, 2)

	args := make([dynamic]script.Value, 0, int(n) - 2, context.temp_allocator)
	for i in 3 ..= int(n) {
		append(&args, to_value(L, c.int(i)))
	}

	cc := vm.ctx // copy the call template; script.call fills cc.reg
	ret := script.call(vm.reg, class, fn, &cc, args[:])
	push_value(L, ret)
	return 1
}

// ref_index(self, key) returns a bound method closure carrying (^VM, key). Upvalue 1 = ^VM.
@(private = "file")
ref_index :: proc "c" (L: ^lua.State) -> c.int {
	// arg 1 = self (ref), arg 2 = key. Carry ^VM + key into the method closure.
	lua.pushvalue(L, upvalueindex(1)) // ^VM lightuserdata
	lua.pushvalue(L, 2) // the method name
	lua.pushcclosure(L, ref_method, 2)
	return 1
}

// ref_method is the bound-method closure. Upvalues: 1=^VM, 2=method name (string).
// Called `self:Method(a, b, …)` → self is arg 1, the args follow.
@(private = "file")
ref_method :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, upvalueindex(1))
	context = vm.host_context

	fn := to_string(L, upvalueindex(2))
	form, ok := ref_form(L, 1)
	if !ok {
		lua.L_error(L, "ref method '%s' called on a non-ref", lua.tostring(L, upvalueindex(2)))
		return 0
	}

	push_value(L, call_method(vm, L, form, fn, 2))
	return 1
}

// call_method calls native `fn` on `form` with the Lua arguments from `first` on. The form's kind
// (QUST/GLOB/FACT/…) picks the class chain, so a Quest handle dispatches up {Quest, Form}, not the
// object-ref chain. db may be nil (headless) → Unknown → the object-ref chain.
@(private)
call_method :: proc(vm: ^VM, L: ^lua.State, form: script.Form_ID, fn: string, first: c.int) -> script.Value {
	n := lua.gettop(L)
	args := make([dynamic]script.Value, 0, max(int(n - first + 1), 0), context.temp_allocator)
	for i in first ..= n {
		append(&args, to_value(L, i))
	}
	class, _ := script.method_class(vm.reg, fn, gamedb.form_kind(vm.ctx.db, form))
	cc := vm.ctx
	cc.self = form
	return script.call(vm.reg, class, fn, &cc, args[:])
}

// ── forms ────────────────────────────────────────────────────────────────────

// papyrus_form unwraps a script instance's .form for read_ref.
@(private)
papyrus_form :: proc "contextless" (L: ^lua.State, idx: c.int) -> (form: script.Form_ID, ok: bool) {
	if lua.type(L, idx) != .TABLE {return 0, false}
	lua.getfield(L, idx, "form")
	defer lua.pop(L, 1)
	return ref_form(L, -1)
}
