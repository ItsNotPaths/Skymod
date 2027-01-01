package script

// Rules over what containers and actors hold, wear and drop. A holder keeps plain items as counts of
// their base and items with data as units (worldstate/items.odin), which keep their ID in the world
// and out of it.

import "core:math"
import "../gamedb"
import smath "../math"
import "../worldstate"

// item_of splits an item argument into its base object and, when the argument is a reference, the ref.
item_of :: proc(c: ^Call, form: Form_ID) -> (base, ref: Form_ID) {
	if cr, ok := c.ws.created[form]; ok {return cr.base, form}
	if r, ok := gamedb.ref_by_formid(c.db, form); ok {return r.base, form}
	return form, 0
}

// add_item gives `to` an item. A ref comes whole, out of the container or the world it was
// in. A leveled list adds what it rolls at the container's zone level.
add_item :: proc(c: ^Call, to, item: Form_ID, count: i32) {
	base, ref := item_of(c, item)
	switch {
	case ref == 0:
		give_items(c, to, base, count)
	case c.ws.units[ref].holder != 0:
		move_items(c, {base = base, ref = ref, from = c.ws.units[ref].holder, to = to, count = 1})
	case gamedb.is_item(c.db, base):
		take(c, ref, base, to)
	}
}

// give_items adds new items to `to`; a leveled list rolls at `to`'s zone level.
give_items :: proc(c: ^Call, to, base: Form_ID, count: i32) {
	if _, leveled := gamedb.leveled_list_of(c.db, base); !leveled {
		move_items(c, {base = base, to = to, count = count})
		return
	}
	rolled := make([dynamic]gamedb.Content_Entry, context.temp_allocator)
	level := worldstate.zone_level(c.ws, c.db, gamedb.zone_of(c.db, to))
	worldstate.roll(c.ws, c.db, base, level, count, &rolled)
	for e in rolled {move_items(c, {base = e.item, to = to, count = e.count})}
}

// remove_item moves an item from `from` to `to`; with no `to` it is destroyed.
remove_item :: proc(c: ^Call, from, item, to: Form_ID, count: i32) {
	base, ref := item_of(c, item)
	move_items(c, {base = base, ref = ref, from = from, to = to, count = count})
}

// remove_all_items makes one move per item type, in form order.
remove_all_items :: proc(c: ^Call, from, to: Form_ID) {
	for base in worldstate.inv_items(c.ws, c.db, from) {
		move_items(c, {base = base, from = from, to = to, count = worldstate.inv_count(c.ws, c.db, from, base)})
	}
}

all_items_count :: proc(c: ^Call, holder: Form_ID) -> (n: i32) {
	for item in worldstate.inv_items(c.ws, c.db, holder) {n += worldstate.inv_count(c.ws, c.db, holder, item)}
	return
}

// take puts a world item in `by`. A plain one becomes a count and leaves the world; one with data, or
// one a theft marks, keeps its ID as a unit (the rest of its placed stack become units of their own)
// and only loses its placement.
take :: proc(c: ^Call, form, base, by: Form_ID) {
	n := worldstate.stack_count(c.ws, c.db, form)
	victim := report_theft(c, by, form, base, n)
	via: worldstate.Item_Via = .Steal if victim != 0 else .World
	worldstate.mark_scene_dirty(c.ws, form)
	if !worldstate.has_data(c.ws, c.db, form) && !marks(c, by, base, victim) {
		worldstate.destroy_placed(c.ws, c.db, form)
		move_items(c, {base = base, to = by, count = n, via = via, robbed = victim})
		return
	}
	if form not_in c.ws.units {worldstate.add_unit(c.ws, c.db, form, {base = base})}
	if cr, ok := &c.ws.created[form]; ok {cr.count = 1}
	worldstate.unplace(c.ws, form)
	move_items(c, {base = base, ref = form, count = 1, to = by, via = via, robbed = victim})
	if n > 1 {move_items(c, {base = base, to = by, count = n - 1, via = via, robbed = victim})}
}

// marks: a theft from `victim` marks the items `by` takes stolen.
@(private = "file")
marks :: proc(c: ^Call, by, base, victim: Form_ID) -> bool {
	return victim != 0 && worldstate.takes_mark(c.ws, c.db, base) && !worldstate.owns(c.ws, c.db, by, victim)
}

// report_theft reports `by` taking `count` of `base` from `from` (a loose item or a container), if
// that robs someone, and returns whom: the caller marks what it took as stolen from them.
report_theft :: proc(c: ^Call, by, from, base: Form_ID, count: i32) -> Form_ID {
	victim := worldstate.robbed(c.ws, c.db, by, from)
	if victim == 0 {return 0}
	value, _ := gamedb.value_of(c.db, base)
	worldstate.report_crime(c.ws, c.db, by, victim, .Steal, value * count)
	return victim
}

// move_items moves items and queues their inventory events for the next tick. A source gives at most
// what it holds. With no destination they are destroyed. A plain item that arrives with data (a
// scripted base, a theft that marks it) becomes a unit; a stolen unit back with its owner is clean.
move_items :: proc(c: ^Call, m: worldstate.Item_Move) {
	m := m
	units, plain := pick(c, m)
	if m.from == 0 && m.ref not_in c.ws.units {plain = m.count} // new items
	m.count = plain + i32(len(units))
	if m.count <= 0 {return}
	if m.from != 0 {worldstate.inv_add(c.ws, m.from, m.base, -plain)}
	stolen := marks(c, m.to, m.base, m.robbed)
	if m.to != 0 && plain > 0 && (stolen || len(gamedb.base_scripts(c.db, m.base)) > 0) {
		for _ in 0 ..< plain {append(&units, worldstate.new_unit(c.ws, c.db, m.base, m.to))}
		plain = 0
	}
	if m.to != 0 {worldstate.inv_add(c.ws, m.to, m.base, plain)}
	if plain > 0 {worldstate.move_items(c.ws, {base = m.base, from = m.from, to = m.to, count = plain, via = m.via})}
	for id in units {
		worldstate.move_items(c.ws, {base = m.base, ref = id, from = m.from, to = m.to, count = 1, via = m.via})
		if m.to == 0 {
			worldstate.drop_unit(c.ws, c.db, id)
			continue
		}
		u := &c.ws.units[id]
		if stolen && u.owner == 0 {u.owner = m.robbed}
		if u.owner != 0 && worldstate.owns(c.ws, c.db, m.to, u.owner) {u.owner = 0}
		worldstate.set_holder(c.ws, c.db, id, m.to)
		worldstate.settle(c.ws, c.db, id)
	}
	unequip_gone(c, m.from, m.base)
	queue_item_event(c, m)
}

// unequip_gone takes `base` off `holder` once it has none left.
@(private = "file")
unequip_gone :: proc(c: ^Call, holder, base: Form_ID) {
	if holder in c.ws.equipment && worldstate.inv_count(c.ws, c.db, holder, base) == 0 {worldstate.unequip(c.ws, c.db, holder, base)}
}

// pick is what a move takes from its source: the named unit, else plain items first, then clean
// units, then stolen ones; only stolen ones when the move asks for them.
@(private = "file")
pick :: proc(c: ^Call, m: worldstate.Item_Move) -> (units: [dynamic]Form_ID, plain: i32) {
	units = make([dynamic]Form_ID, context.temp_allocator)
	if u, ok := c.ws.units[m.ref]; ok && m.ref != 0 {
		if u.holder == m.from {append(&units, m.ref)}
		return
	}
	if m.from == 0 {return}
	if !m.stolen {plain = min(m.count, worldstate.plain_count(c.ws, c.db, m.from, m.base))}
	held := worldstate.held_units(c.ws, m.from, m.base)
	for want_stolen in ([2]bool{false, true}) {
		if m.stolen && !want_stolen {continue}
		for id in held {
			if plain + i32(len(units)) >= m.count {return}
			if (c.ws.units[id].owner != 0) == want_stolen {append(&units, id)}
		}
	}
	return
}

// (hole item-event-owner :tags (quest player) :sev polish :needs (barter)) the player's AIPL and REMP story events name no owner and never say Buy or Pickpocket (a theft says Steal): nothing trades or pickpockets.
// queue_item_event makes items the player gains or loses a story event (AIPL / REMP):
// the container, the player's location, the item, how.
@(private)
queue_item_event :: proc(c: ^Call, m: worldstate.Item_Move) {
	loc := worldstate.ref_location(c.ws, c.db, c.ws.player)
	switch c.ws.player {
	case m.to:
		worldstate.queue_story_event(c.ws, {type = worldstate.STORY_ADD_ITEM, ref2 = m.from, location1 = loc, object = m.base, value1 = i32(m.via)})
	case m.from:
		worldstate.queue_story_event(c.ws, {type = worldstate.STORY_REMOVE_ITEM, ref2 = m.ref, location1 = loc, object = m.base, value1 = i32(m.via)})
	}
}

DROP_RADIUS :: 70 // 1 m
DROP_HEIGHT :: 48
DROP_STEP :: math.PI / 4

// drop_object moves items out of `owner` into the world beside it. A unit drops as
// itself; plain items drop as one new ref that holds their count.
drop_object :: proc(c: ^Call, owner, base, ref: Form_ID, count: i32, stolen := false) -> (first: Form_ID) {
	m := worldstate.Item_Move{base = base, ref = ref, from = owner, count = count, via = .World, stolen = stolen}
	units, plain := pick(c, m)
	m.count = plain + i32(len(units))
	if m.count <= 0 {return 0}
	cell := worldstate.ref_cell(c.ws, c.db, owner)
	for id in units {
		pos := drop_spot(c, owner)
		worldstate.set_moved(c.ws, id, cell, smath.trs(pos, {}, 1), pos)
		worldstate.set_holder(c.ws, c.db, id, 0)
		worldstate.mark_scene_dirty(c.ws, id)
		worldstate.move_items(c.ws, {base = base, ref = id, from = owner, count = 1, via = .World})
		if first == 0 {first = id}
	}
	if plain > 0 {
		worldstate.inv_add(c.ws, owner, base, -plain)
		r := worldstate.create_ref(c.ws, base, cell, drop_spot(c, owner), {}, 1)
		(&c.ws.created[r]).count = plain
		worldstate.mark_scene_dirty(c.ws, r)
		worldstate.move_items(c.ws, {base = base, ref = r, from = owner, count = plain, via = .World})
		if first == 0 {first = r}
	}
	unequip_gone(c, owner, base)
	queue_item_event(c, m)
	return
}

// drop_spot is where the next dropped item lands: the next angle on a ring round the dropper, so
// items do not pile up.
@(private = "file")
drop_spot :: proc(c: ^Call, owner: Form_ID) -> [3]f32 {
	angle := f32(c.ws.drops) * DROP_STEP
	c.ws.drops += 1
	return worldstate.ref_pos(c.ws, c.db, owner) + {DROP_RADIUS * math.cos(angle), DROP_RADIUS * math.sin(angle), DROP_HEIGHT}
}

// ── courier ──────────────────────────────────────────────────────────────────

// remove_from_courier: the courier's bag gives an item back or drops it, and the global that gates
// the courier's dialogue counts one item fewer. While the courier talks to the player it waits
// (tick_courier).
remove_from_courier :: proc(c: ^Call, r: worldstate.Courier_Remove) {
	if r.courier != 0 && c.ws.talking == r.courier {
		append(&c.ws.courier_waits, r)
	} else {
		courier_remove(c, r)
	}
}

// tick_courier applies the removals whose courier stopped talking.
tick_courier :: proc(c: ^Call) {
	for i := 0; i < len(c.ws.courier_waits); {
		r := c.ws.courier_waits[i]
		if c.ws.talking == r.courier {
			i += 1
			continue
		}
		ordered_remove(&c.ws.courier_waits, i)
		courier_remove(c, r)
	}
}

@(private = "file")
courier_remove :: proc(c: ^Call, r: worldstate.Courier_Remove) {
	base, ref := item_of(c, r.item)
	if worldstate.inv_count(c.ws, c.db, r.container, base) <= 0 {return}
	move_items(c, {base = base, ref = ref, from = r.container, to = c.ws.player if r.to_player else 0, count = 1})
	if r.count != 0 {
		v, _ := worldstate.get_global(c.ws, r.count)
		worldstate.set_global(c.ws, r.count, v - 1)
	}
}

// ── equipment ────────────────────────────────────────────────────────────────

// equip_item: an actor without the item is given one.
// A leveled list does not work (CK wiki). An item used from the inventory (a potion, food) is used.
// (hole ingredients :tags (magic player unclaimed) :sev gap) an eaten ingredient teaches no effect: Ingredient.LearnEffect/LearnNextEffect/LearnAllEffects are not natives and no known-effect state exists. Eating learns the first effect; the perk that learns two on one eat follows the ingredient's effect order.
equip_item :: proc(c: ^Call, actor, item: Form_ID, keep := false) {
	base, _ := item_of(c, item)
	if _, leveled := gamedb.leveled_list_of(c.db, base); leveled || base == 0 {return}
	if worldstate.inv_count(c.ws, c.db, actor, base) == 0 {move_items(c, {base = base, to = actor, count = 1})}
	if use_item(c, actor, base) {return}
	worldstate.equip(c.ws, c.db, actor, base, keep = keep)
}

// unequip_hand takes `item` off when hand `h` holds it.
unequip_hand :: proc(c: ^Call, actor, item: Form_ID, h: gamedb.Slot) {
	if held(c, actor, h) == item {worldstate.unequip(c.ws, c.db, actor, item)}
}

// has_equipped: a form list asks for any of its members.
has_equipped :: proc(c: ^Call, actor, item: Form_ID) -> bool {
	authored, is_list := gamedb.form_list_of(c.db, item)
	if !is_list {return worldstate.is_equipped(c.ws, c.db, actor, item)}
	for f in authored {if worldstate.is_equipped(c.ws, c.db, actor, f) {return true}}
	for f in worldstate.list_added(c.ws, item) {if worldstate.is_equipped(c.ws, c.db, actor, f) {return true}}
	return false
}

// armor_in_slot is the worn item filling biped slot `slot` (30 = head), through the engine slots it
// maps to.
armor_in_slot :: proc(c: ^Call, actor: Form_ID, slot: i32) -> Form_ID {
	if slot < 30 || slot > 61 {return 0}
	for s in gamedb.BIPED_SLOTS[slot - 30] {
		if item := worldstate.in_slot(c.ws, c.db, actor, s); item != 0 {return item}
	}
	return 0
}

// hand_slot reads a Papyrus hand or casting source: 0 left, 1 right, 2 voice.
hand_slot :: proc(source: i32) -> (gamedb.Slot, bool) {
	switch source {
	case 0: return .LeftHand, true
	case 1: return .RightHand, true
	case 2: return .Voice, true
	}
	return {}, false
}

held :: proc(c: ^Call, actor: Form_ID, h: gamedb.Slot) -> Form_ID {
	return worldstate.in_slot(c.ws, c.db, actor, h)
}

// held_kind is what hand `h` holds when it is of `kind`.
held_kind :: proc(c: ^Call, actor: Form_ID, h: gamedb.Slot, kind: gamedb.Equip_Kind) -> Form_ID {
	item := held(c, actor, h)
	if s, ok := gamedb.equip_slot_of(c.db, item); ok && s.kind == kind {return item}
	return 0
}
