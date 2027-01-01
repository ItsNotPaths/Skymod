package script_lua

// world.ActiveMagicEffect, MagicEffect, Spell, Scroll and the other magic items, and the magic verbs of Actor,
// Game and ObjectReference.
// The self of an ActiveMagicEffect is its effect handle.

import "core:c"
import lua "../../../vendor/lua"
import script ".."
import "../../gamedb"
import "../../worldstate"

// (hole soul-gems :tags (magic unclaimed) :sev gap) soul trap fills no gem: Actor.TrapSoul is not a native, SLGM capacity and fill are not indexed, an inventory stack holds no soul and the Soul Trap perk entries are unread; nothing recharges an item.
@(private)
WORLD_MAGIC_VERBS := [?]Class_Verb {
	{"Actor", "AddSpell", actor_add_spell},
	{"Actor", "RemoveSpell", actor_remove_spell},
	{"Actor", "DispelSpell", actor_dispel_spell},
	{"Actor", "HasSpell", actor_has_spell},
	{"Actor", "AddShout", actor_add_shout},
	{"Actor", "RemoveShout", actor_remove_shout},
	{"Actor", "SendVampirismStateChanged", actor_vampirism_changed},
	{"Actor", "SendLycanthropyStateChanged", actor_lycanthropy_changed},
	{"Actor", "DispelAllSpells", actor_dispel_all_spells},
	{"Actor", "ApplyEffect", actor_apply_effect},
	{"Actor", "DispelEffect", actor_dispel_effect},
	{"Actor", "DispelTagged", actor_dispel_tagged},
	{"Actor", "HasMagicEffect", actor_has_magic_effect},
	{"Actor", "HasMagicEffectWithKeyword", ref_has_effect_keyword},
	{"ObjectReference", "HasEffectKeyword", ref_has_effect_keyword},
	{"Actor", "DoCombatSpellApply", actor_combat_spell_apply},
	{"Actor", "SetAlpha", actor_set_alpha},
	{"Actor", "IsCommandedActor", actor_is_commanded},

	{"Game", "TeachWord", game_teach_word},
	{"Game", "UnlockWord", game_unlock_word},
	{"Game", "IsWordUnlocked", game_is_word_unlocked},
	{"Game", "SetBeastForm", game_set_beast_form},

	{"Spell", "Cast", spell_cast},
	{"Spell", "RemoteCast", spell_remote_cast},
	{"Scroll", "Cast", spell_cast},
	{"ObjectReference", "InterruptCast", no_effect_yet},
	{"ObjectReference", "KnockAreaEffect", no_effect_yet},
	{"Spell", "IsHostile", item_is_hostile},
	{"Enchantment", "IsHostile", item_is_hostile},
	{"Potion", "IsHostile", item_is_hostile},
	{"Ingredient", "IsHostile", item_is_hostile},
	{"MagicEffect", "GetAssociatedSkill", effect_get_associated_skill},
	{"MagicEffect", "GetResistance", effect_get_resistance},

	{"ActiveMagicEffect", "Dispel", effect_dispel},
	{"ActiveMagicEffect", "SetActive", effect_set_active},
	{"ActiveMagicEffect", "Command", effect_command},
	{"ActiveMagicEffect", "GetMagnitude", effect_magnitude},
	{"ActiveMagicEffect", "GetDuration", effect_duration},
	{"ActiveMagicEffect", "GetBaseObject", effect_base},
	{"ActiveMagicEffect", "GetTargetActor", effect_target},
	{"ActiveMagicEffect", "GetCasterActor", effect_caster},
	{"ActiveMagicEffect", "RegisterForSingleUpdate", register_single_update},
	{"ActiveMagicEffect", "RegisterForUpdate", register_update},
	{"ActiveMagicEffect", "UnregisterForUpdate", unregister_update},
	{"ActiveMagicEffect", "RegisterForSingleUpdateGameTime", register_single_update_game_time},
	{"ActiveMagicEffect", "RegisterForUpdateGameTime", register_update_game_time},
	{"ActiveMagicEffect", "UnregisterForUpdateGameTime", unregister_update_game_time},
	{"ActiveMagicEffect", "RegisterForAnimationEvent", register_anim_event},
	{"ActiveMagicEffect", "UnregisterForAnimationEvent", unregister_anim_event},
	{"ActiveMagicEffect", "RegisterForLOS", form_register_los},
	{"ActiveMagicEffect", "RegisterForSingleLOSGain", form_register_single_los_gain},
	{"ActiveMagicEffect", "RegisterForSingleLOSLost", form_register_single_los_lost},
	{"ActiveMagicEffect", "UnregisterForLOS", form_unregister_los},
}

// ── spell lists ──────────────────────────────────────────────────────────────

@(private = "file")
actor_add_spell :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.add_spell(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
actor_remove_spell :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.remove_spell(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
actor_has_spell :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.has_spell(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
actor_add_shout :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.give_spell(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
actor_remove_shout :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.remove_spell(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

// A word of power taught to the player is not unlocked yet.

@(private = "file")
game_teach_word :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.teach_word(vm.ctx.ws, vm.ctx.ws.player, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
game_unlock_word :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.unlock_word(vm.ctx.ws, vm.ctx.ws.player, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
game_is_word_unlocked :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.word_unlocked(vm.ctx.ws, vm.ctx.ws.player, opt_ref_arg(vm, 1)))
}

// ── actor state ──────────────────────────────────────────────────────────────

@(private = "file")
game_set_beast_form :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	vm.ctx.ws.beast_form = opt_bool_arg(L, 1)
	return 0
}

@(private = "file")
actor_vampirism_changed :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_in_set(&vm.ctx.ws.vampires, opt_ref_arg(vm, 1), opt_bool_arg(L, 2))
	return 0
}

@(private = "file")
actor_lycanthropy_changed :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_in_set(&vm.ctx.ws.werewolves, opt_ref_arg(vm, 1), opt_bool_arg(L, 2))
	return 0
}

// SetAlpha(actor, alpha, fade): the change is instant.
@(private = "file")
actor_set_alpha :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ws, actor := vm.ctx.ws, opt_ref_arg(vm, 1)
	worldstate.set_alpha(ws, actor, worldstate.ref_cell(ws, vm.ctx.db, actor), clamp(opt_num_arg(L, 2, 1), 0, 1))
	return 0
}

@(private = "file")
actor_is_commanded :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, opt_ref_arg(vm, 1) in vm.ctx.ws.commanded)
}

// ── casts ────────────────────────────────────────────────────────────────────

// Cast(spell, source, target = None)
@(private = "file")
spell_cast :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.script_cast(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_ref_arg(vm, 3))
	return 0
}

// RemoteCast(spell, source, blame, target = None): the blamed actor is the caster.
@(private = "file")
spell_remote_cast :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.script_cast(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_ref_arg(vm, 4), blame = opt_ref_arg(vm, 3))
	return 0
}

// DoCombatSpellApply(actor, spell, target)
@(private = "file")
actor_combat_spell_apply :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.combat_spell_apply(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_ref_arg(vm, 3))
	return 0
}

// (hole interrupt-cast :tags magic :sev polish :needs (spell-use)) InterruptCast stops nothing: casting is instant, so no charge or held cast is under way.
// (hole actor-knockdown :tags (combat physics unclaimed) :sev gap :needs (actor-ragdoll)) KnockAreaEffect (29 calls) and PushActorAway (10, not a native yet) knock no one down: no actor ragdolls.
@(private = "file")
no_effect_yet :: proc(vm: ^VM, L: ^lua.State) -> c.int {return 0}

// ── magic records ────────────────────────────────────────────────────────────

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

// ── effects on an actor ──────────────────────────────────────────────────────

// ApplyEffect(actor, effect, magnitude = 0[, duration]), not Papyrus: with no duration the effect
// lasts until DispelEffect.
@(private = "file")
actor_apply_effect :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	duration: Maybe(f32)
	if !lua.isnoneornil(L, 4) {duration = opt_num_arg(L, 4)}
	script.apply_effect(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_num_arg(L, 3), duration)
	return 0
}

// DispelEffect(actor, effect) -> bool, not Papyrus.
@(private = "file")
actor_dispel_effect :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.dispel_effect(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

// DispelTagged(actor, pattern), not Papyrus: whole spells end.
@(private = "file")
actor_dispel_tagged :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.dispel_tagged(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_str_arg(L, 2))
	return 0
}

@(private = "file")
actor_dispel_spell :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, script.dispel_spell(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
actor_dispel_all_spells :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.dispel_all_spells(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

@(private = "file")
actor_has_magic_effect :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.has_effect(vm.ctx.ws, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

@(private = "file")
ref_has_effect_keyword :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, worldstate.has_effect_keyword(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2)))
}

// ── running effects ──────────────────────────────────────────────────────────

// self_effect is the running effect of argument 1, zero when it is gone.
@(private = "file")
self_effect :: proc(vm: ^VM) -> worldstate.Active_Effect {return vm.ctx.ws.effects[opt_ref_arg(vm, 1)]}

@(private = "file")
effect_magnitude :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, self_effect(vm).magnitude)}
@(private = "file")
effect_duration :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, self_effect(vm).duration)}
@(private = "file")
effect_base :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_opt_ref(L, self_effect(vm).effect)}
@(private = "file")
effect_target :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_opt_ref(L, self_effect(vm).target)}
@(private = "file")
effect_caster :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_opt_ref(L, self_effect(vm).caster)}

@(private = "file")
effect_dispel :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.end_effect(vm.ctx.ws, opt_ref_arg(vm, 1))
	return 0
}

// SetActive(effect, active = true), not Papyrus: an inactive effect runs on and changes nothing.
@(private = "file")
effect_set_active :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if e, ok := &vm.ctx.ws.effects[opt_ref_arg(vm, 1)]; ok {e.inactive = !opt_bool_arg(L, 2, true)}
	return 0
}

// Command(effect, actor), not Papyrus: the actor fights for the effect's caster until the effect ends.
@(private = "file")
effect_command :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.command(vm.ctx.ws, vm.ctx.db, opt_ref_arg(vm, 2), opt_ref_arg(vm, 1))
	return 0
}
