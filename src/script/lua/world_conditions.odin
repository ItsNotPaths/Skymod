package script_lua

// The condition functions of records, called by name from Lua (stubs.lua).

import "core:c"
import "core:strings"
import lua "../../../vendor/lua"
import "../../formats/esm"
import "../../worldstate"

// run_condition(ref, name, args...) runs a condition function on ref, its arguments as
// worldstate.condition_param takes them. An Is* or Has* function answers a boolean, the rest a
// number (esm.condition_answers_bool).
@(private)
run_condition :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	if vm.ctx.ws != nil {worldstate.assert_owner(vm.ctx.ws)}
	subject, _ := read_ref(vm, L, 1)
	fn, _ := esm.condition_function_by_name(to_string(L, 2))
	info := esm.condition_function(fn)
	params: [2]u64
	for kind, i in info.params {
		idx := c.int(3 + i)
		if lua.isnoneornil(L, idx) {continue}
		arg: worldstate.Condition_Arg
		if f, is_ref := read_ref(vm, L, idx); is_ref {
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
	if worldstate.condition_call != nil && vm.ctx.ws != nil {
		v = worldstate.condition_call(vm.ctx.ws, vm.ctx.db, {function = fn, param1 = params[0], param2 = params[1], param3 = -1}, subject, 0)
	}
	if esm.condition_answers_bool(info.name) {
		push_bool(L, v != 0)
	} else {
		push_num(L, v)
	}
	return 1
}

// has_condition(name) reports whether a condition function has this name.
@(private)
has_condition :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	_, ok := esm.condition_function_by_name(to_string(L, 1))
	return push_bool(L, ok)
}
