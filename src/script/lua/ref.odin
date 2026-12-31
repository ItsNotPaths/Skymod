package script_lua

// The script-visible ref system: decision #1 of the locked Phase-4 substrate
// (mydocs/script-runtime-decisions.md). Engine layer; decision #2, None, is Papyrus's (papyrus.odin).
//
// A ref is a Lua FULL USERDATA wrapping the wide u64 Form_ID (the same identity as
// overlay keys, the save form-table, and gamedb). It is NOT a plain integer:
// `tostring(ref)` self-describes as `[Class 0xFORMID "editorid"]`, and `==` is form
// identity. One userdata per Form_ID, kept in a WEAK-VALUED registry cache so
// `push_ref` twice for the same form yields the same object and GC reclaims handles
// nothing references. The Papyrus layer adds `ref:Method(args)`.

import "core:c"
import "core:fmt"
import "core:strings"
import lua "../../../vendor/lua"
import "../../gamedb"
import "../../worldstate"
import script ".."

// Registry keys / metatable names. The metatables live in the Lua registry under
// their names (L_newmetatable); the cache sits beside them.
@(private)
REF_MT :: "skymod.ref"
@(private)
REF_CACHE_KEY :: "skymod.ref.cache"

// setup_refs installs the ref metatable, the weak cache, and the `ref()` global into vm.L. ^VM rides
// as a closure upvalue so the metamethod C bridges can reach the call context.
@(private)
setup_refs :: proc(vm: ^VM) {
	L := vm.L

	// ── ref metatable ─────────────────────────────────────────────────────────
	lua.L_newmetatable(L, REF_MT) // pushes the fresh metatable
	lua.pushlightuserdata(L, vm)
	lua.pushcclosure(L, ref_tostring, 1)
	lua.setfield(L, -2, "__tostring")
	lua.pushlightuserdata(L, vm)
	lua.pushcclosure(L, ref_eq, 1)
	lua.setfield(L, -2, "__eq")
	lua.pushstring(L, "ref")
	lua.setfield(L, -2, "__name")
	lua.pop(L, 1) // pop the metatable

	// ── weak-valued cache: registry[REF_CACHE_KEY] = setmetatable({}, {__mode="v"})
	lua.newtable(L) // the cache
	lua.newtable(L) // its metatable
	lua.pushstring(L, "v")
	lua.setfield(L, -2, "__mode")
	lua.setmetatable(L, -2) // pops the metatable, sets it on the cache
	lua.setfield(L, lua.REGISTRYINDEX, REF_CACHE_KEY) // pops the cache

	lua.pushlightuserdata(L, vm)
	lua.pushcclosure(L, ref_ctor, 1)
	lua.setglobal(L, "ref")
}

// push_ref pushes the ref userdata for `form`, creating+caching it on first use.
// Form 0 (no form) pushes None, or nil in a VM without the Papyrus layer.
push_ref :: proc "contextless" (L: ^lua.State, form: script.Form_ID) {
	if form == 0 {
		push_none(L)
		return
	}
	lua.getfield(L, lua.REGISTRYINDEX, REF_CACHE_KEY) // [cache]
	lua.rawgeti(L, -1, lua.Integer(form)) // [cache, ref-or-nil]
	if !lua.isnil(L, -1) {
		lua.replace(L, -2) // [ref]
		return
	}
	lua.pop(L, 1) // pop the nil → [cache]
	ud := cast(^u64)lua.newuserdatauv(L, size_of(u64), 0) // [cache, ud]
	ud^ = u64(form)
	lua.L_setmetatable(L, REF_MT)
	lua.pushvalue(L, -1) // [cache, ud, ud]
	lua.rawseti(L, -3, lua.Integer(form)) // cache[form]=ud → [cache, ud]
	lua.replace(L, -2) // [ud]
}

// ref_form reads the Form_ID out of a ref userdata at `idx`. ok=false if the value
// there isn't one of our refs (wrong userdata / a different type). None is not a ref
// — it reads back as form 0 via to_value, not here.
ref_form :: proc "contextless" (L: ^lua.State, idx: c.int) -> (form: script.Form_ID, ok: bool) {
	p := lua.L_testudata(L, idx, REF_MT)
	if p == nil {
		return 0, false
	}
	return script.Form_ID((cast(^u64)p)^), true
}

// read_ref is the form of the value at `idx`: a ref's, or what the Papyrus layer makes of another value.
@(private)
read_ref :: proc "contextless" (vm: ^VM, L: ^lua.State, idx: c.int) -> (form: script.Form_ID, ok: bool) {
	form, ok = ref_form(L, idx)
	if !ok && vm.papyrus {return papyrus_form(L, idx)}
	return
}

// ── metamethods ────────────────────────────────────────────────────────────────

// ref_tostring → `[Class 0xFORMID "editorid"]`. The class is the ref-chain class the
// gamedb record resolves to (naive: ObjectReference until records land a form→class);
// the label is the editor id where the DB knows one, else omitted. Upvalue 1 = ^VM.
@(private)
ref_tostring :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, upvalueindex(1))
	context = vm.host_context
	form, ok := ref_form(L, 1)
	if !ok {
		lua.pushstring(L, "[ref ?]")
		return 1
	}
	// The form's real class: a weapon base prints [Weapon …], a quest [Quest …]; object refs
	// and unclassified forms stay [ObjectReference …]. db may be nil (headless) → Unknown.
	class := script.class_display(gamedb.form_kind(vm.ctx.db, form))
	label := ref_label(vm, form)
	if label != "" {
		lua.pushstring(L, tcstr("[%s 0x%08X \"%s\"]", class, u64(form), label))
	} else {
		lua.pushstring(L, tcstr("[%s 0x%08X]", class, u64(form)))
	}
	return 1
}

// tcstr formats into a temp-allocator cstring (for pushstring). Needs `context` set
// — every caller runs after `context = vm.host_context`.
@(private)
tcstr :: proc(format: string, args: ..any) -> cstring {
	return strings.clone_to_cstring(fmt.tprintf(format, ..args), context.temp_allocator)
}

// ref_eq is `==` on a ref: the two values' forms are equal (read_ref). The patched VM consults __eq
// across types, so `ref == inst` and `None == nil` land here in a Papyrus VM. PlayerRef equals the
// actor the player controls.
@(private)
ref_eq :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, upvalueindex(1))
	context = vm.host_context
	a, aok := read_ref(vm, L, 1)
	b, bok := read_ref(vm, L, 2)
	if vm.ctx.ws != nil {a, b = worldstate.resolve(vm.ctx.ws, a), worldstate.resolve(vm.ctx.ws, b)}
	lua.pushboolean(L, b32(aok && bok && a == b))
	return 1
}

// ref_ctor is the `ref(formid)` global: wrap an integer Form_ID, or the form an editor id names
// (gamedb.find_form), as a ref. The console rewrites bare hex and bare words to this. Anything
// else, or a name nothing has, is no form (push_ref). Upvalue 1 = ^VM.
@(private)
ref_ctor :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, upvalueindex(1))
	context = vm.host_context
	switch {
	case bool(lua.isinteger(L, 1)):
		push_ref(L, script.Form_ID(lua.tointeger(L, 1)))
	case lua.type(L, 1) == .STRING && vm.ctx.db != nil:
		form, _ := gamedb.find_form(vm.ctx.db, to_string(L, 1))
		push_ref(L, form)
	case:
		push_ref(L, 0)
	}
	return 1
}

// ── host-side helpers (need the Odin `context`) ─────────────────────────────────

// ref_label returns the DB's human label for a form (editor id) or "". gamedb only
// indexes cell/world editor ids today; arbitrary base/ref labels arrive with the
// record + STRINGS decoders. Until then most refs print id-only, which is fine.
@(private)
ref_label :: proc(vm: ^VM, form: script.Form_ID) -> string {
	db := vm.ctx.db
	if db == nil {
		return ""
	}
	// A form's FULL display name (localized STRINGS or inline), resolved ref → base — the
	// human label for objects/actors/items. Cells and worldspaces carry no FULL, so fall
	// back to their editor id.
	if n := gamedb.name_of(db, form); n != "" {
		return n
	}
	if cell, ok := gamedb.cell_by_formid(db, form); ok && cell.editor_id != "" {
		return cell.editor_id
	}
	if id := gamedb.world_editor_id(db, form); id != "" {
		return id
	}
	return ""
}
