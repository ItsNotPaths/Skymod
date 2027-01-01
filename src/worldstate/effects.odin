package worldstate

import "core:math"
import "core:strings"
import "../formats/esm"
import "../formid"
import "../gamedb"

// Active_Effect is one magic effect on a target (mydocs/script-api.md section 3). Its Stat_Mods change
// actor values, and its script instance keys on the effect handle. The instance lingers after the effect
// ends while its state still ticks.
Active_Effect :: struct {
	effect, spell, target, caster: Form_ID,
	lasts:     bool, // an ability or constant effect: until removed
	duration:  f32,  // real seconds
	taper:     f32,  // seconds it goes on after its duration (the MGEF's taper)
	magnitude: f32,  // as authored, then resisted
	item:      int,  // its entry in the source's effect list (gamedb.effect_items_of)
	inactive:  bool, // its entry's conditions fail now: it runs on, changing nothing
	elapsed:   f32,
	applied:   bool, // its amount mods have run once
	ended:     bool, // OnEffectFinish is due or sent
	finished:  bool, // OnEffectFinish sent
	phase:     Effect_Phase, // how far its behavior callbacks have run
	landed:    i32 `cbor:"-"`, // the VM's handle of the fx.states its landing wrote, until it starts; 0 none
}

Effect_Phase :: enum u8 {
	Landed,
	Started,  // on_start ran
	Finished, // on_finish ran
}

// FX_Field is one saved field of the fx.state that one behavior of an effect has. Owned.
FX_Field :: struct {
	behavior: string, // Effect_Behavior.id
	name:     string,
	value:    Script_Value,
}

// set_effect_state replaces the saved fx.state of every behavior of an effect, taking ownership of `fields`.
set_effect_state :: proc(ws: ^World_State, h: Form_ID, fields: [dynamic]FX_Field) {
	drop_effect_state(ws, h)
	if len(fields) > 0 {ws.effect_states[h] = fields} else {free_fx_fields(fields)}
}

@(private)
drop_effect_state :: proc(ws: ^World_State, h: Form_ID) {
	if fields, ok := ws.effect_states[h]; ok {free_fx_fields(fields)}
	delete_key(&ws.effect_states, h)
}

@(private)
free_fx_fields :: proc(fields: [dynamic]FX_Field) {
	for f in fields {
		delete(f.behavior)
		delete(f.name)
		free_script_value(f.value)
	}
	delete(fields)
}

// start_effect adds an effect on `target` and returns its handle; the VM gives it its script and
// sends OnMagicEffectApply and OnEffectStart (slua.sync_refs).
start_effect :: proc(ws: ^World_State, e: Active_Effect) -> Form_ID {
	ws.next_effect += 1
	h := formid.effect_handle(ws.next_effect)
	ws.effects[h] = e
	index_effect(ws, h, e.target)
	append(&ws.new_effects, h)
	return h
}

// end_effect is Dispel, RemoveSpell or a duration running out: OnEffectFinish goes out next.
end_effect :: proc(ws: ^World_State, h: Form_ID) {
	e, ok := &ws.effects[h]
	if !ok || e.ended {return}
	e.ended = true
	append(&ws.ended_effects, h)
	release(ws, h)
}

// advance_effect runs an effect's clock on by `dt`. Each amount mod adds what its running total gained since
// the last tick (all of it on the first); a timed effect ends at its duration.
// `hurt`: it took Health from its target this tick.
// (hole absorb-cap :tags magic :sev polish) Absorb gives the caster the full amount even when the target had less; the CK says "by the amount of damage done". Wanted: av_gain returns what it changed after clamping, and the caster half takes that.
advance_effect :: proc(ws: ^World_State, db: ^gamedb.DB, h: Form_ID, dt: f32) -> (hurt: bool) {
	e := &ws.effects[h]
	if e.ended {return}
	before := e.elapsed
	e.elapsed += dt
	still := e.applied && !e.lasts && e.duration <= 0 && e.taper <= 0
	if !still && !e.inactive {
		buf: [2]Stat_Mod
		for m in effect_mods(ws, db, e.effect, &buf) {
			if is_held(m, e.lasts) {continue}
			av := av_name(ws, m.stat) or_continue
			gain := stat_total(m, e^, e.elapsed)
			if e.applied {gain -= stat_total(m, e^, before)}
			if gain == 0 {continue}
			av_gain(ws, db, e.caster if m.on_caster else e.target, av, f32(gain))
			hurt ||= !m.on_caster && av == "Health" && gain < 0
		}
	}
	e.applied = true
	if !e.lasts && e.elapsed >= e.duration + e.taper {end_effect(ws, h)}
	return
}

// av_live is what the running effects on `actor` hold on `av`'s capacity now.
av_live :: proc(ws: ^World_State, db: ^gamedb.DB, actor: Form_ID, av: string) -> f32 {
	sum: f64
	for h in effects_on(ws, actor) {
		e := ws.effects[h]
		if e.ended || e.inactive {continue}
		buf: [2]Stat_Mod
		for m in effect_mods(ws, db, e.effect, &buf) {
			if m.on_caster || !is_held(m, e.lasts) {continue}
			if name, ok := av_name(ws, m.stat); ok && name == av {sum += stat_power(m, e)}
		}
	}
	return f32(sum)
}

// effect_mods is what an effect does to actor values: its definition's mods, or its MGEF's in `buf`.
@(private)
effect_mods :: proc(ws: ^World_State, db: ^gamedb.DB, effect: Form_ID, buf: ^[2]Stat_Mod) -> []Stat_Mod {
	if d, ok := ws.content.effect_defs[effect]; ok {return d.mods}
	mgef := gamedb.magic_effect_of(db, effect) or_else {}
	n: int
	buf^, n = esm.effect_stat_mods(mgef.info)
	return buf[:n]
}

// is_held reports whether a mod sits on its stat's capacity while its effect runs, not on the amount.
// (hole ability-value-modifier :tags magic :sev polish) a lasting Value Modifier without Recover (VampireAbSkills02) is held like a fortify; the CK says an unrecovered one applies every second, which for an ability would never stop. Unsourced either way.
@(private)
is_held :: proc(m: Stat_Mod, lasts: bool) -> bool {
	return m.knob == .Capacity || m.knob == .Auto && (m.recover || lasts)
}

// stat_power is a mod's signed strength: what it holds, what it does at once, or what it does each second.
@(private)
stat_power :: proc(m: Stat_Mod, e: Active_Effect) -> f64 {
	power := f64(m.flat) + f64(m.scale) * f64(e.magnitude)
	return -power if m.detrimental else power
}

// stat_total is what an amount mod has moved `t` seconds in: its power at once with no duration, else its
// power each second for the duration and then along its taper, which ends at taper_duration.
@(private)
stat_total :: proc(m: Stat_Mod, e: Active_Effect, t: f32) -> f64 {
	power, t, d := stat_power(m, e), f64(t), f64(e.duration)
	if e.lasts {return power * t}
	total := power if d <= 0 else power * min(t, d)
	if m.taper_duration > 0 {
		td, slope := f64(m.taper_duration), f64(m.taper_curve) + 1
		left := 1 - clamp(t - max(d, 0), 0, min(td, f64(e.taper))) / td
		total += power * f64(m.taper_weight) * td / slope * (1 - math.pow(left, slope))
	}
	return total
}

// remove_effect drops an ended effect whose instance has stopped ticking.
remove_effect :: proc(ws: ^World_State, h: Form_ID) {
	e, ok := ws.effects[h]
	if !ok {return}
	if list, has := &ws.effects_on[e.target]; has {
		for i := len(list) - 1; i >= 0; i -= 1 {
			if list[i] == h {ordered_remove(list, i)}
		}
		if len(list) == 0 {
			delete(list^)
			delete_key(&ws.effects_on, e.target)
		}
	}
	drop_effect_state(ws, h)
	delete_key(&ws.effects, h)
}

// effects_on lists the live effects on `target` (the handles its events also reach).
effects_on :: proc(ws: ^World_State, target: Form_ID) -> []Form_ID {
	list, _ := ws.effects_on[target]
	return list[:]
}

// has_effect is HasMagicEffect: a running effect of that MGEF on the target.
has_effect :: proc(ws: ^World_State, target, effect: Form_ID) -> bool {
	for h in effects_on(ws, target) {
		if e := ws.effects[h]; e.effect == effect && !e.finished {return true}
	}
	return false
}

// has_effect_keyword is HasMagicEffectWithKeyword: a running effect on the target whose MGEF has
// the keyword.
has_effect_keyword :: proc(ws: ^World_State, db: ^gamedb.DB, target, keyword: Form_ID) -> bool {
	for h in effects_on(ws, target) {
		if e := ws.effects[h]; !e.finished && effect_has_keyword(ws, db, e.effect, keyword) {return true}
	}
	return false
}

// effect_has_keyword: a defined effect has the keywords its tags name (kw.<editor id>), a record
// its KWDA.
effect_has_keyword :: proc(ws: ^World_State, db: ^gamedb.DB, effect, keyword: Form_ID) -> bool {
	if _, ok := ws.content.effect_defs[effect]; !ok {return gamedb.has_keyword(db, effect, keyword)}
	edid := gamedb.keyword_editor_id(db, keyword)
	for t in ws.content.tags[effect] {
		if strings.has_prefix(t, "kw.") && strings.equal_fold(t[3:], edid) {return true}
	}
	return false
}

@(private)
index_effect :: proc(ws: ^World_State, h, target: Form_ID) {
	if target not_in ws.effects_on {ws.effects_on[target] = make([dynamic]Form_ID)}
	append(&ws.effects_on[target], h)
}
