package script_lua

// The Lua 5.4 gameplay VM, in two layers. The engine's (init_behaviors): refs, skymod.world, behavior
// modules, hooks and the handler budget. Papyrus compatibility on top (init, papyrus.odin): None, methods
// on refs, the native registry and skymod.rt. Legacy scripts and behaviors share one VM in the game; the
// engine layer never needs the other. src/script/registry.odin lists the files of each. Later, IN-WORLD UI
// behavior handlers (HUD, inventory, dialogue: UI that reads/mutates world state) run here too.
//
// The PRE-WORLD UI — the main menu, mod manager, and load screen — is deliberately
// NOT on this VM (see src/ui/runtime.odin): it runs before any gamedb/worldstate
// exists, so it has nothing to dispatch into the registry. It uses its own isolated
// VM with a small `engine.*` host table instead. The split is along the world-context
// boundary, not UI-vs-gameplay; the `ui` substrate + table→node loader are VM-agnostic
// and reused by both.
//
// Cross-platform by construction: nothing here is OS-specific. It links our own
// static Lua build (vendor/lua, built by build/build-lua.sh from pinned source, patched
// there) through a copy of Odin's lua.odin binding.
// (hole lua-1-based :tags (arch script) :sev gap) drop build/lua-01-zero-index.patch and return to 1-based Lua across Odin C-API index calls, rt.lua (keeping Papyrus arrays 0-based inside rt.aget/aset/afind/arfind), src/ui/lua, ~20 .patch.lua files, and unit tests.
// (hole lua-vendorable-patches :tags (arch script) :sev gap :needs lua-1-based) rebase +=/-=/*=//=/%=/..=, !/!=/&&/||, and cross-type __eq/===/!==/~== onto pristine Lua 5.4 as standalone vendorable patches, and split SkyMod's 12-line ASCII case-fold == into its own isolated patch.

import "base:runtime"
import "core:c"
import "core:log"
import "core:strings"
import lua "../../../vendor/lua"
import script ".."

// VM binds a Lua state to the registry and an engine call-context (self/ws/db).
VM :: struct {
	L:                 ^lua.State,
	reg:               ^script.Registry, // non-nil when the Papyrus layer is on
	ctx:               script.Call, // self/ws/db template; reg is filled by script.call()
	host_context:      runtime.Context, // captured per run so the "c"-callconv bridge can log/alloc
	warned:            map[string]bool, // what warn_once logged
	handlers:          Handlers, // the budget and the profile (handlers.odin)
	scripts:           map[string][dynamic]Script_Layer, // lowercase script name -> its files (loader.odin)
	steps:             [Event_Step]f32, // the last tick_begin's ms per step
	behavior_files:    map[string][dynamic]Script_Layer, // behaviors/: module ID -> its files
	behaviors:         map[string]Behavior_Hooks, // module ID -> its pinned callbacks, once loaded (behaviors.odin)
	hooks:             [dynamic]Hook, // world.hook's and rt.hook's, in the order they run
	fx_states:         map[script.Form_ID]map[string]c.int, // effect handle -> behavior id (owned) -> its live fx.state table, pinned
	landed:            [dynamic]c.int, // a pinned { [behavior id] = fx.state } per landing whose effect has not started yet
}

// UPVAL_VM is lua_upvalueindex(1) — the closure upvalue holding the ^VM. The
// binding doesn't expose the macro, so derive it from REGISTRYINDEX ourselves.
@(private)
UPVAL_VM :: lua.REGISTRYINDEX - 1

// upvalueindex is lua_upvalueindex(i): the pseudo-index of the i-th closure upvalue.
// The binding omits the macro (it's `LUA_REGISTRYINDEX - i`), so provide it here.
@(private)
upvalueindex :: #force_inline proc "contextless" (i: c.int) -> c.int {
	return lua.REGISTRYINDEX - i
}

// init makes a VM with the Papyrus layer, over the natives of `reg`. False (and a log line) on failure.
init :: proc(vm: ^VM, reg: ^script.Registry, ctx: script.Call) -> bool {
	if !init_behaviors(vm, ctx) {return false}
	if !setup_papyrus(vm, reg) {
		destroy(vm)
		return false
	}
	return true
}

// init_behaviors makes a VM with the engine layer alone. It loads no legacy script and calls no native.
init_behaviors :: proc(vm: ^VM, ctx: script.Call) -> bool {
	vm.L = lua.L_newstate()
	if vm.L == nil {
		log.error("lua: L_newstate failed (out of memory)")
		return false
	}
	lua.L_openlibs(vm.L)
	vm.host_context = context
	vm.ctx = ctx
	vm.ctx.quest_vars = {vm, quest_var}
	if ctx.ws != nil {ctx.ws.hooks = {vm, run_magic_hit, run_own_hit, run_magic_cost, run_own_cast, run_weapon_cost, run_weapon_hit, run_armor_hit, unpin_effect_fn, quest_var}}
	setup_refs(vm)
	setup_world(vm)
	setup_handlers(vm)
	return true
}

destroy :: proc(vm: ^VM) {
	for k in vm.warned {delete(k)}
	delete(vm.warned)
	destroy_handlers(vm)
	free_script_index(vm)
	if vm.L != nil {
		destroy_behaviors(vm)
		lua.close(vm.L)
		vm.L = nil
	}
}

// do_string runs a chunk of Lua, discarding any results. Returns false (and logs
// the Lua error message) on a load or runtime error.
do_string :: proc(vm: ^VM, code: string) -> bool {
	vm.host_context = context
	cs := strings.clone_to_cstring(code, context.temp_allocator)
	if lua.L_dostring(vm.L, cs) != 0 {
		log.errorf("lua: %s", to_string(vm.L, -1))
		lua.settop(vm.L, -2) // pop the error message
		return false
	}
	return true
}

// eval_int runs a chunk expected to `return` one integer (test/util helper:
// validates the result-marshalling direction). ok=false on error or no result.
eval_int :: proc(vm: ^VM, code: string) -> (result: i64, ok: bool) {
	vm.host_context = context
	cs := strings.clone_to_cstring(code, context.temp_allocator)
	if lua.L_dostring(vm.L, cs) != 0 {
		log.errorf("lua: %s", to_string(vm.L, -1))
		lua.settop(vm.L, -2)
		return 0, false
	}
	if lua.gettop(vm.L) == 0 {
		return 0, false
	}
	result = i64(lua.tointeger(vm.L, -1))
	lua.settop(vm.L, -2) // pop the result
	return result, true
}

// eval_form runs a chunk expected to `return` a ref and yields its Form_ID (the
// marshalling direction for decision #1: a native's Form_ID result surfaces as a ref
// userdata, not an integer). ok=false on error, no result, or a non-ref result.
eval_form :: proc(vm: ^VM, code: string) -> (form: script.Form_ID, ok: bool) {
	vm.host_context = context
	cs := strings.clone_to_cstring(code, context.temp_allocator)
	if lua.L_dostring(vm.L, cs) != 0 {
		log.errorf("lua: %s", to_string(vm.L, -1))
		lua.settop(vm.L, -2)
		return 0, false
	}
	if lua.gettop(vm.L) == 0 {
		return 0, false
	}
	form, ok = ref_form(vm.L, -1)
	lua.settop(vm.L, -2) // pop the result
	return
}

// ── marshalling ──────────────────────────────────────────────────────────────

@(private)
to_value :: proc(L: ^lua.State, idx: c.int) -> script.Value {
	#partial switch lua.type(L, idx) {
	case .BOOLEAN:
		return bool(lua.toboolean(L, idx))
	case .NUMBER:
		if lua.isinteger(L, idx) {
			return i32(lua.tointeger(L, idx))
		}
		return f32(lua.tonumber(L, idx))
	case .STRING:
		return to_string(L, idx)
	case .USERDATA:
		// A ref userdata carries a Form_ID; None (and any other userdata) → Papyrus None.
		if form, ok := ref_form(L, idx); ok {
			return form
		}
	}
	return nil // NIL / None / unsupported → Papyrus None
}

@(private)
push_value :: proc(L: ^lua.State, v: script.Value) {
	switch x in v {
	case i32:
		lua.pushinteger(L, lua.Integer(x))
	case f32:
		lua.pushnumber(L, lua.Number(x))
	case bool:
		lua.pushboolean(L, b32(x))
	case string:
		lua.pushstring(L, strings.clone_to_cstring(x, context.temp_allocator))
	case script.Form_ID:
		push_ref(L, x) // Form_ID → ref userdata (plain ints rejected, decision #1)
	case:
		push_none(L) // nil Value → the None sentinel (decision #2)
	}
}

// to_string clones a Lua string off the stack into `alloc` (temp by default).
// Identifiers and trace strings carry no embedded NULs; a binary-safe (length-
// based) copy is a later refinement if a native ever needs one.
@(private)
to_string :: proc(L: ^lua.State, idx: c.int, alloc := context.temp_allocator) -> string {
	s := lua.tolstring(L, idx, nil)
	if s == nil {
		return ""
	}
	return strings.clone(string(s), alloc)
}

// ── tables ───────────────────────────────────────────────────────────────────

// read_tags reads the table at `t`'s `tags`: a list, or one tag as a string. Temp-allocated.
@(private)
read_tags :: proc(L: ^lua.State, t: c.int) -> []string {
	defer lua.pop(L, 1)
	tags := make([dynamic]string, context.temp_allocator)
	#partial switch lua.Type(lua.getfield(L, t, "tags")) {
	case .STRING: append(&tags, to_string(L, -1))
	case .TABLE:
		lua.pushnil(L)
		for lua.next(L, -2) != 0 {append(&tags, to_string(L, -1)); lua.pop(L, 1)}
	}
	return tags[:]
}

@(private)
field_str :: proc(L: ^lua.State, t: c.int, key: cstring) -> string {
	lua.getfield(L, t, key)
	defer lua.pop(L, 1)
	return to_string(L, -1) if lua.type(L, -1) != .NIL else ""
}

@(private)
field_ref :: proc(L: ^lua.State, t: c.int, key: cstring) -> script.Form_ID {
	lua.getfield(L, t, key)
	defer lua.pop(L, 1)
	f, _ := ref_form(L, -1)
	return f
}

@(private)
field_num :: proc(L: ^lua.State, t: c.int, key: cstring) -> f32 {
	lua.getfield(L, t, key)
	defer lua.pop(L, 1)
	return f32(lua.tonumber(L, -1))
}
