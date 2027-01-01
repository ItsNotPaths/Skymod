package worldstate

// Crafting persistent state: learned enchantments, known ingredient effects, dynamic brewed potions,
// dynamic player enchantments, and tempering / crafting math backed by Content_DB.formulas.

import "core:slice"
import "core:strings"
import "../formats/esm"
import "../gamedb"

Crafted_Effect :: struct {
	effect:    Form_ID,
	magnitude: f32,
	area:      u32,
	duration:  f32,
}

Crafted_Potion :: struct {
	name:    string,
	value:   i32,
	weight:  f32,
	poison:  bool,
	effects: []Crafted_Effect,
}

Crafted_Enchantment :: struct {
	name:          string,
	cost:          u32,
	charge_amount: u32,
	cast_type:     esm.Cast_Type,
	delivery:      esm.Delivery,
	enchant_type:  esm.Enchant_Type,
	effects:       []Crafted_Effect,
}

alloc_dynamic_form :: proc(ws: ^World_State) -> Form_ID {
	id := ws.next_created
	ws.next_created += 1
	return id
}

// ── Knowledge (PlayerKnows) ──────────────────────────────────────────────────

learn_enchantment :: proc(ws: ^World_State, db: ^gamedb.DB, ench: Form_ID) -> Form_ID {
	base := base_enchantment_of(db, ench)
	if base != 0 {ws.known_enchantments[base] = true}
	return base
}

enchantment_known :: proc(ws: ^World_State, db: ^gamedb.DB, ench: Form_ID) -> bool {
	if ench == 0 {return false}
	if ench in ws.known_enchantments {return true}
	base := base_enchantment_of(db, ench)
	return base != 0 && base in ws.known_enchantments
}

base_enchantment_of :: proc(db: ^gamedb.DB, ench: Form_ID) -> Form_ID {
	if e, ok := gamedb.enchantment_of(db, ench); ok && e.base_enchantment != 0 {return e.base_enchantment}
	return ench
}

// learn_ingredient_effect marks effect slot `slot` (0..3) of `ingr` known; returns true if new.
learn_ingredient_effect :: proc(ws: ^World_State, ingr: Form_ID, slot: u8) -> bool {
	if ingr == 0 || slot >= 4 {return false}
	bit := u8(1 << slot)
	old := ws.known_ingredient_effects[ingr]
	if old & bit != 0 {return false}
	ws.known_ingredient_effects[ingr] = old | bit
	return true
}

ingredient_effect_known :: proc(ws: ^World_State, ingr: Form_ID, slot: u8) -> bool {
	if slot >= 4 {return false}
	return (ws.known_ingredient_effects[ingr] & u8(1 << slot)) != 0
}

ingredient_known_mask :: proc(ws: ^World_State, ingr: Form_ID) -> u8 {
	return ws.known_ingredient_effects[ingr]
}

// player_knows answers Form.PlayerKnows for words of power, enchantments, and ingredients.
player_knows :: proc(ws: ^World_State, db: ^gamedb.DB, form: Form_ID) -> bool {
	if word_taught(ws, ws.player, form) {return true}
	if enchantment_known(ws, db, form) {return true}
	if mask, ok := ws.known_ingredient_effects[form]; ok && mask != 0 {return true}
	return false
}

// ── Dynamic crafted potions & enchantments ───────────────────────────────────

// register_crafted_potion reuses an identical crafted potion form if one exists so stacks merge.
register_crafted_potion :: proc(ws: ^World_State, p: Crafted_Potion) -> Form_ID {
	for id, cur in ws.crafted_potions {
		if cur.name == p.name && cur.value == p.value && cur.poison == p.poison && slice.equal(cur.effects, p.effects) {
			return id
		}
	}
	id := alloc_dynamic_form(ws)
	effects := make([]Crafted_Effect, len(p.effects))
	copy(effects, p.effects)
	ws.crafted_potions[id] = {
		name    = strings.clone(p.name),
		value   = p.value,
		weight  = p.weight,
		poison  = p.poison,
		effects = effects,
	}
	return id
}

register_crafted_enchantment :: proc(ws: ^World_State, e: Crafted_Enchantment) -> Form_ID {
	id := alloc_dynamic_form(ws)
	effects := make([]Crafted_Effect, len(e.effects))
	copy(effects, e.effects)
	ws.crafted_enchantments[id] = {
		name          = strings.clone(e.name),
		cost          = e.cost,
		charge_amount = e.charge_amount,
		cast_type     = e.cast_type,
		delivery      = e.delivery,
		enchant_type  = e.enchant_type,
		effects       = effects,
	}
	return id
}

crafted_effect_refs :: proc(effects: []Crafted_Effect, allocator := context.temp_allocator) -> []gamedb.Magic_Effect_Ref {
	out := make([]gamedb.Magic_Effect_Ref, len(effects), allocator)
	for e, i in effects {
		out[i] = {effect = e.effect, magnitude = e.magnitude, area = e.area, duration = e.duration}
	}
	return out
}

// ── Tempering math & tiers ───────────────────────────────────────────────────

TEMPER_TIER_NAMES := [6]string{"Fine", "Superior", "Exquisite", "Flawless", "Epic", "Legendary"}

temper_tier_index :: proc(db: ^gamedb.DB, health: f32) -> int {
	h1 := gamedb.setting_float(db, "fHealthDataValue1", 1.1)
	if health < h1 - 0.001 {return -1}
	h6 := gamedb.setting_float(db, "fHealthDataValue6", 1.6)
	step := max((h6 - h1) / 5.0, 0.01)
	idx := int((health - h1 + 0.001) / step)
	return clamp(idx, 0, len(TEMPER_TIER_NAMES) - 1)
}

temper_tier_name :: proc(db: ^gamedb.DB, health: f32) -> string {
	idx := temper_tier_index(db, health)
	return TEMPER_TIER_NAMES[idx] if idx >= 0 else ""
}

// temper_health computes the quality health an actor achieves tempering `item`.
temper_health :: proc(ws: ^World_State, db: ^gamedb.DB, actor, item: Form_ID) -> f32 {
	skill := av_current(ws, db, actor, "Smithing")
	fortify := av_current(ws, db, actor, "SmithingMod")
	cond := gamedb.setting_float(db, "fSmithingConditionFactor", 1.0)
	h1 := gamedb.setting_float(db, "fHealthDataValue1", 1.1)
	h6 := gamedb.setting_float(db, "fHealthDataValue6", 1.6)
	eff_skill := perk_temper_skill(ws, db, actor, item, skill) * (1.0 + fortify * 0.01)
	return f32(calc(ws, .TemperHealth, f64(eff_skill), f64(cond), f64(h1), f64(h6)))
}

temper_weapon_bonus :: proc(ws: ^World_State, db: ^gamedb.DB, health: f32) -> f32 {
	if health <= 1.0 {return 0}
	h1 := gamedb.setting_float(db, "fHealthDataValue1", 1.1)
	h6 := gamedb.setting_float(db, "fHealthDataValue6", 1.6)
	wmax := gamedb.setting_float(db, "fSmithingWeaponMax", 10.0)
	return f32(calc(ws, .TemperWeaponBonus, f64(health), f64(h1), f64(h6), f64(wmax)))
}

temper_armor_bonus :: proc(ws: ^World_State, db: ^gamedb.DB, item: Form_ID, health: f32) -> f32 {
	if health <= 1.0 {return 0}
	h1 := gamedb.setting_float(db, "fHealthDataValue1", 1.1)
	h6 := gamedb.setting_float(db, "fHealthDataValue6", 1.6)
	amax := gamedb.setting_float(db, "fSmithingArmorMax", 10.0)
	is_cuirass := f64(1) if has_keyword_edid(db, item, "ArmorCuirass") else f64(0)
	return f32(calc(ws, .TemperArmorBonus, f64(health), f64(h1), f64(h6), f64(amax), is_cuirass))
}

temper_value :: proc(ws: ^World_State, db: ^gamedb.DB, base_value: i32, health: f32) -> i32 {
	if health <= 1.0 {return base_value}
	h6 := gamedb.setting_float(db, "fHealthDataValue6", 1.6)
	return i32(calc(ws, .TemperValue, f64(base_value), f64(health), f64(h6)))
}

has_keyword_edid :: proc(db: ^gamedb.DB, form: Form_ID, edid: string) -> bool {
	if kw, ok := gamedb.form_by_editor_id(db, edid); ok {
		return gamedb.has_keyword(db, form, kw)
	}
	return false
}
