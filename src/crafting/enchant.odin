package crafting

// Enchanting mode: Disenchant items to learn base ENCH forms, or enchant gear with known ENCH + filled SLGM.

import "core:fmt"
import "core:math"
import "core:slice"
import "../formats/esm"
import "../gamedb"
import "../script"
import "../worldstate"

Enchant_Tab :: enum u8 {
	Disenchant,
	Item,
	Enchantment,
	Soul_Gem,
}

ENCHANT_TAB_LABELS := [Enchant_Tab]string{
	.Disenchant  = "Disenchant",
	.Item        = "Item",
	.Enchantment = "Enchantment",
	.Soul_Gem    = "Soul Gem",
}

// Vanilla soul gem charge capacities & apparel magnitude multipliers (index = soul level 1..5).
SOUL_CHARGES := [6]f32{0, 250, 500, 1000, 2000, 3000}
SOUL_MULTS   := [6]f32{0, 1.0 / 12.0, 1.0 / 6.0, 1.0 / 3.0, 2.0 / 3.0, 1.0}

@(private = "file")
Gear_Row :: struct {
	base:   Form_ID,
	unit:   Form_ID,
	ench:   Form_ID,
	label:  string,
	detail: string,
}

@(private = "file")
disenchantable_rows :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB) -> []Gear_Row {
	out := make([dynamic]Gear_Row, context.temp_allocator)
	for st in worldstate.inv_stacks(ws, db, ws.player) {
		slot, has := gamedb.equip_slot_of(db, st.item)
		if !has || (slot.kind != .Weapon && slot.kind != .Armor) {continue}
		if worldstate.has_keyword_edid(db, st.item, "MagicDisallowEnchanting") {continue}
		ench := worldstate.unit_enchantment(ws, db, st.item, st.unit)
		if ench == 0 || ench in ws.crafted_enchantments {continue}
		if worldstate.enchantment_known(ws, db, ench) {continue}
		// Skip currently equipped unique unit.
		if st.unit != 0 && worldstate.worn_unit(ws, db, ws.player, st.item) == st.unit {continue}
		ench_name := worldstate.display_name(ws, db, worldstate.base_enchantment_of(db, ench))
		append(&out, Gear_Row{
			base   = st.item,
			unit   = st.unit,
			ench   = ench,
			label  = item_label(ws, db, st.item, st.unit),
			detail = ench_name,
		})
	}
	slice.sort_by(out[:], proc(a, b: Gear_Row) -> bool {return a.label < b.label})
	return out[:]
}

@(private = "file")
enchantable_rows :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB) -> []Gear_Row {
	out := make([dynamic]Gear_Row, context.temp_allocator)
	for st in worldstate.inv_stacks(ws, db, ws.player) {
		slot, has := gamedb.equip_slot_of(db, st.item)
		if !has || (slot.kind != .Weapon && slot.kind != .Armor) {continue}
		if worldstate.has_keyword_edid(db, st.item, "MagicDisallowEnchanting") {continue}
		if worldstate.item_is_enchanted(ws, db, st.item, st.unit) {continue}
		lbl := item_label(ws, db, st.item, st.unit)
		if st.count > 1 {lbl = fmt.tprintf("%s (%d)", lbl, st.count)}
		append(&out, Gear_Row{base = st.item, unit = st.unit, label = lbl})
	}
	slice.sort_by(out[:], proc(a, b: Gear_Row) -> bool {return a.label < b.label})
	return out[:]
}

@(private = "file")
enchantment_compatible :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, item, ench: Form_ID) -> bool {
	if item == 0 {return true}
	slot, has_slot := gamedb.equip_slot_of(db, item)
	e, has_e := gamedb.enchantment_of(db, ench)
	if !has_slot || !has_e {return false}
	if slot.kind == .Weapon && e.info.cast_type == .Constant_Effect {return false}
	if slot.kind == .Armor && e.info.cast_type != .Constant_Effect {return false}
	if e.worn_restrictions != 0 {
		list, _ := gamedb.form_list_of(db, e.worn_restrictions)
		matched := false
		for kw in list {
			if worldstate.has_keyword(ws, db, item, kw) {matched = true; break}
		}
		if !matched {return false}
	}
	return true
}

@(private = "file")
known_enchantment_rows :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, target_item: Form_ID) -> []Gear_Row {
	out := make([dynamic]Gear_Row, context.temp_allocator)
	for ench in ws.known_enchantments {
		if !enchantment_compatible(ws, db, target_item, ench) {continue}
		lbl := worldstate.display_name(ws, db, ench)
		if lbl == "" {lbl = fmt.tprintf("Enchantment 0x%08X", u32(ench))}
		append(&out, Gear_Row{base = ench, ench = ench, label = lbl})
	}
	slice.sort_by(out[:], proc(a, b: Gear_Row) -> bool {return a.label < b.label})
	return out[:]
}

@(private = "file")
filled_soul_gem_rows :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB) -> []Gear_Row {
	out := make([dynamic]Gear_Row, context.temp_allocator)
	for item in worldstate.inv_items(ws, db, ws.player) {
		sg, ok := gamedb.soul_gem_of(db, item)
		if !ok || sg.soul == 0 {continue}
		cnt := worldstate.inv_count(ws, db, ws.player, item)
		if cnt <= 0 {continue}
		lvl := clamp(int(sg.soul), 1, 5)
		append(&out, Gear_Row{
			base   = item,
			label  = fmt.tprintf("%s (%d)", item_label(ws, db, item), cnt),
			detail = fmt.tprintf("Charge %.0f", SOUL_CHARGES[lvl]),
		})
	}
	slice.sort_by(out[:], proc(a, b: Gear_Row) -> bool {return a.label < b.label})
	return out[:]
}

@(private = "file")
enchantment_base_cost :: proc(db: ^gamedb.DB, ench: Form_ID) -> f32 {
	e, ok := gamedb.enchantment_of(db, ench)
	if !ok {return 0}
	if e.info.cost > 0 {return f32(e.info.cost)}
	total: f32
	for fx in e.effects {
		mgef, _ := gamedb.magic_effect_of(db, fx.effect)
		total += mgef.info.base_cost * math.pow(max(fx.magnitude, 1), 1.1)
	}
	return max(total, 1)
}

@(private = "file")
build_enchant_effects :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB) -> (effects: []worldstate.Crafted_Effect, cost: f32, charge: f32, charges: i32, is_weapon: bool) {
	if s.enchant_item == 0 || len(s.enchant_effects) == 0 || s.enchant_soul == 0 {return}
	slot, ok := gamedb.equip_slot_of(db, s.enchant_item)
	sg, sg_ok := gamedb.soul_gem_of(db, s.enchant_soul)
	if !ok || !sg_ok || sg.soul == 0 {return}

	is_weapon = slot.kind == .Weapon
	lvl := clamp(int(sg.soul), 1, 5)
	charge = SOUL_CHARGES[lvl]
	soul_mult := f32(1.0) if is_weapon else SOUL_MULTS[lvl]
	slider_scale := (0.25 + s.slider * 1.5) if is_weapon else 1.0

	skill := worldstate.av_current(ws, db, ws.player, "Enchanting")
	fortify := worldstate.av_current(ws, db, ws.player, "EnchantingMod")
	eff_skill := skill * (1.0 + fortify * 0.01)
	sf := gamedb.setting_float(db, "fEnchantingSkillFactor", 1.25)
	so := gamedb.setting_float(db, "fEnchantingSkillOffset", 0.0)
	ss := gamedb.setting_float(db, "fEnchantingSkillScale", 0.01)
	cost_exp := gamedb.setting_float(db, "fEnchantingCostExponent", 1.1)

	out := make([dynamic]worldstate.Crafted_Effect, context.temp_allocator)
	for ench in s.enchant_effects {
		e, has_e := gamedb.enchantment_of(db, ench)
		if !has_e {continue}
		for fx in e.effects {
			mgef, _ := gamedb.magic_effect_of(db, fx.effect)
			perk_mult := worldstate.enchantment_power_mult(ws, db, ws.player, s.enchant_item, ench, fx.effect)
			scaled := f32(worldstate.calc(ws, .EnchantPower, f64(fx.magnitude), f64(eff_skill), f64(sf), f64(so), f64(ss))) * soul_mult * perk_mult * slider_scale
			mag := scaled if (mgef.info.flags & esm.MGEF_NO_MAGNITUDE == 0) else 0
			dur := fx.duration
			if mgef.info.flags & esm.MGEF_POWER_AFFECTS_DURATION != 0 {
				dur = f32(worldstate.calc(ws, .EnchantPower, f64(fx.duration), f64(eff_skill), f64(sf), f64(so), f64(ss))) * soul_mult * perk_mult * slider_scale
			}
			append(&out, worldstate.Crafted_Effect{effect = fx.effect, magnitude = mag, area = fx.area, duration = dur})
			cost += max(mgef.info.base_cost, 1) * math.pow(max(mag, 1), cost_exp)
		}
	}
	if is_weapon && cost > 0 {
		charges = i32(worldstate.calc(ws, .EnchantChargeCount, f64(charge), f64(cost)))
	}
	return out[:], cost, charge, charges, is_weapon
}

@(private)
enchant_view :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB, v: ^View) {
	cats := make([]string, len(Enchant_Tab), context.temp_allocator)
	for lbl, tab in ENCHANT_TAB_LABELS {cats[int(tab)] = lbl}
	s.category = clamp(s.category, 0, len(Enchant_Tab) - 1)
	tab := Enchant_Tab(s.category)
	v.categories = cats
	v.active_category = s.category

	switch tab {
	case .Disenchant:
		rows := disenchantable_rows(ws, db)
		s.selected = clamp(s.selected, 0, max(len(rows) - 1, 0))
		entries := make([]Entry, len(rows), context.temp_allocator)
		for r, i in rows {
			entries[i] = {id = r.base, unit = r.unit, label = r.label, detail = r.detail, enabled = true, selected = i == s.selected}
		}
		v.entries = entries
		if len(rows) > 0 {
			pick := rows[s.selected]
			v.preview = {
				present     = true,
				name        = pick.label,
				subtitle    = fmt.tprintf("Destroys item to learn: %s", pick.detail),
				can_craft   = true,
				craft_label = "Disenchant",
			}
		}
		return

	case .Item:
		rows := enchantable_rows(ws, db)
		entries := make([]Entry, len(rows), context.temp_allocator)
		for r, i in rows {
			sel := r.base == s.enchant_item && r.unit == s.enchant_unit
			entries[i] = {id = r.base, unit = r.unit, label = r.label, enabled = true, selected = sel}
		}
		v.entries = entries

	case .Enchantment:
		rows := known_enchantment_rows(ws, db, s.enchant_item)
		max_n := worldstate.max_enchantments_allowed(ws, db, ws.player, s.enchant_item)
		entries := make([]Entry, len(rows), context.temp_allocator)
		for r, i in rows {
			sel := slice.contains(s.enchant_effects[:], r.ench)
			entries[i] = {id = r.ench, label = r.label, enabled = sel || len(s.enchant_effects) < max_n, selected = sel}
		}
		v.entries = entries

	case .Soul_Gem:
		rows := filled_soul_gem_rows(ws, db)
		entries := make([]Entry, len(rows), context.temp_allocator)
		for r, i in rows {
			sel := r.base == s.enchant_soul
			entries[i] = {id = r.base, label = r.label, detail = r.detail, enabled = true, selected = sel}
		}
		v.entries = entries
	}
	v.preview = enchant_preview(s, ws, db)
}

@(private = "file")
enchant_preview :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB) -> Preview {
	ready := s.enchant_item != 0 && len(s.enchant_effects) > 0 && s.enchant_soul != 0
	effects, _, _, charges, is_weapon := build_enchant_effects(s, ws, db)
	eff_lines := make([]Effect_Line, len(effects), context.temp_allocator)
	for ce, i in effects {
		eff_lines[i] = {
			name   = gamedb.name_of(db, ce.effect),
			detail = fmt.tprintf("mag %.0f, dur %.0fs", ce.magnitude, ce.duration),
			known  = true,
		}
	}
	name := s.custom_name if s.custom_name != "" else (item_label(ws, db, s.enchant_item, s.enchant_unit) if s.enchant_item != 0 else "Select Item, Enchantment, and Soul Gem")
	reason := ""
	switch {
	case s.enchant_item == 0:         reason = "Select an item"
	case len(s.enchant_effects) == 0: reason = "Select an enchantment"
	case s.enchant_soul == 0:         reason = "Select a filled soul gem"
	}
	return {
		present     = true,
		name        = name,
		effects     = eff_lines,
		show_slider = ready && is_weapon,
		slider      = s.slider,
		charges     = charges,
		show_name   = s.enchant_item != 0,
		custom_name = s.custom_name,
		can_craft   = ready && len(effects) > 0,
		craft_label = "Enchant",
		reason      = reason,
	}
}

@(private)
enchant_pick :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB, idx: int) {
	switch Enchant_Tab(clamp(s.category, 0, len(Enchant_Tab) - 1)) {
	case .Disenchant:
		s.selected = max(idx, 0)
	case .Item:
		rows := enchantable_rows(ws, db)
		if idx < 0 || idx >= len(rows) {return}
		r := rows[idx]
		if s.enchant_item == r.base && s.enchant_unit == r.unit {
			s.enchant_item, s.enchant_unit = 0, 0
			return
		}
		s.enchant_item, s.enchant_unit = r.base, r.unit
		for i := len(s.enchant_effects) - 1; i >= 0; i -= 1 {
			if !enchantment_compatible(ws, db, s.enchant_item, s.enchant_effects[i]) {
				ordered_remove(&s.enchant_effects, i)
			}
		}
	case .Enchantment:
		rows := known_enchantment_rows(ws, db, s.enchant_item)
		if idx < 0 || idx >= len(rows) {return}
		ench := rows[idx].ench
		for e, i in s.enchant_effects {
			if e == ench {ordered_remove(&s.enchant_effects, i); return}
		}
		max_n := worldstate.max_enchantments_allowed(ws, db, ws.player, s.enchant_item)
		if len(s.enchant_effects) < max_n {append(&s.enchant_effects, ench)}
	case .Soul_Gem:
		rows := filled_soul_gem_rows(ws, db)
		if idx < 0 || idx >= len(rows) {return}
		gem := rows[idx].base
		s.enchant_soul = 0 if s.enchant_soul == gem else gem
	}
}

@(private)
enchant_craft :: proc(s: ^Session, c: ^script.Call) -> bool {
	if Enchant_Tab(clamp(s.category, 0, len(Enchant_Tab) - 1)) == .Disenchant {return disenchant_craft(s, c)}

	if s.enchant_item == 0 || len(s.enchant_effects) == 0 || s.enchant_soul == 0 {
		set_status(s, "Select an item, enchantment, and filled soul gem.")
		return false
	}
	if worldstate.inv_count(c.ws, c.db, c.ws.player, s.enchant_soul) <= 0 {
		set_status(s, "No filled soul gem left.")
		s.enchant_soul = 0
		return false
	}

	effects, cost, charge, _, is_weapon := build_enchant_effects(s, c.ws, c.db)
	if len(effects) == 0 {return false}

	// Materialize target unit before consuming the soul gem so a missing item wastes nothing.
	unit := materialize_unit(c.ws, c.db, c.ws.player, s.enchant_item, s.enchant_unit)
	if unit == 0 {return false}
	script.move_items(c, {base = s.enchant_soul, from = c.ws.player, count = 1})

	final_name := s.custom_name if s.custom_name != "" else item_label(c.ws, c.db, s.enchant_item, unit)
	ench_id := worldstate.register_crafted_enchantment(c.ws, {
		name          = final_name,
		cost          = u32(max(cost, 0)),
		charge_amount = u32(charge) if is_weapon else 0,
		cast_type     = .Fire_And_Forget if is_weapon else .Constant_Effect,
		delivery      = .Contact if is_weapon else .Self,
		enchant_type  = .Enchantment,
		effects       = effects,
	})
	worldstate.set_unit_enchantment(c.ws, unit, ench_id, charge if is_weapon else 0, s.custom_name)

	if skill := skill_name_for(s.skill_index); skill != "" {
		xp := f32(worldstate.calc(c.ws, .EnchantXP, 1.0))
		if xp > 0 {worldstate.advance_skill(c.ws, c.db, c.ws.player, skill, xp)}
	}

	queue_craft_event(c.ws, c.db, s.bench_ref, s.enchant_item)
	set_status(s, fmt.tprintf("Enchanted %s.", final_name))

	// Clear item + soul gem selections after crafting; keep known enchantments accessible.
	s.enchant_item = 0
	s.enchant_unit = 0
	s.enchant_soul = 0
	clear(&s.enchant_effects)
	set_custom_name(s, "")
	return true
}

@(private = "file")
disenchant_craft :: proc(s: ^Session, c: ^script.Call) -> bool {
	rows := disenchantable_rows(c.ws, c.db)
	if len(rows) == 0 || s.selected < 0 || s.selected >= len(rows) {return false}
	pick := rows[s.selected]

	cost := enchantment_base_cost(c.db, pick.ench)
	base_ench := worldstate.learn_enchantment(c.ws, c.db, pick.ench)
	script.move_items(c, {base = pick.base, ref = pick.unit, from = c.ws.player, count = 1})

	if skill := skill_name_for(s.skill_index); skill != "" {
		scale := gamedb.setting_float(c.db, "fDisenchantSkillUse", 0.0025)
		xp := f32(worldstate.calc(c.ws, .DisenchantXP, f64(cost), f64(scale)))
		if xp > 0 {worldstate.advance_skill(c.ws, c.db, c.ws.player, skill, xp)}
	}

	queue_craft_event(c.ws, c.db, s.bench_ref, base_ench)
	set_status(s, fmt.tprintf("Learned %s.", worldstate.display_name(c.ws, c.db, base_ench)))
	return true
}
