package script_lua

// The Papyrus compatibility layer of a VM, which `init` adds to the engine's (lua.odin): methods on
// refs, script instances as refs, native_call, the class globals, and skymod.rt with skymod.params (rt.odin).
//
// Papyrus None is nil. Converted scripts test a receiver before a call (src/transpile), because vanilla
// Papyrus skips a call on None; in hand-written Lua such a call is an error.
// (hole patches-procedural-api :tags (arch script) :sev gap) migrate the 473 .patch.lua files (7,562 obj:Method sites) and 13 src/script/effects files (45 sites) from Ref.__index OOP calls and params.lua shims to procedural world.* verbs, then remove Ref.__index and params.lua.

import "core:c"
import lua "../../../vendor/lua"
import script ".."

// PAPYRUS_PRELUDE makes the classes that hand-written scripts call by name globals. skymod.rt puts the methods
// on refs.
@(private = "file")
PAPYRUS_PRELUDE :: `
local world = require("skymod.world")
for _, n in ipairs({"Debug","Game","Utility","ObjectReference","Actor","Form","Math"}) do
  _G[n] = world[n]
end
function native_call(class, fn, ...) return world[class][fn](...) end
require("skymod.rt")
`

@(private)
setup_papyrus :: proc(vm: ^VM) -> bool {
	vm.papyrus = true
	return setup_rt(vm) && do_string(vm, PAPYRUS_PRELUDE)
}

// papyrus_form unwraps a script instance's .form for read_ref.
@(private)
papyrus_form :: proc "contextless" (L: ^lua.State, idx: c.int) -> (form: script.Form_ID, ok: bool) {
	if lua.type(L, idx) != .TABLE {return 0, false}
	t := lua.absindex(L, idx)
	lua.pushstring(L, "form")
	lua.rawget(L, t)
	defer lua.pop(L, 1)
	return ref_form(L, -1)
}
