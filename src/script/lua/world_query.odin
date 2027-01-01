package script_lua

// Reads over records and the stores their setters write: world.Form, FormList, Location, Cell, ActorBase,
// and the queries of Actor, ObjectReference, Game and Utility.
// (hole world-verbs-grouping :tags script :sev struct) world_ref.odin and world_query.odin split reads/writes across files and world_query.odin also houses the condition bridge; group by domain and move condition bridge procs.

import "core:c"
import "core:strings"
import lua "../../../vendor/lua"
import script ".."
import "../../formats/esm"
import "../../formid"
import "../../gamedb"
import "../../worldstate"

// (hole warmth-rating :tags (records player) :sev polish) GetWarmthRating (Actor, Armor, Light; Survival mode) reads 0: no source gives how Survival rates warmth.
@(private)
WORLD_QUERY_VERBS := [?]Class_Verb {
	{"Form", "HasKeyword", form_has_keyword},
	{"Form", "HasTag", form_has_tag},
	{"Form", "GetGoldValue", form_get_gold_value},
	{"Form", "GetFormID", form_get_form_id},
	{"Form", "PlayerKnows", form_player_knows},
	{"Spell", "IsHostile", item_is_hostile},
	{"Enchantment", "IsHostile", item_is_hostile},
	{"Potion", "IsHostile", item_is_hostile},
	{"Ingredient", "IsHostile", item_is_hostile},
	{"MagicEffect", "GetAssociatedSkill", effect_get_associated_skill},
	{"MagicEffect", "GetResistance", effect_get_resistance},
	{"Package", "GetTemplate", package_get_template},

	{"FormList", "Find", list_find},
	{"FormList", "GetSize", list_get_size},
	{"FormList", "GetAt", list_get_at},
	{"FormList", "HasForm", list_has_form},
	{"FormList", "AddForm", list_add_form},
	{"FormList", "RemoveAddedForm", list_remove_added_form},
	{"FormList", "Revert", list_revert},

	{"Game", "GetForm", game_get_form},
	{"Game", "GetGameSettingFloat", game_get_setting_float},
	{"Game", "GetGameSettingInt", game_get_setting_int},
	{"Game", "GetGameSettingString", game_get_setting_string},
	{"Game", "GetRealHoursPassed", game_get_real_hours_passed},
	{"Utility", "GetCurrentRealTime", utility_get_current_real_time},
	{"Utility", "GetCurrentGameTime", utility_get_current_game_time},

	{"Actor", "GetRace", actor_get_race},
	{"Actor", "HasMagicEffect", actor_has_magic_effect},
	{"Actor", "HasMagicEffectWithKeyword", ref_has_effect_keyword},
	{"Actor", "WornHasKeyword", actor_worn_has_keyword},
	{"Actor", "IsOverEncumbered", actor_is_over_encumbered},
	{"Actor", "IsGuard", actor_is_guard},
	{"Actor", "GetKiller", actor_get_killer},
	{"Actor", "HasFamilyRelationship", actor_has_family_relationship},
	{"Actor", "HasParentRelationship", actor_has_parent_relationship},
	{"Actor", "GetHighestRelationshipRank", actor_get_highest_relationship_rank},
	{"Actor", "GetLowestRelationshipRank", actor_get_lowest_relationship_rank},
	{"Actor", "SetGhost", set_ghost},
	{"Actor", "IsGhost", is_ghost},
	{"Actor", "IsEssential", is_essential},

	{"ActorBase", "GetRace", base_get_race},
	{"ActorBase", "IsEssential", is_essential},
	{"ActorBase", "SetEssential", set_essential},
	{"ActorBase", "IsProtected", is_protected},
	{"ActorBase", "SetProtected", set_protected},
	{"ActorBase", "IsInvulnerable", is_invulnerable},
	{"ActorBase", "SetInvulnerable", set_invulnerable},
	{"ActorBase", "IsUnique", is_unique},
	{"ActorBase", "GetSex", base_get_sex},
	{"ActorBase", "GetClass", base_get_class},
	{"ActorBase", "GetDeadCount", base_get_dead_count},
	{"ActorBase", "GetGiftFilter", base_get_gift_filter},

	{"ObjectReference", "CalculateEncounterLevel", ref_calculate_encounter_level},
	{"ObjectReference", "PlaceActorAtMe", ref_place_actor_at_me},
	{"ObjectReference", "PushActorAway", ref_push_actor_away},
	{"ObjectReference", "HasEffectKeyword", ref_has_effect_keyword},
	{"ObjectReference", "GetEditorLocation", ref_get_editor_location},
	{"ObjectReference", "GetHeadingAngle", ref_get_heading_angle},
	{"ObjectReference", "GetWidth", ref_get_width},
	{"ObjectReference", "GetLength", ref_get_length},
	{"ObjectReference", "GetHeight", ref_get_height},
	{"ObjectReference", "HasRefType", ref_has_ref_type},
	{"ObjectReference", "IsDeleted", ref_is_deleted},
	{"ObjectReference", "GetKey", ref_get_key},
	{"ObjectReference", "GetLockLevel", ref_get_lock_level},
	{"ObjectReference", "SetLockLevel", ref_set_lock_level},
	{"ObjectReference", "IsLockBroken", ref_is_lock_broken},
	{"ObjectReference", "GetVoiceType", ref_get_voice_type},
	{"ObjectReference", "IsActivateChild", ref_is_activate_child},
	{"ObjectReference", "GetAllItemsCount", ref_get_all_items_count},
	{"ObjectReference", "IsContainerEmpty", ref_is_container_empty},
	{"ObjectReference", "GetActorOwner", get_actor_owner},
	{"ObjectReference", "GetFactionOwner", get_faction_owner},
	{"ObjectReference", "SetActorOwner", set_owner},
	{"ObjectReference", "SetFactionOwner", set_owner},

	{"Cell", "GetActorOwner", get_actor_owner},
	{"Cell", "GetFactionOwner", get_faction_owner},
	{"Cell", "SetActorOwner", set_owner},
	{"Cell", "SetFactionOwner", set_owner},
	{"Cell", "IsInterior", cell_is_interior},

	{"Location", "GetRefTypeAliveCount", location_get_ref_type_alive_count},
	{"Location", "GetRefTypeDeadCount", location_get_ref_type_dead_count},
	{"Location", "HasRefType", location_has_ref_type},
	{"Location", "HasCommonParent", location_has_common_parent},
	{"Location", "IsChild", location_is_child},
	{"Location", "GetKeywordData", location_get_keyword_data},
	{"Location", "SetKeywordData", location_set_keyword_data},
}

// ── forms ────────────────────────────────────────────────────────────────────

@(private = "file")
form_has_keyword :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.has_keyword(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

// HasTag(form, pattern), not Papyrus.
@(private = "file")
form_has_tag :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.has_tag(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_str_arg(L, 2)))
}

@(private = "file")
form_get_gold_value :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	v, _ := gamedb.value_of(vm.ctx.db, opt_ref_arg(vm, 1))
	return push_int(L, v)
}

@(private = "file")
form_get_form_id :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, i32(gamedb.load_id(vm.ctx.db, opt_ref_arg(vm, 1))))
}

// (hole crafting-screen :tags ui :sev gap) PlayerKnows is true only for a word of power the player learned: no crafting screen teaches an ingredient effect or an enchantment.
@(private = "file")
form_player_knows :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.word_taught(vm.ctx.ws, vm.ctx.ws.player, opt_ref_arg(vm, 1)))
}

@(private = "file")
item_is_hostile :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, gamedb.is_hostile(vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
effect_get_associated_skill :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_str(L, script.associated_skill(&vm.ctx, opt_ref_arg(vm, 1)))
}

// GetResistance(effect), SKSE's name: the actor value that resists the effect, "" for none.
@(private = "file")
effect_get_resistance :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_str(L, worldstate.effect_resistance(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
package_get_template :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, gamedb.package_template_of(vm.ctx.db, opt_ref_arg(vm, 1)))
}

// ── form lists ───────────────────────────────────────────────────────────────

@(private = "file")
list_find :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, script.list_index(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
list_get_size :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	list := opt_ref_arg(vm, 1)
	authored, _ := gamedb.form_list_of(vm.ctx.db, list)
	return push_int(L, i32(len(authored) + len(worldstate.list_added(vm.ctx.ws, list))))
}

@(private = "file")
list_get_at :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	form, _ := script.list_at(&vm.ctx, opt_ref_arg(vm, 1), opt_int_arg(L, 2))
	return push_opt_ref(L, form)
}

@(private = "file")
list_has_form :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.list_has(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
list_add_form :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if form := opt_ref_arg(vm, 2); form != 0 {worldstate.add_to_list(vm.ctx.ws, opt_ref_arg(vm, 1), form)}
	return 0
}

@(private = "file")
list_remove_added_form :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.remove_from_list(vm.ctx.ws, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private = "file")
list_revert :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.revert_list(vm.ctx.ws, opt_ref_arg(vm, 1))
	return 0
}

// ── game settings and time ───────────────────────────────────────────────────

@(private = "file")
game_get_form :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, gamedb.form_by_load_id(vm.ctx.db, u32(opt_int_arg(L, 1))))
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

// ── actors ───────────────────────────────────────────────────────────────────

@(private = "file")
actor_get_race :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.actor_traits(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)).race)
}

@(private = "file")
actor_has_magic_effect :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.has_effect(vm.ctx.ws, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
ref_has_effect_keyword :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.has_effect_keyword(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
actor_worn_has_keyword :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.worn_has_keyword(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
actor_is_over_encumbered :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.over_encumbered(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
actor_is_guard :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.in_faction(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), formid.IS_GUARD_FACTION))
}

@(private = "file")
actor_get_killer :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, vm.ctx.ws.killers[opt_ref_arg(vm, 1)])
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

// ── actor flags ──────────────────────────────────────────────────────────────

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
set_essential :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_flag(vm, L, esm.ACBS_ESSENTIAL)}
@(private = "file")
set_protected :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_flag(vm, L, esm.ACBS_PROTECTED)}
@(private = "file")
set_invulnerable :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_flag(vm, L, esm.ACBS_INVULNERABLE)}
@(private = "file")
is_ghost :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_flag(vm, L, esm.ACBS_GHOST)}
@(private = "file")
is_essential :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_flag(vm, L, esm.ACBS_ESSENTIAL)}
@(private = "file")
is_protected :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_flag(vm, L, esm.ACBS_PROTECTED)}
@(private = "file")
is_invulnerable :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_flag(vm, L, esm.ACBS_INVULNERABLE)}
@(private = "file")
is_unique :: proc(vm: ^VM, L: ^lua.State) -> c.int {return has_flag(vm, L, esm.ACBS_UNIQUE)}

// ── actor bases ──────────────────────────────────────────────────────────────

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

@(private = "file")
base_get_gift_filter :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	base, _ := gamedb.actor_base(vm.ctx.db, opt_ref_arg(vm, 1))
	return push_opt_ref(L, base.gift_filter)
}

// ── refs ─────────────────────────────────────────────────────────────────────

// CalculateEncounterLevel(ref, difficulty = 4): the level of the ref's zone; 4 is no difficulty.
@(private = "file")
ref_calculate_encounter_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	zone := gamedb.zone_of(vm.ctx.db, opt_ref_arg(vm, 1))
	return push_int(L, worldstate.encounter_level(vm.ctx.ws, vm.ctx.db, zone, opt_int_arg(L, 2, 4)))
}

// PlaceActorAtMe(ref, base, level_mod = 4, zone = None): the actor's OnInit has run.
@(private = "file")
ref_place_actor_at_me :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	cc := vm_call(vm)
	actor := script.place_actor_at_me(&cc, opt_ref_arg(vm, 2), opt_int_arg(L, 3, 4), opt_ref_arg(vm, 4))
	return push_opt_ref(L, actor)
}

// PushActorAway(ref, actor, force)
@(private = "file")
ref_push_actor_away :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.push_actor(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_num_arg(L, 3))
	return 0
}

@(private = "file")
ref_get_editor_location :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, gamedb.editor_location(vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
ref_get_heading_angle :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.heading_angle(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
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

@(private = "file")
ref_has_ref_type :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, gamedb.has_ref_type(vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
ref_is_deleted :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.ref_deleted(&vm.ctx, opt_ref_arg(vm, 1)))
}

@(private = "file")
ref_get_key :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	lock, _ := gamedb.lock_of(vm.ctx.db, opt_ref_arg(vm, 1))
	return push_opt_ref(L, lock.key)
}

@(private = "file")
ref_get_lock_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, i32(worldstate.lock_level(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))))
}

@(private = "file")
ref_set_lock_level :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ws, ref := vm.ctx.ws, opt_ref_arg(vm, 1)
	worldstate.set_lock_level(ws, ref, worldstate.ref_cell(ws, vm.ctx.db, ref), u8(clamp(opt_int_arg(L, 2), 0, 255)))
	return 0
}

// (hole lockpicking :tags (ui player ui-train) :sev gap) IsLockBroken reads false: no pick or bash breaks a lock.
@(private = "file")
ref_is_lock_broken :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_bool(L, false)}

@(private = "file")
ref_get_voice_type :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.actor_traits(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)).voice)
}

@(private = "file")
ref_is_activate_child :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, gamedb.is_activate_child(vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
ref_get_all_items_count :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, script.all_items_count(&vm.ctx, opt_ref_arg(vm, 1)))
}

@(private = "file")
ref_is_container_empty :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, len(worldstate.inv_items(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))) == 0)
}

// ── owners and cells ─────────────────────────────────────────────────────────

@(private = "file")
get_actor_owner :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	o := worldstate.owner(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))
	return push_opt_ref(L, o if gamedb.is_actor(vm.ctx.db, o) else 0)
}

@(private = "file")
get_faction_owner :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	o := worldstate.owner(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))
	_, is_faction := worldstate.faction(vm.ctx.ws, vm.ctx.db, o)
	return push_opt_ref(L, o if is_faction else 0)
}

// set_owner is Set*Owner(ref or cell, owner): None clears it.
@(private = "file")
set_owner :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_owner(vm.ctx.ws, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private = "file")
cell_is_interior :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	cell, _ := gamedb.cell_by_formid(vm.ctx.db, opt_ref_arg(vm, 1))
	return push_bool(L, cell.interior)
}

// ── locations ────────────────────────────────────────────────────────────────

@(private = "file")
location_get_ref_type_alive_count :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.ref_type_count(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), false))
}

@(private = "file")
location_get_ref_type_dead_count :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.ref_type_count(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), true))
}

@(private = "file")
location_has_ref_type :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, len(gamedb.location_special_refs(vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))) > 0)
}

// HasCommonParent(location, other, filter = None)
@(private = "file")
location_has_common_parent :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.has_common_parent(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_ref_arg(vm, 3)))
}

@(private = "file")
location_is_child :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, gamedb.location_is_child(vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
location_get_keyword_data :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, vm.ctx.ws.keyword_data[{opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)}])
}

@(private = "file")
location_set_keyword_data :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	vm.ctx.ws.keyword_data[{opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)}] = opt_num_arg(L, 3)
	return 0
}

// ── conditions ───────────────────────────────────────────────────────────────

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
