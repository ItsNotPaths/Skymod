package script_lua

// world.TopicInfo, and the dialogue and teammate verbs of Actor and ObjectReference. An instance verb takes
// its receiver as argument 1.

import "core:c"
import lua "../../../vendor/lua"
import "../../worldstate"

@(private)
WORLD_DIALOGUE_VERBS := [?]Class_Verb {
	{"TopicInfo", "GetOwningQuest", topicinfo_get_owning_quest},
	{"ObjectReference", "IsInDialogueWithPlayer", objref_is_in_dialogue_with_player},
	{"Actor", "GetDialogueTarget", actor_get_dialogue_target},
	{"Actor", "SetPlayerTeammate", actor_set_player_teammate},
	{"Actor", "IsPlayerTeammate", actor_is_player_teammate},
	{"Actor", "AllowPCDialogue", actor_allow_pc_dialogue},
}

@(private = "file")
topicinfo_get_owning_quest :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	db := vm.ctx.db
	return push_opt_ref(L, db.topics[db.infos[opt_ref_arg(vm, 1)].topic].quest)
}

@(private = "file")
self_talks_to_player :: proc(vm: ^VM) -> bool {
	self := opt_ref_arg(vm, 1)
	return self != 0 && vm.ctx.ws.talking == self
}

@(private = "file")
objref_is_in_dialogue_with_player :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, self_talks_to_player(vm))
}

// GetDialogueTarget: only the player's conversation exists, so the target is the player or None.
@(private = "file")
actor_get_dialogue_target :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, vm.ctx.ws.player if self_talks_to_player(vm) else 0)
}

// (hole teammate-behavior :tags (ai player) :sev gap) a teammate is only a saved flag that dialogue reads, and a summoned or raised actor (worldstate.command) only fights: neither follows, shares crimes or uses the player's commands, and SetNoFavorAllowed has nothing to read it. Leaning (not final): a Follow package the engine applies, so mods can change it; out of combat that is A* with the player as the goal.
// SetPlayerTeammate(abTeammate = true, abCanDoFavor = true)
@(private = "file")
actor_set_player_teammate :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_in_set(&vm.ctx.ws.teammates, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
actor_is_player_teammate :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, opt_ref_arg(vm, 1) in vm.ctx.ws.teammates)
}

// AllowPCDialogue(abTalk = true): false and the actor will not talk to the player.
@(private = "file")
actor_allow_pc_dialogue :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_in_set(&vm.ctx.ws.no_pc_dialogue, opt_ref_arg(vm, 1), !opt_bool_arg(L, 2, true))
	return 0
}
