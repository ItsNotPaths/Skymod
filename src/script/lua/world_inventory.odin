package script_lua

// world.<Class>.<Method> over what containers and actors hold, wear and fire. An instance verb takes
// its receiver as argument 1. Papyrus numbers hands and casting sources 0 left, 1 right, 2 voice.

import "core:c"
import lua "../../../vendor/lua"
import script ".."
import "../../formid"
import "../../worldstate"

// (hole warmth-rating :tags (records player) :sev polish) GetWarmthRating (Actor, Armor, Light; Survival mode) reads 0: no source gives how Survival rates warmth.
@(private)
WORLD_INVENTORY_VERBS := [?]Class_Verb {
	{"ObjectReference", "AddItem", objref_add_item},
	{"ObjectReference", "RemoveItem", objref_remove_item},
	{"ObjectReference", "GetItemCount", objref_get_item_count},
	{"ObjectReference", "GetAllItemsCount", ref_get_all_items_count},
	{"ObjectReference", "IsContainerEmpty", ref_is_container_empty},
	{"ObjectReference", "RemoveAllItems", objref_remove_all_items},
	{"ObjectReference", "DropObject", objref_drop_object},
	{"ObjectReference", "AddInventoryEventFilter", add_item_filter},
	{"ObjectReference", "RemoveInventoryEventFilter", remove_item_filter},
	{"ObjectReference", "RemoveAllInventoryEventFilters", remove_all_item_filters},
	{"Actor", "GetGoldAmount", actor_get_gold_amount},
	{"Actor", "IsOverEncumbered", actor_is_over_encumbered},
	{"Courier", "RemoveRef", courier_remove_ref},

	{"Actor", "EquipItem", actor_equip_item},
	{"Actor", "UnequipItem", actor_unequip_item},
	{"Actor", "IsEquipped", actor_is_equipped},
	{"Actor", "WornHasKeyword", actor_worn_has_keyword},
	{"Actor", "UnequipAll", actor_unequip_all},
	{"Actor", "UnequipItemSlot", actor_unequip_item_slot},
	{"Actor", "GetEquippedArmorInSlot", actor_get_equipped_armor_in_slot},
	{"Actor", "EquipSpell", actor_equip_spell},
	{"Actor", "UnequipSpell", actor_unequip_spell},
	{"Actor", "GetEquippedSpell", actor_get_equipped_spell},
	{"Actor", "EquipShout", actor_equip_shout},
	{"Actor", "UnequipShout", actor_unequip_shout},
	{"Actor", "GetEquippedShout", actor_get_equipped_shout},
	{"Actor", "GetEquippedItemType", actor_get_equipped_item_type},
	{"Actor", "GetEquippedWeapon", actor_get_equipped_weapon},
	{"Actor", "GetEquippedShield", actor_get_equipped_shield},
	{"Actor", "SetOutfit", actor_set_outfit},
	{"ActorBase", "SetOutfit", actorbase_set_outfit},

	{"Weapon", "Fire", weapon_fire},
}

// count_arg is argument `i` as an item count, 1 at least and by default.
@(private = "file")
count_arg :: proc(L: ^lua.State, i: c.int) -> i32 {
	return max(1, opt_int_arg(L, i, 1))
}

// ── items ────────────────────────────────────────────────────────────────────

// AddItem(akItemToAdd, aiCount = 1, abSilent = false)
@(private = "file")
objref_add_item :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.add_item(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), count_arg(L, 3))
	return 0
}

// RemoveItem(akItemToRemove, aiCount = 1, abSilent = false, akOtherContainer = None)
@(private = "file")
objref_remove_item :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.remove_item(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_ref_arg(vm, 5), count_arg(L, 3))
	return 0
}

@(private = "file")
objref_get_item_count :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	base, _ := script.item_of(&vm.ctx, opt_ref_arg(vm, 2))
	return push_int(L, worldstate.inv_count(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), base))
}

// RemoveAllItems(akTransferTo = None, ...)
@(private = "file")
objref_remove_all_items :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.remove_all_items(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

// DropObject(akObject, aiCount = 1)
@(private = "file")
objref_drop_object :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	base, ref := script.item_of(&vm.ctx, opt_ref_arg(vm, 2))
	return push_opt_ref(L, script.drop_object(&vm.ctx, opt_ref_arg(vm, 1), base, ref, count_arg(L, 3)))
}

@(private)
add_item_filter :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.add_item_filter(vm.ctx.ws, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private)
remove_item_filter :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.remove_item_filter(vm.ctx.ws, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

@(private)
remove_all_item_filters :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.remove_item_filters(vm.ctx.ws, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
actor_get_gold_amount :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, worldstate.inv_count(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), formid.GOLD))
}

// Courier.RemoveRef(courier, container, item, toPlayer = false, countGlobal) is ours and has no receiver.
@(private = "file")
courier_remove_ref :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.remove_from_courier(&vm.ctx, {
		courier   = opt_ref_arg(vm, 1),
		container = opt_ref_arg(vm, 2),
		item      = opt_ref_arg(vm, 3),
		to_player = opt_bool_arg(L, 4),
		count     = opt_ref_arg(vm, 5),
	})
	return 0
}

@(private = "file")
ref_get_all_items_count :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, script.all_items_count(&vm.ctx, opt_ref_arg(vm, 1)))
}

@(private = "file")
ref_is_container_empty :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, len(worldstate.inv_items(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))) == 0)
}

@(private = "file")
actor_is_over_encumbered :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.over_encumbered(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

// ── equipment ────────────────────────────────────────────────────────────────

// EquipItem(akItem, abPreventRemoval = false, abSilent = false)
@(private = "file")
actor_equip_item :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.equip_item(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), keep = opt_bool_arg(L, 3))
	return 0
}

@(private = "file")
actor_unequip_item :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	base, _ := script.item_of(&vm.ctx, opt_ref_arg(vm, 2))
	worldstate.unequip(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), base)
	return 0
}

@(private = "file")
actor_is_equipped :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.has_equipped(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
actor_unequip_all :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.unequip_all(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
actor_unequip_item_slot :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	actor := opt_ref_arg(vm, 1)
	if armor := script.armor_in_slot(&vm.ctx, actor, opt_int_arg(L, 2)); armor != 0 {worldstate.unequip(vm.ctx.ws, vm.ctx.db, actor, armor)}
	return 0
}

@(private = "file")
actor_get_equipped_armor_in_slot :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, script.armor_in_slot(&vm.ctx, opt_ref_arg(vm, 1), opt_int_arg(L, 2)))
}

// EquipSpell(akSpell, aiSource): the spell's own equip slot wins over aiSource.
@(private = "file")
actor_equip_spell :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if h, ok := script.hand_slot(opt_int_arg(L, 3)); ok {worldstate.equip(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), h)}
	return 0
}

@(private = "file")
actor_unequip_spell :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if h, ok := script.hand_slot(opt_int_arg(L, 3)); ok {script.unequip_hand(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), h)}
	return 0
}

// GetEquippedSpell(aiSource): 3 (instant) holds nothing here.
@(private = "file")
actor_get_equipped_spell :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	h, ok := script.hand_slot(opt_int_arg(L, 2))
	return push_opt_ref(L, script.held_kind(&vm.ctx, opt_ref_arg(vm, 1), h, .Spell) if ok else 0)
}

@(private = "file")
actor_equip_shout :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.equip(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), .Voice)
	return 0
}

@(private = "file")
actor_unequip_shout :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.unequip_hand(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), .Voice)
	return 0
}

@(private = "file")
actor_get_equipped_shout :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, script.held_kind(&vm.ctx, opt_ref_arg(vm, 1), .Voice, .Shout))
}

@(private = "file")
actor_get_equipped_item_type :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	h, ok := script.hand_slot(opt_int_arg(L, 2))
	if !ok || h == .Voice {return push_int(L, 0)}
	return push_int(L, worldstate.equipped_item_type(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), h))
}

// GetEquippedWeapon(abLeftHand = false)
@(private = "file")
actor_get_equipped_weapon :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, script.held_kind(&vm.ctx, opt_ref_arg(vm, 1), .LeftHand if opt_bool_arg(L, 2) else .RightHand, .Weapon))
}

@(private = "file")
actor_get_equipped_shield :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.in_slot(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), .Shield))
}

// Actor.SetOutfit(akOutfit, abSleepOutfit = false): the actor changes now if it wears that kind.
@(private = "file")
actor_set_outfit :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if outfit := opt_ref_arg(vm, 2); outfit != 0 {worldstate.set_outfit(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), outfit, opt_bool_arg(L, 3))}
	return 0
}

// ActorBase.SetOutfit(akOutfit, abSleepOutfit = false): actors already dressed keep theirs until they reset.
@(private = "file")
actorbase_set_outfit :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ws := vm.ctx.ws
	if outfit := opt_ref_arg(vm, 2); outfit != 0 {(&ws.sleep_outfits if opt_bool_arg(L, 3) else &ws.outfits)[opt_ref_arg(vm, 1)] = outfit}
	return 0
}

@(private = "file")
actor_worn_has_keyword :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.worn_has_keyword(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

// ── projectiles ──────────────────────────────────────────────────────────────

// Fire(akSource, akAmmo = None): the app launches it from the source's ProjectileNode.
@(private = "file")
weapon_fire :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.request_fire(vm.ctx.ws, source = opt_ref_arg(vm, 2), weapon = opt_ref_arg(vm, 1), ammo = opt_ref_arg(vm, 3))
	return 0
}
