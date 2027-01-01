package script

// EffectShader, VisualEffect, impacts and ImageSpaceModifier write visual state
// (visuals.odin); the graphics seam draws it. Nothing here calls render.

// (hole camera-shake :tags vfx :sev gap) Game.ShakeCamera and ShakeController do nothing: main's camera does not shake and no pad rumbles.
// (hole screen-fade :tags (vfx ui) :sev gap) Game.FadeOutGame does nothing: main draws no fade over the frame.
// (hole impact-pick :tags (vfx physics) :sev gap) PlayImpactEffect plays at the node, not where its pick ray (afPickDir, afPickLength) meets a surface, and a plugin gets no surface material to choose the IPDS entry.
register_visuals :: proc(reg: ^Registry) {
	register(reg, "EffectShader", "Play", proc(c: ^Call, args: []Value) -> Value {
		play_on(c, .Shader, c.self, arg_form(c, args, 0), arg_f32(args, 1, -1))
		return nil
	})
	register(reg, "EffectShader", "Stop", proc(c: ^Call, args: []Value) -> Value {
		stop_on(c, .Shader, c.self, arg_form(c, args, 0))
		return nil
	})
	register(reg, "VisualEffect", "Play", proc(c: ^Call, args: []Value) -> Value {
		play_visual_effect(c, c.self, arg_form(c, args, 0), arg_f32(args, 1, -1), arg_form(c, args, 2))
		return nil
	})
	register(reg, "VisualEffect", "Stop", proc(c: ^Call, args: []Value) -> Value {
		stop_visual_effect(c, c.self, arg_form(c, args, 0))
		return nil
	})
	register(reg, "ObjectReference", "PlayImpactEffect", proc(c: ^Call, args: []Value) -> Value {
		play_impact(c, arg_form(c, args, 0), c.self, arg_str(args, 1))
		return true
	})
	register(reg, "ImageSpaceModifier", "Apply", proc(c: ^Call, args: []Value) -> Value {
		apply_imod(c, c.self, arg_f32(args, 0, 1))
		return nil
	})
	register(reg, "ImageSpaceModifier", "Remove", proc(c: ^Call, args: []Value) -> Value {
		remove_imod(c, c.self)
		return nil
	})
	register(reg, "ImageSpaceModifier", "PopTo", proc(c: ^Call, args: []Value) -> Value {
		remove_imod(c, c.self)
		apply_imod(c, arg_form(c, args, 0), arg_f32(args, 1, 1))
		return nil
	})
	register(reg, "ImageSpaceModifier", "ApplyCrossFade", proc(c: ^Call, args: []Value) -> Value {
		cross_fade_imod(c, c.self, arg_f32(args, 0, 1))
		return nil
	})
	register(reg, "ImageSpaceModifier", "RemoveCrossFade", proc(c: ^Call, args: []Value) -> Value {
		end_cross_fade(c.ws, arg_f32(args, 0, 1))
		return nil
	})
}
