package script_lua

// The engine's hook moments (worldstate.Hooks): each run_* gives the hooks for one moment its context, and
// reads back what they changed. Engine layer: no Papyrus here.

import "core:c"
import lua "../../../vendor/lua"
import script ".."
import "../../combat"
import "../../worldstate"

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

// run_own_hit is worldstate.Hooks.own_hit: each behavior of a defined effect runs on_land, then on_hit, on the
// same m and d. Each behavior has its own fx.state.
@(private)
run_own_hit :: proc(data: rawptr, def: ^worldstate.Effect_Def, e: ^worldstate.Active_Effect) -> bool {
	vm := cast(^VM)data
	L := vm.L
	top := lua.gettop(L)
	defer lua.settop(L, top)
	m, d := worldstate.hooked(e.magnitude), worldstate.hooked(e.duration)
	lua.pushnil(L) // for keep_landed
	landed := lua.gettop(L)
	ctx := push_landing(vm, e, m, d)
	set_ref(L, ctx, "caster", e.caster) // what a running effect's fx has besides
	set_ref(L, ctx, "spell", e.spell)
	set_num(L, ctx, "elapsed", 0)
	for &b in def.behaviors {
		if b.hooks.on_land == 0 && b.hooks.on_hit == 0 {continue}
		set_behavior(L, ctx, &b)
		lua.newtable(L)
		lua.setfield(L, ctx, "state")
		if b.hooks.on_land != 0 {run_fn(vm, effect_label(vm, e.effect, &b, "on_land"), b.hooks.on_land, ctx) or_return}
		if b.hooks.on_hit != 0 {run_fn(vm, effect_label(vm, e.effect, &b, "on_hit"), b.hooks.on_hit, ctx) or_return}
		keep_landed(L, landed, ctx, b.id)
	}
	get_hooked(L, "m", &m)
	get_hooked(L, "d", &d)
	e.magnitude, e.duration = worldstate.hooked_value(m), worldstate.hooked_value(d)
	pin_landed(vm, e, landed)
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

// named_form is the form at `idx`: a ref, or the one a string names
// (worldstate.form_by_name). 0 for none.
@(private)
named_form :: proc(vm: ^VM, idx: c.int) -> script.Form_ID {
	form: script.Form_ID
	if lua.type(vm.L, idx) == .STRING {
		form, _ = worldstate.form_by_name(vm.ctx.ws, vm.ctx.db, to_string(vm.L, idx))
	} else {
		form, _ = read_ref(vm, vm.L, idx)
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
