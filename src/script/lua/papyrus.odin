package script_lua

// The Papyrus compatibility layer of a VM, which `init` adds to the engine's (lua.odin): None, methods on
// refs, script instances as refs, native_call, the class globals, and skymod.rt with skymod.params (rt.odin).
//
// None is a single sentinel userdata (Papyrus None is a runtime value, not nil): its metatable ABSORBS any
// method call, logs it once and returns None, so None propagates through call chains like the vanilla
// null-object. The patched Lua makes it falsy (`if x` is false for None) and `None == nil` true.
// (hole lua-drop-none :tags (arch script) :sev gap :needs lua-vendorable-patches) delete build/lua-03-falsy-userdata.patch and None userdata, make None nil, update rt.lua (save_vars, Array length, with_defaults), remove silent nil-absorption from rt.call, and audit/patch Bethesda nil-receiver sites across .patch.lua and vanilla quest scripts (large tail: empty aliases and absent linked refs need explicit nil guards and headless quest checks).
// (hole patches-procedural-api :tags (arch script) :sev gap :needs (world-api-unify lua-drop-none)) migrate the 473 .patch.lua files (7,562 obj:Method sites) and 13 src/script/effects files (45 sites) from Ref.__index OOP calls and params.lua shims to procedural world.* verbs, then remove Ref.__index and params.lua.

import "core:c"
import "core:strings"
import lua "../../../vendor/lua"
import script ".."
import "../../gamedb"

@(private)
NONE_MT :: "skymod.none"
@(private)
NONE_VALUE_KEY :: "skymod.none.value"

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
	setup_none(vm)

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

// papyrus_form is what a value that is no ref stands for: None and nil are form 0, and a script instance is
// its .form. read_ref calls it.
@(private)
papyrus_form :: proc "contextless" (L: ^lua.State, idx: c.int) -> (form: script.Form_ID, ok: bool) {
	if lua.isnoneornil(L, idx) || is_none(L, idx) {return 0, true}
	if lua.type(L, idx) != .TABLE {return 0, false}
	lua.getfield(L, idx, "form")
	defer lua.pop(L, 1)
	return ref_form(L, -1)
}

// ── None ─────────────────────────────────────────────────────────────────────

@(private = "file")
setup_none :: proc(vm: ^VM) {
	L := vm.L
	lua.L_newmetatable(L, NONE_MT)
	for m in ([?]struct {name: cstring, fn: lua.CFunction}{
		{"__index", none_index},
		{"__newindex", none_newindex},
		{"__call", none_call},
		{"__tostring", none_tostring},
		{"__eq", ref_eq},
	}) {
		lua.pushlightuserdata(L, vm)
		lua.pushcclosure(L, m.fn, 1)
		lua.setfield(L, -2, m.name)
	}
	lua.pushstring(L, "None")
	lua.setfield(L, -2, "__name")
	lua.pop(L, 1)

	lua.newuserdatauv(L, 1, 0) // 1-byte payload (unused): identity is the pointer
	lua.L_setmetatable(L, NONE_MT)
	lua.setfalsy(L, -1, 1) // `if x` is false for None (build/lua-03-falsy-userdata.patch)
	lua.setfield(L, lua.REGISTRYINDEX, NONE_VALUE_KEY)
	push_none(L)
	lua.setglobal(L, "None")
}

// push_none pushes the singleton None sentinel: nil in a VM without this layer.
push_none :: proc "contextless" (L: ^lua.State) {
	lua.getfield(L, lua.REGISTRYINDEX, NONE_VALUE_KEY)
}

is_none :: proc "contextless" (L: ^lua.State, idx: c.int) -> bool {
	return lua.L_testudata(L, idx, NONE_MT) != nil
}

// none_index answers a name read on None (logged once per name). A native's name gives a caller
// that returns that native's zero, so `None:GetValue() + 1` is 1.0 as in Papyrus; any other name
// is None, so `None.x` is falsy and `None:f()` calls None, which none_call absorbs.
@(private = "file")
none_index :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, upvalueindex(1))
	context = vm.host_context
	name := to_string(L, 2)
	warn_once(vm, name, "None.%s absorbed → None", name)
	if v, ok := script.none_value(name); ok {
		push_value(L, v)
		lua.pushcclosure(L, none_returns, 1)
		return 1
	}
	push_none(L)
	return 1
}

// none_newindex drops a write on None and logs it once per name, as Papyrus does.
@(private = "file")
none_newindex :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, upvalueindex(1))
	context = vm.host_context
	name := to_string(L, 2)
	warn_once(vm, strings.concatenate({"=", name}, context.temp_allocator), "write to None.%s dropped", name)
	return 0
}

// none_returns is a native's call on None: it returns its upvalue, the native's zero.
@(private = "file")
none_returns :: proc "c" (L: ^lua.State) -> c.int {
	lua.pushvalue(L, upvalueindex(1))
	return 1
}

@(private = "file")
none_call :: proc "c" (L: ^lua.State) -> c.int {
	push_none(L)
	return 1
}

@(private = "file")
none_tostring :: proc "c" (L: ^lua.State) -> c.int {
	lua.pushstring(L, "None")
	return 1
}
