package script

// Rules over base forms: form lists, locations, globals, messages and effect data.

import "core:log"
import "../formats/esm"
import "../formid"
import "../gamedb"
import "../worldstate"

// A form list is its authored members, then the forms scripts added.

// list_index is the index of the form, -1 when absent.
list_index :: proc(c: ^Call, list, form: Form_ID) -> i32 {
	authored, _ := gamedb.form_list_of(c.db, list)
	for f, i in authored {
		if f == form {return i32(i)}
	}
	for f, i in worldstate.list_added(c.ws, list) {
		if f == form {return i32(len(authored) + i)}
	}
	return -1
}

list_at :: proc(c: ^Call, list: Form_ID, index: i32) -> (form: Form_ID, ok: bool) {
	authored, _ := gamedb.form_list_of(c.db, list)
	added := worldstate.list_added(c.ws, list)
	i := int(index)
	switch {
	case i < 0:
		return
	case i < len(authored):
		return authored[i], true
	case i - len(authored) < len(added):
		return added[i - len(authored)], true
	}
	return
}

// location_loaded: an attached cell is in `location` or in a child of it. Reads the attached set
// only; loads nothing.
location_loaded :: proc(c: ^Call, location: Form_ID) -> bool {
	if location == 0 {return false}
	for cell in c.ws.attached {
		if gamedb.location_within(c.db, gamedb.cell_location(c.db, cell), location) {return true}
	}
	return false
}

// has_common_parent: a location above `location`, with the keyword `filter` when one is
// given, also holds `other`.
has_common_parent :: proc(c: ^Call, location, other, filter: Form_ID) -> bool {
	l, ok := gamedb.location_of(c.db, location)
	for depth := 0; ok && l.parent != 0 && depth < gamedb.LOCATION_TREE_MAX_DEPTH; depth += 1 {
		if (filter == 0 || gamedb.has_keyword(c.db, l.parent, filter)) && gamedb.location_within(c.db, other, l.parent) {return true}
		l, ok = gamedb.location_of(c.db, l.parent)
	}
	return false
}

// set_global writes a global; GameHour moves the clock.
set_global :: proc(c: ^Call, global: Form_ID, value: f32) {
	if global == formid.GAME_HOUR {
		worldstate.set_game_hour(c.ws, value)
	} else {
		worldstate.set_global(c.ws, global, value)
	}
}

// show_message queues a box MESG (worldstate.ask); any other only logs. The box pauses the world before the
// next tick, so the script reads the pick there with Answer (mydocs/script-rewrite.md "Menus that pause the world").
show_message :: proc(c: ^Call, message: Form_ID, values: [9]f32) {
	m, ok := gamedb.message_of(c.db, message)
	if !ok {
		log.warnf("[message] Show on 0x%X: not an indexed MESG", message)
		return
	}
	if !m.message_box {
		log.infof("[message] %s", m.body)
		return
	}
	worldstate.ask(c.ws, message, values)
}

// associated_skill is the skill an effect trains, "" for none.
associated_skill :: proc(c: ^Call, effect: Form_ID) -> string {
	m, _ := gamedb.magic_effect_of(c.db, effect)
	skill := m.info.magic_skill
	return esm.AV_NAMES[skill] if skill >= 0 && skill < esm.ACTOR_VALUE_COUNT else ""
}
