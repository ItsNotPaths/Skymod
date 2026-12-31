package worldstate

// Powers the inklib records define (magic_load.odin): lesser powers, powers and shouts, one kind.
// A power has words, its variants in order (a lesser or greater power has one); each applies its
// effects like a spell's entries and sets a cooldown instead of costing Magicka. The cooldown runs
// on a timer AV: game hours for a power, real seconds for a shout ("24h", "15s"). Shouts share
// one AV (Voice), a power has its own, a lesser power none. Not saved, like spells.

import "core:strconv"
import "core:strings"
import "../gamedb"

Power_Def :: struct {
	name:     string, // owned: its inklib id
	display:  string, // owned
	self:     bool, // it hits its user
	cooldown: string, // owned: the timer AV its words set; "" for none
	mult:     string, // owned: an AV multiplying each cooldown (ShoutRecoveryMult); "" for none
	entries:  [dynamic]Spell_Entry, // every word's, in order
	words:    [dynamic]Power_Word,
}

// Power_Word is one variant: what it applies and how long it keeps the power from being used.
Power_Word :: struct {
	first, count: int, // in Power_Def.entries
	cooldown:     f32, // in the cooldown AV's clock: hours on a game timer, else seconds
}

// set_power_def makes `d` the definition for its form, and takes it over. `clock` is what its cooldown AV
// runs on; one the engine has keeps its own.
set_power_def :: proc(ws: ^World_State, db: ^gamedb.DB, form: Form_ID, d: Power_Def, clock: gamedb.AV_Kind) {
	if d.cooldown != "" {
		if _, engine := gamedb.actor_value_name(d.cooldown); !engine {av_create(ws, d.cooldown, 0, clock)}
	}
	if old, ok := &ws.content.power_defs[form]; ok {free_power_def(old)}
	ws.content.power_defs[form] = d
	if db.form_kinds[form] == .Unknown {db.form_kinds[form] = .Spell} // `as Spell`; Spell.Cast casts its first word with no cooldown
}

@(private)
word_entries :: proc(d: Power_Def, word: int) -> []Spell_Entry {
	w := d.words[word]
	return d.entries[w.first:][:w.count]
}

// parse_cooldown reads "15s" (real seconds) or "24h" (game hours).
parse_cooldown :: proc(s: string) -> (v: f32, game, ok: bool) {
	switch {
	case strings.has_suffix(s, "h"): v, ok = strconv.parse_f32(s[:len(s) - 1]); return v, true, ok
	case strings.has_suffix(s, "s"): v, ok = strconv.parse_f32(s[:len(s) - 1]); return v, false, ok
	}
	return
}

// power_ready is how long `actor` still waits to use `power`: 0 when it may.
power_ready :: proc(ws: ^World_State, db: ^gamedb.DB, actor, power: Form_ID) -> f32 {
	d, ok := ws.content.power_defs[power]
	if !ok || d.cooldown == "" {return 0}
	return max(av_current(ws, db, actor, d.cooldown), 0)
}

// power_word picks the word used with `words` words (1 = the first), within the ones it has, and
// starts its cooldown on `actor`. `first` is where its entries start in the power's. False while it cools down.
power_word :: proc(ws: ^World_State, db: ^gamedb.DB, actor, power: Form_ID, words: int) -> (entries: []gamedb.Magic_Effect_Ref, first: int, ok: bool) {
	d := ws.content.power_defs[power] or_return
	if len(d.words) == 0 || power_ready(ws, db, actor, power) > 0 {return}
	word := clamp(words, 1, len(d.words)) - 1
	w := d.words[word]
	if d.cooldown != "" {
		mult := av_current(ws, db, actor, d.mult) if d.mult != "" else 1
		av_set_base(ws, actor, d.cooldown, w.cooldown * mult)
	}
	return entry_refs(word_entries(d, word)), w.first, true
}

// entry_refs is spell or word entries as effect refs, in the temp allocator.
entry_refs :: proc(entries: []Spell_Entry) -> []gamedb.Magic_Effect_Ref {
	out := make([]gamedb.Magic_Effect_Ref, len(entries), context.temp_allocator)
	for e, i in entries {out[i] = {effect = e.effect, magnitude = e.m, duration = e.d, area = u32(e.area)}}
	return out
}

@(private)
free_power_def :: proc(d: ^Power_Def) {
	delete(d.name)
	delete(d.display)
	delete(d.cooldown)
	delete(d.mult)
	free_entries(d.entries)
	delete(d.words)
}
