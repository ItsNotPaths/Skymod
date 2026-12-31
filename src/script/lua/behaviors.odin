package script_lua

// Behavior modules, and the hooks scripts add (rt.hook, world.hook). A module is a plain Lua file that
// returns a table of optional callbacks. Every function here is pinned once (luaL_ref) on the struct
// that owns it, and runs under the handler budget (rt.call_hook).

import "core:c"
import "core:log"
import "core:os"
import "core:slice"
import "core:strings"
import lua "../../../vendor/lua"
import script ".."
import "../../worldstate"

@(private = "file")
Script_Fn :: worldstate.Script_Fn

// Behavior_Hooks are a module's callbacks. Nothing calls the last four yet: they are for deliveries,
// triggers and actor states.
Behavior_Hooks :: struct {
	using effect:                          worldstate.Effect_Hooks,
	on_cast, on_enter, on_leave, on_action: worldstate.Script_Fn,
}

// ── modules ──────────────────────────────────────────────────────────────────

// register_behavior runs a module's source and pins its callbacks under `id`, replacing any it had.
// False (and a log line) when it does not return a table.
register_behavior :: proc(vm: ^VM, id: string, lua_src: string) -> (hooks: Behavior_Hooks, ok: bool) {
	L := vm.L
	vm.host_context = context
	top := lua.gettop(L)
	defer lua.settop(L, top)

	key := behavior_key(id)
	label := strings.concatenate({"behavior ", key}, context.temp_allocator)
	chunk := strings.clone_to_cstring(strings.concatenate({"=", label}, context.temp_allocator), context.temp_allocator)
	if lua.L_loadbuffer(L, raw_data(lua_src), len(lua_src), chunk, "t") != .OK {
		log.errorf("lua: %s", to_string(L, -1))
		return
	}
	call_fn(vm, label, 0)
	if !lua.istable(L, -1) {
		log.warnf("%s: it did not return a table of callbacks", label)
		return
	}
	hooks = {
		effect    = {
			on_land   = pin_field(L, -1, "on_land"),
			on_start  = pin_field(L, -1, "on_start"),
			on_tick   = pin_field(L, -1, "on_tick"),
			on_finish = pin_field(L, -1, "on_finish"),
			on_hit    = pin_field(L, -1, "on_hit"),
		},
		on_cast   = pin_field(L, -1, "on_cast"),
		on_enter  = pin_field(L, -1, "on_enter"),
		on_leave  = pin_field(L, -1, "on_leave"),
		on_action = pin_field(L, -1, "on_action"),
	}
	if old, had := vm.behaviors[key]; had {
		unpin_all(vm, old)
		vm.behaviors[key] = hooks
	} else {
		vm.behaviors[strings.clone(key)] = hooks
	}
	return hooks, true
}

// resolve_behavior is a module's callbacks by ID ("magic/cloak"), loaded from the behaviors/ folders on
// first use: the last mod's file wins, and a broken one falls back to the one below it.
resolve_behavior :: proc(vm: ^VM, id: string) -> (hooks: Behavior_Hooks, ok: bool) {
	key := behavior_key(id)
	if hooks, ok = vm.behaviors[key]; ok {return}
	layers, _ := vm.behavior_files[key]
	#reverse for l in layers {
		if l.patch {
			log.warnf("%s: a behavior takes no patch; replace the whole file", l.path)
			continue
		}
		src, err := os.read_entire_file(l.path, context.temp_allocator)
		if err != nil {
			log.warnf("%s: %v", l.path, err)
			continue
		}
		if hooks, ok = register_behavior(vm, key, string(src)); ok {return}
	}
	return
}

// reset_behaviors forgets every loaded module. Effects keep the callbacks they already pinned.
reset_behaviors :: proc(vm: ^VM) {
	for id, hooks in vm.behaviors {
		unpin_all(vm, hooks)
		delete(id)
	}
	clear(&vm.behaviors)
}

@(private = "file")
behavior_key :: proc(id: string) -> string {
	key, _ := strings.replace_all(strings.to_lower(id, context.temp_allocator), "\\", "/", context.temp_allocator)
	return key
}

// destroy_behaviors releases everything pinned here, and takes the VM's hooks off the world.
@(private)
destroy_behaviors :: proc(vm: ^VM) {
	if ws := vm.ctx.ws; ws != nil && ws.hooks.data == vm {
		for _, &d in ws.content.effect_defs {worldstate.unpin_effect_hooks(&ws.hooks, &d)}
		ws.hooks = {}
	}
	clear_hooks(vm)
	delete(vm.hooks)
	reset_behaviors(vm)
	delete(vm.behaviors)
	clear_fx_states(vm)
	delete(vm.fx_states)
	delete(vm.landed)
}

// ── pinned functions ─────────────────────────────────────────────────────────

// pin_field pins the function `key` of the table at `t`; 0 when it has none.
@(private = "file")
pin_field :: proc(L: ^lua.State, t: c.int, key: cstring) -> Script_Fn {
	t := lua.absindex(L, t)
	lua.pushstring(L, key)
	lua.rawget(L, t) // raw: this may run outside a protected call
	if lua.isfunction(L, -1) {return pin(L)}
	if !lua.isnil(L, -1) {log.warnf("script: %s is not a function", key)}
	lua.pop(L, 1)
	return 0
}

// pin pops the value on top of the stack into the registry.
@(private = "file")
pin :: proc(L: ^lua.State) -> Script_Fn {
	return Script_Fn(lua.L_ref(L, lua.REGISTRYINDEX))
}

@(private = "file")
push_pinned :: proc(L: ^lua.State, fn: Script_Fn) {
	lua.rawgeti(L, lua.REGISTRYINDEX, lua.Integer(fn))
}

@(private = "file")
unpin :: proc(L: ^lua.State, fn: Script_Fn) {
	if fn != 0 {lua.L_unref(L, lua.REGISTRYINDEX, c.int(fn))}
}

// unpin_all releases every Script_Fn of a struct or array made of nothing else.
@(private = "file")
unpin_all :: proc(vm: ^VM, fns: $T) {
	for fn in transmute([size_of(T) / size_of(Script_Fn)]Script_Fn)fns {unpin(vm.L, fn)}
}

// unpin_effect_fn is worldstate.Hooks.unpin.
@(private)
unpin_effect_fn :: proc(data: rawptr, fn: Script_Fn) {
	unpin((^VM)(data).L, fn)
}

// push_rt pushes skymod.rt[name], pinned in `slot` on first use.
@(private = "file")
push_rt :: proc(L: ^lua.State, name: cstring, slot: ^Script_Fn) -> bool {
	if slot^ == 0 {
		push_rt_fn(L, name) or_return
		slot^ = pin(L)
		lua.pop(L, 1) // push_rt_fn leaves the rt table under the function
	}
	push_pinned(L, slot^)
	return true
}

// call_fn calls the function under the top `nargs` values through rt.call_hook. It pops them all and
// leaves one result: nil after an error, which it logs.
@(private = "file")
call_fn :: proc(vm: ^VM, label: string, nargs: c.int) {
	L := vm.L
	vm.host_context = context
	base := lua.gettop(L) - nargs - 1
	if push_rt(L, "call_hook", &vm.call_hook) {
		lua.pushstring(L, strings.clone_to_cstring(label, context.temp_allocator))
		lua.rotate(L, base + 1, 2)
		if lua.pcall(L, nargs + 2, 1, 0) == 0 {return}
		log.errorf("lua: %s: %s", label, to_string(L, -1))
	}
	lua.settop(L, base)
	lua.pushnil(L)
}

// run_fn calls a pinned function with the table at `ctx`. False when it returned false.
@(private)
run_fn :: proc(vm: ^VM, label: string, fn: Script_Fn, ctx: c.int) -> bool {
	L := vm.L
	push_pinned(L, fn)
	lua.pushvalue(L, ctx)
	call_fn(vm, label, 1)
	defer lua.pop(L, 1)
	return !lua.isboolean(L, -1) || bool(lua.toboolean(L, -1))
}

// ── hooks ────────────────────────────────────────────────────────────────────

// Hook_Kind is an engine moment a hook runs at (rt.lua, rt.hook). Action and Hit are generic: each
// other kind also runs one of them.
Hook_Kind :: enum u8 {
	Magic_Cost,
	Magic_Hit,
	Melee_Cost,
	Arch_Cost,
	Melee_Hit,
	Arch_Hit,
	Armor_Hit,
	Action,
	Hit,
}

@(private = "file")
HOOK_KEYS := [Hook_Kind]cstring {
	.Magic_Cost = "magiccost",
	.Magic_Hit  = "magichit",
	.Melee_Cost = "meleecost",
	.Arch_Cost  = "archcost",
	.Melee_Hit  = "meleehit",
	.Arch_Hit   = "archhit",
	.Armor_Hit  = "armorhit",
	.Action     = "action",
	.Hit        = "hit",
}

// Hook is one named hook. One removed stays in its place with no functions, so a hook may remove hooks
// while they run.
Hook :: struct {
	name: string, // owned
	tags: []string, // owned: it runs only where every one is on a form of the moment
	fns:  [Hook_Kind]worldstate.Script_Fn,
	core: bool, // the engine's own (Resist): after every mod's
}

@(private = "file")
generic_kind :: proc(kind: Hook_Kind) -> Hook_Kind {
	#partial switch kind {
	case .Magic_Cost, .Melee_Cost, .Arch_Cost: return .Action
	}
	return .Hit
}

// set_hook adds the hook that the table at `t` holds, or puts it in the place of the one with its name.
// nil there removes that one. Call it from Lua: it raises an error for anything else.
@(private)
set_hook :: proc(vm: ^VM, name: string, t: c.int, core := false) {
	L := vm.L
	has_def := lua.istable(L, t)
	if !has_def && !lua.isnoneornil(L, t) && !is_none(L, t) {
		lua.L_error(L, "hook %s: its definition is not a table", strings.clone_to_cstring(name, context.temp_allocator))
	}
	for &h in vm.hooks {
		if !strings.equal_fold(h.name, name) {continue}
		empty_hook(vm, &h)
		if has_def {read_hook(L, t, &h)}
		return
	}
	if !has_def {return}
	h := Hook{name = strings.clone(name), core = core}
	read_hook(L, t, &h)
	at := len(vm.hooks)
	for !core && at > 0 && vm.hooks[at - 1].core {at -= 1}
	inject_at(&vm.hooks, at, h)
}

// read_hook reads { tags = {...}, <kind> = fn, ... } or { tags = {...}, kind = "magichit", fn = fn }.
@(private = "file")
read_hook :: proc(L: ^lua.State, t: c.int, h: ^Hook) {
	one := field_str(L, t, "kind")
	known := one == ""
	for key, kind in HOOK_KEYS {
		is_one := string(key) == one
		h.fns[kind] = pin_field(L, t, "fn" if is_one else key)
		known ||= is_one
	}
	if !known {log.warnf("hook %s: no kind %q", h.name, one)}
	h.tags = slice.clone(read_tags(L, t))
	for &tag in h.tags {tag = strings.clone(tag)}
}

@(private = "file")
empty_hook :: proc(vm: ^VM, h: ^Hook) {
	unpin_all(vm, h.fns)
	for tag in h.tags {delete(tag)}
	delete(h.tags)
	h.fns, h.tags = {}, nil
}

@(private)
clear_hooks :: proc(vm: ^VM) {
	for &h in vm.hooks {
		empty_hook(vm, &h)
		delete(h.name)
	}
	clear(&vm.hooks)
}

// wants reports whether a hook runs at `kind` on `forms`: it has a function for it, and each of its tags
// is on one of them.
@(private = "file")
wants :: proc(vm: ^VM, h: Hook, kind: Hook_Kind, forms: []script.Form_ID) -> bool {
	if h.fns[kind] == 0 && h.fns[generic_kind(kind)] == 0 {return false}
	tags: for tag in h.tags {
		for f in forms {
			if f != 0 && worldstate.has_tag(vm.ctx.ws, vm.ctx.db, f, tag) {continue tags}
		}
		return false
	}
	return true
}

// any_hook reports whether any hook runs at `kind` on `forms`. When none does, the caller stays out of Lua.
@(private)
any_hook :: proc(vm: ^VM, kind: Hook_Kind, forms: []script.Form_ID) -> bool {
	for h in vm.hooks {if wants(vm, h, kind, forms) {return true}}
	return false
}

// run_hooks runs the hooks for `kind` on the context at `ctx`, each one's own function, then its generic
// one. False when one stops the moment.
@(private)
run_hooks :: proc(vm: ^VM, kind: Hook_Kind, forms: []script.Form_ID, ctx: c.int) -> bool {
	for i := 0; i < len(vm.hooks); i += 1 { // by index: a hook may add hooks
		if !wants(vm, vm.hooks[i], kind, forms) {continue}
		label := strings.concatenate({"hook ", vm.hooks[i].name}, context.temp_allocator)
		for k in ([2]Hook_Kind{kind, generic_kind(kind)}) {
			if fn := vm.hooks[i].fns[k]; fn != 0 && !run_fn(vm, label, fn, ctx) {return false}
		}
	}
	return true
}

// push_ctx pushes a hook's context, { kind, actor, source, global }, and returns its index.
@(private)
push_ctx :: proc(vm: ^VM, kind: Hook_Kind, actor, source: script.Form_ID) -> c.int {
	L := vm.L
	vm.host_context = context
	lua.createtable(L, 0, 16)
	ctx := lua.gettop(L)
	lua.pushstring(L, HOOK_KEYS[kind])
	lua.setfield(L, ctx, "kind")
	set_ref(L, ctx, "actor", actor)
	set_ref(L, ctx, "source", source)
	if push_rt(L, "global", &vm.global) {lua.setfield(L, ctx, "global")}
	lua.settop(L, ctx)
	return ctx
}

@(private)
set_ref :: proc(L: ^lua.State, t: c.int, key: cstring, form: script.Form_ID) {
	push_ref(L, form)
	lua.setfield(L, t, key)
}

@(private)
set_num :: proc(L: ^lua.State, t: c.int, key: cstring, v: f32) {
	lua.pushnumber(L, lua.Number(v))
	lua.setfield(L, t, key)
}

// __add_hook(name, def, core) is rt.hook's engine half.
@(private)
rt_add_hook :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	set_hook(vm, to_string(L, 1), 2, bool(lua.toboolean(L, 3)))
	return 0
}

// __clear_hooks() drops every hook, as a game starts.
@(private)
rt_clear_hooks :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	clear_hooks(vm)
	return 0
}

// ── effects ──────────────────────────────────────────────────────────────────

// pin_effect_hooks pins the callbacks of the rt.effect definition at `t`: its behavior module's, then its
// own `hooks` in place of them. The definition owns the handles.
@(private)
pin_effect_hooks :: proc(vm: ^VM, name, behavior: string, t: c.int) -> (hooks: worldstate.Effect_Hooks) {
	L := vm.L
	if behavior != "" {
		module, ok := resolve_behavior(vm, behavior)
		if !ok {log.warnf("rt.effect %s: no behavior %q", name, behavior)}
		hooks = module.effect
		for &fn in cast(^[size_of(hooks) / size_of(Script_Fn)]Script_Fn)&hooks {
			if fn == 0 {continue}
			push_pinned(L, fn)
			fn = pin(L)
		}
	}
	defer lua.pop(L, 1)
	if lua.getfield(L, t, "hooks") != i32(lua.TTABLE) {return}
	lua.pushnil(L)
	for lua.next(L, -2) != 0 {
		slot: ^Script_Fn
		if lua.type(L, -2) == .STRING {
			switch to_string(L, -2) {
			case "magichit": slot = &hooks.on_land
			case "hit":      slot = &hooks.on_hit
			}
		}
		if slot != nil && lua.isfunction(L, -1) {
			unpin(L, slot^)
			slot^ = pin(L)
			continue
		}
		log.warnf("rt.effect %s: its own hooks are the functions magichit and hit; another never runs", name)
		lua.pop(L, 1)
	}
	return
}

// behaving lists the running effects with a lifecycle callback, in the order they started.
@(private)
behaving :: proc(vm: ^VM) -> []script.Form_ID {
	ws := vm.ctx.ws
	out := make([dynamic]script.Form_ID, context.temp_allocator)
	for h, e in ws.effects {
		d, _ := ws.content.effect_defs[e.effect]
		if d.hooks.on_start != 0 || d.hooks.on_tick != 0 || d.hooks.on_finish != 0 {append(&out, h)}
	}
	slice.sort(out[:])
	return out[:]
}

// start_behaviors runs on_start for the effects that started since the last tick.
@(private)
start_behaviors :: proc(vm: ^VM, handles: []script.Form_ID) {
	for h in handles {
		e := &vm.ctx.ws.effects[h]
		if e.phase != .Landed {continue}
		e.phase = .Started
		run_effect_fn(vm, h, "on_start", vm.ctx.ws.content.effect_defs[e.effect].hooks.on_start)
	}
}

// tick_behaviors runs on_tick for the effects still running and active, and on_finish once for those
// that ended.
@(private)
tick_behaviors :: proc(vm: ^VM, handles: []script.Form_ID, dt: f32) {
	for h in handles {
		e := &vm.ctx.ws.effects[h]
		hooks := vm.ctx.ws.content.effect_defs[e.effect].hooks
		switch {
		case e.ended && e.phase != .Finished:
			e.phase = .Finished
			run_effect_fn(vm, h, "on_finish", hooks.on_finish)
		case !e.ended && !e.inactive:
			run_effect_fn(vm, h, "on_tick", hooks.on_tick, dt)
		}
	}
}

// run_effect_fn calls an effect's callback with fx = { handle, effect, spell, target, caster, m, d,
// elapsed, state }, then `args`. A table the callback puts in fx.state replaces the kept one.
@(private = "file")
run_effect_fn :: proc(vm: ^VM, h: script.Form_ID, name: string, fn: Script_Fn, args: ..f32) {
	if fn == 0 {return}
	L := vm.L
	top := lua.gettop(L)
	defer lua.settop(L, top)

	e := vm.ctx.ws.effects[h]
	lua.createtable(L, 0, 9)
	fx := lua.gettop(L)
	set_ref(L, fx, "handle", h)
	set_ref(L, fx, "effect", e.effect)
	set_ref(L, fx, "spell", e.spell)
	set_ref(L, fx, "target", e.target)
	set_ref(L, fx, "caster", e.caster)
	set_num(L, fx, "m", e.magnitude)
	set_num(L, fx, "d", e.duration)
	set_num(L, fx, "elapsed", e.elapsed)
	push_fx_state(vm, h)
	lua.setfield(L, fx, "state")

	push_pinned(L, fn)
	lua.pushvalue(L, fx)
	for a in args {lua.pushnumber(L, lua.Number(a))}
	call_fn(vm, effect_label(vm, e.effect, name), c.int(1 + len(args)))

	if ref, ok := vm.fx_states[h]; ok && lua.getfield(L, fx, "state") == i32(lua.TTABLE) {
		lua.rawseti(L, lua.REGISTRYINDEX, lua.Integer(ref))
	}
}

@(private)
effect_label :: proc(vm: ^VM, effect: script.Form_ID, callback: string) -> string {
	d, _ := vm.ctx.ws.content.effect_defs[effect]
	return strings.concatenate({"effect ", d.name, " ", callback}, context.temp_allocator)
}

// ── fx.state ─────────────────────────────────────────────────────────────────

// push_fx_state pushes an effect's live fx.state table, made from its saved fields on first use.
@(private = "file")
push_fx_state :: proc(vm: ^VM, h: script.Form_ID) {
	L := vm.L
	if ref, ok := vm.fx_states[h]; ok {
		lua.rawgeti(L, lua.REGISTRYINDEX, lua.Integer(ref))
		return
	}
	fields, _ := vm.ctx.ws.effect_states[h]
	lua.createtable(L, 0, c.int(len(fields)))
	for f in fields {
		push_saved_value(L, f.value)
		lua.setfield(L, -2, strings.clone_to_cstring(f.name, context.temp_allocator))
	}
	lua.pushvalue(L, -1)
	vm.fx_states[h] = lua.L_ref(L, lua.REGISTRYINDEX)
}

// keep_landed keeps the fx.state of the landing context at `ctx` for the effect it may start
// (claim_landed).
@(private)
keep_landed :: proc(vm: ^VM, e: ^worldstate.Active_Effect, ctx: c.int) {
	L := vm.L
	top := lua.gettop(L)
	defer lua.settop(L, top)
	if lua.getfield(L, ctx, "state") != i32(lua.TTABLE) {return}
	lua.pushnil(L)
	if lua.next(L, -2) == 0 {return} // it wrote nothing
	lua.pop(L, 2)
	e.landed = lua.L_ref(L, lua.REGISTRYINDEX)
	append(&vm.landed, e.landed)
}

// claim_landed gives each effect that started the fx.state its landing wrote, and drops the ones of
// landings that started nothing. Call it between landings.
@(private)
claim_landed :: proc(vm: ^VM) {
	if len(vm.landed) == 0 {return}
	for h, &e in vm.ctx.ws.effects {
		if i, ok := slice.linear_search(vm.landed[:], e.landed); ok {
			unordered_remove(&vm.landed, i)
			vm.fx_states[h] = e.landed
		}
		e.landed = 0
	}
	for ref in vm.landed {lua.L_unref(vm.L, lua.REGISTRYINDEX, ref)}
	clear(&vm.landed)
}

// save_fx_states copies every live fx.state into the overlay for a save.
@(private)
save_fx_states :: proc(vm: ^VM) {
	L := vm.L
	claim_landed(vm)
	for h, ref in vm.fx_states {
		fields := make([dynamic]worldstate.FX_Field)
		lua.rawgeti(L, lua.REGISTRYINDEX, lua.Integer(ref))
		lua.pushnil(L)
		for lua.next(L, -2) != 0 {
			value, ok := saved_value(L, -1)
			if ok && lua.type(L, -2) == .STRING {
				append(&fields, worldstate.FX_Field{to_string(L, -2, context.allocator), value})
			} else {
				worldstate.free_script_value(value)
				lua.pushvalue(L, -2) // a copy: tostring on the key itself would break next
				log.warnf("effect %X: fx.state[%s] is not saved: use string keys, and bools, 32-bit numbers, strings, refs or flat arrays of them", h, to_string(L, -1))
				lua.pop(L, 1)
			}
			lua.pop(L, 1)
		}
		lua.pop(L, 1)
		worldstate.set_effect_state(vm.ctx.ws, h, fields)
	}
}

@(private)
drop_fx_state :: proc(vm: ^VM, h: script.Form_ID) {
	if ref, ok := vm.fx_states[h]; ok {lua.L_unref(vm.L, lua.REGISTRYINDEX, ref)}
	delete_key(&vm.fx_states, h)
}

// clear_fx_states drops every live fx.state, as a load replaces the effects.
@(private)
clear_fx_states :: proc(vm: ^VM) {
	for _, ref in vm.fx_states {lua.L_unref(vm.L, lua.REGISTRYINDEX, ref)}
	clear(&vm.fx_states)
	for ref in vm.landed {lua.L_unref(vm.L, lua.REGISTRYINDEX, ref)}
	clear(&vm.landed)
}
