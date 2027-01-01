package script_lua

// world.Math and the random numbers of Utility. No receiver. Papyrus angles are in degrees.

import "core:c"
import "core:math"
import "core:math/rand"
import lua "../../../vendor/lua"

@(private)
WORLD_MATH_VERBS := [?]Class_Verb {
	{"Math", "abs", math_abs},
	{"Math", "acos", math_acos},
	{"Math", "asin", math_asin},
	{"Math", "atan", math_atan},
	{"Math", "Ceiling", math_ceiling},
	{"Math", "cos", math_cos},
	{"Math", "DegreesToRadians", math_degrees_to_radians},
	{"Math", "Floor", math_floor},
	{"Math", "pow", math_pow},
	{"Math", "RadiansToDegrees", math_radians_to_degrees},
	{"Math", "sin", math_sin},
	{"Math", "sqrt", math_sqrt},
	{"Math", "tan", math_tan},
	{"Utility", "RandomInt", utility_random_int},
	{"Utility", "RandomFloat", utility_random_float},
}

@(private = "file")
math_abs :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.abs(opt_num_arg(L, 1)))}
@(private = "file")
math_acos :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(math.acos(opt_num_arg(L, 1))))}
@(private = "file")
math_asin :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(math.asin(opt_num_arg(L, 1))))}
@(private = "file")
math_atan :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(math.atan(opt_num_arg(L, 1))))}
@(private = "file")
math_ceiling :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_int(L, i32(math.ceil(opt_num_arg(L, 1))))}
@(private = "file")
math_cos :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.cos(math.to_radians(opt_num_arg(L, 1))))}
@(private = "file")
math_degrees_to_radians :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_radians(opt_num_arg(L, 1)))}
@(private = "file")
math_floor :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_int(L, i32(math.floor(opt_num_arg(L, 1))))}
@(private = "file")
math_pow :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.pow(opt_num_arg(L, 1), opt_num_arg(L, 2)))}
@(private = "file")
math_radians_to_degrees :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(opt_num_arg(L, 1)))}
@(private = "file")
math_sin :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.sin(math.to_radians(opt_num_arg(L, 1))))}
@(private = "file")
math_sqrt :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.sqrt(opt_num_arg(L, 1)))}
@(private = "file")
math_tan :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.tan(math.to_radians(opt_num_arg(L, 1))))}

// RandomInt(aiMin = 0, aiMax = 100): both ends inclusive; a reversed range swaps.
@(private = "file")
utility_random_int :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	lo, hi := opt_int_arg(L, 1), opt_int_arg(L, 2, 100)
	if lo > hi {lo, hi = hi, lo}
	return push_int(L, lo + i32(rand.int63_max(i64(hi) - i64(lo) + 1)))
}

// RandomFloat(afMin = 0, afMax = 1): a reversed range swaps.
@(private = "file")
utility_random_float :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	lo, hi := opt_num_arg(L, 1), opt_num_arg(L, 2, 1)
	if lo > hi {lo, hi = hi, lo}
	return push_num(L, lo + rand.float32() * (hi - lo))
}
