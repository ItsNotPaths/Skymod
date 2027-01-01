package script_lua

// world.ObjectReference: the state, place, links and owner of a placed ref. An instance verb takes
// its receiver as argument 1.

import "core:c"
import "core:math"
import lua "../../../vendor/lua"
import script ".."
import "../../gamedb"
import "../../worldstate"

// (hole anim-natives :tags (animation unclaimed) :sev blocker :needs (animation)) PlayAnimation (296) + PlayAnimationAndWait (309) — no animation system. An absent subsystem's completion predicate must answer DONE or rewrites poll forever.
// (hole anim-natives :tags (animation unclaimed) :sev blocker) the script side rides this subsystem — a guard needs a testable "is this clip done", and whether PlayAnimation completes in one tick is an animation decision. Rewrite those scripts here, not before.
// (hole physics-reads :tags physics :sev gap) no read for SetMotionType, StopTranslation (no IsTranslating), TetherToHorse, Add/RemoveHavokConstraints.

@(private)
WORLD_REF_VERBS := [?]Class_Verb {
	{"ObjectReference", "Disable", objref_disable},
	{"ObjectReference", "Enable", objref_enable},
	{"ObjectReference", "IsDisabled", objref_is_disabled},
	{"ObjectReference", "Is3DLoaded", objref_is_3d_loaded},
	{"ObjectReference", "SetScale", objref_set_scale},
	{"ObjectReference", "GetScale", objref_get_scale},
	{"ObjectReference", "GetWidth", ref_get_width},
	{"ObjectReference", "GetLength", ref_get_length},
	{"ObjectReference", "GetHeight", ref_get_height},
	{"ObjectReference", "PlaceAtMe", objref_place_at_me},
	{"ObjectReference", "PlaceActorAtMe", ref_place_actor_at_me},
	{"ObjectReference", "Delete", objref_delete},
	{"ObjectReference", "DeleteWhenAble", objref_delete_when_able},
	{"ObjectReference", "IsDeleted", ref_is_deleted},
	{"ObjectReference", "Reset", objref_reset},
	{"ObjectReference", "GetBaseObject", objref_get_base_object},
	{"ObjectReference", "GetVoiceType", ref_get_voice_type},
	{"ObjectReference", "CalculateEncounterLevel", ref_calculate_encounter_level},
	{"ObjectReference", "IsAnimRunning", objref_is_anim_running},

	{"ObjectReference", "Lock", objref_lock},
	{"ObjectReference", "IsLocked", objref_is_locked},
	{"ObjectReference", "SetLockLevel", ref_set_lock_level},
	{"ObjectReference", "GetLockLevel", ref_get_lock_level},
	{"ObjectReference", "IsLockBroken", ref_is_lock_broken},
	{"ObjectReference", "GetKey", ref_get_key},
	{"ObjectReference", "SetOpen", objref_set_open},
	{"ObjectReference", "GetOpenState", objref_get_open_state},

	{"ObjectReference", "Activate", objref_activate},
	{"ObjectReference", "BlockActivation", objref_block_activation},
	{"ObjectReference", "IsActivationBlocked", objref_is_activation_blocked},
	{"ObjectReference", "IsActivateChild", ref_is_activate_child},
	{"ObjectReference", "GetTriggerObjectCount", objref_get_trigger_object_count},

	{"ObjectReference", "SetDestroyed", objref_set_destroyed},
	{"ObjectReference", "ClearDestruction", objref_clear_destruction},
	{"ObjectReference", "DamageObject", objref_damage_object},
	{"ObjectReference", "GetCurrentDestructionStage", objref_get_current_destruction_stage},

	{"ObjectReference", "MoveTo", objref_move_to},
	{"ObjectReference", "MoveToWhenUnloaded", objref_move_to_when_unloaded},
	{"ObjectReference", "SetPosition", objref_set_position},
	{"ObjectReference", "GetPositionX", objref_get_position_x},
	{"ObjectReference", "GetPositionY", objref_get_position_y},
	{"ObjectReference", "GetPositionZ", objref_get_position_z},
	{"ObjectReference", "SetAngle", objref_set_angle},
	{"ObjectReference", "GetAngleX", objref_get_angle_x},
	{"ObjectReference", "GetAngleY", objref_get_angle_y},
	{"ObjectReference", "GetAngleZ", objref_get_angle_z},
	{"ObjectReference", "GetHeadingAngle", ref_get_heading_angle},
	{"ObjectReference", "GetDistance", objref_get_distance},
	{"ObjectReference", "PushActorAway", ref_push_actor_away},

	{"ObjectReference", "GetLinkedRef", objref_get_linked_ref},
	{"ObjectReference", "GetNthLinkedRef", objref_get_nth_linked_ref},
	{"ObjectReference", "HasRefType", ref_has_ref_type},
	{"ObjectReference", "GetParentCell", objref_get_parent_cell},
	{"ObjectReference", "GetWorldSpace", objref_get_world_space},
	{"ObjectReference", "GetCurrentLocation", objref_get_current_location},
	{"ObjectReference", "GetEditorLocation", ref_get_editor_location},

	{"ObjectReference", "SetActorOwner", set_owner},
	{"ObjectReference", "GetActorOwner", get_actor_owner},
	{"ObjectReference", "SetFactionOwner", set_owner},
	{"ObjectReference", "GetFactionOwner", get_faction_owner},
}

// ── state ────────────────────────────────────────────────────────────────────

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
self_size :: proc(vm: ^VM) -> [3]f32 {
	return script.ref_size(&vm.ctx, opt_ref_arg(vm, 1))
}

@(private = "file")
ref_get_width :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, self_size(vm).x)}
@(private = "file")
ref_get_length :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, self_size(vm).y)}
@(private = "file")
ref_get_height :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, self_size(vm).z)}

// PlaceAtMe(akFormToPlace, aiCount = 1, abForcePersist = false, abInitiallyDisabled = false) gives the
// last ref placed. Created refs always persist.
@(private = "file")
objref_place_at_me :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	cc := vm_call(vm)
	return push_opt_ref(L, script.place_at_me(&cc, opt_ref_arg(vm, 2), max(1, int(opt_int_arg(L, 3, 1))), opt_bool_arg(L, 5)))
}

// PlaceActorAtMe(ref, base, level_mod = 4, zone = None): the actor's OnInit has run.
@(private = "file")
ref_place_actor_at_me :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	cc := vm_call(vm)
	actor := script.place_actor_at_me(&cc, opt_ref_arg(vm, 2), opt_int_arg(L, 3, 4), opt_ref_arg(vm, 4))
	return push_opt_ref(L, actor)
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
ref_is_deleted :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.ref_deleted(&vm.ctx, opt_ref_arg(vm, 1)))
}

@(private = "file")
objref_reset :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.reset_to_baseline(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private)
objref_get_base_object :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.ref_base(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
ref_get_voice_type :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.actor_traits(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)).voice)
}

// CalculateEncounterLevel(ref, difficulty = 4): the level of the ref's zone; 4 is no difficulty.
@(private = "file")
ref_calculate_encounter_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	zone := gamedb.zone_of(vm.ctx.db, opt_ref_arg(vm, 1))
	return push_int(L, worldstate.encounter_level(vm.ctx.ws, vm.ctx.db, zone, opt_int_arg(L, 2, 4)))
}

// (hole anim-natives :tags (animation unclaimed) :sev blocker) IsAnimRunning(asAnim) reads false; no behaviour graph plays, so a rewritten animation wait ends at once.
@(private = "file")
objref_is_anim_running :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, false)
}

// ── locks and doors ──────────────────────────────────────────────────────────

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
ref_set_lock_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ws, ref := vm.ctx.ws, opt_ref_arg(vm, 1)
	worldstate.set_lock_level(ws, ref, worldstate.ref_cell(ws, vm.ctx.db, ref), u8(clamp(opt_int_arg(L, 2), 0, 255)))
	return 0
}

@(private = "file")
ref_get_lock_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, i32(worldstate.lock_level(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))))
}

// (hole lockpicking :tags (ui player ui-train) :sev gap) IsLockBroken reads false: no pick or bash breaks a lock.
@(private = "file")
ref_is_lock_broken :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_bool(L, false)}

@(private = "file")
ref_get_key :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	lock, _ := gamedb.lock_of(vm.ctx.db, opt_ref_arg(vm, 1))
	return push_opt_ref(L, lock.key)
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

// ── activation ───────────────────────────────────────────────────────────────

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
ref_is_activate_child :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, gamedb.is_activate_child(vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
objref_get_trigger_object_count :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, script.trigger_object_count(&vm.ctx, opt_ref_arg(vm, 1)))
}

// ── destruction ──────────────────────────────────────────────────────────────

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

// ── position ─────────────────────────────────────────────────────────────────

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
objref_set_position :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ref := opt_ref_arg(vm, 1)
	script.place(&vm.ctx, ref, opt_vec_arg(L, 2), worldstate.ref_rot(vm.ctx.ws, vm.ctx.db, ref))
	return 0
}

@(private = "file")
objref_get_position_x :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, self_pos(vm).x)}
@(private = "file")
objref_get_position_y :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, self_pos(vm).y)}
@(private = "file")
objref_get_position_z :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, self_pos(vm).z)}

@(private = "file")
objref_set_angle :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ref := opt_ref_arg(vm, 1)
	script.place(&vm.ctx, ref, worldstate.ref_pos(vm.ctx.ws, vm.ctx.db, ref), opt_vec_arg(L, 2) * math.RAD_PER_DEG)
	return 0
}

// Angles are in degrees.
@(private = "file")
objref_get_angle_x :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(self_rot(vm).x))}

@(private = "file")
objref_get_angle_y :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(self_rot(vm).y))}
@(private = "file")
objref_get_angle_z :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(self_rot(vm).z))}

@(private = "file")
ref_get_heading_angle :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.heading_angle(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
objref_get_distance :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.ref_distance(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

// PushActorAway(ref, actor, force)
@(private = "file")
ref_push_actor_away :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.push_actor(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_num_arg(L, 3))
	return 0
}

// ── links and places ─────────────────────────────────────────────────────────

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
ref_has_ref_type :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, gamedb.has_ref_type(vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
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
ref_get_editor_location :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, gamedb.editor_location(vm.ctx.db, opt_ref_arg(vm, 1)))
}

// ── owners ───────────────────────────────────────────────────────────────────
// Cell shares these.

// set_owner is Set*Owner(ref or cell, owner): None clears it.
@(private)
set_owner :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_owner(vm.ctx.ws, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private)
get_actor_owner :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	o := worldstate.owner(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))
	return push_opt_ref(L, o if gamedb.is_actor(vm.ctx.db, o) else 0)
}

@(private)
get_faction_owner :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	o := worldstate.owner(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))
	_, is_faction := worldstate.faction(vm.ctx.ws, vm.ctx.db, o)
	return push_opt_ref(L, o if is_faction else 0)
}
