package crafting

// ConstructibleObject mode: Forge, Skyforge, Smelter, Tanning Rack, Cooking Pot.

import "core:fmt"
import "core:slice"
import "../conditions"
import "../gamedb"
import "../script"
import "../worldstate"

@(private = "file")
Recipe_Row :: struct {
	recipe:   Form_ID,
	result:   Form_ID,
	quantity: u16,
	label:    string,
	category: string,
	can_make: bool,
}

@(private = "file")
recipe_category :: proc(db: ^gamedb.DB, item: Form_ID) -> string {
	for kw in gamedb.keywords_of(db, item) {
		switch gamedb.keyword_editor_id(db, kw) {
		case "ArmorMaterialIron", "WeapMaterialIron":           return "Iron"
		case "ArmorMaterialSteel", "WeapMaterialSteel":         return "Steel"
		case "ArmorMaterialLeather", "ArmorMaterialHide":       return "Leather"
		case "ArmorMaterialElven", "WeapMaterialElven":         return "Elven"
		case "ArmorMaterialDwarven", "WeapMaterialDwarven":     return "Dwarven"
		case "ArmorMaterialOrcish", "WeapMaterialOrcish":       return "Orcish"
		case "ArmorMaterialGlass", "WeapMaterialGlass":         return "Glass"
		case "ArmorMaterialEbony", "WeapMaterialEbony":         return "Ebony"
		case "ArmorMaterialDaedric", "WeapMaterialDaedric":     return "Daedric"
		case "ArmorMaterialDragonplate", "ArmorMaterialDragonscale": return "Dragon"
		case "ArmorJewelry":                                    return "Jewelry"
		case "VendorItemFood", "VendorItemFoodRaw":             return "Food"
		}
	}
	#partial switch gamedb.form_kind(db, item) {
	case .Weapon: return "Weapons"
	case .Armor:  return "Armor"
	case .Potion: return "Food"
	}
	return "Misc"
}

@(private = "file")
collect_construct_rows :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB) -> (rows: []Recipe_Row, cats: []string) {
	all := make([dynamic]Recipe_Row, context.temp_allocator)
	cat_set := make(map[string]bool, context.temp_allocator)
	ctx := craft_cond_ctx(ws, db)

	for rid in bench_recipes(db, s.bench_base) {
		r, ok := gamedb.recipe_of(db, rid)
		if !ok || r.result == 0 {continue}
		if !conditions.all(&ctx, r.conditions) {continue}
		cat := recipe_category(db, r.result)
		cat_set[cat] = true
		qty := max(r.quantity, 1)
		name := item_label(ws, db, r.result)
		lbl := fmt.tprintf("%s (%d)", name, qty) if qty > 1 else name
		append(&all, Recipe_Row {
			recipe   = rid,
			result   = r.result,
			quantity = qty,
			label    = lbl,
			category = cat,
			can_make = has_materials(ws, db, r.ingredients),
		})
	}

	slice.sort_by(all[:], proc(a, b: Recipe_Row) -> bool {
		if a.can_make != b.can_make {return a.can_make}
		return a.label < b.label
	})

	cat_list := make([dynamic]string, context.temp_allocator)
	append(&cat_list, "All")
	rest := make([dynamic]string, context.temp_allocator)
	for k in cat_set {append(&rest, k)}
	slice.sort(rest[:])
	append(&cat_list, ..rest[:])
	return all[:], cat_list[:]
}

@(private = "file")
filtered_construct_rows :: proc(all: []Recipe_Row, cats: []string, cat_idx: int) -> []Recipe_Row {
	if cat_idx <= 0 || cat_idx >= len(cats) {return all}
	want := cats[cat_idx]
	out := make([dynamic]Recipe_Row, context.temp_allocator)
	for r in all {
		if r.category == want {append(&out, r)}
	}
	return out[:]
}

@(private)
construct_view :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB, v: ^View) {
	all, cats := collect_construct_rows(s, ws, db)
	s.category = clamp(s.category, 0, max(len(cats) - 1, 0))
	shown := filtered_construct_rows(all, cats, s.category)
	s.selected = clamp(s.selected, 0, max(len(shown) - 1, 0))

	entries := make([]Entry, len(shown), context.temp_allocator)
	for row, i in shown {
		entries[i] = {
			id       = row.recipe,
			label    = row.label,
			detail   = row.category,
			enabled  = row.can_make,
			selected = i == s.selected,
		}
	}
	v.categories = cats
	v.active_category = s.category
	v.entries = entries

	if len(shown) == 0 {return}
	pick := shown[s.selected]
	r, _ := gamedb.recipe_of(db, pick.recipe)
	val, _ := worldstate.item_value(ws, db, pick.result)
	wt, _ := worldstate.item_weight(ws, db, pick.result)

	p := Preview {
		present     = true,
		name        = pick.label,
		subtitle    = pick.category,
		value       = val,
		weight      = wt,
		materials   = build_material_lines(ws, db, r.ingredients),
		can_craft   = pick.can_make,
		craft_label = "Craft",
		reason      = "" if pick.can_make else "Missing required materials",
	}
	if slot, has := gamedb.equip_slot_of(db, pick.result); has {
		if slot.kind == .Weapon {
			p.stat_label = "Damage"
			p.stat_before = slot.damage
		} else if slot.kind == .Armor {
			p.stat_label = "Armor"
			p.stat_before = slot.gear.armor_rating
		}
	}
	v.preview = p
}

@(private)
construct_craft :: proc(s: ^Session, c: ^script.Call) -> bool {
	all, cats := collect_construct_rows(s, c.ws, c.db)
	shown := filtered_construct_rows(all, cats, clamp(s.category, 0, max(len(cats) - 1, 0)))
	if len(shown) == 0 || s.selected < 0 || s.selected >= len(shown) {return false}
	pick := shown[s.selected]
	r, ok := gamedb.recipe_of(c.db, pick.recipe)
	if !ok || !has_materials(c.ws, c.db, r.ingredients) {
		set_status(s, "You lack the required components.")
		return false
	}

	consume_materials(c, r.ingredients)
	qty := i32(max(r.quantity, 1))
	script.move_items(c, {base = r.result, to = c.ws.player, count = qty})

	if skill := skill_name_for(s.skill_index); skill != "" {
		val, _ := worldstate.item_value(c.ws, c.db, r.result)
		xp := f32(worldstate.calc(
			c.ws, .ConstructXP,
			f64(max(val, 0)), f64(qty),
			f64(gamedb.setting_float(c.db, "fConstructibleSkillUseExp", 0.65)),
			f64(gamedb.setting_float(c.db, "fConstructibleSkillUseMult", 3.0)),
			f64(gamedb.setting_float(c.db, "fConstructibleSkillUseOffset", 25.0)),
		))
		if xp > 0 {worldstate.advance_skill(c.ws, c.db, c.ws.player, skill, xp)}
	}

	queue_craft_event(c.ws, c.db, s.bench_ref, r.result)
	set_status(s, fmt.tprintf("Created %s.", pick.label))
	return true
}
