package script_lua

// world.<Class>.<Method> over placed refs, cells, locations, globals, script registrations and the
// Game / Debug / Message basics. An instance verb takes its receiver as argument 1.

import "core:c"
import "core:log"
import "core:math"
import lua "../../../vendor/lua"
import script ".."
import "../../formid"
import "../../gamedb"
import "../../sighthost"
import "../../worldstate"

// (hole anim-natives :tags (animation unclaimed) :sev blocker :needs (animation)) PlayAnimation (296) + PlayAnimationAndWait (309) — no animation system. An absent subsystem's completion predicate must answer DONE or rewrites poll forever.
// (hole anim-natives :tags (animation unclaimed) :sev blocker) the script side rides this subsystem — a guard needs a testable "is this clip done", and whether PlayAnimation completes in one tick is an animation decision. Rewrite those scripts here, not before.

// Writes that no verb reads back, so no guard can test them. Each needs a paired read
// (mydocs/script-rewrite.md step 2 item 2; the `bucket` column of natives-classified.tsv).
// (hole ai-reads :tags ai :sev gap) no read for SetNotShowOnStealthMeter, SetAllowFlyingMountLandingRequests.
// (hole physics-reads :tags physics :sev gap) no read for SetMotionType, StopTranslation (no IsTranslating), TetherToHorse, Add/RemoveHavokConstraints.
// (hole cell-reads :tags world :sev gap) no read for Cell.SetPublic.
// (hole camera-reads :tags (render unclaimed) :sev gap :needs (view-model)) no camera read for ForceFirstPerson/ForceThirdPerson, SetCameraTarget, ShowFirstPersonGeometry.
// (hole sit-rotation-read :tags (animation unclaimed) :sev gap :needs (animation)) no read for SetSittingRotation.
// (hole save-request-read :tags save :sev gap) no read for RequestSave/RequestAutoSave (queued; nothing says the save ran).
// (hole model-request-read :tags assets :sev gap) no read for RequestModel (queued; nothing says the model loaded).
// (hole ui-reads :tags ui :sev gap) no read for SetInChargen, AddAchievement, Quest.UpdateCurrentInstanceGlobal.
// (hole ini-reads :tags script :sev polish) no read for the four SetINI*; no vanilla or CC script calls them, so only mods notice.

@(private)
WORLD_REF_VERBS := [?]Class_Verb {
	{"ObjectReference", "Disable", objref_disable},
	{"ObjectReference", "Enable", objref_enable},
	{"ObjectReference", "IsDisabled", objref_is_disabled},
	{"ObjectReference", "Is3DLoaded", objref_is_3d_loaded},
	{"ObjectReference", "SetScale", objref_set_scale},
	{"ObjectReference", "GetScale", objref_get_scale},
	{"ObjectReference", "Delete", objref_delete},
	{"ObjectReference", "DeleteWhenAble", objref_delete_when_able},
	{"ObjectReference", "MoveToWhenUnloaded", objref_move_to_when_unloaded},
	{"ObjectReference", "MoveTo", objref_move_to},
	{"ObjectReference", "Lock", objref_lock},
	{"ObjectReference", "IsLocked", objref_is_locked},
	{"ObjectReference", "SetOpen", objref_set_open},
	{"ObjectReference", "GetOpenState", objref_get_open_state},
	{"ObjectReference", "Activate", objref_activate},
	{"ObjectReference", "BlockActivation", objref_block_activation},
	{"ObjectReference", "IsActivationBlocked", objref_is_activation_blocked},
	{"ObjectReference", "SetDestroyed", objref_set_destroyed},
	{"ObjectReference", "ClearDestruction", objref_clear_destruction},
	{"ObjectReference", "DamageObject", objref_damage_object},
	{"ObjectReference", "GetCurrentDestructionStage", objref_get_current_destruction_stage},
	{"ObjectReference", "IsAnimRunning", objref_is_anim_running},
	{"ObjectReference", "GetTriggerObjectCount", objref_get_trigger_object_count},
	{"ObjectReference", "GetPositionX", objref_get_position_x},
	{"ObjectReference", "GetPositionY", objref_get_position_y},
	{"ObjectReference", "GetPositionZ", objref_get_position_z},
	{"ObjectReference", "SetPosition", objref_set_position},
	{"ObjectReference", "GetAngleX", objref_get_angle_x},
	{"ObjectReference", "GetAngleY", objref_get_angle_y},
	{"ObjectReference", "GetAngleZ", objref_get_angle_z},
	{"ObjectReference", "SetAngle", objref_set_angle},
	{"ObjectReference", "GetDistance", objref_get_distance},
	{"ObjectReference", "GetLinkedRef", objref_get_linked_ref},
	{"ObjectReference", "GetNthLinkedRef", objref_get_nth_linked_ref},
	{"ObjectReference", "GetParentCell", objref_get_parent_cell},
	{"ObjectReference", "GetWorldSpace", objref_get_world_space},
	{"ObjectReference", "GetCurrentLocation", objref_get_current_location},
	{"ObjectReference", "GetBaseObject", objref_get_base_object},
	{"ObjectReference", "PlaceAtMe", objref_place_at_me},
	{"ObjectReference", "Reset", objref_reset},

	{"Form", "RegisterForSingleUpdate", register_single_update},
	{"Form", "RegisterForUpdate", register_update},
	{"Form", "UnregisterForUpdate", unregister_update},
	{"Form", "RegisterForSingleUpdateGameTime", register_single_update_game_time},
	{"Form", "RegisterForUpdateGameTime", register_update_game_time},
	{"Form", "UnregisterForUpdateGameTime", unregister_update_game_time},
	{"Form", "RegisterForAnimationEvent", register_anim_event},
	{"Form", "UnregisterForAnimationEvent", unregister_anim_event},
	{"Form", "RegisterForLOS", form_register_los},
	{"Form", "RegisterForSingleLOSGain", form_register_single_los_gain},
	{"Form", "RegisterForSingleLOSLost", form_register_single_los_lost},
	{"Form", "UnregisterForLOS", form_unregister_los},
	{"Alias", "RegisterForLOS", form_register_los},
	{"Alias", "RegisterForSingleLOSGain", form_register_single_los_gain},
	{"Alias", "RegisterForSingleLOSLost", form_register_single_los_lost},
	{"Alias", "UnregisterForLOS", form_unregister_los},
	{"ActiveMagicEffect", "RegisterForLOS", form_register_los},
	{"ActiveMagicEffect", "RegisterForSingleLOSGain", form_register_single_los_gain},
	{"ActiveMagicEffect", "RegisterForSingleLOSLost", form_register_single_los_lost},
	{"ActiveMagicEffect", "UnregisterForLOS", form_unregister_los},

	{"Actor", "ShowGiftMenu", actor_show_gift_menu},
	{"Actor", "HasLOS", actor_has_los},
	{"Actor", "GetSightLevel", actor_get_sight_level},
	{"Actor", "IsDetectedBy", actor_is_detected_by},
	{"Actor", "GetActorBase", objref_get_base_object},
	{"Actor", "GetLeveledActorBase", actor_get_leveled_actor_base},
	{"Actor", "Kill", actor_kill},
	{"Actor", "Resurrect", actor_resurrect},
	{"Actor", "IsDead", actor_is_dead},

	{"GlobalVariable", "GetValue", globalvar_get_value},
	{"GlobalVariable", "SetValue", globalvar_set_value},

	{"Cell", "IsAttached", cell_is_attached},
	{"Cell", "Reset", cell_reset},
	{"Location", "IsLoaded", location_is_loaded},
	{"Location", "SetCleared", location_set_cleared},
	{"Location", "IsCleared", location_is_cleared},

	{"Message", "Show", message_show},
	{"Message", "Answer", message_answer},

	{"Game", "GetPlayer", game_get_player},
	{"Game", "ForceFirstPerson", game_force_first_person},
	{"Game", "ForceThirdPerson", game_force_third_person},
	{"Game", "SetCameraTarget", game_set_camera_target},
	{"Game", "GetFormFromFile", game_get_form_from_file},
	{"Game", "IsVideoPlaying", game_is_video_playing},
	{"Game", "FindClosestReferenceOfType", game_find_closest_of_type},
	{"Game", "FindRandomReferenceOfType", game_find_random_of_type},
	{"Game", "FindClosestReferenceOfAnyTypeInList", game_find_closest_in_list},
	{"Game", "FindRandomReferenceOfAnyTypeInList", game_find_random_in_list},
	{"Game", "FindClosestActor", game_find_closest_actor},
	{"Game", "FindRandomActor", game_find_random_actor},
	{"Debug", "Trace", debug_trace},
	{"Debug", "Notification", debug_notification},
	{"Utility", "IsInMenuMode", utility_is_in_menu_mode},
}

// opt_vec_arg is arguments `i` to `i + 2` as x, y, z.
@(private = "file")
opt_vec_arg :: proc(L: ^lua.State, i: c.int) -> [3]f32 {
	return {opt_num_arg(L, i), opt_num_arg(L, i + 1), opt_num_arg(L, i + 2)}
}

// ── ref state ────────────────────────────────────────────────────────────────

@(private = "file")
objref_disable :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.set_disabled(&vm.ctx, opt_ref_arg(vm, 1), true)
	return 0
}

@(private = "file")
objref_enable :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.set_disabled(&vm.ctx, opt_ref_arg(vm, 1), false)
	return 0
}

@(private = "file")
objref_is_disabled :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, !worldstate.ref_enabled(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
objref_is_3d_loaded :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.ref_3d_loaded(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
objref_set_scale :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.set_scale(&vm.ctx, opt_ref_arg(vm, 1), opt_num_arg(L, 2, 1))
	return 0
}

@(private = "file")
objref_get_scale :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.ref_scale(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
objref_delete :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.delete_ref(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
objref_delete_when_able :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.delete_when_able(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
objref_lock :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.lock_ref(&vm.ctx, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
objref_is_locked :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.is_locked(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
objref_set_open :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ref := opt_ref_arg(vm, 1)
	worldstate.set_open(vm.ctx.ws, ref, worldstate.ref_cell(vm.ctx.ws, vm.ctx.db, ref), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
objref_get_open_state :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.open_state(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

// Activate(akActivator, abDefaultProcessingOnly = false)
@(private = "file")
objref_activate :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.activate_ref(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_bool_arg(L, 3)))
}

@(private = "file")
objref_block_activation :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ref := opt_ref_arg(vm, 1)
	worldstate.set_activation_blocked(vm.ctx.ws, ref, worldstate.ref_cell(vm.ctx.ws, vm.ctx.db, ref), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
objref_is_activation_blocked :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.activation_blocked(vm.ctx.ws, opt_ref_arg(vm, 1)))
}

@(private = "file")
objref_set_destroyed :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.destroy_object(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
objref_clear_destruction :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.destroy_object(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), false)
	return 0
}

@(private = "file")
objref_damage_object :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.damage_object(&vm.ctx, opt_ref_arg(vm, 1), opt_num_arg(L, 2))
	return 0
}

// GetCurrentDestructionStage: the stage's index; 0 when it is in none.
@(private = "file")
objref_get_current_destruction_stage :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	stage, _ := worldstate.destruction_stage(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))
	return push_int(L, max(stage, 0))
}

// (hole anim-natives :tags (animation unclaimed) :sev blocker) IsAnimRunning(asAnim) reads false; no behaviour graph plays, so a rewritten animation wait ends at once.
@(private = "file")
objref_is_anim_running :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, false)
}

@(private = "file")
objref_get_trigger_object_count :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, script.trigger_object_count(&vm.ctx, opt_ref_arg(vm, 1)))
}

// PlaceAtMe(akFormToPlace, aiCount = 1, abForcePersist = false, abInitiallyDisabled = false) gives the
// last ref placed. Created refs always persist.
@(private = "file")
objref_place_at_me :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	cc := vm_call(vm)
	return push_opt_ref(L, script.place_at_me(&cc, opt_ref_arg(vm, 2), max(1, int(opt_int_arg(L, 3, 1))), opt_bool_arg(L, 5)))
}

@(private = "file")
objref_reset :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.reset_to_baseline(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

// ── ref position ─────────────────────────────────────────────────────────────

// MoveTo(akTarget, afXOffset, afYOffset, afZOffset, abMatchRotation = true)
@(private = "file")
objref_move_to :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.move_to(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_vec_arg(L, 3), opt_bool_arg(L, 6, true))
	return 0
}

@(private = "file")
objref_move_to_when_unloaded :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.move_when_unloaded(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_vec_arg(L, 3))
	return 0
}

@(private = "file")
self_pos :: proc(vm: ^VM) -> [3]f32 {
	return worldstate.ref_pos(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))
}

@(private = "file")
self_rot :: proc(vm: ^VM) -> [3]f32 {
	return worldstate.ref_rot(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))
}

@(private = "file")
objref_get_position_x :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, self_pos(vm).x)}
@(private = "file")
objref_get_position_y :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, self_pos(vm).y)}
@(private = "file")
objref_get_position_z :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, self_pos(vm).z)}

// Angles are in degrees.
@(private = "file")
objref_get_angle_x :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(self_rot(vm).x))}
@(private = "file")
objref_get_angle_y :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(self_rot(vm).y))}
@(private = "file")
objref_get_angle_z :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(self_rot(vm).z))}

@(private = "file")
objref_set_position :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ref := opt_ref_arg(vm, 1)
	script.place(&vm.ctx, ref, opt_vec_arg(L, 2), worldstate.ref_rot(vm.ctx.ws, vm.ctx.db, ref))
	return 0
}

@(private = "file")
objref_set_angle :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ref := opt_ref_arg(vm, 1)
	script.place(&vm.ctx, ref, worldstate.ref_pos(vm.ctx.ws, vm.ctx.db, ref), opt_vec_arg(L, 2) * math.RAD_PER_DEG)
	return 0
}

@(private = "file")
objref_get_distance :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.ref_distance(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

// ── ref links and places ─────────────────────────────────────────────────────

// GetLinkedRef(apKeyword = None): no keyword is the default link.
@(private = "file")
objref_get_linked_ref :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ref, _ := gamedb.linked_ref(vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return push_opt_ref(L, ref)
}

// GetNthLinkedRef(aiLinkedRef): 1 is GetLinkedRef().
@(private = "file")
objref_get_nth_linked_ref :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, script.nth_linked_ref(&vm.ctx, opt_ref_arg(vm, 1), opt_int_arg(L, 2)))
}

@(private = "file")
objref_get_parent_cell :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, script.parent_cell(&vm.ctx, opt_ref_arg(vm, 1)))
}

@(private = "file")
objref_get_world_space :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	cell, _ := gamedb.cell_by_formid(vm.ctx.db, worldstate.ref_cell(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
	return push_opt_ref(L, cell.world_form_id)
}

@(private = "file")
objref_get_current_location :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.ref_location(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
objref_get_base_object :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.ref_base(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

// ── script registrations ─────────────────────────────────────────────────────
// Form, Alias and ActiveMagicEffect share these: the receiver is whatever handle registers.

@(private)
register_single_update :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.register_update(&vm.ctx.ws.updates, opt_ref_arg(vm, 1), opt_num_arg(L, 2), false)
	return 0
}

@(private)
register_update :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.register_update(&vm.ctx.ws.updates, opt_ref_arg(vm, 1), opt_num_arg(L, 2), true)
	return 0
}

@(private)
unregister_update :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	delete_key(&vm.ctx.ws.updates, opt_ref_arg(vm, 1))
	return 0
}

@(private)
register_single_update_game_time :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.register_update(&vm.ctx.ws.game_updates, opt_ref_arg(vm, 1), opt_num_arg(L, 2), false)
	return 0
}

@(private)
register_update_game_time :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.register_update(&vm.ctx.ws.game_updates, opt_ref_arg(vm, 1), opt_num_arg(L, 2), true)
	return 0
}

@(private)
unregister_update_game_time :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	delete_key(&vm.ctx.ws.game_updates, opt_ref_arg(vm, 1))
	return 0
}

// RegisterForAnimationEvent(akSender, asEventName): true, as nothing here can fail to register.
@(private)
register_anim_event :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.register_anim_event(vm.ctx.ws, raw_ref_arg(vm, 2), opt_ref_arg(vm, 1), opt_str_arg(L, 3))
	return push_bool(L, true)
}

@(private)
unregister_anim_event :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.unregister_anim_event(vm.ctx.ws, raw_ref_arg(vm, 2), opt_ref_arg(vm, 1), opt_str_arg(L, 3))
	return 0
}

// register_los reads (self, akViewer, akTarget).
@(private = "file")
register_los :: proc(vm: ^VM, mode: worldstate.Los_Mode) -> c.int {
	worldstate.register_los(vm.ctx.ws, opt_ref_arg(vm, 1), raw_ref_arg(vm, 2), raw_ref_arg(vm, 3), mode)
	return 0
}

@(private = "file")
form_register_los :: proc(vm: ^VM, L: ^lua.State) -> c.int {return register_los(vm, .Both)}
@(private = "file")
form_register_single_los_gain :: proc(vm: ^VM, L: ^lua.State) -> c.int {return register_los(vm, .Gain)}
@(private = "file")
form_register_single_los_lost :: proc(vm: ^VM, L: ^lua.State) -> c.int {return register_los(vm, .Lost)}

@(private = "file")
form_unregister_los :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.unregister_los(vm.ctx.ws, opt_ref_arg(vm, 1), raw_ref_arg(vm, 2), raw_ref_arg(vm, 3))
	return 0
}

// ── actors ───────────────────────────────────────────────────────────────────

// (hole gift-menu :tags (ui player) :sev gap) no gift menu screen: ShowGiftMenu shows nothing and returns 0 items given, so a follower or child gift ends at once.
@(private = "file")
actor_show_gift_menu :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, 0)
}

@(private = "file")
actor_has_los :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, sighthost.has_los(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

// GetSightLevel(akTarget, aiMode = 0) is ours: how much of the target this actor sees, 0..1, by sighthost.Mode.
@(private = "file")
actor_get_sight_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	mode := opt_int_arg(L, 3)
	if mode < 0 || mode > i32(max(sighthost.Mode)) {return push_num(L, 0)}
	return push_num(L, sighthost.level(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), sighthost.Mode(mode)))
}

// IsDetectedBy(akOther): the other actor is the viewer.
@(private = "file")
actor_is_detected_by :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.detected(vm.ctx.ws, opt_ref_arg(vm, 2), opt_ref_arg(vm, 1)))
}

@(private = "file")
actor_get_leveled_actor_base :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, script.leveled_base(&vm.ctx, opt_ref_arg(vm, 1)))
}

@(private = "file")
actor_kill :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.kill(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private = "file")
actor_resurrect :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.resurrect(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
actor_is_dead :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.is_dead(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

// ── globals, cells and locations ─────────────────────────────────────────────

@(private = "file")
globalvar_get_value :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.global_value(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
globalvar_set_value :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.set_global(&vm.ctx, opt_ref_arg(vm, 1), opt_num_arg(L, 2))
	return 0
}

@(private = "file")
cell_is_attached :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, opt_ref_arg(vm, 1) in vm.ctx.ws.attached)
}

// Cell.Reset: an exterior cannot be reset by a script (CK wiki).
@(private = "file")
cell_reset :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	form := opt_ref_arg(vm, 1)
	if cell, ok := vm.ctx.db.cells[form]; ok && cell.interior {worldstate.ask_reset(vm.ctx.ws, form)}
	return 0
}

@(private = "file")
location_is_loaded :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.location_loaded(&vm.ctx, opt_ref_arg(vm, 1)))
}

@(private = "file")
location_set_cleared :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_in_set(&vm.ctx.ws.cleared, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
location_is_cleared :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, vm.ctx.ws.cleared[opt_ref_arg(vm, 1)])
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

// ── Game, Debug and Utility (no receiver) ────────────────────────────────────

@(private = "file")
game_get_player :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, formid.PLAYER)
}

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

// (hole video-player :tags ui :sev gap :needs video-converter) IsVideoPlaying(asFile) reads false; there is no video player, so a wait on a Bink ends at once.
@(private = "file")
game_is_video_playing :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, false)
}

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

// IsInMenuMode: no handler runs inside a menu (mydocs/script-api.md section 7).
@(private = "file")
utility_is_in_menu_mode :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, false)
}
