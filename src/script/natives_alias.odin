package script

// Quest aliases. A script addresses an alias through its handle (formid.alias_handle); the ref
// filling it lives in worldstate.aliases. A quest fills its aliases when it starts and empties them
// when it stops (CK "Quest Alias Tab"). `self` is the alias handle.

import "../formid"

register_alias :: proc(reg: ^Registry) {
	register(reg, "Quest", "GetAlias", n_quest_get_alias)
	register(reg, "Alias", "GetOwningQuest", n_alias_get_owning_quest)
	register(reg, "Alias", "RegisterForSingleUpdate", n_register_single_update)
	register(reg, "Alias", "RegisterForUpdate", n_register_update)
	register(reg, "Alias", "UnregisterForUpdate", n_unregister_for_update)
	register(reg, "Alias", "RegisterForSingleUpdateGameTime", n_register_single_update_game_time)
	register(reg, "Alias", "RegisterForUpdateGameTime", n_register_update_game_time)
	register(reg, "Alias", "UnregisterForUpdateGameTime", n_unregister_for_update_game_time)
	register(reg, "Alias", "RegisterForAnimationEvent", n_register_anim_event)
	register(reg, "Alias", "UnregisterForAnimationEvent", n_unregister_anim_event)
	register(reg, "ReferenceAlias", "GetReference", n_alias_get)
	register(reg, "ReferenceAlias", "ForceRefTo", n_alias_force)
	register(reg, "ReferenceAlias", "Clear", n_alias_clear)
	register(reg, "ReferenceAlias", "AddInventoryEventFilter", n_add_inventory_event_filter)
	register(reg, "ReferenceAlias", "RemoveInventoryEventFilter", n_remove_inventory_event_filter)
	register(reg, "ReferenceAlias", "RemoveAllInventoryEventFilters", n_remove_all_inventory_event_filters)
	register(reg, "LocationAlias", "GetLocation", n_alias_get)
	register(reg, "LocationAlias", "ForceLocationTo", n_alias_force)
	register(reg, "LocationAlias", "Clear", n_alias_clear)
}

// Quest.GetAlias(aiAliasID) -> Alias.
n_quest_get_alias :: proc(c: ^Call, args: []Value) -> Value {
	return quest_alias(c, c.self, u32(arg_i32(args, 0, 0)))
}

n_alias_get_owning_quest :: proc(c: ^Call, args: []Value) -> Value {
	quest, _, _ := formid.alias_key(c.self)
	return quest
}

n_alias_get :: proc(c: ^Call, args: []Value) -> Value {
	return c.ws.aliases[c.self]
}

n_alias_force :: proc(c: ^Call, args: []Value) -> Value {
	enter_alias(c, c.self, arg_form(c, args, 0))
	return nil
}

n_alias_clear :: proc(c: ^Call, args: []Value) -> Value {
	leave_alias(c, c.self)
	return nil
}
