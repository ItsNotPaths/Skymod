package crafting

// Alchemy mode: combine 2-3 ingredients, discover shared effects, brew dynamic ALCH potions/poisons.

import "core:fmt"
import "core:slice"
import "../formats/esm"
import "../gamedb"
import "../script"
import "../worldstate"

@(private = "file")
Ingr_Row :: struct {
	form:  Form_ID,
	label: string,
	count: i32,
}

@(private = "file")
Brew_Result :: struct {
	effects:   []worldstate.Crafted_Effect,
	value:     i32,
	is_poison: bool,
	name:      string,
}

@(private = "file")
Effect_Cat :: struct {
	name:   string,
	effect: Form_ID,
}

@(private = "file")
known_effect_categories :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, ingrs: []Ingr_Row) -> []Effect_Cat {
	seen := make(map[Form_ID]bool, context.temp_allocator)
	fx_list := make([dynamic]Form_ID, context.temp_allocator)
	for row in ingrs {
		fx, _ := gamedb.ingredient_of(db, row.form)
		for e, slot in fx {
			if slot >= 4 || e.effect == 0 || e.effect in seen {continue}
			if !worldstate.ingredient_effect_known(ws, row.form, u8(slot)) {continue}
			seen[e.effect] = true
			append(&fx_list, e.effect)
		}
	}
	context.user_ptr = db
	slice.sort_by(fx_list[:], proc(a, b: Form_ID) -> bool {
		db := (^gamedb.DB)(context.user_ptr)
		return gamedb.name_of(db, a) < gamedb.name_of(db, b)
	})
	out := make([dynamic]Effect_Cat, 0, len(fx_list) + 1, context.temp_allocator)
	append(&out, Effect_Cat{name = "Ingredients", effect = 0})
	for eff in fx_list {
		n := gamedb.name_of(db, eff)
		if n == "" {n = fmt.tprintf("Effect 0x%08X", u32(eff))}
		append(&out, Effect_Cat{name = n, effect = eff})
	}
	return out[:]
}

@(private = "file")
ingredient_knows_effect :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, ingr, effect: Form_ID) -> bool {
	fx, _ := gamedb.ingredient_of(db, ingr)
	for e, slot in fx {
		if slot < 4 && e.effect == effect && worldstate.ingredient_effect_known(ws, ingr, u8(slot)) {return true}
	}
	return false
}

@(private = "file")
held_ingredients :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB) -> []Ingr_Row {
	out := make([dynamic]Ingr_Row, context.temp_allocator)
	for item in worldstate.inv_items(ws, db, ws.player) {
		if _, is_ingr := gamedb.ingredient_of(db, item); !is_ingr {continue}
		cnt := worldstate.inv_count(ws, db, ws.player, item)
		if cnt <= 0 {continue}
		n := item_label(ws, db, item)
		append(&out, Ingr_Row{form = item, label = n, count = cnt})
	}
	slice.sort_by(out[:], proc(a, b: Ingr_Row) -> bool {return a.label < b.label})
	return out[:]
}

@(private = "file")
filter_ingredients :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, all: []Ingr_Row, filter_fx: Form_ID) -> []Ingr_Row {
	if filter_fx == 0 {return all}
	out := make([dynamic]Ingr_Row, context.temp_allocator)
	for row in all {
		if ingredient_knows_effect(ws, db, row.form, filter_fx) {append(&out, row)}
	}
	return out[:]
}

@(private = "file")
prune_alchemy_picks :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB) {
	for i := len(s.alchemy_picks) - 1; i >= 0; i -= 1 {
		if worldstate.inv_count(ws, db, ws.player, s.alchemy_picks[i]) <= 0 {
			ordered_remove(&s.alchemy_picks, i)
		}
	}
}

@(private = "file")
Effect_Match :: struct {
	effect:    Form_ID,
	count:     int,
	best_ref:  gamedb.Magic_Effect_Ref,
	best_cost: f32,
}

@(private = "file")
collect_shared_effects :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, picks: []Form_ID) -> []Effect_Match {
	by_id := make(map[Form_ID]int, context.temp_allocator)
	out := make([dynamic]Effect_Match, context.temp_allocator)
	for ingr in picks {
		fx, _ := gamedb.ingredient_of(db, ingr)
		seen := make(map[Form_ID]bool, context.temp_allocator)
		for e, slot in fx {
			if slot >= 4 || e.effect == 0 || e.effect in seen {continue}
			seen[e.effect] = true
			mgef, _ := gamedb.magic_effect_of(db, e.effect)
			cost := f32(worldstate.calc(ws, .AlchemyEffectCost, f64(mgef.info.base_cost), f64(e.magnitude), f64(e.duration)))
			if idx, ok := by_id[e.effect]; ok {
				m := &out[idx]
				m.count += 1
				if cost > m.best_cost {m.best_ref, m.best_cost = e, cost}
			} else {
				by_id[e.effect] = len(out)
				append(&out, Effect_Match{e.effect, 1, e, cost})
			}
		}
	}
	return out[:]
}

@(private = "file")
compute_brew :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, picks: []Form_ID) -> Brew_Result {
	if len(picks) < 2 {return {}}

	skill := worldstate.av_current(ws, db, ws.player, "Alchemy")
	fortify := worldstate.av_current(ws, db, ws.player, "AlchemyMod")
	init_mult := gamedb.setting_float(db, "fAlchemyIngredientInitMult", 4.0)
	skill_factor := gamedb.setting_float(db, "fAlchemySkillFactor", 1.5)

	Scaled :: struct {
		ce:      worldstate.Crafted_Effect,
		cost:    i32,
		hostile: bool,
	}
	built := make([dynamic]Scaled, context.temp_allocator)
	for m in collect_shared_effects(ws, db, picks) {
		if m.count < 2 {continue}
		mgef, _ := gamedb.magic_effect_of(db, m.effect)
		hostile := (mgef.info.flags & (esm.MGEF_HOSTILE | esm.MGEF_DETRIMENTAL)) != 0
		perk_mult := worldstate.alchemy_effectiveness(ws, db, ws.player, m.effect)

		mag := m.best_ref.magnitude
		dur := m.best_ref.duration
		if mgef.info.flags & (esm.MGEF_POWER_AFFECTS_DURATION | esm.MGEF_NO_MAGNITUDE) != 0 {
			dur = f32(worldstate.calc(ws, .AlchemyPower, f64(dur), f64(skill), f64(init_mult), f64(skill_factor), f64(fortify))) * perk_mult
		} else {
			mag = f32(worldstate.calc(ws, .AlchemyPower, f64(mag), f64(skill), f64(init_mult), f64(skill_factor), f64(fortify))) * perk_mult
		}
		if mgef.info.flags & esm.MGEF_NO_DURATION != 0 {dur = 0}
		if mgef.info.flags & esm.MGEF_NO_MAGNITUDE != 0 {mag = 0}

		cost := i32(worldstate.calc(ws, .AlchemyEffectCost, f64(mgef.info.base_cost), f64(mag), f64(dur)))
		append(&built, Scaled{
			ce      = {effect = m.effect, magnitude = mag, area = m.best_ref.area, duration = dur},
			cost    = cost,
			hostile = hostile,
		})
	}
	if len(built) == 0 {return {}}

	// Dominant effect (highest gold cost) decides potion vs poison and name.
	slice.sort_by(built[:], proc(a, b: Scaled) -> bool {return a.cost > b.cost})
	is_poison := built[0].hostile

	// Purity perk strips effects whose polarity disagrees with the dominant effect.
	purify := worldstate.purifies_alchemy(ws, db, ws.player)
	effects := make([dynamic]worldstate.Crafted_Effect, context.temp_allocator)
	total_val: i32
	for b in built {
		if purify && b.hostile != is_poison {continue}
		append(&effects, b.ce)
		total_val += b.cost
	}
	if len(effects) == 0 {return {}}

	lead := gamedb.name_of(db, effects[0].effect)
	if lead == "" {lead = "Mystery"}
	name := fmt.tprintf("Poison of %s", lead) if is_poison else fmt.tprintf("Potion of %s", lead)
	return {effects = effects[:], value = max(total_val, 1), is_poison = is_poison, name = name}
}

@(private = "file")
alchemy_preview_effects :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, picks: []Form_ID, brew: Brew_Result) -> []Effect_Line {
	out := make([dynamic]Effect_Line, context.temp_allocator)
	if len(picks) == 1 {
		fx, _ := gamedb.ingredient_of(db, picks[0])
		for e, slot in fx {
			if slot >= 4 || e.effect == 0 {continue}
			known := worldstate.ingredient_effect_known(ws, picks[0], u8(slot))
			append(&out, Effect_Line{name = gamedb.name_of(db, e.effect) if known else "Unknown", known = known})
		}
		return out[:]
	}
	for ce in brew.effects {
		known_n := 0
		for ingr in picks {
			if ingredient_knows_effect(ws, db, ingr, ce.effect) {known_n += 1}
		}
		known := known_n >= 2
		detail := fmt.tprintf("mag %.0f, dur %.0fs", ce.magnitude, ce.duration) if known else ""
		append(&out, Effect_Line{
			name   = gamedb.name_of(db, ce.effect) if known else "Unknown Effect",
			detail = detail,
			known  = known,
		})
	}
	return out[:]
}

@(private)
alchemy_view :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB, v: ^View) {
	prune_alchemy_picks(s, ws, db)
	all := held_ingredients(ws, db)
	cats := known_effect_categories(ws, db, all)
	s.category = clamp(s.category, 0, max(len(cats) - 1, 0))
	shown := filter_ingredients(ws, db, all, cats[s.category].effect)

	cat_names := make([]string, len(cats), context.temp_allocator)
	for cat, i in cats {cat_names[i] = cat.name}

	entries := make([]Entry, len(shown), context.temp_allocator)
	for row, i in shown {
		picked := slice.contains(s.alchemy_picks[:], row.form)
		entries[i] = {
			id       = row.form,
			label    = fmt.tprintf("%s (%d)", row.label, row.count),
			detail   = "[selected]" if picked else "",
			enabled  = picked || len(s.alchemy_picks) < 3,
			selected = picked,
		}
	}
	v.categories = cat_names
	v.active_category = s.category
	v.entries = entries

	if len(s.alchemy_picks) == 0 {return}
	brew := compute_brew(ws, db, s.alchemy_picks[:])
	mats := make([]Material_Line, len(s.alchemy_picks), context.temp_allocator)
	for ingr, i in s.alchemy_picks {
		mats[i] = {
			item = ingr,
			name = item_label(ws, db, ingr),
			have = worldstate.inv_count(ws, db, ws.player, ingr),
			need = 1,
		}
	}

	can_craft := len(s.alchemy_picks) >= 2
	v.preview = {
		present     = true,
		name        = brew.name if len(brew.effects) > 0 else ("Select 2-3 ingredients" if len(s.alchemy_picks) < 2 else "Unknown Mixture"),
		subtitle    = ("Poison" if brew.is_poison else "Potion") if len(brew.effects) > 0 else "",
		value       = brew.value,
		weight      = 0.5 if len(brew.effects) > 0 else 0,
		materials   = mats,
		effects     = alchemy_preview_effects(ws, db, s.alchemy_picks[:], brew),
		can_craft   = can_craft,
		craft_label = "Craft",
		reason      = "" if can_craft else "Select at least 2 ingredients",
	}
}

@(private)
alchemy_pick :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB, idx: int) {
	prune_alchemy_picks(s, ws, db)
	all := held_ingredients(ws, db)
	cats := known_effect_categories(ws, db, all)
	shown := filter_ingredients(ws, db, all, cats[clamp(s.category, 0, max(len(cats) - 1, 0))].effect)
	if idx < 0 || idx >= len(shown) {return}
	form := shown[idx].form
	for p, i in s.alchemy_picks {
		if p == form {
			ordered_remove(&s.alchemy_picks, i)
			return
		}
	}
	if len(s.alchemy_picks) < 3 {append(&s.alchemy_picks, form)}
}

@(private)
alchemy_craft :: proc(s: ^Session, c: ^script.Call) -> bool {
	prune_alchemy_picks(s, c.ws, c.db)
	if len(s.alchemy_picks) < 2 {
		set_status(s, "Select at least 2 ingredients.")
		return false
	}

	brew := compute_brew(c.ws, c.db, s.alchemy_picks[:])
	// Vanilla consumes the chosen ingredients even on a failed mixture.
	for ingr in s.alchemy_picks {
		script.move_items(c, {base = ingr, from = c.ws.player, count = 1})
	}
	if len(brew.effects) == 0 {
		prune_alchemy_picks(s, c.ws, c.db)
		set_status(s, "Potion creation failed.")
		return false
	}

	// Discover every matched effect on the participating ingredients.
	for ce in brew.effects {
		for ingr in s.alchemy_picks {
			fx, _ := gamedb.ingredient_of(c.db, ingr)
			for e, slot in fx {
				if slot < 4 && e.effect == ce.effect {
					worldstate.learn_ingredient_effect(c.ws, ingr, u8(slot))
				}
			}
		}
	}

	potion_id := worldstate.register_crafted_potion(c.ws, {
		name    = brew.name,
		value   = brew.value,
		weight  = 0.5,
		poison  = brew.is_poison,
		effects = brew.effects,
	})
	script.move_items(c, {base = potion_id, to = c.ws.player, count = 1})

	if skill := skill_name_for(s.skill_index); skill != "" {
		xp := f32(worldstate.calc(c.ws, .AlchemyXP, f64(brew.value)))
		if xp > 0 {worldstate.advance_skill(c.ws, c.db, c.ws.player, skill, xp)}
	}

	queue_craft_event(c.ws, c.db, s.bench_ref, potion_id)
	prune_alchemy_picks(s, c.ws, c.db)
	set_status(s, fmt.tprintf("Created %s.", brew.name))
	return true
}
