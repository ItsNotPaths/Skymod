package worldstate

// Items (ws.md Workstream J): a holder stores each plain unit as a count of its base (inventories);
// a unit that carries data is its own form, a created ref or the record ref it was placed as, and
// keeps that ID in an inventory and in the world. Its placement comes and goes; its data stays here.
// Data is an owner it was stolen from, a script, an alias, or being a record ref with scripts.

import "core:fmt"
import "core:slice"
import "core:strings"
import "../gamedb"

// Unit is one item that carries data (stolen owner, temper quality, custom enchantment, or custom name).
Unit :: struct {
	base:        Form_ID,
	holder:      Form_ID, // 0 = placed in the world
	owner:       Form_ID `save:"zero_missing"`, // whom it was stolen from; 0 = nobody
	health:      f32, // <= 1.0 untempered; > 1.0 tempered quality (1.1 Fine .. 1.6+ Legendary)
	enchantment: Form_ID `save:"zero_missing"`, // custom player-made ENCH form; 0 = base's EITM
	charge:      f32, // weapon enchantment charge
	name:        string, // custom player name; "" = base name
}

unit_of :: proc(ws: ^World_State, id: Form_ID) -> (Unit, bool) {
	return ws.units[id]
}

// held_units are `holder`'s units, of `base` only when it is not 0, in form order (temp-allocated).
held_units :: proc(ws: ^World_State, holder: Form_ID, base: Form_ID = 0) -> []Form_ID {
	out := make([dynamic]Form_ID, context.temp_allocator)
	list, _ := ws.units_of[holder] // never range a missing map key
	for id in list {
		if base == 0 || ws.units[id].base == base {append(&out, id)}
	}
	slice.sort(out[:])
	return out[:]
}

// add_unit makes `id` a unit; a record ref's placement hides while a holder has it.
add_unit :: proc(ws: ^World_State, db: ^gamedb.DB, id: Form_ID, u: Unit) {
	copy_u := u
	copy_u.holder = 0
	if copy_u.name != "" {copy_u.name = strings.clone(copy_u.name)}
	ws.units[id] = copy_u
	set_holder(ws, db, id, u.holder)
}

// new_unit makes a unit with no placement, held by `holder`.
new_unit :: proc(ws: ^World_State, db: ^gamedb.DB, base, holder: Form_ID, owner: Form_ID = 0) -> Form_ID {
	id := create_ref(ws, base, 0, {}, {}, 1)
	add_unit(ws, db, id, {base = base, holder = holder, owner = owner})
	return id
}

// split_unit gives one of `holder`'s plain `base` units identity; 0 when it holds none.
split_unit :: proc(ws: ^World_State, db: ^gamedb.DB, holder, base: Form_ID) -> Form_ID {
	if plain_count(ws, db, holder, base) <= 0 {return 0}
	inv_add(ws, holder, base, -1)
	return new_unit(ws, db, base, holder)
}

// set_holder moves unit `id` to `holder`; 0 places it in the world, where its placement is.
set_holder :: proc(ws: ^World_State, db: ^gamedb.DB, id, holder: Form_ID) {
	u := &ws.units[id]
	if list, ok := &ws.units_of[u.holder]; ok && u.holder != 0 {remove_id(list, id)}
	u.holder = holder
	if holder != 0 {
		add_to_index(&ws.units_of, holder, id)
	}
	d := upsert(ws, id, ref_cell(ws, db, id))
	if holder != 0 {d.live += {.Held}} else {d.live -= {.Held}}
}

// unplace takes a created unit out of its cell: held, it has no placement.
unplace :: proc(ws: ^World_State, id: Form_ID) {
	cr, ok := &ws.created[id]
	if !ok || cr.cell == 0 {return}
	if list, lok := &ws.created_by_cell[cr.cell]; lok {remove_id(list, id)}
	cr.cell = 0
}

// destroy_placed takes a world item out of the game: a unit as a unit, a created ref outright, a
// record ref as deleted.
destroy_placed :: proc(ws: ^World_State, db: ^gamedb.DB, form: Form_ID) {
	switch {
	case form in ws.units:   drop_unit(ws, db, form)
	case form in ws.created: remove_created(ws, form)
	case:                    set_deleted(ws, form, ref_cell(ws, db, form))
	}
}

// drop_unit destroys unit `id`: a created one outright, a record ref as deleted.
drop_unit :: proc(ws: ^World_State, db: ^gamedb.DB, id: Form_ID) {
	u, ok := ws.units[id]
	if !ok {return}
	delete(u.name)
	if id in ws.created {
		remove_created(ws, id)
		return
	}
	if list, lok := &ws.units_of[u.holder]; lok {remove_id(list, id)}
	delete_key(&ws.units, id)
	set_deleted(ws, id, ref_cell(ws, db, id))
}

// has_data: a unit or a placed ref carries something a count cannot: owner, temper health,
// custom enchantment, custom name, scripts, or an alias holding it.
has_data :: proc(ws: ^World_State, db: ^gamedb.DB, id: Form_ID) -> bool {
	if u, ok := ws.units[id]; ok {
		if u.owner != 0 || u.health > 1.0 || u.enchantment != 0 || u.name != "" {return true}
	}
	if len(aliases_of(ws, id)) > 0 {return true}
	return len(gamedb.effective_scripts(db, id, ref_base(ws, db, id), context.temp_allocator)) > 0
}

// unit_is_distinct reports whether a unit has crafting state that prevents grouping it with plain items.
unit_is_distinct :: proc(u: Unit) -> bool {
	return u.health > 1.0 || u.enchantment != 0 || u.name != ""
}

unit_health :: proc(ws: ^World_State, unit: Form_ID) -> f32 {
	if u, ok := ws.units[unit]; ok && u.health > 1.0 {return u.health}
	return 1.0
}

unit_enchantment :: proc(ws: ^World_State, db: ^gamedb.DB, base, unit: Form_ID) -> Form_ID {
	if u, ok := ws.units[unit]; ok && u.enchantment != 0 {return u.enchantment}
	if slot, ok := gamedb.equip_slot_of(db, base); ok {return slot.enchantment}
	return 0
}

item_is_enchanted :: proc(ws: ^World_State, db: ^gamedb.DB, base, unit: Form_ID) -> bool {
	return unit_enchantment(ws, db, base, unit) != 0
}

set_unit_health :: proc(ws: ^World_State, unit: Form_ID, health: f32) {
	if u, ok := &ws.units[unit]; ok {u.health = health}
}

set_unit_enchantment :: proc(ws: ^World_State, unit, ench: Form_ID, charge: f32, custom_name := "") {
	u, ok := &ws.units[unit]
	if !ok {return}
	u.enchantment = ench
	u.charge = charge
	if custom_name != "" {
		delete(u.name)
		u.name = strings.clone(custom_name)
	}
}

// unit_display_name formats an item's name with custom name and temper tier suffix (temp-allocated).
unit_display_name :: proc(ws: ^World_State, db: ^gamedb.DB, base, unit: Form_ID) -> string {
	u, has_u := ws.units[unit]
	name := u.name if (has_u && u.name != "") else display_name(ws, db, base)
	if has_u && u.health > 1.0 {
		if tier := temper_tier_name(db, u.health); tier != "" {
			return fmt.tprintf("%s (%s)", name, tier)
		}
	}
	return name
}

// settle turns a held created unit that no longer carries data back into a count.
settle :: proc(ws: ^World_State, db: ^gamedb.DB, id: Form_ID) {
	u, ok := ws.units[id]
	if !ok || u.holder == 0 || id not_in ws.created || has_data(ws, db, id) {return}
	inv_add(ws, u.holder, u.base, 1)
	drop_unit(ws, db, id)
}

// unit_for is the ref an item in a holder is to its scripts: a unit of it the holder has, else for a
// scripted base one of its plain units given identity (starting contents). 0 when neither.
unit_for :: proc(ws: ^World_State, db: ^gamedb.DB, holder, base: Form_ID) -> Form_ID {
	if units := held_units(ws, holder, base); len(units) > 0 {return units[0]}
	if len(gamedb.base_scripts(db, base)) == 0 {return 0}
	return split_unit(ws, db, holder, base)
}

// stolen_count is how many of the `item`s `holder` holds are stolen, from anyone.
stolen_count :: proc(ws: ^World_State, db: ^gamedb.DB, holder, item: Form_ID) -> i32 {
	n: i32
	for id in held_units(ws, holder, item) {
		if ws.units[id].owner != 0 {n += 1}
	}
	return n
}

// Item_Stack is one row of a holder's items as a menu shows them: identical units grouped,
// distinct tempered/enchanted/named units shown individually with `unit != 0`.
Item_Stack :: struct {
	item:   Form_ID,
	stolen: bool,
	count:  i32,
	unit:   Form_ID, // 0 for grouped plain/stolen stacks; non-zero for a distinct unit
}

// inv_stacks is `holder`'s items as rows: plain clean, plain stolen, then distinct units.
inv_stacks :: proc(ws: ^World_State, db: ^gamedb.DB, holder: Form_ID) -> []Item_Stack {
	out := make([dynamic]Item_Stack, context.temp_allocator)
	for item in inv_items(ws, db, holder) {
		plain := plain_count(ws, db, holder, item)
		clean_u, stolen_u: i32
		unique := make([dynamic]Form_ID, context.temp_allocator)
		for id in held_units(ws, holder, item) {
			u := ws.units[id]
			if unit_is_distinct(u) {
				append(&unique, id)
			} else if u.owner != 0 {
				stolen_u += 1
			} else {
				clean_u += 1
			}
		}
		if plain + clean_u > 0 {append(&out, Item_Stack{item, false, plain + clean_u, 0})}
		if stolen_u > 0 {append(&out, Item_Stack{item, true, stolen_u, 0})}
		for id in unique {
			append(&out, Item_Stack{item, ws.units[id].owner != 0, 1, id})
		}
	}
	return out[:]
}

// split_scripted_counts gives identity to the counted units of every base that now has scripts (a
// mod added them since the save was made). Called after a load.
split_scripted_counts :: proc(ws: ^World_State, db: ^gamedb.DB) {
	Count :: struct {
		holder, base: Form_ID,
		n:            i32,
	}
	todo := make([dynamic]Count, context.temp_allocator)
	for holder, items in ws.inventories {
		for base, n in items {
			if n > 0 && len(gamedb.base_scripts(db, base)) > 0 {append(&todo, Count{holder, base, n})}
		}
	}
	for c in todo {
		for _ in 0 ..< c.n {split_unit(ws, db, c.holder, c.base)}
	}
}
