package script_lua

// world.Weather. Only SetActive, ForceActive and GetClassification have a receiver.

import "core:c"
import lua "../../../vendor/lua"
import "../../gamedb"
import "../../worldstate"

@(private)
WORLD_WEATHER_VERBS := [?]Class_Verb {
	{"Weather", "GetCurrentWeather", weather_get_current},
	{"Weather", "GetOutgoingWeather", weather_get_outgoing},
	{"Weather", "GetCurrentWeatherTransition", weather_get_transition},
	{"Weather", "GetSkyMode", weather_get_sky_mode},
	{"Weather", "FindWeather", weather_find},
	{"Weather", "ReleaseOverride", weather_release_override},
	{"Weather", "SetActive", weather_set_active},
	{"Weather", "ForceActive", weather_force_active},
	{"Weather", "GetClassification", weather_get_classification},
}

@(private = "file")
weather_get_current :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_opt_ref(L, vm.ctx.ws.weather.current)}
@(private = "file")
weather_get_outgoing :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_opt_ref(L, vm.ctx.ws.weather.outgoing)}
@(private = "file")
weather_get_transition :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, vm.ctx.ws.weather.transition)}

// GetSkyMode: 1 = interior, 3 = full sky.
@(private = "file")
weather_get_sky_mode :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, 1 if vm.ctx.ws.weather.inside else 3)
}

// FindWeather(auiType): 0 pleasant, 1 cloudy, 2 rainy, 3 snow.
@(private = "file")
weather_find :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.find_weather(vm.ctx.ws, vm.ctx.db, gamedb.Weather_Class(opt_int_arg(L, 1, -1) + 1)))
}

@(private = "file")
weather_release_override :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.release_weather_override(vm.ctx.ws)
	return 0
}

// SetActive(abOverride = false, abAccelerate = false)
@(private = "file")
weather_set_active :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.request_weather(vm.ctx.ws, opt_ref_arg(vm, 1), override = opt_bool_arg(L, 2), instant = opt_bool_arg(L, 3))
	return 0
}

// ForceActive(abOverride = false) skips the transition.
@(private = "file")
weather_force_active :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.request_weather(vm.ctx.ws, opt_ref_arg(vm, 1), override = opt_bool_arg(L, 2), instant = true)
	return 0
}

// GetClassification: -1 none, then as FindWeather.
@(private = "file")
weather_get_classification :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, i32(gamedb.weather_classification(vm.ctx.db, opt_ref_arg(vm, 1))) - 1)
}
