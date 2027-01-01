package script_lua

// world.<Class>.<Method> over actors and their bases: traits, senses, actor values, perks, factions, AI orders,
// crime, levels and encounter zones. An instance verb takes its receiver as argument 1.

import "core:c"
import "core:log"
import "core:strings"
import lua "../../../vendor/lua"
import script ".."
import "../../actorstate"
import "../../formats/esm"
import "../../formid"
import "../../gamedb"
import "../../sighthost"
import "../../worldstate"

// (hole look-at-target :tags (threading animation ai unclaimed) :sev gap :needs (anim-state-snapshot)) SetLookAt has no store. Wanted: a look-at target per actor on the sim (script or AI), published in the actor view; main applies the head turn when it samples.
// (hole look-at :tags (ai animation unclaimed) :sev gap :needs animation) SetLookAt and ClearLookAt are stubs: no head tracking.
// (hole ai-reads :tags ai :sev gap) no read for SetNotShowOnStealthMeter, SetAllowFlyingMountLandingRequests.
@(private)
WORLD_ACTOR_VERBS := [?]Class_Verb {
	{"Actor", "GetActorBase", objref_get_base_object},
	{"Actor", "GetLeveledActorBase", actor_get_leveled_actor_base},
	{"Actor", "GetRace", actor_get_race},
	{"Actor", "SetGhost", set_ghost},
	{"Actor", "IsGhost", is_ghost},
	{"Actor", "IsEssential", is_essential},
	{"ActorBase", "GetRace", base_get_race},
	{"ActorBase", "GetSex", base_get_sex},
	{"ActorBase", "GetClass", base_get_class},
	{"ActorBase", "GetDeadCount", base_get_dead_count},
	{"ActorBase", "SetEssential", set_essential},
	{"ActorBase", "IsEssential", is_essential},
	{"ActorBase", "SetProtected", set_protected},
	{"ActorBase", "IsProtected", is_protected},
	{"ActorBase", "SetInvulnerable", set_invulnerable},
	{"ActorBase", "IsInvulnerable", is_invulnerable},
	{"ActorBase", "IsUnique", is_unique},

	{"Actor", "HasLOS", actor_has_los},
	{"Actor", "GetSightLevel", actor_get_sight_level},
	{"Actor", "IsDetectedBy", actor_is_detected_by},

	{"Actor", "ShowGiftMenu", actor_show_gift_menu},
	{"ActorBase", "GetGiftFilter", base_get_gift_filter},

	{"Actor", "Kill", actor_kill},
	{"Actor", "Resurrect", actor_resurrect},
	{"Actor", "IsDead", actor_is_dead},
	{"Actor", "GetKiller", actor_get_killer},
	{"Actor", "StartDeferredKill", actor_start_deferred_kill},
	{"Actor", "EndDeferredKill", actor_end_deferred_kill},
	{"Actor", "SetCriticalStage", actor_set_critical_stage},
	{"Actor", "AttachAshPile", actor_attach_ash_pile},
	{"ObjectReference", "SetActorCause", objref_set_actor_cause},

	{"Actor", "GetActorValue", actor_get_av},
	{"Actor", "GetBaseActorValue", actor_get_base_av},
	{"Actor", "GetActorValueMax", actor_get_av_max},
	{"Actor", "GetActorValuePercentage", actor_get_av_percentage},
	{"Actor", "SetActorValue", actor_set_av},
	{"Actor", "ModActorValue", actor_mod_av},
	{"Actor", "ForceActorValue", actor_force_av},
	{"Actor", "DamageActorValue", actor_damage_av},
	{"Actor", "RestoreActorValue", actor_restore_av},
	{"Actor", "SetActorValueCap", actor_set_av_cap},

	{"Actor", "AddPerk", actor_add_perk},
	{"Actor", "RemovePerk", actor_remove_perk},
	{"Actor", "HasPerk", actor_has_perk},

	{"Actor", "IsInFaction", actor_is_in_faction},
	{"Actor", "SetFactionRank", actor_set_faction_rank},
	{"Actor", "ModFactionRank", actor_mod_faction_rank},
	{"Actor", "GetFactionRank", actor_get_faction_rank},
	{"Actor", "IsGuard", actor_is_guard},
	{"Actor", "RemoveFromFaction", actor_remove_from_faction},
	{"Actor", "RemoveFromAllFactions", actor_remove_from_all_factions},
	{"Actor", "GetCrimeFaction", actor_get_crime_faction},
	{"Actor", "SetCrimeFaction", actor_set_crime_faction},
	{"Actor", "GetRelationshipRank", actor_get_relationship_rank},
	{"Actor", "SetRelationshipRank", actor_set_relationship_rank},
	{"Actor", "GetHighestRelationshipRank", actor_get_highest_relationship_rank},
	{"Actor", "GetLowestRelationshipRank", actor_get_lowest_relationship_rank},
	{"Actor", "HasFamilyRelationship", actor_has_family_relationship},
	{"Actor", "HasParentRelationship", actor_has_parent_relationship},

	{"Actor", "IsSneaking", actor_is_sneaking},
	{"Actor", "StartSneaking", actor_start_sneaking},
	{"Actor", "GetSitState", actor_get_sit_state},
	{"Actor", "GetSleepState", actor_get_sleep_state},
	{"Actor", "SetAllowFlying", actor_set_allow_flying},
	{"Actor", "SetAllowFlyingEx", actor_set_allow_flying},
	{"Actor", "IsAllowedToFly", actor_is_allowed_to_fly},

	{"Actor", "EvaluatePackage", actor_evaluate_package},
	{"Actor", "GetCurrentPackage", actor_get_current_package},
	{"Package", "GetTemplate", package_get_template},
	{"Actor", "MoveToPackageLocation", actor_move_to_package_location},
	{"Actor", "PathToReference", actor_path_to},
	{"Actor", "PathTo", actor_path_to},
	{"Actor", "IsPathingTo", actor_is_pathing_to},
	{"Actor", "SetDontMove", actor_set_dont_move},
	{"Actor", "SetRestrained", actor_set_restrained},
	{"Actor", "KeepOffsetFromActor", actor_keep_offset_from_actor},
	{"Actor", "ClearKeepOffsetFromActor", actor_clear_keep_offset_from_actor},
	{"Actor", "StartCombat", actor_start_combat},
	{"Actor", "StopCombat", actor_stop_combat},
	{"Actor", "IsInCombat", actor_is_in_combat},
	{"Actor", "GetCombatTarget", actor_get_combat_target},

	{"Faction", "GetReaction", faction_get_reaction},
	{"Faction", "SetReaction", faction_set_reaction},
	{"Faction", "ModReaction", faction_mod_reaction},
	{"Faction", "SetEnemy", faction_set_enemy},
	{"Faction", "SetAlly", faction_set_ally},
	{"Faction", "GetCrimeGold", faction_get_crime_gold},
	{"Faction", "GetCrimeGoldViolent", faction_get_crime_gold_violent},
	{"Faction", "GetCrimeGoldNonViolent", faction_get_crime_gold_nonviolent},
	{"Faction", "SetCrimeGold", faction_set_crime_gold},
	{"Faction", "SetCrimeGoldViolent", faction_set_crime_gold_violent},
	{"Faction", "ModCrimeGold", faction_mod_crime_gold},
	{"Faction", "CanPayCrimeGold", faction_can_pay_crime_gold},
	{"Faction", "PlayerPayCrimeGold", faction_player_pay_crime_gold},
	{"Faction", "SetPlayerEnemy", faction_set_player_enemy},
	{"Faction", "SendPlayerToJail", faction_send_player_to_jail},
	{"Faction", "SendAssaultAlarm", faction_send_assault_alarm},
	{"Actor", "SendAssaultAlarm", actor_send_assault_alarm},
	{"Actor", "StopCombatAlarm", actor_stop_combat_alarm},
	{"Actor", "SetPlayerResistingArrest", actor_set_player_resisting_arrest},
	{"Actor", "IsTrespassing", actor_is_trespassing},
	{"ObjectReference", "SendStealAlarm", objref_send_steal_alarm},
	{"Game", "SetPlayerReportCrime", game_set_player_report_crime},
	{"Game", "ServeTime", game_serve_time},

	{"Actor", "GetBribeAmount", actor_get_bribe_amount},
	{"Actor", "IsBribed", actor_is_bribed},
	{"Actor", "SetBribed", actor_set_bribed},
	{"Actor", "IsIntimidated", actor_is_intimidated},
	{"Actor", "SetIntimidated", actor_set_intimidated},
	{"Actor", "WillIntimidateSucceed", actor_will_intimidate_succeed},

	{"Actor", "GetLevel", actor_get_level},
	{"Game", "AdvanceSkill", game_advance_skill},
	{"Game", "IncrementSkill", game_increment_skill},
	{"Game", "IncrementSkillBy", game_increment_skill_by},
	{"Game", "AddPerkPoints", game_add_perk_points},
	{"Form", "RegisterForLevelUp", form_register_level_up},
	{"Form", "UnregisterForLevelUp", form_unregister_level_up},
	{"Alias", "RegisterForLevelUp", form_register_level_up},
	{"Alias", "UnregisterForLevelUp", form_unregister_level_up},
	{"ActiveMagicEffect", "RegisterForLevelUp", form_register_level_up},
	{"ActiveMagicEffect", "UnregisterForLevelUp", form_unregister_level_up},

	{"Game", "GetEncounterZoneLevel", game_get_zone_level},
	{"Game", "SetEncounterZoneLevel", game_set_zone_level},
	{"Game", "GetEncounterZoneMinLevel", game_get_zone_min_level},
	{"Game", "GetEncounterZoneMaxLevel", game_get_zone_max_level},
	{"Game", "SetEncounterZoneRange", game_set_zone_range},
	{"Form", "RegisterForZoneLevelSet", form_register_zone_level_set},
	{"Form", "UnregisterForZoneLevelSet", form_unregister_zone_level_set},
	{"Alias", "RegisterForZoneLevelSet", form_register_zone_level_set},
	{"Alias", "UnregisterForZoneLevelSet", form_unregister_zone_level_set},
	{"ActiveMagicEffect", "RegisterForZoneLevelSet", form_register_zone_level_set},
	{"ActiveMagicEffect", "UnregisterForZoneLevelSet", form_unregister_zone_level_set},
}

// ── traits ───────────────────────────────────────────────────────────────────

@(private = "file")
actor_get_leveled_actor_base :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, script.leveled_base(&vm.ctx, opt_ref_arg(vm, 1)))
}

@(private = "file")
actor_get_race :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.actor_traits(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)).race)
}

@(private = "file")
base_get_race :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	base, _ := gamedb.actor_base(vm.ctx.db, opt_ref_arg(vm, 1))
	return push_opt_ref(L, base.race)
}

// GetSex: 0 male, 1 female.
@(private = "file")
base_get_sex :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	female := gamedb.actor_traits(vm.ctx.db, opt_ref_arg(vm, 1)).flags & esm.ACBS_FEMALE != 0
	return push_int(L, i32(female))
}

@(private = "file")
base_get_class :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, gamedb.template_part(vm.ctx.db, opt_ref_arg(vm, 1), esm.ACBS_TEMPLATE_STATS).class)
}

@(private = "file")
base_get_dead_count :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.dead_count(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

// set_flag is Set*(actor or base, on = true) over an ACBS flag.
@(private = "file")
set_flag :: proc(vm: ^VM, L: ^lua.State, bit: u32) -> c.int {
	worldstate.set_actor_flag(vm.ctx.ws, opt_ref_arg(vm, 1), bit, opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
has_flag :: proc(vm: ^VM, L: ^lua.State, bit: u32) -> c.int {
	return push_bool(L, worldstate.actor_flag(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), bit))
}

@(private = "file")
set_ghost :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_flag(vm, L, esm.ACBS_GHOST)}
@(private = "file")
is_ghost :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_flag(vm, L, esm.ACBS_GHOST)}
@(private = "file")
set_essential :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_flag(vm, L, esm.ACBS_ESSENTIAL)}
@(private = "file")
is_essential :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_flag(vm, L, esm.ACBS_ESSENTIAL)}
@(private = "file")
set_protected :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_flag(vm, L, esm.ACBS_PROTECTED)}
@(private = "file")
is_protected :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_flag(vm, L, esm.ACBS_PROTECTED)}
@(private = "file")
set_invulnerable :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_flag(vm, L, esm.ACBS_INVULNERABLE)}
@(private = "file")
is_invulnerable :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_flag(vm, L, esm.ACBS_INVULNERABLE)}
@(private = "file")
is_unique :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_flag(vm, L, esm.ACBS_UNIQUE)}

// ── senses ───────────────────────────────────────────────────────────────────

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

// ── gifts ────────────────────────────────────────────────────────────────────

// (hole gift-menu :tags (ui player) :sev gap) no gift menu screen: ShowGiftMenu shows nothing and returns 0 items given, so a follower or child gift ends at once.
@(private = "file")
actor_show_gift_menu :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, 0)
}

@(private = "file")
base_get_gift_filter :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	base, _ := gamedb.actor_base(vm.ctx.db, opt_ref_arg(vm, 1))
	return push_opt_ref(L, base.gift_filter)
}

// ── death ────────────────────────────────────────────────────────────────────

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

@(private = "file")
actor_get_killer :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, vm.ctx.ws.killers[opt_ref_arg(vm, 1)])
}

// StartDeferredKill: the actor does not die at 0 Health until EndDeferredKill.
@(private = "file")
actor_start_deferred_kill :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	vm.ctx.ws.deferred_kills[opt_ref_arg(vm, 1)] = true
	return 0
}

@(private = "file")
actor_end_deferred_kill :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.end_deferred_kill(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
actor_set_critical_stage :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.set_critical_stage(&vm.ctx, opt_ref_arg(vm, 1), opt_int_arg(L, 2))
	return 0
}

@(private = "file")
actor_attach_ash_pile :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.attach_ash_pile(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

// SetActorCause(akActor): hits and kills by this ref (a trap) count as that actor's.
@(private = "file")
objref_set_actor_cause :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ref, actor := opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)
	if actor != 0 {vm.ctx.ws.causes[ref] = actor} else {delete_key(&vm.ctx.ws.causes, ref)}
	return 0
}

// ── actor values ─────────────────────────────────────────────────────────────
// An unknown name warns once; a read gives 0 and a write is dropped.

// known_av is argument `i` as an actor value's canonical name. Unlike av_arg it raises no error.
@(private = "file")
known_av :: proc(vm: ^VM, i: c.int) -> (string, bool) {
	name := opt_str_arg(vm.L, i)
	av, ok := worldstate.av_name(vm.ctx.ws, name)
	if !ok {
		key := strings.concatenate({"av:", strings.to_lower(name, context.temp_allocator)}, context.temp_allocator)
		warn_once(vm, key, "unknown actor value %q", name)
	}
	return av, ok
}

@(private = "file")
actor_get_av :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	av, ok := known_av(vm, 2)
	return push_num(L, worldstate.av_current(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), av) if ok else 0)
}

@(private = "file")
actor_get_base_av :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	av, ok := known_av(vm, 2)
	return push_num(L, worldstate.av_base(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), av) if ok else 0)
}

@(private = "file")
actor_get_av_max :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	av, ok := known_av(vm, 2)
	return push_num(L, worldstate.av_max(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), av) if ok else 0)
}

@(private = "file")
actor_get_av_percentage :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	av, ok := known_av(vm, 2)
	return push_num(L, script.av_percent(&vm.ctx, opt_ref_arg(vm, 1), av) if ok else 0)
}

@(private = "file")
actor_set_av :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if av, ok := known_av(vm, 2); ok {worldstate.av_set_base(vm.ctx.ws, opt_ref_arg(vm, 1), av, opt_num_arg(L, 3))}
	return 0
}

@(private = "file")
actor_mod_av :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if av, ok := known_av(vm, 2); ok {worldstate.av_mod(vm.ctx.ws, opt_ref_arg(vm, 1), av, opt_num_arg(L, 3))}
	return 0
}

@(private = "file")
actor_force_av :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if av, ok := known_av(vm, 2); ok {worldstate.av_force(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), av, opt_num_arg(L, 3))}
	return 0
}

@(private = "file")
actor_damage_av :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if av, ok := known_av(vm, 2); ok {script.damage_av(&vm.ctx, opt_ref_arg(vm, 1), av, opt_num_arg(L, 3))}
	return 0
}

@(private = "file")
actor_restore_av :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if av, ok := known_av(vm, 2); ok {worldstate.av_restore(vm.ctx.ws, opt_ref_arg(vm, 1), av, opt_num_arg(L, 3))}
	return 0
}

// SetActorValueCap(asValueName, afCap) is ours: the soft cap training stops at, a skill's or a pool's.
@(private = "file")
actor_set_av_cap :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	av, ok := known_av(vm, 2)
	if ok && !worldstate.av_set_cap(vm.ctx.ws, opt_ref_arg(vm, 1), av, opt_num_arg(L, 3, gamedb.SKILL_CAP)) {
		log.warnf("script: SetActorValueCap(%q): a static actor value has no cap", av)
	}
	return 0
}

// ── perks ────────────────────────────────────────────────────────────────────

@(private = "file")
actor_add_perk :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.add_perk(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private = "file")
actor_remove_perk :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.remove_perk(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private = "file")
actor_has_perk :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.perk_has(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

// ── factions and relationships ───────────────────────────────────────────────

@(private = "file")
actor_is_in_faction :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.in_faction(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

// SetFactionRank(akFaction, aiRank) also makes the actor a member.
@(private = "file")
actor_set_faction_rank :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.faction_set_rank(vm.ctx.ws, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_int_arg(L, 3))
	return 0
}

@(private = "file")
actor_mod_faction_rank :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.mod_faction_rank(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_int_arg(L, 3))
	return 0
}

// GetFactionRank is -1 for an actor not in the faction.
@(private = "file")
actor_get_faction_rank :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	rank, ok := worldstate.faction_rank(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return push_int(L, rank if ok else -1)
}

@(private = "file")
actor_remove_from_faction :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.faction_remove(vm.ctx.ws, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private = "file")
actor_remove_from_all_factions :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.faction_remove_all(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
actor_get_crime_faction :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.crime_faction(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
actor_set_crime_faction :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_crime_faction(vm.ctx.ws, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private = "file")
actor_get_relationship_rank :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.rel_rank(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
actor_set_relationship_rank :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.rel_set(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_int_arg(L, 3))
	return 0
}

@(private = "file")
actor_is_guard :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.in_faction(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), formid.IS_GUARD_FACTION))
}

@(private = "file")
actor_get_highest_relationship_rank :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	_, highest := worldstate.rel_rank_range(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))
	return push_int(L, highest)
}

@(private = "file")
actor_get_lowest_relationship_rank :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	lowest, _ := worldstate.rel_rank_range(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))
	return push_int(L, lowest)
}

// HasFamilyRelationship(actor, other = None)
@(private = "file")
actor_has_family_relationship :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	association := worldstate.rel_association(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return push_bool(L, gamedb.association_is_family(vm.ctx.db, association))
}

@(private = "file")
actor_has_parent_relationship :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.rel_is_parent(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

// ── stance and movement ──────────────────────────────────────────────────────

@(private = "file")
actor_is_sneaking :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, actorstate.current(&vm.ctx.ws.states, opt_ref_arg(vm, 1)) == actorstate.SNEAK)
}

@(private = "file")
actor_start_sneaking :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	actorstate.request(&vm.ctx.ws.states, opt_ref_arg(vm, 1), actorstate.SNEAK)
	return 0
}

@(private = "file")
actor_get_sit_state :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, actorstate.sit_state(&vm.ctx.ws.states, opt_ref_arg(vm, 1)))
}

@(private = "file")
actor_get_sleep_state :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, actorstate.sleep_state(&vm.ctx.ws.states, opt_ref_arg(vm, 1)))
}

// SetAllowFlying(abAllowed = true); SetAllowFlyingEx's first argument is the same.
@(private = "file")
actor_set_allow_flying :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_allow_flying(vm.ctx.ws, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
actor_is_allowed_to_fly :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.allowed_to_fly(vm.ctx.ws, opt_ref_arg(vm, 1)))
}

// ── AI orders ────────────────────────────────────────────────────────────────
// The AI takes them at its next tick.

@(private = "file")
actor_evaluate_package :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	vm.ctx.ws.ai.evaluate[opt_ref_arg(vm, 1)] = true
	return 0
}

@(private = "file")
actor_get_current_package :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, vm.ctx.ws.ai.packages[opt_ref_arg(vm, 1)])
}

@(private = "file")
actor_move_to_package_location :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	vm.ctx.ws.ai.to_package[opt_ref_arg(vm, 1)] = true
	return 0
}

// PathTo(to, speed = 0.5) starts a walk to `to` and returns; IsPathingTo(to) is its guard.
// PathToReference is the same: it never blocks (mydocs/script-api.md).
@(private = "file")
actor_path_to :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	to := raw_ref_arg(vm, 2)
	if to != 0 {vm.ctx.ws.ai.paths[opt_ref_arg(vm, 1)] = {to, opt_num_arg(L, 3, 0.5)}}
	return push_bool(L, to != 0)
}

@(private = "file")
actor_is_pathing_to :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	order, ok := vm.ctx.ws.ai.paths[opt_ref_arg(vm, 1)]
	return push_bool(L, ok && worldstate.resolve(vm.ctx.ws, order.to) == opt_ref_arg(vm, 2))
}

@(private = "file")
actor_set_dont_move :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_dont_move(vm.ctx.ws, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
actor_set_restrained :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_restrained(vm.ctx.ws, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

// KeepOffsetFromActor(arTarget, afOffsetX, Y, Z, afOffsetAngleX, Y, Z, afCatchUpRadius = 20,
// afFollowRadius = 5). Only the Z angle turns the actor.
@(private = "file")
actor_keep_offset_from_actor :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	target := raw_ref_arg(vm, 2)
	if target == 0 {return 0}
	vm.ctx.ws.ai.offsets[opt_ref_arg(vm, 1)] = {
		target   = target,
		offset   = {opt_num_arg(L, 3), opt_num_arg(L, 4), opt_num_arg(L, 5)},
		angle    = opt_num_arg(L, 8),
		catch_up = opt_num_arg(L, 9, 20),
		follow   = opt_num_arg(L, 10, 5),
	}
	return 0
}

@(private = "file")
actor_clear_keep_offset_from_actor :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	delete_key(&vm.ctx.ws.ai.offsets, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
actor_start_combat :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if target := opt_ref_arg(vm, 2); target != 0 {worldstate.ask_combat(vm.ctx.ws, opt_ref_arg(vm, 1), target)}
	return 0
}

@(private = "file")
actor_stop_combat :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.ask_combat(vm.ctx.ws, opt_ref_arg(vm, 1), 0)
	return 0
}

@(private = "file")
actor_is_in_combat :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.in_combat(vm.ctx.ws, opt_ref_arg(vm, 1)))
}

@(private = "file")
actor_get_combat_target :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, vm.ctx.ws.ai.fighting[opt_ref_arg(vm, 1)])
}

@(private = "file")
package_get_template :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, gamedb.package_template_of(vm.ctx.db, opt_ref_arg(vm, 1)))
}

// ── faction relations ────────────────────────────────────────────────────────

@(private = "file")
faction_get_reaction :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	r, _ := worldstate.relation(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return push_int(L, r.modifier)
}

@(private = "file")
faction_set_reaction :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.set_reaction(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_int_arg(L, 3))
	return 0
}

@(private = "file")
faction_mod_reaction :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	faction, other := opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)
	r, _ := worldstate.relation(vm.ctx.ws, vm.ctx.db, faction, other)
	script.set_reaction(&vm.ctx, faction, other, r.modifier + opt_int_arg(L, 3))
	return 0
}

// SetEnemy(akOther, abSelfIsNeutralToOther = false, abOtherIsNeutralToSelf = false)
@(private = "file")
faction_set_enemy :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	faction, other := opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)
	script.set_combat_reaction(&vm.ctx, faction, other, .Neutral if opt_bool_arg(L, 3) else .Enemy)
	script.set_combat_reaction(&vm.ctx, other, faction, .Neutral if opt_bool_arg(L, 4) else .Enemy)
	return 0
}

// SetAlly(akOther, abSelfIsFriendToOther = false, abOtherIsFriendToSelf = false)
@(private = "file")
faction_set_ally :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	faction, other := opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)
	script.set_combat_reaction(&vm.ctx, faction, other, .Friend if opt_bool_arg(L, 3) else .Ally)
	script.set_combat_reaction(&vm.ctx, other, faction, .Friend if opt_bool_arg(L, 4) else .Ally)
	return 0
}

// ── crime ────────────────────────────────────────────────────────────────────
// A faction's crime gold is the player's bounty with it.

@(private = "file")
faction_get_crime_gold :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.total(script.player_bounty(&vm.ctx, opt_ref_arg(vm, 1))))
}

@(private = "file")
faction_get_crime_gold_violent :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, script.player_bounty(&vm.ctx, opt_ref_arg(vm, 1)).violent)
}

@(private = "file")
faction_get_crime_gold_nonviolent :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, script.player_bounty(&vm.ctx, opt_ref_arg(vm, 1)).nonviolent)
}

@(private = "file")
set_player_bounty :: proc(vm: ^VM, faction: script.Form_ID, bounty: worldstate.Bounty) {
	worldstate.set_faction_bounty(vm.ctx.ws, vm.ctx.ws.player, faction, bounty)
}

@(private = "file")
faction_set_crime_gold :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	faction := opt_ref_arg(vm, 1)
	b := script.player_bounty(&vm.ctx, faction)
	b.nonviolent = opt_int_arg(L, 2)
	set_player_bounty(vm, faction, b)
	return 0
}

@(private = "file")
faction_set_crime_gold_violent :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	faction := opt_ref_arg(vm, 1)
	b := script.player_bounty(&vm.ctx, faction)
	b.violent = opt_int_arg(L, 2)
	set_player_bounty(vm, faction, b)
	return 0
}

// ModCrimeGold(aiAmount, abViolent = false)
@(private = "file")
faction_mod_crime_gold :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	faction, amount := opt_ref_arg(vm, 1), opt_int_arg(L, 2)
	b := script.player_bounty(&vm.ctx, faction)
	if opt_bool_arg(L, 3) {b.violent += amount} else {b.nonviolent += amount}
	set_player_bounty(vm, faction, b)
	return 0
}

@(private = "file")
faction_can_pay_crime_gold :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	gold := worldstate.inv_count(vm.ctx.ws, vm.ctx.db, vm.ctx.ws.player, formid.GOLD)
	return push_bool(L, gold >= worldstate.total(script.player_bounty(&vm.ctx, opt_ref_arg(vm, 1))))
}

// PlayerPayCrimeGold(abRemoveStolenItems = true, abGoToJail = true)
@(private = "file")
faction_player_pay_crime_gold :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.pay_crime_gold(&vm.ctx, opt_ref_arg(vm, 1), seize_stolen = opt_bool_arg(L, 2, true), to_jail = opt_bool_arg(L, 3, true))
	return 0
}

@(private = "file")
faction_set_player_enemy :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.set_player_enemy(&vm.ctx, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

// SendPlayerToJail: the guard the player talks to takes the player in.
@(private = "file")
faction_send_player_to_jail :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ws := vm.ctx.ws
	worldstate.send_to_jail(ws, vm.ctx.db, ws.player, opt_ref_arg(vm, 1), ws.talking)
	return 0
}

@(private = "file")
faction_send_assault_alarm :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.faction_assault_alarm(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
actor_send_assault_alarm :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.assault_alarm(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
actor_stop_combat_alarm :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.stop_combat_alarm(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
actor_set_player_resisting_arrest :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.resist_arrest(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
actor_is_trespassing :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.is_trespassing(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

// SendStealAlarm(akThief)
@(private = "file")
objref_send_steal_alarm :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.steal_alarm(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private = "file")
game_set_player_report_crime :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_reports_crime(vm.ctx.ws, vm.ctx.ws.player, opt_bool_arg(L, 1, true))
	return 0
}

@(private = "file")
game_serve_time :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.serve_time(vm.ctx.ws, vm.ctx.ws.player)
	return 0
}

// ── persuasion ───────────────────────────────────────────────────────────────

@(private = "file")
actor_get_bribe_amount :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.bribe_amount(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
actor_is_bribed :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.is_bribed(vm.ctx.ws, opt_ref_arg(vm, 1)))
}

@(private = "file")
actor_set_bribed :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_bribed(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
actor_is_intimidated :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.is_intimidated(vm.ctx.ws, opt_ref_arg(vm, 1)))
}

@(private = "file")
actor_set_intimidated :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_intimidated(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
actor_will_intimidate_succeed :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.will_intimidate_succeed(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

// ── leveling ─────────────────────────────────────────────────────────────────
// The Game verbs act on the player.

@(private = "file")
actor_get_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.actor_level(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

// AdvanceSkill(asSkillName, afMagnitude): skill XP, as using the skill gives.
@(private = "file")
game_advance_skill :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if skill, ok := known_av(vm, 1); ok {worldstate.advance_skill(vm.ctx.ws, vm.ctx.db, vm.ctx.ws.player, skill, opt_num_arg(L, 2))}
	return 0
}

@(private = "file")
game_increment_skill :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if skill, ok := known_av(vm, 1); ok {worldstate.raise_skill(vm.ctx.ws, vm.ctx.db, vm.ctx.ws.player, skill, 1)}
	return 0
}

@(private = "file")
game_increment_skill_by :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if skill, ok := known_av(vm, 1); ok {worldstate.raise_skill(vm.ctx.ws, vm.ctx.db, vm.ctx.ws.player, skill, opt_int_arg(L, 2, 1))}
	return 0
}

@(private = "file")
game_add_perk_points :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.add_perk_points(vm.ctx.ws, vm.ctx.ws.player, opt_int_arg(L, 1))
	return 0
}

// RegisterForLevelUp is ours: the form hears OnLevelUp after any actor levels up. Saved.
@(private = "file")
form_register_level_up :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	vm.ctx.ws.level_listeners[opt_ref_arg(vm, 1)] = true
	return 0
}

@(private = "file")
form_unregister_level_up :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	delete_key(&vm.ctx.ws.level_listeners, opt_ref_arg(vm, 1))
	return 0
}

// ── encounter zones (ours) ───────────────────────────────────────────────────

@(private = "file")
game_get_zone_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.zone_level(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

// SetEncounterZoneLevel(akZone, aiLevel = 1) pins the zone's level.
@(private = "file")
game_set_zone_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if zone := opt_ref_arg(vm, 1); zone != 0 {vm.ctx.ws.zone_levels[zone] = opt_int_arg(L, 2, 1)}
	return 0
}

@(private = "file")
game_get_zone_min_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.zone_band(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)).min_level)
}

@(private = "file")
game_get_zone_max_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.zone_band(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)).max_level)
}

// SetEncounterZoneRange(akZone, aiMin, aiMax): a max of 0 is no cap.
@(private = "file")
game_set_zone_range :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if zone := opt_ref_arg(vm, 1); zone != 0 {vm.ctx.ws.zone_ranges[zone] = {opt_int_arg(L, 2), opt_int_arg(L, 3)}}
	return 0
}

// RegisterForZoneLevelSet: the form hears OnZoneLevelSet when a zone takes its first level. Saved.
@(private = "file")
form_register_zone_level_set :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	vm.ctx.ws.zone_listeners[opt_ref_arg(vm, 1)] = true
	return 0
}

@(private = "file")
form_unregister_zone_level_set :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	delete_key(&vm.ctx.ws.zone_listeners, opt_ref_arg(vm, 1))
	return 0
}
