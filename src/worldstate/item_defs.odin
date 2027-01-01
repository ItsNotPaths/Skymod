package worldstate

// Items the inklib records give magic (magic_load.odin): what using an item does. The item itself (model, name,
// weight, value) stays its record's; the definition says how it is used:
// from the inventory on the user (potions, food, ingredients, a lucky mug), or held in a hand where
// each cast of the spell it `casts` uses one up (scrolls). A `poison` tag coats the held weapon
// instead. Keyed by the item's form, and not saved. item_view answers for a definition or a record.

import "../gamedb"

Item_Use :: enum u8 {
	Inventory,
	Hand,
}

Item_Def :: struct {
	use:     Item_Use,
	casts:   Form_ID, // Hand: the spell a cast casts
	entries: [dynamic]Spell_Entry, // Inventory: what using it applies
}

// set_item_def makes `d` the definition for its form, and takes it over.
set_item_def :: proc(ws: ^World_State, db: ^gamedb.DB, form: Form_ID, d: Item_Def) {
	if old, ok := ws.content.item_defs[form]; ok {free_entries(old.entries)}
	ws.content.item_defs[form] = d
	if db.form_kinds[form] == .Unknown {db.form_kinds[form] = .Potion}
}

// Item_View is what using an item does, from its definition or its record.
Item_View :: struct {
	use:     Item_Use,
	poison:  bool, // it coats the held weapon instead
	casts:   Form_ID, // Hand
	entries: []gamedb.Magic_Effect_Ref, // Inventory
}

// item_view: ok=false for an item with no use (a sword, a plain mug).
item_view :: proc(ws: ^World_State, db: ^gamedb.DB, item: Form_ID) -> (v: Item_View, ok: bool) {
	if d, has := ws.content.item_defs[item]; has {
		return {d.use, has_tag(ws, db, item, "poison"), d.casts, entry_refs(d.entries[:])}, true
	}
	if p, crafted := ws.crafted_potions[item]; crafted {
		return {.Inventory, p.poison, 0, crafted_effect_refs(p.effects)}, true
	}
	if p, potion := gamedb.potion_of(db, item); potion {return {.Inventory, p.poison, 0, p.effects}, true}
	if fx, ingr := gamedb.ingredient_of(db, item); ingr && len(fx) > 0 {
		return {.Inventory, false, 0, fx[:1]}, true
	}
	if sp, spell := gamedb.spell_of(db, item); spell && sp.scroll {return {use = .Hand, casts = item}, true}
	return
}

// item_slots is the engine slots an item fills: both hands, either one, for an item used in a
// hand; none for one used from the inventory; Voice for a defined power; else its record's.
item_slots :: proc(ws: ^World_State, db: ^gamedb.DB, item: Form_ID) -> (slots: gamedb.Slots, either: bool) {
	if d, has := ws.content.item_defs[item]; has {
		if d.use == .Hand {return {.LeftHand, .RightHand}, true}
		return
	}
	if item in ws.content.power_defs {return {.Voice}, false}
	return gamedb.slots_of(db, item)
}

item_value :: proc(ws: ^World_State, db: ^gamedb.DB, base: Form_ID, unit: Form_ID = 0) -> (i32, bool) {
	if p, ok := ws.crafted_potions[base]; ok {return p.value, true}
	v, ok := gamedb.value_of(db, base)
	if !ok {return 0, false}
	if h := unit_health(ws, unit); h > 1.0 {v = temper_value(ws, db, v, h)}
	return v, true
}

item_weight :: proc(ws: ^World_State, db: ^gamedb.DB, base: Form_ID) -> (f32, bool) {
	if p, ok := ws.crafted_potions[base]; ok {return p.weight, true}
	return gamedb.weight_of(db, base)
}
