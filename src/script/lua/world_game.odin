package script_lua

// world.Game, Utility, Debug and Message. Only Message has a receiver, as argument 1.

import "core:c"
import "core:log"
import lua "../../../vendor/lua"
import script ".."
import "../../formid"
import "../../gamedb"
import "../../worldstate"

// Writes that no verb reads back, so no guard can test them. Each needs a paired read
// (mydocs/script-rewrite.md step 2 item 2; the `bucket` column of natives-classified.tsv).
// (hole camera-reads :tags (render unclaimed) :sev gap :needs (view-model)) no camera read for ForceFirstPerson/ForceThirdPerson, SetCameraTarget, ShowFirstPersonGeometry.
// (hole sit-rotation-read :tags (animation unclaimed) :sev gap :needs (animation)) no read for SetSittingRotation.
// (hole save-request-read :tags save :sev gap) no read for RequestSave/RequestAutoSave (queued; nothing says the save ran).
// (hole model-request-read :tags assets :sev gap) no read for RequestModel (queued; nothing says the model loaded).
// (hole ui-reads :tags ui :sev gap) no read for SetInChargen, AddAchievement, Quest.UpdateCurrentInstanceGlobal.
// (hole ini-reads :tags script :sev polish) no read for the four SetINI*; no vanilla or CC script calls them, so only mods notice.

@(private)
WORLD_GAME_VERBS := [?]Class_Verb {
	{"Game", "GetPlayer", game_get_player},
	{"Game", "GetForm", game_get_form},
	{"Game", "GetFormFromFile", game_get_form_from_file},
	{"Game", "GetGameSettingFloat", game_get_setting_float},
	{"Game", "GetGameSettingInt", game_get_setting_int},
	{"Game", "GetGameSettingString", game_get_setting_string},

	{"Game", "FindClosestReferenceOfType", game_find_closest_of_type},
	{"Game", "FindRandomReferenceOfType", game_find_random_of_type},
	{"Game", "FindClosestReferenceOfAnyTypeInList", game_find_closest_in_list},
	{"Game", "FindRandomReferenceOfAnyTypeInList", game_find_random_in_list},
	{"Game", "FindClosestActor", game_find_closest_actor},
	{"Game", "FindRandomActor", game_find_random_actor},

	{"Game", "ForceFirstPerson", game_force_first_person},
	{"Game", "ForceThirdPerson", game_force_third_person},
	{"Game", "SetCameraTarget", game_set_camera_target},
	{"Game", "IsVideoPlaying", game_is_video_playing},

	{"Game", "GetRealHoursPassed", game_get_real_hours_passed},
	{"Utility", "GetCurrentRealTime", utility_get_current_real_time},
	{"Utility", "GetCurrentGameTime", utility_get_current_game_time},
	{"Utility", "IsInMenuMode", utility_is_in_menu_mode},

	{"Message", "Show", message_show},
	{"Message", "Answer", message_answer},
	{"Debug", "Trace", debug_trace},
	{"Debug", "Notification", debug_notification},
}

// ── forms and settings ───────────────────────────────────────────────────────

@(private = "file")
game_get_player :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, formid.PLAYER)
}

@(private = "file")
game_get_form :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, gamedb.form_by_load_id(vm.ctx.db, u32(opt_int_arg(L, 1))))
}

// GetFormFromFile(aiFormID, asFilename): an imported record's form, else a loaded plugin's.
@(private = "file")
game_get_form_from_file :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	id, file := u32(opt_int_arg(L, 1)), opt_str_arg(L, 2)
	if vm.ctx.ids != nil {
		if form, ok := script.resolve_plugin_form(vm.ctx.ids, id, file); ok {return push_opt_ref(L, form)}
	}
	form, _ := gamedb.form_from_file(vm.ctx.db, id, file)
	return push_opt_ref(L, form)
}

@(private = "file")
game_get_setting_float :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, gamedb.setting_float(vm.ctx.db, opt_str_arg(L, 1)))
}

@(private = "file")
game_get_setting_int :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, gamedb.setting_int(vm.ctx.db, opt_str_arg(L, 1)))
}

@(private = "file")
game_get_setting_string :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_str(L, gamedb.setting_string(vm.ctx.db, opt_str_arg(L, 1)))
}

// ── searches ─────────────────────────────────────────────────────────────────

// find_ref reads (form, x, y, z, radius), or (x, y, z, radius) for actors.
@(private = "file")
find_ref :: proc(vm: ^VM, by: script.Find_By, search: type_of(script.find_closest)) -> c.int {
	L := vm.L
	at: c.int = 1 if by == .Actor else 2
	want := opt_ref_arg(vm, 1) if by != .Actor else 0
	return push_opt_ref(L, search(&vm.ctx, by, want, opt_vec_arg(L, at), opt_num_arg(L, at + 3)))
}

@(private = "file")
game_find_closest_of_type :: proc(vm: ^VM, L: ^lua.State) -> c.int {return find_ref(vm, .Base, script.find_closest)}
@(private = "file")
game_find_random_of_type :: proc(vm: ^VM, L: ^lua.State) -> c.int {return find_ref(vm, .Base, script.find_random)}
@(private = "file")
game_find_closest_in_list :: proc(vm: ^VM, L: ^lua.State) -> c.int {return find_ref(vm, .List, script.find_closest)}
@(private = "file")
game_find_random_in_list :: proc(vm: ^VM, L: ^lua.State) -> c.int {return find_ref(vm, .List, script.find_random)}
@(private = "file")
game_find_closest_actor :: proc(vm: ^VM, L: ^lua.State) -> c.int {return find_ref(vm, .Actor, script.find_closest)}
@(private = "file")
game_find_random_actor :: proc(vm: ^VM, L: ^lua.State) -> c.int {return find_ref(vm, .Actor, script.find_random)}

// ── camera and video ─────────────────────────────────────────────────────────

@(private = "file")
game_force_first_person :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	vm.ctx.ws.camera.dist = 0
	return 0
}

@(private = "file")
game_force_third_person :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	camera := &vm.ctx.ws.camera
	camera.dist = max(camera.dist, worldstate.THIRD_MIN)
	return 0
}

@(private = "file")
game_set_camera_target :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	vm.ctx.ws.camera.target = raw_ref_arg(vm, 1)
	return 0
}

// (hole video-player :tags ui :sev gap :needs video-converter) IsVideoPlaying(asFile) reads false; there is no video player, so a wait on a Bink ends at once.
@(private = "file")
game_is_video_playing :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, false)
}

// ── time and menus ───────────────────────────────────────────────────────────

// The real time counts on across saves, so a stored time still subtracts right after a load.
@(private = "file")
utility_get_current_real_time :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, f32(vm.ctx.ws.clock.played))
}

@(private = "file")
game_get_real_hours_passed :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, f32(vm.ctx.ws.clock.played / 3600))
}

@(private = "file")
utility_get_current_game_time :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.global_value(vm.ctx.ws, vm.ctx.db, formid.GAME_DAYS_PASSED))
}

// IsInMenuMode: no handler runs inside a menu (mydocs/script-api.md section 7).
@(private = "file")
utility_is_in_menu_mode :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, false)
}

// ── messages ─────────────────────────────────────────────────────────────────

// Show(afArg1 .. afArg9) gives 0; the button picked comes from Answer.
@(private = "file")
message_show :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	values: [9]f32
	for &v, i in values {v = opt_num_arg(L, c.int(i) + 2)}
	script.show_message(&vm.ctx, opt_ref_arg(vm, 1), values)
	return push_int(L, 0)
}

// Answer is the button picked on the last box of this message, -1 while none.
@(private = "file")
message_answer :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.answer(vm.ctx.ws, opt_ref_arg(vm, 1)))
}

@(private = "file")
debug_trace :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	log.infof("[papyrus] %s", opt_str_arg(L, 1))
	return 0
}

@(private = "file")
debug_notification :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.notify(vm.ctx.ws, opt_str_arg(L, 1))
	return 0
}
