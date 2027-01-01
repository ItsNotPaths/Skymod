package script

// Magic effects, the script lifecycle only (mydocs/script-api.md section 3): a spell's scripted
// effects start on a target, run their duration and end. Each is an effect instance keyed by
// its handle (worldstate.Active_Effect).
// (hole effect-fx :tags (magic vfx unclaimed) :sev gap :needs (particles)) an effect's art, shaders and light (its MGEF's hit art, casting art) do not show.
// (hole effect-sounds :tags (magic audio unclaimed) :sev gap :needs (cast-animation concentration)) an effect's charge, ready, cast-loop and draw/sheathe sounds do not play: casting is instant. Release and on-hit play (casting.odin).

import "core:slice"
import "../conditions"
import "../gamedb"
import "../magic"
import "../worldstate"

// ── spell lists ──────────────────────────────────────────────────────────────

// (hole disease-effects :tags (magic unclaimed) :sev gap) a caught disease does nothing: AddSpell and sync_constant_effects start abilities only, so a Disease spell sits in the list with GetDisease 1 and no penalty; no hit passes one on.
// add_spell: the actor learns the spell; an ability starts. False when it already knew it.
add_spell :: proc(c: ^Call, actor, spell: Form_ID) -> bool {
	if !worldstate.give_spell(c.ws, c.db, actor, spell) {return false}
	if is_ability(c, spell) {start_spell(c, spell, actor, actor)}
	return true
}

// remove_spell: the actor forgets the spell and its effects end. False when it did not know it.
remove_spell :: proc(c: ^Call, actor, spell: Form_ID) -> bool {
	if !worldstate.remove_spell(c.ws, c.db, actor, spell) {return false}
	dispel_spell(c, actor, spell)
	return true
}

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
		ench := worldstate.unit_enchantment(c.ws, c.db, w.item, w.unit)
		if is_constant_enchantment(c, ench) {append(&sources, ench)}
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

is_ability :: proc(c: ^Call, spell: Form_ID) -> bool {
	v, _ := worldstate.spell_view(c.ws, c.db, spell)
	return v.ability
}

// enchantment_entries are what an enchantment applies: crafted, defined, or record.
enchantment_entries :: proc(c: ^Call, ench: Form_ID) -> ([]gamedb.Magic_Effect_Ref, bool) {
	if ce, crafted := c.ws.crafted_enchantments[ench]; crafted {return worldstate.crafted_effect_refs(ce.effects), true}
	if v, ok := worldstate.spell_view(c.ws, c.db, ench); ok && v.defined {return v.entries, true}
	e, ok := gamedb.enchantment_of(c.db, ench)
	return e.effects, ok
}

@(private)
is_constant_enchantment :: proc(c: ^Call, form: Form_ID) -> bool {
	if ce, crafted := c.ws.crafted_enchantments[form]; crafted {return ce.cast_type == .Constant_Effect}
	if d, defined := c.ws.content.spell_defs[form]; defined {return d.constant}
	e, ok := gamedb.enchantment_of(c.db, form)
	return ok && e.info.cast_type == .Constant_Effect
}

// ── casting ──────────────────────────────────────────────────────────────────

// script_cast casts from `source`: no target hits the source, and `blame` is the caster when given.
// An ability does nothing: it applies only from a spell list (CK wiki, Spell).
script_cast :: proc(c: ^Call, spell, source, target: Form_ID, blame: Form_ID = 0) {
	if is_ability(c, spell) {return}
	cast_spell(c, spell, target if target != 0 else source, blame if blame != 0 else source)
}

// tick_ai_casts lands the spells packages cast (UseMagic) since the last tick.
tick_ai_casts :: proc(c: ^Call) {
	for o in c.ws.ai.casts {cast_spell(c, o.spell, o.target, o.caster)}
	clear(&c.ws.ai.casts)
}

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

// combat_spell_apply lands the spell on the target as a hit from `attacker`, with no cast and no cost.
combat_spell_apply :: proc(c: ^Call, attacker, spell, target: Form_ID) {
	if target == 0 {return}
	start_spell(c, spell, target, attacker)
	worldstate.strike(c.ws, target, attacker)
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
	if actor == c.ws.player && item in c.db.ingredients {
		learn_slots := worldstate.ingredient_learn_count(c.ws, c.db, actor, item)
		for s in u8(0) ..< u8(min(learn_slots, 4)) {worldstate.learn_ingredient_effect(c.ws, item, s)}
	}
	start_effects(c, item, v.entries, false, actor, actor)
	return true
}

// ── running effects ──────────────────────────────────────────────────────────

// start_effects starts each effect of `source` whose MGEF's conditions pass. The source's own
// conditions for that effect decide whether it is active, now and at each second's recheck (CK
// wiki, Magic Effect: Target Conditions). They run on the target, with the caster as the condition
// target. A record's magnitude goes through its resistance (worldstate.resisted), then every
// effect's through perks, the magichit hooks (the last resists a defined effect) and the effect's own
// behavior (worldstate.land_effect); effects stack by worldstate.stack_effect. A timed effect goes on
// for its taper after its duration. `first` is where `effects` starts in the source's entries.
// (hole concentration-conditions :tags (magic unclaimed) :sev polish :needs (concentration)) a concentration spell inverts the checks: its spell-side conditions once at the cast start, its effect-side each second as the effect reapplies. Both run the fire-and-forget way.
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

// apply_effect starts an effect on the actor directly, with its own magnitude. With no duration it
// lasts until dispel_effect; a negative one, a computed time that ran out, is 0.
apply_effect :: proc(c: ^Call, actor, effect: Form_ID, magnitude: f32, duration: Maybe(f32) = nil) {
	if effect == 0 {return}
	d, timed := duration.?
	entries := []gamedb.Magic_Effect_Ref{{effect = effect, magnitude = magnitude, duration = max(d, 0)}}
	start_effects(c, effect, entries, !timed, actor, actor)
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

// spell_effects lists the live effects `spell` put on `target`.
spell_effects :: proc(ws: ^worldstate.World_State, target, spell: Form_ID) -> []Form_ID {
	out := make([dynamic]Form_ID, context.temp_allocator)
	for h in worldstate.effects_on(ws, target) {
		if e := ws.effects[h]; e.spell == spell && !e.ended {append(&out, h)}
	}
	return out[:]
}

// dispel_spell ends the spell's effects; the actor still knows it. True when it had any.
dispel_spell :: proc(c: ^Call, actor, spell: Form_ID) -> bool {
	effects := spell_effects(c.ws, actor, spell)
	for h in effects {worldstate.end_effect(c.ws, h)}
	return len(effects) > 0
}

// dispel_effect ends that effect's running copies on the actor, whatever started them. True when it
// had any.
dispel_effect :: proc(c: ^Call, actor, effect: Form_ID) -> (had: bool) {
	for h in worldstate.effects_on(c.ws, actor) {
		if e := c.ws.effects[h]; e.effect == effect && !e.ended {
			worldstate.end_effect(c.ws, h)
			had = true
		}
	}
	return
}

// (hole death-dispel :tags (magic unclaimed) :sev gap) a death ends no effect: vanilla dispels every effect on a dying actor unless its MGEF has No Death Dispel (0x10000000); OnEffectFinish then reaches soul trap and ash pile scripts with the dead target still valid.
// dispel_all_spells ends every effect with a duration; abilities stay.
dispel_all_spells :: proc(c: ^Call, actor: Form_ID) {
	for h in worldstate.effects_on(c.ws, actor) {
		if !c.ws.effects[h].lasts {worldstate.end_effect(c.ws, h)}
	}
}
