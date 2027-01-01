package script_lua

// world.Form, FormList, GlobalVariable, Cell and Location. An instance verb takes its receiver as argument 1.

import "core:c"
import lua "../../../vendor/lua"
import script ".."
import "../../gamedb"
import "../../worldstate"

// (hole cell-reads :tags world :sev gap) no read for Cell.SetPublic.

@(private)
WORLD_FORMS_VERBS := [?]Class_Verb {
	{"Form", "HasKeyword", form_has_keyword},
	{"Form", "HasTag", form_has_tag},
	{"Form", "GetGoldValue", form_get_gold_value},
	{"Form", "GetFormID", form_get_form_id},
	{"Form", "PlayerKnows", form_player_knows},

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

	{"FormList", "Find", list_find},
	{"FormList", "GetSize", list_get_size},
	{"FormList", "GetAt", list_get_at},
	{"FormList", "HasForm", list_has_form},
	{"FormList", "AddForm", list_add_form},
	{"FormList", "RemoveAddedForm", list_remove_added_form},
	{"FormList", "Revert", list_revert},

	{"GlobalVariable", "GetValue", globalvar_get_value},
	{"GlobalVariable", "SetValue", globalvar_set_value},

	{"Cell", "IsInterior", cell_is_interior},
	{"Cell", "IsAttached", cell_is_attached},
	{"Cell", "Reset", cell_reset},
	{"Cell", "SetActorOwner", set_owner},
	{"Cell", "GetActorOwner", get_actor_owner},
	{"Cell", "SetFactionOwner", set_owner},
	{"Cell", "GetFactionOwner", get_faction_owner},

	{"Location", "IsLoaded", location_is_loaded},
	{"Location", "SetCleared", location_set_cleared},
	{"Location", "IsCleared", location_is_cleared},
	{"Location", "SetKeywordData", location_set_keyword_data},
	{"Location", "GetKeywordData", location_get_keyword_data},
	{"Location", "GetRefTypeAliveCount", location_get_ref_type_alive_count},
	{"Location", "GetRefTypeDeadCount", location_get_ref_type_dead_count},
	{"Location", "HasRefType", location_has_ref_type},
	{"Location", "HasCommonParent", location_has_common_parent},
	{"Location", "IsChild", location_is_child},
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

@(private)
form_register_los :: proc(vm: ^VM, L: ^lua.State) -> c.int {return register_los(vm, .Both)}
@(private)
form_register_single_los_gain :: proc(vm: ^VM, L: ^lua.State) -> c.int {return register_los(vm, .Gain)}
@(private)
form_register_single_los_lost :: proc(vm: ^VM, L: ^lua.State) -> c.int {return register_los(vm, .Lost)}

@(private)
form_unregister_los :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.unregister_los(vm.ctx.ws, opt_ref_arg(vm, 1), raw_ref_arg(vm, 2), raw_ref_arg(vm, 3))
	return 0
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

// ── globals ──────────────────────────────────────────────────────────────────

@(private = "file")
globalvar_get_value :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, worldstate.global_value(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1)))
}

@(private = "file")
globalvar_set_value :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.set_global(&vm.ctx, opt_ref_arg(vm, 1), opt_num_arg(L, 2))
	return 0
}

// ── cells ────────────────────────────────────────────────────────────────────

@(private = "file")
cell_is_interior :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	cell, _ := gamedb.cell_by_formid(vm.ctx.db, opt_ref_arg(vm, 1))
	return push_bool(L, cell.interior)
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

// ── locations ────────────────────────────────────────────────────────────────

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

@(private = "file")
location_set_keyword_data :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	vm.ctx.ws.keyword_data[{opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)}] = opt_num_arg(L, 3)
	return 0
}

@(private = "file")
location_get_keyword_data :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_num(L, vm.ctx.ws.keyword_data[{opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)}])
}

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
