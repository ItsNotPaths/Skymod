package script_lua

// skymod.world: what a behavior sees and does to the world. Each verb calls worldstate directly, not the
// native registry. A ref argument may be a script instance where the Papyrus layer is on (read_ref).
// Vectors are { x =, y =, z = }.
// (hole world-api-unify :tags (arch script) :sev gap) move shared gameplay rules out of src/script/natives_*.odin, expose all ~364 implemented natives across every domain as direct procedural Odin world.* verbs without script.Value boxing, host the ~323 unimplemented manifest stubs in Lua, and retire script.Registry.

import "core:c"
import "core:strings"
import lua "../../../vendor/lua"
import script ".."
import "../../actorstate"
import "../../formid"
import "../../gamedb"
import "../../worldstate"

@(private = "file")
Verb :: struct {
	name: cstring,
	fn:   proc(vm: ^VM, L: ^lua.State) -> c.int,
}

@(private = "file")
VERBS := [?]Verb {
	{"ref", world_ref},
	{"pos", world_pos},
	{"rot", world_rot},
	{"facing", world_facing},
	{"distance", world_distance},
	{"socket", world_socket},
	{"av", world_av},
	{"av_max", world_av_max},
	{"damage_av", world_damage_av},
	{"restore_av", world_restore_av},
	{"mod_av", world_mod_av},
	{"has_tag", world_has_tag},
	{"is_dead", world_is_dead},
	{"is_hostile", world_is_hostile},
	{"global", world_global},
	{"set_global", world_set_global},
	{"state", world_state},
	{"set_state", world_set_state},
	{"start_effect", world_start_effect},
	{"dispel", world_dispel},
	{"effects_on", world_effects_on},
	{"hook", world_hook},
}

@(private = "file")
GLOBALS_KEY :: "skymod.globals"

// setup_world makes require("skymod.world") work, and the `global` table of hook contexts.
@(private)
setup_world :: proc(vm: ^VM) {
	L := vm.L
	lua.getglobal(L, "package")
	lua.getfield(L, -1, "preload")
	lua.pushlightuserdata(L, vm)
	lua.pushcclosure(L, open_world, 1)
	lua.setfield(L, -2, "skymod.world")
	lua.pop(L, 2)

	lua.newtable(L)
	lua.newtable(L)
	lua.pushlightuserdata(L, vm)
	lua.pushcclosure(L, globals_index, 1)
	lua.setfield(L, -2, "__index")
	lua.setmetatable(L, -2)
	lua.setfield(L, lua.REGISTRYINDEX, GLOBALS_KEY)
}

// push_globals pushes the `global` table: global.<Name> is a GLOB's value by editor id, 0 for none.
@(private)
push_globals :: proc(L: ^lua.State) {lua.getfield(L, lua.REGISTRYINDEX, GLOBALS_KEY)}

@(private = "file")
globals_index :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	if vm.ctx.ws == nil || vm.ctx.db == nil {return push_num(L, 0)}
	g, ok := gamedb.global_by_editor_id(vm.ctx.db, to_string(L, 2))
	return push_num(L, worldstate.global_value(vm.ctx.ws, vm.ctx.db, g) if ok else 0)
}

@(private = "file")
open_world :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	lua.createtable(L, 0, len(VERBS))
	for v, i in VERBS {
		lua.pushlightuserdata(L, vm)
		lua.pushinteger(L, lua.Integer(i))
		lua.pushcclosure(L, call_verb, 2)
		lua.setfield(L, -2, v.name)
	}
	return 1
}

// call_verb runs the verb whose index is upvalue 2.
@(private = "file")
call_verb :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	verb := VERBS[lua.tointeger(L, upvalueindex(2))]
	if vm.ctx.ws == nil {return c.int(lua.L_error(L, "world.%s: no world is loaded", verb.name))}
	worldstate.assert_owner(vm.ctx.ws)
	lua.L_checkstack(L, HOST_ROOM, verb.name)
	return verb.fn(vm, L)
}

// ── arguments ────────────────────────────────────────────────────────────────

// ref_arg is argument `i` as a form, PlayerRef as the actor it stands for. Anything else raises an error.
@(private = "file")
ref_arg :: proc(vm: ^VM, i: c.int) -> script.Form_ID {
	form := opt_ref_arg(vm, i)
	if form == 0 {lua.L_argerror(vm.L, i, "a ref is needed")}
	return form
}

@(private = "file")
opt_ref_arg :: proc(vm: ^VM, i: c.int) -> script.Form_ID {
	form, _ := read_ref(vm, vm.L, i)
	return worldstate.resolve(vm.ctx.ws, form)
}

// av_arg is argument `i` as an actor value's canonical name.
@(private = "file")
av_arg :: proc(vm: ^VM, i: c.int) -> string {
	av, ok := worldstate.av_name(vm.ctx.ws, to_string(vm.L, i))
	if !ok {lua.L_argerror(vm.L, i, "no such actor value")}
	return av
}

@(private = "file")
global_arg :: proc(vm: ^VM, i: c.int) -> script.Form_ID {
	g, ok := gamedb.global_by_editor_id(vm.ctx.db, to_string(vm.L, i))
	if !ok {lua.L_argerror(vm.L, i, "no such global")}
	return g
}

@(private = "file")
num_arg :: proc(vm: ^VM, i: c.int) -> f32 {
	return f32(lua.L_checknumber(vm.L, i))
}

// ── results ──────────────────────────────────────────────────────────────────

@(private = "file")
push_vec :: proc(L: ^lua.State, v: [3]f32) -> c.int {
	lua.createtable(L, 0, 3)
	t := lua.gettop(L)
	set_num(L, t, "x", v.x)
	set_num(L, t, "y", v.y)
	set_num(L, t, "z", v.z)
	return 1
}

@(private = "file")
push_num :: proc(L: ^lua.State, v: f32) -> c.int {
	lua.pushnumber(L, lua.Number(v))
	return 1
}

@(private = "file")
push_bool :: proc(L: ^lua.State, v: bool) -> c.int {
	lua.pushboolean(L, b32(v))
	return 1
}

// ── places ───────────────────────────────────────────────────────────────────

// ref(name) is the form "File.esm:012FCD" or an editor id names; nil for none.
@(private = "file")
world_ref :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	form := named_form(vm, 1)
	if form == 0 {lua.pushnil(L)} else {push_ref(L, form)}
	return 1
}

@(private = "file")
world_pos :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_vec(L, worldstate.ref_pos(vm.ctx.ws, vm.ctx.db, ref_arg(vm, 1)))
}

// rot(ref) is in radians, as the engine keeps it (GetAngleZ is in degrees).
@(private = "file")
world_rot :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_vec(L, worldstate.ref_rot(vm.ctx.ws, vm.ctx.db, ref_arg(vm, 1)))
}

@(private = "file")
world_facing :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_vec(L, worldstate.actor_facing(vm.ctx.ws, vm.ctx.db, ref_arg(vm, 1)))
}

@(private = "file")
world_distance :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.ref_distance(vm.ctx.ws, vm.ctx.db, ref_arg(vm, 1), ref_arg(vm, 2)))
}

// socket(actor, name) is { pos =, dir = }, true. An unknown name gives the chest and false.
@(private = "file")
world_socket :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	sock, ok := worldstate.actor_socket(vm.ctx.ws, vm.ctx.db, ref_arg(vm, 1), to_string(L, 2))
	lua.createtable(L, 0, 2)
	push_vec(L, sock.pos)
	lua.setfield(L, -2, "pos")
	push_vec(L, sock.dir)
	lua.setfield(L, -2, "dir")
	return 1 + push_bool(L, ok)
}

// ── actors ───────────────────────────────────────────────────────────────────

@(private = "file")
world_av :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.av_current(vm.ctx.ws, vm.ctx.db, ref_arg(vm, 1), av_arg(vm, 2)))
}

@(private = "file")
world_av_max :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.av_max(vm.ctx.ws, vm.ctx.db, ref_arg(vm, 1), av_arg(vm, 2)))
}

@(private = "file")
world_damage_av :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	actor, av, amount := ref_arg(vm, 1), av_arg(vm, 2), num_arg(vm, 3)
	worldstate.av_damage(vm.ctx.ws, vm.ctx.db, actor, av, amount)
	check_health(vm, actor, av)
	return 0
}

@(private = "file")
world_restore_av :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.av_restore(vm.ctx.ws, ref_arg(vm, 1), av_arg(vm, 2), num_arg(vm, 3))
	return 0
}

@(private = "file")
world_mod_av :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	actor, av, delta := ref_arg(vm, 1), av_arg(vm, 2), num_arg(vm, 3)
	worldstate.av_mod(vm.ctx.ws, actor, av, delta)
	if delta < 0 {check_health(vm, actor, av)}
	return 0
}

// check_health kills an actor whose Health a verb took to 0. No one is the killer.
@(private = "file")
check_health :: proc(vm: ^VM, actor: script.Form_ID, av: string) {
	cc := vm.ctx
	if av == "Health" {script.check_death(&cc, actor, 0)}
}

// has_tag(form, tag): no form has no tags.
@(private = "file")
world_has_tag :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	form := opt_ref_arg(vm, 1)
	return push_bool(L, form != 0 && worldstate.has_tag(vm.ctx.ws, vm.ctx.db, form, to_string(L, 2)))
}

@(private = "file")
world_is_dead :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.is_dead(vm.ctx.ws, vm.ctx.db, ref_arg(vm, 1)))
}

@(private = "file")
world_is_hostile :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.hostile(vm.ctx.ws, vm.ctx.db, ref_arg(vm, 1), ref_arg(vm, 2)))
}

@(private = "file")
world_state :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	states := &vm.ctx.ws.states
	name := actorstate.state_name(states, actorstate.current(states, ref_arg(vm, 1)))
	lua.pushstring(L, strings.clone_to_cstring(name, context.temp_allocator))
	return 1
}

@(private = "file")
world_set_state :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	states := &vm.ctx.ws.states
	actor, name := ref_arg(vm, 1), to_string(L, 2)
	if name == "" {lua.L_argerror(L, 2, "a state's name is needed")}
	return push_bool(L, actorstate.request(states, actor, actorstate.state_id(states, name)))
}

// ── globals ──────────────────────────────────────────────────────────────────

@(private = "file")
world_global :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.global_value(vm.ctx.ws, vm.ctx.db, global_arg(vm, 1)))
}

@(private = "file")
world_set_global :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	g, v := global_arg(vm, 1), num_arg(vm, 2)
	if g == formid.GAME_HOUR {worldstate.set_game_hour(vm.ctx.ws, v)} else {worldstate.set_global(vm.ctx.ws, g, v)}
	return 0
}

// ── effects ──────────────────────────────────────────────────────────────────

// start_effect(effect, target, caster, { magnitude =, duration =, spell =, lasts = }) lands an effect, by
// name or form: its handle, or nil when a hook or the stacking rules stop it. With no duration it
// applies once.
@(private = "file")
world_start_effect :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ws, db := vm.ctx.ws, vm.ctx.db
	e := worldstate.Active_Effect{target = ref_arg(vm, 2), caster = opt_ref_arg(vm, 3)}
	if lua.type(L, 1) == .STRING {
		e.effect, _ = worldstate.form_by_name(ws, db, to_string(L, 1), "magic_effect")
	} else {
		e.effect = opt_ref_arg(vm, 1)
	}
	mgef, is_record := gamedb.magic_effect_of(db, e.effect)
	def, defined := ws.content.effect_defs[e.effect]
	if !is_record && !defined {lua.L_argerror(L, 1, "no such effect")}
	if lua.istable(L, 4) {
		e.magnitude, e.duration = field_num(L, 4, "magnitude"), field_num(L, 4, "duration")
		lua.getfield(L, 4, "lasts")
		e.lasts = bool(lua.toboolean(L, -1))
		lua.getfield(L, 4, "spell")
		e.spell = named_form(vm, -1)
		lua.pop(L, 2)
	}
	if e.spell != 0 {e.item = script.source_item(&vm.ctx, e.spell, e.effect)}
	if !e.lasts {e.taper = def.taper if defined else mgef.info.taper_duration}
	if !defined {e.magnitude = worldstate.resisted(ws, db, e.spell, e.effect, e.target, e.magnitude)}

	if !worldstate.land_effect(ws, db, &e) || !worldstate.stack_effect(ws, db, e) {
		lua.pushnil(L)
		return 1
	}
	h := worldstate.start_effect(ws, e)
	sync_refs(vm)
	push_ref(L, h)
	return 1
}

@(private = "file")
world_dispel :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.end_effect(vm.ctx.ws, ref_arg(vm, 1))
	sync_refs(vm)
	return 0
}

// effects_on(actor) lists the handles of the effects running on it.
@(private = "file")
world_effects_on :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	handles := worldstate.effects_on(vm.ctx.ws, ref_arg(vm, 1))
	lua.createtable(L, c.int(len(handles)), 0)
	n: lua.Integer
	for h in handles {
		if vm.ctx.ws.effects[h].ended {continue}
		push_ref(L, h)
		n += 1
		lua.rawseti(L, -2, n)
	}
	return 1
}

// hook(name, def) is rt.hook at any time. The hook goes at the next new game or load, so a mod that
// always wants it adds it in OnGameLoaded.
@(private = "file")
world_hook :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	name := to_string(L, 1)
	if name == "" {lua.L_argerror(L, 1, "a hook's name is needed")}
	set_hook(vm, name, 2)
	return 0
}
