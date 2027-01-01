package script

// Magic effects, the script lifecycle only (mydocs/script-api.md section 3): a spell's scripted
// effects start on a target, run their duration and end. Each is an effect instance keyed by
// its handle (worldstate.Active_Effect).
// (hole brew-enchant-perks :tags (magic player unclaimed) :sev gap :needs (crafting-screen)) potions and enchantments take no perks: Mod Alchemy Effectiveness and Mod Enchantment Power scale them when brewed or enchanted, and nothing brews or enchants yet (UESP Skyrim:Alchemy_Effects).
// (hole effect-fx :tags (magic vfx unclaimed) :sev gap :needs (particles)) an effect's art, shaders and light (its MGEF's hit art, casting art) do not show.
// (hole effect-sounds :tags (magic audio unclaimed) :sev gap :needs (cast-animation concentration)) an effect's charge, ready, cast-loop and draw/sheathe sounds do not play: casting is instant. Release and on-hit play (casting.odin).

import "core:slice"
import "../conditions"
import "../formid"
import "../gamedb"
import "../magic"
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

// (hole disease-effects :tags (magic unclaimed) :sev gap) a caught disease does nothing: AddSpell and sync_constant_effects start abilities only, so a Disease spell sits in the list with GetDisease 1 and no penalty; no hit passes one on.
// AddSpell: the actor learns the spell; an ability starts. False when it already knew it.
n_add_spell :: proc(c: ^Call, args: []Value) -> Value {
	spell := arg_form(c, args, 0)
	if !worldstate.give_spell(c.ws, c.db, c.self, spell) {return false}
	if is_ability(c, spell) {start_spell(c, spell, c.self, c.self)}
	return true
}

// RemoveSpell: the actor forgets the spell and its effects end. False when it did not know it.
n_remove_spell :: proc(c: ^Call, args: []Value) -> Value {
	spell := arg_form(c, args, 0)
	if !worldstate.remove_spell(c.ws, c.db, c.self, spell) {return false}
	for h in spell_effects(c.ws, c.self, spell) {worldstate.end_effect(c.ws, h)}
	return true
}

// ApplyEffect(akEffect, afMagnitude = 0[, afDuration]) is not Papyrus: it starts an effect on the
// actor directly, with its own m (a passive is an effect, the vampire stage its m).
// With no duration it lasts until DispelEffect. A duration given is always a timed one; a negative
// one, a computed time that ran out, is 0. No number means "lasts", so no lag or arithmetic can make
// a timed effect last. It is saved with its m.
n_apply_effect :: proc(c: ^Call, args: []Value) -> Value {
	effect := arg_form(c, args, 0)
	if effect == 0 {return nil}
	lasts := len(args) < 3 || args[2] == nil
	d := arg_f32(args, 2, 0)
	entries := []gamedb.Magic_Effect_Ref{{effect = effect, magnitude = arg_f32(args, 1, 0), duration = max(d, 0)}}
	start_effects(c, effect, entries, lasts, c.self, c.self)
	return nil
}

// DispelEffect(akEffect) is not Papyrus: it ends that effect's running copies on the actor, whatever
// started them. True when it had any.
n_dispel_effect :: proc(c: ^Call, args: []Value) -> Value {
	effect, any := arg_form(c, args, 0), false
	for h in worldstate.effects_on(c.ws, c.self) {
		if e := c.ws.effects[h]; e.effect == effect && !e.ended {
			worldstate.end_effect(c.ws, h)
			any = true
		}
	}
	return any
}

// DispelTagged(asPattern) is not Papyrus: vanilla's Dispel Effects with Keywords, from an effect's
// land (Cure Disease: e.target:DispelTagged("disease")). Whole spells end, as in vanilla.
n_dispel_tagged :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.dispel_tagged(c.ws, c.db, c.self, arg_str(args, 0))
	return nil
}

// DispelSpell ends the spell's effects; the actor still knows it. True when it had any.
n_dispel_spell :: proc(c: ^Call, args: []Value) -> Value {
	effects := spell_effects(c.ws, c.self, arg_form(c, args, 0))
	for h in effects {worldstate.end_effect(c.ws, h)}
	return len(effects) > 0
}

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

// sync_constant_effects starts `actor`'s constant effects that are not running and ends the ones
// whose source it no longer has: the abilities in its spell list and its perks' ability entries,
// and the constant-effect enchantments of what it wears. After a mod update, on load or attach, and when its gear changes.
// (hole twin-enchantments :tags magic :sev polish) two worn items carrying the same ENCH form run it once; Skyrim adds enchantments.
// (hole list-effects :tags magic :sev polish) a race, NPC or perk list cannot name an effect, only an ability spell: an effect given by a list would need its own source, so the sync here does not end one a script applied with ApplyEffect.
sync_constant_effects :: proc(c: ^Call, actor: Form_ID) {
	sources := make([dynamic]Form_ID, context.temp_allocator)
	for s in worldstate.spell_list(c.ws, c.db, actor) {
		if is_ability(c, s) {append(&sources, s)}
	}
	for perk in worldstate.perk_list(c.ws, c.db, actor) {
		p, _ := gamedb.perk_of(c.db, perk)
		for e in p.entries {
			if e.kind == .Ability && is_ability(c, e.form) {append(&sources, e.form)}
		}
	}
	for w in worldstate.equipment(c.ws, c.db, actor).worn {
		slot, _ := gamedb.equip_slot_of(c.db, w.item)
		if is_constant_enchantment(c, slot.enchantment) {append(&sources, slot.enchantment)}
	}
	for h in worldstate.effects_on(c.ws, actor) {
		e := c.ws.effects[h]
		constant := is_ability(c, e.spell) || is_constant_enchantment(c, e.spell)
		if !e.ended && constant && !slice.contains(sources[:], e.spell) {worldstate.end_effect(c.ws, h)}
	}
	for s in sources {
		if len(spell_effects(c.ws, actor, s)) > 0 {continue}
		if entries, ok := enchantment_entries(c, s); ok {
			start_effects(c, s, entries, true, actor, actor)
		} else {
			start_spell(c, s, actor, actor)
		}
	}
}

@(private)
is_ability :: proc(c: ^Call, spell: Form_ID) -> bool {
	v, _ := worldstate.spell_view(c.ws, c.db, spell)
	return v.ability
}

// enchantment_entries are what an enchantment applies: its definition's entries, else
// its record's.
enchantment_entries :: proc(c: ^Call, ench: Form_ID) -> ([]gamedb.Magic_Effect_Ref, bool) {
	if v, ok := worldstate.spell_view(c.ws, c.db, ench); ok && v.defined {return v.entries, true}
	e, ok := gamedb.enchantment_of(c.db, ench)
	return e.effects, ok
}

@(private)
is_constant_enchantment :: proc(c: ^Call, form: Form_ID) -> bool {
	if d, defined := c.ws.content.spell_defs[form]; defined {return d.constant}
	e, ok := gamedb.enchantment_of(c.db, form)
	return ok && e.info.cast_type == .Constant_Effect
}

// (hole death-dispel :tags (magic unclaimed) :sev gap) a death ends no effect: vanilla dispels every effect on a dying actor unless its MGEF has No Death Dispel (0x10000000); OnEffectFinish then reaches soul trap and ash pile scripts with the dead target still valid.
// DispelAllSpells ends every effect with a duration; abilities stay.
n_dispel_all_spells :: proc(c: ^Call, args: []Value) -> Value {
	for h in worldstate.effects_on(c.ws, c.self) {
		if !c.ws.effects[h].lasts {worldstate.end_effect(c.ws, h)}
	}
	return nil
}

// recheck_effect re-tests the conditions of a running effect's entry (tick_effects, each second). With
// none, a script's SetActive stands.
recheck_effect :: proc(c: ^Call, h: Form_ID) {
	e := &c.ws.effects[h]
	if e.ended {return}
	if holds, tested := entry_holds(c, e^); tested {e.inactive = !holds}
}

// entry_holds tests the conditions of the source entry that an effect came from: on its target, with its
// caster as the condition target. `tested` is false when it has none.
@(private = "file")
entry_holds :: proc(c: ^Call, e: worldstate.Active_Effect) -> (holds, tested: bool) {
	if entries, defined := worldstate.source_entries(c.ws, e.spell); defined {
		if e.item >= len(entries) || entries[e.item].conditions == nil {return}
		return worldstate.expr_holds(c.ws, c.db, entries[e.item].conditions, {subject = e.target, target = e.caster}), true
	}
	items := gamedb.effect_items_of(c.db, e.spell)
	if e.item >= len(items) || len(items[e.item].conditions) == 0 {return}
	ctx := condition_context(c, e.target, e.caster)
	return conditions.all(&ctx, items[e.item].conditions), true
}

// source_item is the first entry of `source` that applies `effect`: Active_Effect.item. Past the last one
// when none does.
source_item :: proc(c: ^Call, source, effect: Form_ID) -> int {
	if entries, defined := worldstate.source_entries(c.ws, source); defined {
		for e, i in entries {
			if e.effect == effect {return i}
		}
		return len(entries)
	}
	items := gamedb.effect_items_of(c.db, source)
	for e, i in items {
		if e.effect == effect {return i}
	}
	return len(items)
}

// Cast(akSource, akTarget): no target hits the source.
// An ability does nothing: it applies only from a spell list (CK wiki, Spell).
n_spell_cast :: proc(c: ^Call, args: []Value) -> Value {
	if is_ability(c, c.self) {return nil}
	source := arg_form(c, args, 0)
	target := arg_form(c, args, 1)
	cast_spell(c, c.self, target if target != 0 else source, source)
	return nil
}

// tick_ai_casts lands the spells packages cast (UseMagic) since the last tick.
tick_ai_casts :: proc(c: ^Call) {
	for o in c.ws.ai.casts {cast_spell(c, o.spell, o.target, o.caster)}
	clear(&c.ws.ai.casts)
}

// RemoteCast(akSource, akBlameActor, akTarget): the blamed actor is the caster.
n_spell_remote_cast :: proc(c: ^Call, args: []Value) -> Value {
	if is_ability(c, c.self) {return nil}
	source, blame, target := arg_form(c, args, 0), arg_form(c, args, 1), arg_form(c, args, 2)
	cast_spell(c, c.self, target if target != 0 else source, blame if blame != 0 else source)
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

// DoCombatSpellApply(akSpell, akTarget): the spell lands on the target as a hit from this actor, with
// no cast and no cost.
n_combat_spell_apply :: proc(c: ^Call, args: []Value) -> Value {
	target := arg_form(c, args, 1)
	if target == 0 {return nil}
	start_spell(c, arg_form(c, args, 0), target, c.self)
	worldstate.strike(c.ws, target, c.self)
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

// cast_spell casts a spell at no cost, unless an on_cast of its effects cancels it.
cast_spell :: proc(c: ^Call, spell, target, caster: Form_ID) {
	if worldstate.run_cast_behaviors(c.ws, caster, spell) {launch_spell(c, spell, target, caster)}
}

// launch_spell sends a spell from `caster` at `target`: a self spell starts at once, any other goes to
// the magicphys seam for its body.
@(private)
launch_spell :: proc(c: ^Call, spell, target, caster: Form_ID) {
	v, ok := worldstate.spell_view(c.ws, c.db, spell)
	if !ok {return}
	if v.self || target == caster {
		start_spell(c, spell, target, caster)
	} else {
		worldstate.request_launch(c.ws, spell, caster, target)
	}
}

// start_spell starts a spell's effects. An ability or a constant effect lasts until removed; any
// other lasts its authored duration.
start_spell :: proc(c: ^Call, spell, target, caster: Form_ID) {
	v, ok := worldstate.spell_view(c.ws, c.db, spell)
	if !ok {return}
	start_effects(c, spell, v.entries, v.passive, target, caster)
}

// (hole weapon-poison :tags (magic combat unclaimed) :sev gap) a poison goes on no weapon: no poisoned state or dose count (Mod_Poison_Dose_Count) and no apply on hit.
// use_item uses up one of `actor`'s items used from the inventory (a potion, food) and
// starts its effects on it (EquipItem, the inventory menu): OnItemRemoved, then OnObjectEquipped.
// False for a poison, which goes on a weapon, and for an item held to use.
use_item :: proc(c: ^Call, actor, item: Form_ID) -> bool {
	v, ok := worldstate.item_view(c.ws, c.db, item)
	if !ok || v.use != .Inventory || v.poison || worldstate.inv_count(c.ws, c.db, actor, item) == 0 {return false}
	move_items(c, {base = item, from = actor, count = 1})
	append(&c.ws.equip_changes, worldstate.Equip_Change{actor, item, true})
	start_effects(c, item, v.entries, false, actor, actor)
	return true
}

// start_effects starts each effect of `source` whose MGEF's conditions pass. The source's own
// conditions for that effect decide whether it is active, now and at each second's recheck (CK
// wiki, Magic Effect: Target Conditions). They run on the target, with the caster as the condition
// target. A record's magnitude goes through its resistance (worldstate.resisted), then every
// effect's through perks, the magichit hooks (the last resists a defined effect) and the effect's own
// behavior (worldstate.land_effect); effects stack by worldstate.stack_effect. A timed effect goes on
// for its taper after its duration. `first` is where `effects` starts in the source's entries.
// (hole concentration-conditions :tags (magic unclaimed) :sev polish :needs (concentration)) a concentration spell inverts the checks: its spell-side conditions once at the cast start, its effect-side each second as the effect reapplies. Both run the fire-and-forget way.
@(private)
start_effects :: proc(c: ^Call, source: Form_ID, effects: []gamedb.Magic_Effect_Ref, lasts: bool, target, caster: Form_ID, first := 0) {
	if target == 0 {return}
	hit := magic.Hit{source, caster, target, true}
	if !hit_lands(c, hit) {return}
	ctx := condition_context(c, target, caster)
	_, is_spell := worldstate.spell_view(c.ws, c.db, source)
	if is_spell && caster != 0 && caster != target {append(&c.ws.hits, worldstate.Hit{target, caster, source, 0, {}})} // OnHit; a spell has no PROJ form to name
	starting := make([dynamic]worldstate.Active_Effect, context.temp_allocator)
	for e, i in effects {
		mgef, _ := gamedb.magic_effect_of(c.db, e.effect)
		def, defined := c.ws.content.effect_defs[e.effect] // landing tests a definition's own conditions
		if !defined && !conditions.all(&ctx, mgef.conditions) {continue}
		taper := 0 if lasts else def.taper if defined else mgef.info.taper_duration
		duration := f32(e.duration)
		m := e.magnitude if defined else worldstate.resisted(c.ws, c.db, source, e.effect, target, e.magnitude)
		m, duration = effect_numbers(c, hit, e.effect, m, duration)
		eff := worldstate.Active_Effect{effect = e.effect, spell = source, target = target, caster = caster, lasts = lasts, duration = duration, taper = taper, magnitude = m, item = first + i}
		if holds, tested := entry_holds(c, eff); tested {eff.inactive = !holds}
		if !worldstate.land_effect(c.ws, c.db, &eff) {continue}
		if worldstate.stack_effect(c.ws, c.db, eff) {append(&starting, eff)}
	}
	for eff in starting {worldstate.start_effect(c.ws, eff)}
}

// spell_effects lists the live effects `spell` put on `target`.
spell_effects :: proc(ws: ^worldstate.World_State, target, spell: Form_ID) -> []Form_ID {
	out := make([dynamic]Form_ID, context.temp_allocator)
	for h in worldstate.effects_on(ws, target) {
		if e := ws.effects[h]; e.spell == spell && !e.ended {append(&out, h)}
	}
	return out[:]
}

