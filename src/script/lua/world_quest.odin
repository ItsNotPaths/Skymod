package script_lua

// world.Quest, Alias, ReferenceAlias, LocationAlias, Scene and the story events of Keyword.

import "core:c"
import lua "../../../vendor/lua"
import script ".."
import "../../formid"
import "../../worldstate"

@(private)
WORLD_QUEST_VERBS := [?]Class_Verb {
	{"Quest", "SetCurrentStageID", quest_set_stage},
	{"Quest", "GetCurrentStageID", quest_get_stage},
	{"Quest", "GetRecentStageID", quest_get_recent_stage},
	{"Quest", "IsStageDone", quest_is_stage_done},
	{"Quest", "SetObjectiveCompleted", quest_set_objective_completed},
	{"Quest", "SetObjectiveDisplayed", quest_set_objective_displayed},
	{"Quest", "SetObjectiveFailed", quest_set_objective_failed},
	{"Quest", "IsObjectiveCompleted", quest_is_objective_completed},
	{"Quest", "IsObjectiveDisplayed", quest_is_objective_displayed},
	{"Quest", "IsObjectiveFailed", quest_is_objective_failed},
	{"Quest", "Start", quest_start},
	{"Quest", "Stop", quest_stop},
	{"Quest", "Reset", quest_reset},
	{"Quest", "SetActive", quest_set_active},
	{"Quest", "IsRunning", quest_is_running},
	{"Quest", "IsActive", quest_is_active},
	{"Quest", "IsStopped", quest_is_stopped},
	{"Quest", "IsStarting", quest_in_transition},
	{"Quest", "IsStopping", quest_in_transition},
	{"Quest", "IsCompleted", quest_is_completed},
	{"Quest", "CompleteQuest", quest_complete},
	{"Quest", "CompleteAllObjectives", quest_complete_all_objectives},
	{"Quest", "FailAllObjectives", quest_fail_all_objectives},
	{"Quest", "GetAlias", quest_get_alias},

	{"Alias", "GetOwningQuest", alias_get_owning_quest},
	{"Alias", "RegisterForSingleUpdate", register_single_update},
	{"Alias", "RegisterForUpdate", register_update},
	{"Alias", "UnregisterForUpdate", unregister_update},
	{"Alias", "RegisterForSingleUpdateGameTime", register_single_update_game_time},
	{"Alias", "RegisterForUpdateGameTime", register_update_game_time},
	{"Alias", "UnregisterForUpdateGameTime", unregister_update_game_time},
	{"Alias", "RegisterForAnimationEvent", register_anim_event},
	{"Alias", "UnregisterForAnimationEvent", unregister_anim_event},
	{"Alias", "RegisterForLOS", form_register_los},
	{"Alias", "RegisterForSingleLOSGain", form_register_single_los_gain},
	{"Alias", "RegisterForSingleLOSLost", form_register_single_los_lost},
	{"Alias", "UnregisterForLOS", form_unregister_los},
	{"ReferenceAlias", "GetReference", alias_get},
	{"ReferenceAlias", "ForceRefTo", alias_force},
	{"ReferenceAlias", "Clear", alias_clear},
	{"ReferenceAlias", "AddInventoryEventFilter", add_item_filter},
	{"ReferenceAlias", "RemoveInventoryEventFilter", remove_item_filter},
	{"ReferenceAlias", "RemoveAllInventoryEventFilters", remove_all_item_filters},
	{"LocationAlias", "GetLocation", alias_get},
	{"LocationAlias", "ForceLocationTo", alias_force},
	{"LocationAlias", "Clear", alias_clear},

	{"Keyword", "SendStoryEvent", keyword_send_story_event},
	{"Keyword", "SendStoryEventAndWait", keyword_send_story_event_and_wait},

	{"Scene", "Start", scene_start},
	{"Scene", "ForceStart", scene_force_start},
	{"Scene", "Stop", scene_stop},
	{"Scene", "IsPlaying", scene_is_playing},
	{"Scene", "IsActionComplete", scene_is_action_complete},
	{"Scene", "GetOwningQuest", scene_get_owning_quest},
	{"ObjectReference", "GetCurrentScene", ref_get_current_scene},
}

// ── stages ───────────────────────────────────────────────────────────────────

@(private = "file")
quest_set_stage :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.set_stage(&vm.ctx, opt_ref_arg(vm, 1), u16(opt_int_arg(L, 2))))
}

// GetCurrentStageID is the highest stage done; GetRecentStageID, not Papyrus, is the last one set.
@(private = "file")
quest_get_stage :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, i32(worldstate.quest_stage(vm.ctx.ws, opt_ref_arg(vm, 1))))
}

@(private = "file")
quest_get_recent_stage :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, i32(worldstate.quest_last_stage(vm.ctx.ws, opt_ref_arg(vm, 1))))
}

@(private = "file")
quest_is_stage_done :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.quest_is_stage_done(vm.ctx.ws, opt_ref_arg(vm, 1), u16(opt_int_arg(L, 2))))
}

// ── objectives ───────────────────────────────────────────────────────────────

// set_objective is Set*(quest, objective, on = true).
@(private = "file")
set_objective :: proc(vm: ^VM, L: ^lua.State, flag: worldstate.Objective_Flag) -> c.int {
	worldstate.quest_set_objective(vm.ctx.ws, opt_ref_arg(vm, 1), u16(opt_int_arg(L, 2)), flag, opt_bool_arg(L, 3, true))
	return 0
}

@(private = "file")
has_objective :: proc(vm: ^VM, L: ^lua.State, flag: worldstate.Objective_Flag) -> c.int {
	return push_bool(L, flag in worldstate.quest_objective(vm.ctx.ws, opt_ref_arg(vm, 1), u16(opt_int_arg(L, 2))))
}

@(private = "file")
quest_set_objective_completed :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_objective(vm, L, .Completed)}
@(private = "file")
quest_set_objective_displayed :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_objective(vm, L, .Displayed)}
@(private = "file")
quest_set_objective_failed :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_objective(vm, L, .Failed)}
@(private = "file")
quest_is_objective_completed :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_objective(vm, L, .Completed)}
@(private = "file")
quest_is_objective_displayed :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_objective(vm, L, .Displayed)}
@(private = "file")
quest_is_objective_failed :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_objective(vm, L, .Failed)}

@(private = "file")
flag_all_objectives :: proc(vm: ^VM, flag: worldstate.Objective_Flag) -> c.int {
	script.flag_all_objectives(&vm.ctx, opt_ref_arg(vm, 1), flag)
	return 0
}

@(private = "file")
quest_complete_all_objectives :: proc(vm: ^VM, L: ^lua.State) -> c.int {return flag_all_objectives(vm, .Completed)}
@(private = "file")
quest_fail_all_objectives :: proc(vm: ^VM, L: ^lua.State) -> c.int {return flag_all_objectives(vm, .Failed)}

// ── run-state ────────────────────────────────────────────────────────────────

@(private = "file")
quest_start :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.request_start(&vm.ctx, opt_ref_arg(vm, 1)))
}

@(private = "file")
quest_stop :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.request_stop(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
quest_reset :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	q := opt_ref_arg(vm, 1)
	if script.reset_quest(&vm.ctx, q) {script.clear_aliases(&vm.ctx, q)}
	return 0
}

@(private = "file")
quest_complete :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.complete_quest(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
quest_set_active :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.quest_set_active(vm.ctx.ws, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
quest_is_active :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	q, ok := worldstate.quest_get(vm.ctx.ws, opt_ref_arg(vm, 1))
	return push_bool(L, ok && q.active)
}

@(private = "file")
quest_is_running :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.quest_running(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
quest_is_stopped :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, !worldstate.quest_running(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

// IsStarting and IsStopping are never true: a quest starts and stops at once.
@(private = "file")
quest_in_transition :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_bool(L, false)}

@(private = "file")
quest_is_completed :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.quest_completed(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

// ── aliases ──────────────────────────────────────────────────────────────────

@(private = "file")
quest_get_alias :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, script.quest_alias(&vm.ctx, opt_ref_arg(vm, 1), u32(opt_int_arg(L, 2))))
}

@(private = "file")
alias_get_owning_quest :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	quest, _, _ := formid.alias_key(opt_ref_arg(vm, 1))
	return push_opt_ref(L, quest)
}

@(private = "file")
alias_get :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, vm.ctx.ws.aliases[opt_ref_arg(vm, 1)])
}

// alias_force keeps PlayerRef as passed, so the alias follows the controlled actor.
@(private = "file")
alias_force :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.enter_alias(&vm.ctx, opt_ref_arg(vm, 1), raw_ref_arg(vm, 2))
	return 0
}

@(private = "file")
alias_clear :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.leave_alias(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

// ── story events ─────────────────────────────────────────────────────────────

// send_story_event is SendStoryEvent*(keyword, location, ref1, ref2, value1, value2). The event keeps
// PlayerRef as passed. A negative value arrives as 0 (CK wiki).
@(private = "file")
send_story_event :: proc(vm: ^VM, L: ^lua.State) -> bool {
	return script.story_event(&vm.ctx, {
		type      = worldstate.STORY_SCRIPT,
		keyword   = opt_ref_arg(vm, 1),
		location1 = raw_ref_arg(vm, 2),
		ref1      = raw_ref_arg(vm, 3),
		ref2      = raw_ref_arg(vm, 4),
		value1    = max(opt_int_arg(L, 5), 0),
		value2    = max(opt_int_arg(L, 6), 0),
	})
}

@(private = "file")
keyword_send_story_event :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	send_story_event(vm, L)
	return 0
}

// SendStoryEventAndWait -> bool answers at once (script-api.md section 4).
@(private = "file")
keyword_send_story_event_and_wait :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, send_story_event(vm, L))
}

// ── scenes ───────────────────────────────────────────────────────────────────

@(private = "file")
scene_start :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.scene_start(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
scene_force_start :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.scene_start(&vm.ctx, opt_ref_arg(vm, 1), force = true)
	return 0
}

@(private = "file")
scene_stop :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if run, ok := &vm.ctx.ws.scenes[opt_ref_arg(vm, 1)]; ok {run.stopping = true}
	return 0
}

@(private = "file")
scene_is_playing :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.scene_playing(vm.ctx.ws, opt_ref_arg(vm, 1)))
}

@(private = "file")
scene_is_action_complete :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.scene_action_done(vm.ctx.ws, opt_ref_arg(vm, 1), u32(opt_int_arg(L, 2))))
}

@(private = "file")
scene_get_owning_quest :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, vm.ctx.db.scenes[opt_ref_arg(vm, 1)].quest)
}

@(private = "file")
ref_get_current_scene :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.scene_of_actor(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}
