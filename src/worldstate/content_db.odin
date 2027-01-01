package worldstate

// What the mods define for a session. The game reads it; a Creation Kit can open one on its own.
// No save holds it, and a load leaves it alone.

import "../formid"
import "../formula"
import ink "../inklib/bindings"

Content_DB :: struct {
	records:         ^ink.State,                    // borrowed; nil when unused
	record_forms:    map[string]string,             // borrowed: an imported record's id -> "File.esm:012FCD"
	lua_forms:       map[Form_ID]Saved_Ink_Form,    // native inklib Lua Form_ID -> its record (strings borrow `records`)
	lua_forms_state: ^ink.State,                    // `records` pointer `lua_forms` was built from
	effect_defs:     map[Form_ID]Effect_Def,        // form -> its effect (effect_defs.odin)
	spell_defs:    map[Form_ID]Spell_Def,         // form -> its spell (spell_defs.odin)
	power_defs:    map[Form_ID]Power_Def,         // form -> its power or shout (power_defs.odin)
	item_defs:     map[Form_ID]Item_Def,          // item -> what using it does (item_defs.odin)
	tags:          map[Form_ID][]string,          // form -> its authored tags (tags.odin)
	mod_avs:       map[string]Mod_AV,             // lower-case name -> a mod's actor value (actors.odin)
	formulas:      [Formula_Name]formula.Formula, // the defaults, or a mod's (formulas.odin)
	level_choices: map[string]Level_Choice,       // level-up choice name -> its changes (leveling.odin)
	spell_seeds:   Deltas,                        // RACE or NPC_ -> (spell -> GIVEN / REMOVED): rt.seed_spell
	stolen_marks:  map[Form_ID]bool,              // item -> whether a theft marks it, over the value rule (ownership.odin)
	perk_defs:     map[Form_ID]Perk_Def,          // PERK -> what holding it changes (perk_defs.odin)
	names:         map[string]Form_ID,            // name_key of a definition's id or editor id -> its form
}

init_content :: proc(c: ^Content_DB) {
	c.lua_forms = make(map[Form_ID]Saved_Ink_Form)
	c.effect_defs = make(map[Form_ID]Effect_Def)
	c.spell_defs = make(map[Form_ID]Spell_Def)
	c.power_defs = make(map[Form_ID]Power_Def)
	c.item_defs = make(map[Form_ID]Item_Def)
	c.tags = make(map[Form_ID][]string)
	c.mod_avs = make(map[string]Mod_AV)
	init_formulas(c)
	init_level_choices(c)
	c.spell_seeds = make(Deltas)
	c.stolen_marks = make(map[Form_ID]bool)
	c.stolen_marks[formid.GOLD] = false
	c.perk_defs = make(map[Form_ID]Perk_Def)
	c.names = make(map[string]Form_ID)
}

// destroy_content frees every definition. `hooks` releases the callbacks the VM pinned on effects.
destroy_content :: proc(c: ^Content_DB, hooks: ^Hooks = nil) {
	delete(c.lua_forms)
	for _, &d in c.effect_defs {free_effect_def(hooks, &d)}
	delete(c.effect_defs)
	for _, &d in c.spell_defs {free_spell_def(&d)}
	delete(c.spell_defs)
	for _, &d in c.power_defs {free_power_def(&d)}
	delete(c.power_defs)
	for _, d in c.item_defs {free_entries(d.entries)}
	delete(c.item_defs)
	for _, t in c.tags {free_tags(t)}
	delete(c.tags)
	for k, m in c.mod_avs {
		delete(k)
		delete(m.name)
	}
	delete(c.mod_avs)
	for &f in c.formulas {formula.destroy(&f)}
	free_choices(&c.level_choices)
	free_deltas(&c.spell_seeds)
	delete(c.stolen_marks)
	for _, &d in c.perk_defs {free_perk_def(&d)}
	delete(c.perk_defs)
	for k in c.names {delete(k)}
	delete(c.names)
	c^ = {}
}

// set_records attaches an inklib state and indexes its native Lua forms for O(1) save lookup.
set_records :: proc(c: ^Content_DB, state: ^ink.State, forms: map[string]string = nil) {
	c.records, c.record_forms = state, forms
	index_lua_forms(c)
}

// reset_content puts the definitions back to the defaults and keeps the records.
reset_content :: proc(c: ^Content_DB, hooks: ^Hooks = nil) {
	records, forms, lua_forms, indexed := c.records, c.record_forms, c.lua_forms, c.lua_forms_state
	c.lua_forms = nil
	destroy_content(c, hooks)
	init_content(c)
	delete(c.lua_forms)
	c.records, c.record_forms, c.lua_forms, c.lua_forms_state = records, forms, lua_forms, indexed
}
