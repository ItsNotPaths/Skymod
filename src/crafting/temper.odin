package crafting

// Smithing tempering mode: Grindstone (weapons) and Armor Workbench (armor).

import "core:fmt"
import "core:slice"
import "../conditions"
import "../gamedb"
import "../script"
import "../worldstate"

@(private = "file")
Temper_Row :: struct {
	recipe:     Form_ID,
	base:       Form_ID,
	unit:       Form_ID,
	label:      string,
	old_health: f32,
	new_health: f32,
	can_temper: bool,
	reason:     string,
}

@(private = "file")
collect_temper_rows :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB) -> []Temper_Row {
	recipes := bench_recipes(db, s.bench_base)
	by_item := make(map[Form_ID][dynamic]Form_ID, context.temp_allocator)
	for rid in recipes {
		r, ok := gamedb.recipe_of(db, rid)
		if !ok || r.result == 0 {continue}
		if r.result not_in by_item {by_item[r.result] = make([dynamic]Form_ID, context.temp_allocator)}
		append(&by_item[r.result], rid)
	}

	want_kind: gamedb.Equip_Kind = .Weapon if s.mode == .Temper_Weapon else .Armor
	out := make([dynamic]Temper_Row, context.temp_allocator)
	for st in worldstate.inv_stacks(ws, db, ws.player) {
		slot, has_slot := gamedb.equip_slot_of(db, st.item)
		if !has_slot || slot.kind != want_kind {continue}
		rids, has_r := by_item[st.item]
		if !has_r {continue}

		// Pick first recipe whose conditions (including EPTemperingItemIsEnchanted) pass for this item/unit.
		matched := Form_ID(0)
		ctx := craft_cond_ctx(ws, db, st.item, st.unit)
		for rid in rids {
			r, _ := gamedb.recipe_of(db, rid)
			if conditions.all(&ctx, r.conditions) {
				matched = rid
				break
			}
		}
		if matched == 0 {continue}

		r, _ := gamedb.recipe_of(db, matched)
		old_h := worldstate.unit_health(ws, st.unit)
		new_h := worldstate.temper_health(ws, db, ws.player, st.item)
		has_mats := has_materials(ws, db, r.ingredients)
		improves := new_h > old_h + 0.001 && worldstate.temper_tier_index(db, new_h) >= 0

		reason := ""
		if !improves {
			reason = "Skill too low to improve further"
		} else if !has_mats {
			reason = "Missing required materials"
		}

		lbl := item_label(ws, db, st.item, st.unit)
		if st.count > 1 {lbl = fmt.tprintf("%s (%d)", lbl, st.count)}
		append(&out, Temper_Row {
			recipe     = matched,
			base       = st.item,
			unit       = st.unit,
			label      = lbl,
			old_health = old_h,
			new_health = new_h,
			can_temper = improves && has_mats,
			reason     = reason,
		})
	}

	slice.sort_by(out[:], proc(a, b: Temper_Row) -> bool {
		if a.can_temper != b.can_temper {return a.can_temper}
		return a.label < b.label
	})
	return out[:]
}

@(private)
temper_view :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB, v: ^View) {
	rows := collect_temper_rows(s, ws, db)
	cats := make([]string, 1, context.temp_allocator)
	cats[0] = "Weapons" if s.mode == .Temper_Weapon else "Armor"
	s.category = 0
	s.selected = clamp(s.selected, 0, max(len(rows) - 1, 0))

	entries := make([]Entry, len(rows), context.temp_allocator)
	for row, i in rows {
		tier := worldstate.temper_tier_name(db, row.new_health)
		entries[i] = {
			id       = row.base,
			unit     = row.unit,
			label    = row.label,
			detail   = fmt.tprintf("-> %s", tier) if (row.can_temper && tier != "") else "",
			enabled  = row.can_temper,
			selected = i == s.selected,
		}
	}
	v.categories = cats
	v.active_category = 0
	v.entries = entries

	if len(rows) == 0 {return}
	pick := rows[s.selected]
	r, _ := gamedb.recipe_of(db, pick.recipe)
	base_val, _ := gamedb.value_of(db, pick.base)
	wt, _ := worldstate.item_weight(ws, db, pick.base)
	slot, _ := gamedb.equip_slot_of(db, pick.base)

	cur_stat, next_stat: f32
	stat_label: string
	if s.mode == .Temper_Weapon {
		stat_label = "Damage"
		cur_stat = slot.damage + worldstate.temper_weapon_bonus(ws, db, pick.old_health)
		next_stat = slot.damage + worldstate.temper_weapon_bonus(ws, db, max(pick.new_health, pick.old_health))
	} else {
		stat_label = "Armor"
		cur_stat = slot.gear.armor_rating + worldstate.temper_armor_bonus(ws, db, pick.base, pick.old_health)
		next_stat = slot.gear.armor_rating + worldstate.temper_armor_bonus(ws, db, pick.base, max(pick.new_health, pick.old_health))
	}

	next_tier := worldstate.temper_tier_name(db, pick.new_health)
	v.preview = {
		present     = true,
		name        = item_label(ws, db, pick.base, pick.unit),
		subtitle    = fmt.tprintf("Improves to %s", next_tier) if (pick.can_temper && next_tier != "") else "",
		value       = worldstate.temper_value(ws, db, base_val, pick.old_health),
		next_value  = worldstate.temper_value(ws, db, base_val, max(pick.new_health, pick.old_health)),
		weight      = wt,
		stat_label  = stat_label,
		stat_before = cur_stat,
		stat_after  = next_stat,
		materials   = build_material_lines(ws, db, r.ingredients),
		can_craft   = pick.can_temper,
		craft_label = "Improve",
		reason      = pick.reason,
	}
}

@(private)
temper_craft :: proc(s: ^Session, c: ^script.Call) -> bool {
	rows := collect_temper_rows(s, c.ws, c.db)
	if len(rows) == 0 || s.selected < 0 || s.selected >= len(rows) {return false}
	pick := rows[s.selected]
	if !pick.can_temper {
		set_status(s, pick.reason)
		return false
	}
	r, ok := gamedb.recipe_of(c.db, pick.recipe)
	if !ok {return false}

	unit := materialize_unit(c.ws, c.db, c.ws.player, pick.base, pick.unit)
	if unit == 0 {return false}
	consume_materials(c, r.ingredients)
	worldstate.set_unit_health(c.ws, unit, pick.new_health)

	// Point worn plain gear at the new tempered unit.
	eq := worldstate.equipment(c.ws, c.db, c.ws.player)
	for &w in eq.worn {
		if w.item == pick.base && w.unit == 0 {
			w.unit = unit
			break
		}
	}

	if skill := skill_name_for(s.skill_index); skill != "" {
		base_val, _ := gamedb.value_of(c.db, pick.base)
		xp := f32(worldstate.calc(
			c.ws, .TemperXP,
			f64(max(base_val, 1)), f64(pick.old_health), f64(pick.new_health),
			f64(gamedb.setting_float(c.db, "fTemperSkillUseExp", 0.6)),
			f64(gamedb.setting_float(c.db, "fTemperSkillUseMult", 8.0)),
			f64(gamedb.setting_float(c.db, "fTemperSkillUseOffset", 25.0)),
			f64(gamedb.setting_float(c.db, "fSmithingHealthMult", 1.0)),
		))
		if xp > 0 {worldstate.advance_skill(c.ws, c.db, c.ws.player, skill, xp)}
	}

	queue_craft_event(c.ws, c.db, s.bench_ref, pick.base)
	set_status(s, fmt.tprintf("Improved %s.", worldstate.unit_display_name(c.ws, c.db, pick.base, unit)))
	return true
}
