package script_lua

// The engine half of `skymod.rt`, the runtime every converted script requires. rt.lua is the
// language half; these are the few things it cannot do without the registry or gamedb.

import "core:c"
import "core:log"
import "core:math"
import "core:reflect"
import "core:slice"
import "core:strings"
import "core:sys/posix"
import lua "../../../vendor/lua"
import script ".."
import "../../combat"
import "../../formats/esm"
import "../../gamedb"
import "../../worldstate"

@(private)
RT_SRC :: #load("rt.lua", string)
@(private)
PARAMS_SRC :: #load("params.lua", string) // generated: tools/pexdump --emit-params

// setup_rt registers the hooks rt.lua calls and makes `require('skymod.rt')` and
// `require('skymod.params')` load them.
@(private)
setup_rt :: proc(vm: ^VM) -> bool {
	L := vm.L
	hooks := [?]struct {
		name: cstring,
		fn:   lua.CFunction,
	}{
		{"__native", rt_native},
		{"__method", rt_method},
		{"__has_method", rt_has_method},
		{"__none_value", rt_none_value},
		{"__is_engine_class", rt_is_engine_class},
		{"__class_of", rt_class_of},
		{"__is_a", rt_is_a},
		{"__warn", rt_warn},
		{"__info", rt_info},
		{"__now", rt_now},
		{"__script_layers", rt_script_layers},
		{"__anim_event", rt_anim_event},
		{"__actor_value", rt_actor_value},
		{"__formula", rt_formula},
		{"__level_up_choice", rt_level_up_choice},
		{"__global", rt_global},
		{"__av_part", rt_av_part},
		{"__seed_spell", rt_seed_spell},
		{"__faction", rt_faction},
		{"__stolen_mark", rt_stolen_mark},
		{"__resolve", rt_resolve},
		{"__ref", rt_ref},
		{"__method_kind", rt_method_kind},
		{"__native_condition", rt_native_condition},
		{"__condition", rt_condition},
		{"__make_zone", rt_zone},
		{"__spawn_hazard", rt_spawn_hazard},
		{"__add_hook", rt_add_hook},
		{"__clear_hooks", rt_clear_hooks},
	}
	for h in hooks {
		lua.pushlightuserdata(L, vm)
		lua.pushcclosure(L, h.fn, 1)
		lua.setglobal(L, h.name)
	}

	return preload(L, "skymod.params", PARAMS_SRC) && preload(L, "skymod.rt", RT_SRC)
}


// __actor_value(name, default, kind) is rt.actor_value's engine half.
@(private)
rt_actor_value :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	kind, ok := gamedb.av_kind_named(to_string(L, 3))
	if !ok {
		log.warnf("script: rt.actor_value(%q): no kind %q (static, latched, pool, timer, stopwatch, gametimer, gamestopwatch)", to_string(L, 1), to_string(L, 3))
		return 0
	}
	worldstate.av_create(vm.ctx.ws, to_string(L, 1), f32(lua.tonumber(L, 2)), kind)
	return 0
}

// __formula(name, src) is rt.formula's engine half.
@(private)
rt_formula :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	name, ok := reflect.enum_from_name(worldstate.Formula_Name, to_string(L, 1))
	if !ok {
		log.warnf("script: rt.formula: no formula named %q", to_string(L, 1))
		return 0
	}
	worldstate.set_formula(vm.ctx.ws, name, to_string(L, 2))
	return 0
}

// __level_up_choice(name, {AV = "formula"}) is rt.level_up_choice's engine half.
@(private)
rt_level_up_choice :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	changes := make(map[string]string, context.temp_allocator)
	if lua.istable(L, 2) {
		lua.pushnil(L)
		for lua.next(L, 2) != 0 {
			changes[strings.clone(to_string(L, -2), context.temp_allocator)] = strings.clone(to_string(L, -1), context.temp_allocator)
			lua.pop(L, 1)
		}
	}
	worldstate.set_level_choice(vm.ctx.ws, to_string(L, 1), changes)
	return 0
}

// __seed_spell(owner, spell, change) is rt.seed_spell's and rt.unseed_spell's engine half.
@(private)
rt_seed_spell :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	owner, _ := ref_form(L, 1)
	spell, _ := ref_form(L, 2)
	worldstate.seed_spell(vm.ctx.ws, owner, spell, i32(lua.tointeger(L, 3)))
	return 0
}

// __stolen_mark(item, marks) is rt.stolen_mark's engine half.
@(private)
rt_stolen_mark :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	item, _ := ref_form(L, 1)
	worldstate.set_stolen_mark(vm.ctx.ws, item, bool(lua.toboolean(L, 2)))
	return 0
}

// __faction(name, def) is rt.faction's engine half: the script faction called `name`, made from
// `def` if there is none (flags, crime, the jail and chest refs, crime_group, ranks, relations).
@(private)
rt_faction :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	ws := vm.ctx.ws
	f: gamedb.Faction
	number :: proc(L: ^lua.State, t: c.int, key: cstring) -> f64 {
		lua.getfield(L, t, key)
		defer lua.pop(L, 1)
		return f64(lua.tonumber(L, -1))
	}
	if lua.getfield(L, 2, "flags") == i32(lua.TTABLE) {
		lua.pushnil(L)
		for lua.next(L, -2) != 0 {
			name := to_string(L, -1)
			if bit, ok := faction_flag(name); ok {f.flags |= bit} else {log.warnf("script: rt.faction(%q): no flag %q", to_string(L, 1), name)}
			lua.pop(L, 1)
		}
	}
	lua.pop(L, 1)
	if lua.getfield(L, 2, "crime") == i32(lua.TTABLE) {
		t := lua.gettop(L)
		f.has_crime = true
		f.crime = {
			murder           = u16(number(L, t, "murder")),
			assault          = u16(number(L, t, "assault")),
			trespass         = u16(number(L, t, "trespass")),
			pickpocket       = u16(number(L, t, "pickpocket")),
			steal_multiplier = f32(number(L, t, "steal_multiplier")),
			escape           = u16(number(L, t, "escape")),
			werewolf         = u16(number(L, t, "werewolf")),
		}
		lua.getfield(L, t, "arrest");f.crime.arrest = bool(lua.toboolean(L, -1));lua.pop(L, 1)
		lua.getfield(L, t, "attack_on_detect");f.crime.attack_on_detect = bool(lua.toboolean(L, -1));lua.pop(L, 1)
	}
	lua.pop(L, 1)
	f.jail, f.follower_wait = field_ref(L, 2, "jail"), field_ref(L, 2, "follower_wait")
	f.stolen_chest, f.player_chest = field_ref(L, 2, "stolen_chest"), field_ref(L, 2, "player_chest")
	f.crime_group, f.jail_outfit = field_ref(L, 2, "crime_group"), field_ref(L, 2, "jail_outfit")
	ranks := make([dynamic]gamedb.Faction_Rank)
	if lua.getfield(L, 2, "ranks") == i32(lua.TTABLE) {
		lua.pushnil(L)
		for lua.next(L, -2) != 0 {
			append(&ranks, gamedb.Faction_Rank{index = u32(lua.tointeger(L, -2)), male_title = to_string(L, -1, context.allocator)})
			lua.pop(L, 1)
		}
	}
	lua.pop(L, 1)
	slice.sort_by(ranks[:], proc(a, b: gamedb.Faction_Rank) -> bool {return a.index < b.index})
	f.ranks = ranks[:]
	id, made := worldstate.make_faction(ws, to_string(L, 1), f)
	if made && lua.getfield(L, 2, "relations") == i32(lua.TTABLE) {
		lua.pushnil(L)
		for lua.next(L, -2) != 0 {
			r := lua.gettop(L)
			other := field_ref(L, r, "faction")
			lua.getfield(L, r, "reaction")
			combat, ok := reflect.enum_from_name(esm.Combat_Reaction, strings.to_pascal_case(to_string(L, -1), context.temp_allocator))
			lua.pop(L, 1)
			lua.getfield(L, r, "mutual")
			mutual := lua.isnil(L, -1) || bool(lua.toboolean(L, -1))
			lua.pop(L, 1)
			if other != 0 && ok {
				rel := gamedb.Faction_Relation{combat = combat, modifier = i32(number(L, r, "modifier"))}
				worldstate.set_relation(ws, id, other, rel)
				if mutual {worldstate.set_relation(ws, other, id, rel)}
			}
			lua.pop(L, 1)
		}
	}
	lua.settop(L, 2)
	push_ref(L, id)
	return 1
}

// FACTION_FLAGS are rt.faction's flag names for the FACT DATA bits.
@(private = "file")
FACTION_FLAGS := [?]struct {
	name: string,
	bit:  u32,
}{
	{"hidden", esm.FACT_HIDDEN_FROM_PC},
	{"special_combat", esm.FACT_SPECIAL_COMBAT},
	{"track_crime", esm.FACT_TRACK_CRIME},
	{"ignore_murder", esm.FACT_IGNORE_MURDER},
	{"ignore_assault", esm.FACT_IGNORE_ASSAULT},
	{"ignore_stealing", esm.FACT_IGNORE_STEALING},
	{"ignore_trespass", esm.FACT_IGNORE_TRESPASS},
	{"ignore_pickpocket", esm.FACT_IGNORE_PICKPOCKET},
	{"ignore_werewolf", esm.FACT_IGNORE_WEREWOLF},
	{"unreported_against_members", esm.FACT_DO_NOT_REPORT_CRIMES},
	{"vendor", esm.FACT_VENDOR},
}

@(private = "file")
faction_flag :: proc(name: string) -> (u32, bool) {
	for f in FACTION_FLAGS {
		if f.name == name {return f.bit, true}
	}
	return 0, false
}

// run_magic_hit is worldstate.Hooks.magic_hit: the magichit hooks run on m and d.
@(private)
run_magic_hit :: proc(data: rawptr, e: ^worldstate.Active_Effect, m, d: ^worldstate.Hooked) -> bool {
	vm := cast(^VM)data
	L := vm.L
	forms := []script.Form_ID{e.effect, e.target} // not the spell: its tags are all its effects'
	if !any_hook(vm, .Magic_Hit, forms) {return true}
	top := lua.gettop(L)
	defer lua.settop(L, top)
	ctx := push_landing(vm, e, m^, d^)
	run_hooks(vm, .Magic_Hit, forms, ctx) or_return
	get_hooked(L, "m", m)
	get_hooked(L, "d", d)
	return true
}

// run_own_hit is worldstate.Hooks.own_hit: a defined effect's on_land, then its on_hit, run on its m and d.
@(private)
run_own_hit :: proc(data: rawptr, def: ^worldstate.Effect_Def, e: ^worldstate.Active_Effect) -> bool {
	vm := cast(^VM)data
	L := vm.L
	own := def.hooks
	if own.on_land == 0 && own.on_hit == 0 {return true}
	top := lua.gettop(L)
	defer lua.settop(L, top)
	m, d := worldstate.hooked(e.magnitude), worldstate.hooked(e.duration)
	ctx := push_landing(vm, e, m, d)
	set_ref(L, ctx, "caster", e.caster) // what a running effect's fx has besides
	set_ref(L, ctx, "spell", e.spell)
	set_num(L, ctx, "elapsed", 0)
	lua.newtable(L)
	lua.setfield(L, ctx, "state")
	if own.on_land != 0 {run_fn(vm, effect_label(vm, e.effect, "on_land"), own.on_land, ctx) or_return}
	if own.on_hit != 0 {run_fn(vm, effect_label(vm, e.effect, "on_hit"), own.on_hit, ctx) or_return}
	get_hooked(L, "m", &m)
	get_hooked(L, "d", &d)
	e.magnitude, e.duration = worldstate.hooked_value(m), worldstate.hooked_value(d)
	keep_landed(vm, e, ctx)
	return true
}

// push_landing pushes the context of an effect that lands, and returns its index.
@(private = "file")
push_landing :: proc(vm: ^VM, e: ^worldstate.Active_Effect, m, d: worldstate.Hooked) -> c.int {
	ctx := push_ctx(vm, .Magic_Hit, e.caster, e.spell)
	set_ref(vm.L, ctx, "target", e.target)
	set_ref(vm.L, ctx, "effect", e.effect)
	set_hooked(vm.L, "m", m)
	set_hooked(vm.L, "d", d)
	return ctx
}

// run_magic_cost is worldstate.Hooks.magic_cost: the magiccost hooks run on `cost`. False refuses the
// cast.
@(private)
run_magic_cost :: proc(data: rawptr, caster, spell: worldstate.Form_ID, cost: ^worldstate.Hooked) -> bool {
	vm := cast(^VM)data
	forms := []script.Form_ID{spell}
	if !any_hook(vm, .Magic_Cost, forms) {return true}
	top := lua.gettop(vm.L)
	defer lua.settop(vm.L, top)
	ctx := push_ctx(vm, .Magic_Cost, caster, spell)
	return run_cost_hooks(vm, .Magic_Cost, forms, ctx, cost)
}

// run_weapon_cost is worldstate.Hooks.weapon_cost: the meleecost or archcost hooks run on an attack's
// Stamina `cost`. False refuses it.
@(private)
run_weapon_cost :: proc(data: rawptr, actor, weapon: worldstate.Form_ID, attack: combat.Attack_Kind, ranged: bool, cost: ^worldstate.Hooked) -> bool {
	vm := cast(^VM)data
	kind: Hook_Kind = .Arch_Cost if ranged else .Melee_Cost
	forms := []script.Form_ID{weapon}
	if !any_hook(vm, kind, forms) {return true}
	top := lua.gettop(vm.L)
	defer lua.settop(vm.L, top)
	ctx := push_ctx(vm, kind, actor, weapon)
	set_attack_kind(vm.L, ctx, attack)
	return run_cost_hooks(vm, kind, forms, ctx, cost)
}

@(private = "file")
run_cost_hooks :: proc(vm: ^VM, kind: Hook_Kind, forms: []script.Form_ID, ctx: c.int, cost: ^worldstate.Hooked) -> bool {
	set_hooked(vm.L, "cost", cost^)
	run_hooks(vm, kind, forms, ctx) or_return
	get_hooked(vm.L, "cost", cost)
	return true
}

// run_weapon_hit is worldstate.Hooks.weapon_hit: the meleehit or archhit hooks fill the attack's parts
// and name the spells it puts on the target. False stops the hit.
@(private)
run_weapon_hit :: proc(data: rawptr, a: ^combat.Attack, ranged: bool, spells: ^[dynamic]worldstate.Form_ID) -> bool {
	vm := cast(^VM)data
	L := vm.L
	kind: Hook_Kind = .Arch_Hit if ranged else .Melee_Hit
	forms := []script.Form_ID{a.weapon, a.target}
	if !any_hook(vm, kind, forms) {return true}

	top := lua.gettop(L)
	defer lua.settop(L, top)
	ctx := push_ctx(vm, kind, a.attacker, a.weapon)
	set_ref(L, ctx, "target", a.target)
	set_attack_kind(L, ctx, a.kind)
	parts := [?]struct {key: cstring, part: ^combat.Part}{
		{"damage", &a.damage},
		{"armor_pen", &a.armor_pen},
		{"crit_chance", &a.crit_chance},
		{"crit_damage", &a.crit_damage},
		{"power_mult", &a.power_mult},
		{"sneak_mult", &a.sneak_mult},
	}
	for p in parts {set_part(L, p.key, p.part^)}
	lua.newtable(L)
	lua.pushlightuserdata(L, vm)
	lua.pushvalue(L, -2)
	lua.pushcclosure(L, hook_apply, 2)
	lua.setfield(L, ctx, "apply")
	lua.setfield(L, ctx, "spells")

	run_hooks(vm, kind, forms, ctx) or_return
	for p in parts {get_part(L, p.key, p.part)}
	if lua.getfield(L, ctx, "spells") == i32(lua.TTABLE) {
		for i in 0 ..< lua.Integer(lua.rawlen(L, -1)) {
			lua.rawgeti(L, -1, i)
			if f, ok := ref_form(L, -1); ok {append(spells, f)}
			lua.pop(L, 1)
		}
	}
	return true
}

// hook_apply is h.apply(spell): it adds a spell, by name or a form, to h.spells (upvalue 2).
@(private = "file")
hook_apply :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	spell := named_form(vm, 1)
	if spell == 0 {return 0}
	push_ref(L, spell)
	lua.rawseti(L, upvalueindex(2), lua.Integer(lua.rawlen(L, upvalueindex(2))))
	return 0
}

// named_form is the form at `idx`: a ref, a script instance's, or the one a string names
// (worldstate.form_by_name). 0 for none.
@(private)
named_form :: proc(vm: ^VM, idx: c.int) -> script.Form_ID {
	form: script.Form_ID
	if lua.type(vm.L, idx) == .STRING {
		form, _ = worldstate.form_by_name(vm.ctx.ws, vm.ctx.db, to_string(vm.L, idx))
	} else {
		form, _ = papyrus_form(vm.L, idx)
	}
	return form
}

// run_armor_hit is worldstate.Hooks.armor_hit: the armorhit hooks run on one worn piece's rating.
@(private)
run_armor_hit :: proc(data: rawptr, wearer, item: worldstate.Form_ID, rating: ^combat.Part) {
	vm := cast(^VM)data
	forms := []script.Form_ID{item}
	if !any_hook(vm, .Armor_Hit, forms) {return}
	top := lua.gettop(vm.L)
	defer lua.settop(vm.L, top)
	ctx := push_ctx(vm, .Armor_Hit, wearer, item)
	set_part(vm.L, "rating", rating^)
	run_hooks(vm, .Armor_Hit, forms, ctx)
	get_part(vm.L, "rating", rating)
}

@(private = "file")
set_attack_kind :: proc(L: ^lua.State, ctx: c.int, kind: combat.Attack_Kind) {
	for k in ([3]struct {key: cstring, bit: combat.Attack_Kind}{{"power", {.Power}}, {"sneak", {.Sneak}}, {"bash", {.Bash}}}) {
		lua.pushboolean(L, b32(k.bit <= kind))
		lua.setfield(L, ctx, k.key)
	}
}

// set_part puts the part { value, add, mult, set } in the table on top of the stack.
@(private = "file")
set_part :: proc(L: ^lua.State, key: cstring, p: combat.Part, value: Maybe(f32) = nil) {
	lua.createtable(L, 0, 4)
	part := lua.gettop(L)
	if v, ok := value.?; ok {set_num(L, part, "value", v)}
	set_num(L, part, "add", p.add)
	set_num(L, part, "mult", p.mult)
	if p.has_set {set_num(L, part, "set", p.set)}
	lua.setfield(L, -2, key)
}

@(private = "file")
set_hooked :: proc(L: ^lua.State, key: cstring, n: worldstate.Hooked) {set_part(L, key, n.part, n.value)}

// get_hooked reads the part `key` of the table on top of the stack, and its value, which a hook may have
// changed.
@(private = "file")
get_hooked :: proc(L: ^lua.State, key: cstring, n: ^worldstate.Hooked) {
	defer lua.pop(L, 1)
	if lua.getfield(L, -1, key) != i32(lua.TTABLE) {return}
	read_part(L, &n.part)
	n.value = field_number(L, "value") or_else n.value
}

// get_part reads the part `key` of the table on top of the stack.
@(private = "file")
get_part :: proc(L: ^lua.State, key: cstring, p: ^combat.Part) {
	if lua.getfield(L, -1, key) == i32(lua.TTABLE) {read_part(L, p)}
	lua.pop(L, 1)
}

// read_part reads the part on top of the stack: add, mult and set.
@(private = "file")
read_part :: proc(L: ^lua.State, p: ^combat.Part) {
	p^ = combat.KEEP
	p.add = field_number(L, "add") or_else p.add
	p.mult = field_number(L, "mult") or_else p.mult
	p.set, p.has_set = field_number(L, "set")
}

// field_number is a number in the table on top of the stack.
@(private = "file")
field_number :: proc(L: ^lua.State, key: cstring) -> (f32, bool) {
	defer lua.pop(L, 1)
	if lua.getfield(L, -1, key) != i32(lua.TNUMBER) {return 0, false}
	return f32(lua.tonumber(L, -1)), true
}

// __global(name) reads the GLOB with that editor id: global.<Name>. 0 for none.
@(private)
rt_global :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	g, ok := gamedb.global_by_editor_id(vm.ctx.db, to_string(L, 1))
	lua.pushnumber(L, lua.Number(worldstate.global_value(vm.ctx.ws, vm.ctx.db, g) if ok else 0))
	return 1
}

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

// __av_part(ref, name, part) reads ref.av.<name>.<part> (worldstate.av_part).
@(private)
rt_av_part :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	form, _ := ref_form(L, 1)
	part, ok := reflect.enum_from_name(worldstate.AV_Part, strings.to_pascal_case(to_string(L, 3), context.temp_allocator))
	if !ok {return c.int(lua.L_error(L, "read an actor value as .av.<Name>.value, .capacity or .amount"))}
	lua.pushnumber(L, lua.Number(worldstate.av_part(vm.ctx.ws, vm.ctx.db, worldstate.resolve(vm.ctx.ws, form), to_string(L, 2), part)))
	return 1
}

// preload compiles `src` and registers it as package.preload[name].
@(private)
preload :: proc(L: ^lua.State, name: cstring, src: string) -> bool {
	chunk := strings.clone_to_cstring(strings.concatenate({"=", string(name)}, context.temp_allocator), context.temp_allocator)
	if lua.L_loadbuffer(L, raw_data(src), len(src), chunk) != .OK {
		log.errorf("lua: %s: %s", name, to_string(L, -1))
		lua.pop(L, 1)
		return false
	}
	lua.getglobal(L, "package")
	lua.getfield(L, -1, "preload")
	lua.pushvalue(L, -3)
	lua.setfield(L, -2, name)
	lua.pop(L, 3)
	return true
}

// __native(class, fn, recv, ...) calls a registry native with `recv` (a ref, or nil/None for a
// global) as its receiver.
@(private)
rt_native :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context

	class := to_string(L, 1)
	fn := to_string(L, 2)
	form, _ := ref_form(L, 3)
	n := int(lua.gettop(L))
	args := make([dynamic]script.Value, 0, max(n - 3, 0), context.temp_allocator)
	for i in 4 ..= n {
		append(&args, to_value(L, c.int(i)))
	}
	cc := vm.ctx
	cc.self = form
	v := script.call(vm.reg, class, fn, &cc, args[:])
	sync_refs(vm)
	push_value(L, v)
	return 1
}

// __method(ref, fn, ...) calls native `fn` on a form, resolved up its engine class chain.
@(private)
rt_method :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	form, _ := ref_form(L, 1)
	v := call_method(vm, L, form, to_string(L, 2), 3)
	sync_refs(vm)
	push_value(L, v)
	return 1
}

// __has_method(ref, fn) reports whether a native `fn` exists on the form's engine class chain.
@(private)
rt_has_method :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	form, _ := ref_form(L, 1)
	_, ok := script.method_class(vm.reg, to_string(L, 2), gamedb.form_kind(vm.ctx.db, form))
	lua.pushboolean(L, b32(ok))
	return 1
}

// __none_value(fn) is what a call named fn returns on None: the native's zero, else None.
@(private)
rt_none_value :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	v, _ := script.none_value(to_string(L, 1))
	push_value(L, v)
	return 1
}

// __is_engine_class(name) reports whether a Papyrus type is an engine class, not a script's.
@(private)
rt_is_engine_class :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	lua.pushboolean(L, b32(script.is_engine_class(to_string(L, 1))))
	return 1
}

// __class_of(ref) names the engine class a ref's methods resolve through.
@(private)
rt_class_of :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	form, _ := ref_form(L, 1)
	chain := engine_chain(vm.ctx.db, vm.ctx.ws, form)
	lua.pushstring(L, strings.clone_to_cstring(chain[0], context.temp_allocator))
	return 1
}

// __is_a(ref, class) reports whether a ref is an instance of an engine class (lowercased name).
@(private)
rt_is_a :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	form, _ := ref_form(L, 1)
	want := to_string(L, 2)
	for class in engine_chain(vm.ctx.db, vm.ctx.ws, form) {
		if strings.equal_fold(class, want) {
			lua.pushboolean(L, true)
			return 1
		}
	}
	lua.pushboolean(L, false)
	return 1
}

@(private)
rt_warn :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	log.warnf("script: %s", to_string(L, 1))
	return 0
}

@(private)
rt_info :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	log.infof("%s", to_string(L, 1))
	return 0
}

// __now() is a steady clock in seconds, for timing handlers. libc's clock_gettime: time.tick_now on
// Linux is a raw syscall, ~0.3 us, and every handler reads the clock twice.
// __make_zone(def) is rt.zone's engine half: it makes the zone and returns its ref.
@(private)
rt_zone :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	z := worldstate.Zone {
		left   = field_num(L, 1, "lifetime"),
		caster = field_ref(L, 1, "caster"),
		spell  = field_ref(L, 1, "spell"),
		every  = field_num(L, 1, "every"),
		burst  = field_num(L, 1, "burst"),
		follow = field_ref(L, 1, "follow"),
	}
	lua.getfield(L, 1, "shape")
	if r := field_num(L, -1, "sphere"); r > 0 {
		z.shape = {half = r, kind = .Sphere}
	} else if lua.getfield(L, -1, "box") == i32(lua.TTABLE) {
		for i in 0 ..< 3 {
			lua.geti(L, -1, lua.Integer(i))
			z.shape.half[i] = f32(lua.tonumber(L, -1)) / 2
			lua.pop(L, 1)
		}
		z.shape.kind = .Box
	}
	lua.settop(L, 1)
	id := worldstate.make_zone(vm.ctx.ws, vm.ctx.db, field_ref(L, 1, "form"), field_ref(L, 1, "at"), z, int(field_num(L, 1, "limit")))
	push_ref(L, id)
	return 1
}

// __spawn_hazard(effect) is rt.spawn_hazard's engine half (worldstate.effect_hazard).
@(private)
rt_spawn_hazard :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	effect, _ := ref_form(L, 1)
	push_ref(L, worldstate.effect_hazard(vm.ctx.ws, vm.ctx.db, effect))
	return 1
}

// __resolve(ref) is the actor PlayerRef stands for; any other ref as it is.
@(private)
rt_resolve :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	form, _ := ref_form(L, 1)
	if vm.ctx.ws != nil {form = worldstate.resolve(vm.ctx.ws, form)}
	push_ref(L, form)
	return 1
}

// __ref(name) is the form a name means, "File.esm:012FCD" or an editor id, as a ref; nil for none.
@(private)
rt_ref :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	form, ok := worldstate.form_by_name(vm.ctx.ws, vm.ctx.db, to_string(L, 1))
	if !ok {return 0}
	push_ref(L, form)
	return 1
}

// __method_kind(ref, name) is what ref:name() calls: "native" for a native on the ref's class chain,
// unless it is a stub the condition function of its name stands in for; then "condition" for a
// condition function; nil for none.
@(private)
rt_method_kind :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	form, _ := ref_form(L, 1)
	name := to_string(L, 2)
	class, declared := script.method_class(vm.reg, name, gamedb.form_kind(vm.ctx.db, form))
	_, condition := esm.condition_function_by_name(name)
	switch {
	case declared && !script.condition_stands_in(vm.reg, class, name): lua.pushstring(L, "native")
	case condition:                                                    lua.pushstring(L, "condition")
	case:                                                              return 0
	}
	return 1
}

// __native_condition(class, fn) reports whether the condition function of that name stands in for
// a native with no body (script.condition_stands_in).
@(private)
rt_native_condition :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	lua.pushboolean(L, b32(script.condition_stands_in(vm.reg, to_string(L, 1), to_string(L, 2))))
	return 1
}

// __condition(ref, name, args...) runs a condition function on ref, its arguments as
// worldstate.condition_param takes them. An Is* or Has* function answers a boolean, the rest a
// number (esm.condition_answers_bool).
@(private)
rt_condition :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	subject, _ := ref_form(L, 1)
	fn, _ := esm.condition_function_by_name(to_string(L, 2))
	info := esm.condition_function(fn)
	params: [2]u64
	for kind, i in info.params {
		idx := c.int(3 + i)
		if lua.isnoneornil(L, idx) {continue}
		arg: worldstate.Condition_Arg
		if f, is_ref := ref_form(L, idx); is_ref {
			arg = f
		} else if lua.type(L, idx) == .NUMBER {
			arg = f64(lua.tonumber(L, idx))
		} else {
			arg = to_string(L, idx)
		}
		v, err := worldstate.condition_param(vm.ctx.ws, vm.ctx.db, kind, arg)
		if err != "" {return c.int(lua.L_error(L, "%s", strings.clone_to_cstring(strings.concatenate({info.name, ": ", err}, context.temp_allocator), context.temp_allocator)))}
		params[i] = v
	}
	v: f32
	if worldstate.condition_call != nil {
		v = worldstate.condition_call(vm.ctx.ws, vm.ctx.db, {function = fn, param1 = params[0], param2 = params[1], param3 = -1}, subject, 0)
	}
	if esm.condition_answers_bool(info.name) {
		lua.pushboolean(L, b32(v != 0))
	} else {
		lua.pushnumber(L, lua.Number(v))
	}
	return 1
}

@(private)
rt_now :: proc "c" (L: ^lua.State) -> c.int {
	ts: posix.timespec
	posix.clock_gettime(.MONOTONIC, &ts)
	lua.pushnumber(L, lua.Number(f64(ts.tv_sec) + f64(ts.tv_nsec) * 1e-9))
	return 1
}

@(private)
ACTOR_CHAIN := []string{"Actor", "ObjectReference", "Form"}
@(private)
OBJECT_REF_CHAIN := []string{"ObjectReference", "Form"}

// engine_chain is a form's engine class chain, most-derived first. A placed or created ref is an
// Actor when its base is an NPC_ (the player ref places NPC_ 0x7); other refs are ObjectReferences.
@(private)
engine_chain :: proc(db: ^gamedb.DB, ws: ^worldstate.World_State, form: script.Form_ID) -> []string {
	form := worldstate.resolve(ws, form) if ws != nil else form // PlayerRef is the controlled actor
	kind := gamedb.form_kind(db, form)
	if kind != .Unknown {
		return script.class_chain(kind)
	}
	if db != nil {
		if r, ok := gamedb.ref_by_formid(db, form); ok && gamedb.is_actor(db, r.base) {
			return ACTOR_CHAIN
		}
		if cr, ok := worldstate.get_created(ws, form); ok && gamedb.is_actor(db, cr.base) {
			return ACTOR_CHAIN
		}
	}
	return OBJECT_REF_CHAIN
}
