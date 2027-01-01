package script

// Magic natives: spell lists, casts and running effects (magic.odin). `self` of an ActiveMagicEffect
// is its effect instance handle.

import "../worldstate"

// (hole soul-gems :tags (magic unclaimed) :sev gap) soul trap fills no gem: Actor.TrapSoul is not a native, SLGM capacity and fill are not indexed, an inventory stack holds no soul and the Soul Trap perk entries are unread; nothing recharges an item.
register_magic :: proc(reg: ^Registry) {
	register(reg, "Actor", "AddSpell", n_add_spell)
	register(reg, "Actor", "RemoveSpell", n_remove_spell)
	register(reg, "Actor", "DispelSpell", n_dispel_spell)
	register(reg, "Actor", "HasSpell", n_has_spell)
	register(reg, "Actor", "AddShout", n_add_shout)
	register(reg, "Actor", "RemoveShout", n_remove_shout)
	register(reg, "Game", "TeachWord", n_teach_word)
	register(reg, "Game", "UnlockWord", n_unlock_word)
	register(reg, "Game", "IsWordUnlocked", n_is_word_unlocked)
	register(reg, "Game", "SetBeastForm", n_set_beast_form)
	register(reg, "Actor", "SendVampirismStateChanged", n_vampirism_changed)
	register(reg, "Actor", "SendLycanthropyStateChanged", n_lycanthropy_changed)
	register(reg, "Actor", "DispelAllSpells", n_dispel_all_spells)
	register(reg, "Actor", "ApplyEffect", n_apply_effect)
	register(reg, "Actor", "DispelEffect", n_dispel_effect)
	register(reg, "Actor", "DispelTagged", n_dispel_tagged)
	register(reg, "Spell", "Cast", n_spell_cast)
	register(reg, "Spell", "RemoteCast", n_spell_remote_cast)
	register(reg, "Actor", "DoCombatSpellApply", n_combat_spell_apply)
	register(reg, "Actor", "SetAlpha", n_set_alpha)
	register(reg, "ObjectReference", "InterruptCast", n_interrupt_cast)
	register(reg, "ObjectReference", "KnockAreaEffect", n_knock_area_effect)
	register(reg, "Scroll", "Cast", n_spell_cast)
	register(reg, "ActiveMagicEffect", "Dispel", n_effect_dispel)
	register(reg, "ActiveMagicEffect", "SetActive", n_effect_set_active)
	register(reg, "ActiveMagicEffect", "Command", n_effect_command)
	register(reg, "ActiveMagicEffect", "GetMagnitude", n_effect_magnitude)
	register(reg, "ActiveMagicEffect", "GetDuration", n_effect_duration)
	register(reg, "Actor", "IsCommandedActor", n_is_commanded)
	register(reg, "ActiveMagicEffect", "GetBaseObject", n_effect_base)
	register(reg, "ActiveMagicEffect", "GetTargetActor", n_effect_target)
	register(reg, "ActiveMagicEffect", "GetCasterActor", n_effect_caster)
	register(reg, "ActiveMagicEffect", "RegisterForSingleUpdate", n_register_single_update)
	register(reg, "ActiveMagicEffect", "RegisterForUpdate", n_register_update)
	register(reg, "ActiveMagicEffect", "UnregisterForUpdate", n_unregister_for_update)
	register(reg, "ActiveMagicEffect", "RegisterForSingleUpdateGameTime", n_register_single_update_game_time)
	register(reg, "ActiveMagicEffect", "RegisterForUpdateGameTime", n_register_update_game_time)
	register(reg, "ActiveMagicEffect", "UnregisterForUpdateGameTime", n_unregister_for_update_game_time)
	register(reg, "ActiveMagicEffect", "RegisterForAnimationEvent", n_register_anim_event)
	register(reg, "ActiveMagicEffect", "UnregisterForAnimationEvent", n_unregister_anim_event)
}

n_add_spell :: proc(c: ^Call, args: []Value) -> Value {return add_spell(c, c.self, arg_form(c, args, 0))}

n_remove_spell :: proc(c: ^Call, args: []Value) -> Value {return remove_spell(c, c.self, arg_form(c, args, 0))}

// ApplyEffect(akEffect, afMagnitude = 0[, afDuration]) is not Papyrus: it starts an effect on the
// actor directly, with its own m (a passive is an effect, the vampire stage its m).
// With no duration it lasts until DispelEffect. A duration given is always a timed one; a negative
// one, a computed time that ran out, is 0. No number means "lasts", so no lag or arithmetic can make
// a timed effect last. It is saved with its m.
n_apply_effect :: proc(c: ^Call, args: []Value) -> Value {
	duration: Maybe(f32)
	if len(args) > 2 && args[2] != nil {duration = arg_f32(args, 2, 0)}
	apply_effect(c, c.self, arg_form(c, args, 0), arg_f32(args, 1, 0), duration)
	return nil
}

// DispelEffect(akEffect) is not Papyrus.
n_dispel_effect :: proc(c: ^Call, args: []Value) -> Value {return dispel_effect(c, c.self, arg_form(c, args, 0))}

// DispelTagged(asPattern) is not Papyrus: vanilla's Dispel Effects with Keywords, from an effect's
// land (Cure Disease: e.target:DispelTagged("disease")). Whole spells end, as in vanilla.
n_dispel_tagged :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.dispel_tagged(c.ws, c.db, c.self, arg_str(args, 0))
	return nil
}

n_dispel_spell :: proc(c: ^Call, args: []Value) -> Value {return dispel_spell(c, c.self, arg_form(c, args, 0))}

n_has_spell :: proc(c: ^Call, args: []Value) -> Value {return worldstate.has_spell(c.ws, c.db, c.self, arg_form(c, args, 0))}
n_add_shout :: proc(c: ^Call, args: []Value) -> Value {return worldstate.give_spell(c.ws, c.db, c.self, arg_form(c, args, 0))}
n_remove_shout :: proc(c: ^Call, args: []Value) -> Value {return worldstate.remove_spell(c.ws, c.db, c.self, arg_form(c, args, 0))}

// The player's words of power: taught is not unlocked (Game.TeachWord / UnlockWord).
n_teach_word :: proc(c: ^Call, args: []Value) -> Value {worldstate.teach_word(c.ws, c.ws.player, arg_form(c, args, 0)); return nil}
n_unlock_word :: proc(c: ^Call, args: []Value) -> Value {worldstate.unlock_word(c.ws, c.ws.player, arg_form(c, args, 0)); return nil}
n_is_word_unlocked :: proc(c: ^Call, args: []Value) -> Value {return worldstate.word_unlocked(c.ws, c.ws.player, arg_form(c, args, 0))}

n_set_beast_form :: proc(c: ^Call, args: []Value) -> Value {c.ws.beast_form = arg_bool(args, 0, false); return nil}
n_vampirism_changed :: proc(c: ^Call, args: []Value) -> Value {worldstate.set_in_set(&c.ws.vampires, c.self, arg_bool(args, 0, false)); return nil}
n_lycanthropy_changed :: proc(c: ^Call, args: []Value) -> Value {worldstate.set_in_set(&c.ws.werewolves, c.self, arg_bool(args, 0, false)); return nil}

n_dispel_all_spells :: proc(c: ^Call, args: []Value) -> Value {
	dispel_all_spells(c, c.self)
	return nil
}

// Cast(akSource, akTarget)
n_spell_cast :: proc(c: ^Call, args: []Value) -> Value {
	script_cast(c, c.self, arg_form(c, args, 0), arg_form(c, args, 1))
	return nil
}

// RemoteCast(akSource, akBlameActor, akTarget): the blamed actor is the caster.
n_spell_remote_cast :: proc(c: ^Call, args: []Value) -> Value {
	script_cast(c, c.self, arg_form(c, args, 0), arg_form(c, args, 2), blame = arg_form(c, args, 1))
	return nil
}

n_effect_dispel :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.end_effect(c.ws, c.self)
	return nil
}

// SetActive(abActive) is not Papyrus: an effect's script switches it on and off; an inactive effect runs on, changing nothing.
n_effect_set_active :: proc(c: ^Call, args: []Value) -> Value {
	if e, ok := &c.ws.effects[c.self]; ok {e.inactive = !arg_bool(args, 0, true)}
	return nil
}

// Command(akActor) is not Papyrus: a summon or reanimate effect's script makes the actor fight for
// its caster until the effect ends (worldstate.command).
n_effect_command :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.command(c.ws, c.db, arg_form(c, args, 0), c.self)
	return nil
}

n_effect_magnitude :: proc(c: ^Call, args: []Value) -> Value {return c.ws.effects[c.self].magnitude}
n_effect_duration :: proc(c: ^Call, args: []Value) -> Value {return c.ws.effects[c.self].duration}

n_is_commanded :: proc(c: ^Call, args: []Value) -> Value {return c.self in c.ws.commanded}

n_effect_base :: proc(c: ^Call, args: []Value) -> Value {return form_or_none(c.ws.effects[c.self].effect)}
n_effect_target :: proc(c: ^Call, args: []Value) -> Value {return form_or_none(c.ws.effects[c.self].target)}
n_effect_caster :: proc(c: ^Call, args: []Value) -> Value {return form_or_none(c.ws.effects[c.self].caster)}

// DoCombatSpellApply(akSpell, akTarget)
n_combat_spell_apply :: proc(c: ^Call, args: []Value) -> Value {
	combat_spell_apply(c, c.self, arg_form(c, args, 0), arg_form(c, args, 1))
	return nil
}

// SetAlpha(afTargetAlpha, abFade)
n_set_alpha :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.set_alpha(c.ws, c.self, worldstate.ref_cell(c.ws, c.db, c.self), clamp(arg_f32(args, 0, 1), 0, 1))
	return nil
}

// (hole interrupt-cast :tags magic :sev polish :needs (spell-use)) InterruptCast stops nothing: casting is instant, so no charge or held cast is under way.
n_interrupt_cast :: proc(c: ^Call, args: []Value) -> Value {return nil}

// (hole actor-knockdown :tags (combat physics unclaimed) :sev gap :needs (actor-ragdoll)) KnockAreaEffect (29 calls) and PushActorAway (10, not a native yet) knock no one down: no actor ragdolls.
n_knock_area_effect :: proc(c: ^Call, args: []Value) -> Value {return nil}
