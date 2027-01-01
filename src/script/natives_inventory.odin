package script

// Inventory natives (mydocs/scripting-natives.md §B). `self` is the container/actor.

import "../formid"
import "../worldstate"

register_inventory :: proc(reg: ^Registry) {
	register(reg, "ObjectReference", "AddItem", n_add_item)
	register(reg, "ObjectReference", "RemoveItem", n_remove_item)
	register(reg, "ObjectReference", "GetItemCount", n_get_item_count)
	register(reg, "ObjectReference", "RemoveAllItems", n_remove_all_items)
	register(reg, "Actor", "GetGoldAmount", n_get_gold)
	register(reg, "ObjectReference", "AddInventoryEventFilter", n_add_inventory_event_filter)
	register(reg, "ObjectReference", "RemoveInventoryEventFilter", n_remove_inventory_event_filter)
	register(reg, "ObjectReference", "RemoveAllInventoryEventFilters", n_remove_all_inventory_event_filters)
	register(reg, "Courier", "RemoveRef", n_courier_remove_ref)
	register(reg, "ObjectReference", "DropObject", n_drop_object)
}

// Courier.RemoveRef(courier, container, item, toPlayer, countGlobal).
// WICourierScript.removeRefFromContainer calls it (mydocs/s5/todo.md P13); the wait replaces the
// script's IsInDialogueWithPlayer loop.
n_courier_remove_ref :: proc(c: ^Call, args: []Value) -> Value {
	remove_from_courier(c, {arg_form(c, args, 0), arg_form(c, args, 1), arg_form(c, args, 2), arg_form(c, args, 4), arg_bool(args, 3, false)})
	return nil
}

// AddItem(akItemToAdd, aiCount=1, …)
n_add_item :: proc(c: ^Call, args: []Value) -> Value {
	add_item(c, c.self, arg_form(c, args, 0), max(1, arg_i32(args, 1, 1)))
	return nil
}

// RemoveItem(akItemToRemove, aiCount=1, abSilent=false, akOtherContainer=None)
n_remove_item :: proc(c: ^Call, args: []Value) -> Value {
	remove_item(c, c.self, arg_form(c, args, 0), arg_form(c, args, 3), max(1, arg_i32(args, 1, 1)))
	return nil
}

n_get_item_count :: proc(c: ^Call, args: []Value) -> Value {
	base, _ := item_of(c, arg_form(c, args, 0))
	return worldstate.inv_count(c.ws, c.db, c.self, base)
}

// RemoveAllItems(akTransferTo=None, …)
n_remove_all_items :: proc(c: ^Call, args: []Value) -> Value {
	remove_all_items(c, c.self, arg_form(c, args, 0))
	return nil
}

n_add_inventory_event_filter :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.add_item_filter(c.ws, c.self, arg_form(c, args, 0))
	return nil
}

n_remove_inventory_event_filter :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.remove_item_filter(c.ws, c.self, arg_form(c, args, 0))
	return nil
}

n_remove_all_inventory_event_filters :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.remove_item_filters(c.ws, c.self)
	return nil
}

// DropObject(akObject, aiCount=1)
n_drop_object :: proc(c: ^Call, args: []Value) -> Value {
	base, ref := item_of(c, arg_form(c, args, 0))
	return form_or_none(drop_object(c, c.self, base, ref, max(1, arg_i32(args, 1, 1))))
}

n_get_gold :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.inv_count(c.ws, c.db, c.self, formid.GOLD)
}
