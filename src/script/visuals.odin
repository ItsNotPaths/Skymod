package script

// Effect shaders, art, impacts and image space modifiers, as visual state (worldstate/visuals.odin).

import "../worldstate"

// play_on plays `form` on `ref` for `secs` seconds, or until stopped when secs <= 0.
play_on :: proc(c: ^Call, kind: worldstate.Visual_Kind, form, ref: Form_ID, secs: f32, facing: Form_ID = 0, flags: u32 = 0) {
	ref := worldstate.resolve(c.ws, ref)
	if form == 0 || ref == 0 {return}
	until := c.ws.clock.played + f64(secs) if secs > 0 else 0
	worldstate.play_visual(c.ws, {kind = kind, form = form, ref = ref, facing = worldstate.resolve(c.ws, facing), flags = flags, until = until})
}

stop_on :: proc(c: ^Call, kind: worldstate.Visual_Kind, form, ref: Form_ID) {
	worldstate.stop_visual(c.ws, kind, form, worldstate.resolve(c.ws, ref))
}

// play_visual_effect plays a VisualEffect's (RFCT) art, and its shader with it.
play_visual_effect :: proc(c: ^Call, effect, ref: Form_ID, secs: f32, facing: Form_ID) {
	ve := c.db.visual_effects[effect]
	play_on(c, .Art, ve.art, ref, secs, facing, ve.flags)
	play_on(c, .Shader, ve.shader, ref, secs)
}

stop_visual_effect :: proc(c: ^Call, effect, ref: Form_ID) {
	ve := c.db.visual_effects[effect]
	stop_on(c, .Art, ve.art, ref)
	stop_on(c, .Shader, ve.shader, ref)
}

play_impact :: proc(c: ^Call, set, ref: Form_ID, node: string) {
	worldstate.play_visual(c.ws, {kind = .Impact, form = set, ref = worldstate.resolve(c.ws, ref), node = node, until = worldstate.impact_until(c.ws, c.db, set)})
}

apply_imod :: proc(c: ^Call, imod: Form_ID, strength: f32) {
	worldstate.play_visual(c.ws, {kind = .Imod, form = imod, strength = strength, until = worldstate.imod_until(c.ws, c.db, imod)})
}

remove_imod :: proc(c: ^Call, imod: Form_ID) {
	worldstate.stop_visual(c.ws, .Imod, imod, 0)
}

// cross_fade_imod: one cross-fade modifier is in force at a time; a new one fades the old out as it fades in.
cross_fade_imod :: proc(c: ^Call, imod: Form_ID, fade: f32) {
	end_cross_fade(c.ws, fade)
	worldstate.play_visual(c.ws, {kind = .Imod, form = imod, strength = 1, fade = fade, cross = true, until = worldstate.imod_until(c.ws, c.db, imod)})
}

end_cross_fade :: proc(ws: ^worldstate.World_State, fade: f32) {
	for h, v in ws.visuals {
		if v.cross && v.until == 0 {worldstate.fade_visual(ws, h, fade)}
	}
}
