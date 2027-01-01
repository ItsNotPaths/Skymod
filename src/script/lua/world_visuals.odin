package script_lua

// world.EffectShader, VisualEffect and ImageSpaceModifier, and the impacts of ObjectReference. An instance
// verb takes its receiver as argument 1.

import "core:c"
import lua "../../../vendor/lua"
import script ".."

// (hole camera-shake :tags vfx :sev gap) Game.ShakeCamera and ShakeController do nothing: main's camera does not shake and no pad rumbles.
// (hole screen-fade :tags (vfx ui) :sev gap) Game.FadeOutGame does nothing: main draws no fade over the frame.
// (hole impact-pick :tags (vfx physics) :sev gap) PlayImpactEffect plays at the node, not where its pick ray (afPickDir, afPickLength) meets a surface, and a plugin gets no surface material to choose the IPDS entry.

@(private)
WORLD_VISUALS_VERBS := [?]Class_Verb {
	{"EffectShader", "Play", effectshader_play},
	{"EffectShader", "Stop", effectshader_stop},
	{"VisualEffect", "Play", visualeffect_play},
	{"VisualEffect", "Stop", visualeffect_stop},
	{"ObjectReference", "PlayImpactEffect", objref_play_impact_effect},
	{"ImageSpaceModifier", "Apply", imod_apply},
	{"ImageSpaceModifier", "Remove", imod_remove},
	{"ImageSpaceModifier", "PopTo", imod_pop_to},
	{"ImageSpaceModifier", "ApplyCrossFade", imod_apply_cross_fade},
	{"ImageSpaceModifier", "RemoveCrossFade", imod_remove_cross_fade},
}

// EffectShader.Play(akObject, afDuration = -1): -1 plays until stopped.
@(private = "file")
effectshader_play :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.play_on(&vm.ctx, .Shader, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_num_arg(L, 3, -1))
	return 0
}

@(private = "file")
effectshader_stop :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.stop_on(&vm.ctx, .Shader, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

// VisualEffect.Play(akObject, afTime = -1, akFacingObject = None)
@(private = "file")
visualeffect_play :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.play_visual_effect(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2), opt_num_arg(L, 3, -1), opt_ref_arg(vm, 4))
	return 0
}

@(private = "file")
visualeffect_stop :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.stop_visual_effect(&vm.ctx, opt_ref_arg(vm, 1), opt_ref_arg(vm, 2))
	return 0
}

// PlayImpactEffect(akImpactEffect, asNodeName = "", ...): the pick ray is not read (hole impact-pick).
@(private = "file")
objref_play_impact_effect :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.play_impact(&vm.ctx, opt_ref_arg(vm, 2), opt_ref_arg(vm, 1), opt_str_arg(L, 3))
	return push_bool(L, true)
}

@(private = "file")
imod_apply :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.apply_imod(&vm.ctx, opt_ref_arg(vm, 1), opt_num_arg(L, 2, 1))
	return 0
}

@(private = "file")
imod_remove :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.remove_imod(&vm.ctx, opt_ref_arg(vm, 1))
	return 0
}

// PopTo(akNewModifier, afStrength = 1) replaces this modifier.
@(private = "file")
imod_pop_to :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.remove_imod(&vm.ctx, opt_ref_arg(vm, 1))
	script.apply_imod(&vm.ctx, opt_ref_arg(vm, 2), opt_num_arg(L, 3, 1))
	return 0
}

@(private = "file")
imod_apply_cross_fade :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.cross_fade_imod(&vm.ctx, opt_ref_arg(vm, 1), opt_num_arg(L, 2, 1))
	return 0
}

// RemoveCrossFade(afFadeDuration = 1) has no receiver.
@(private = "file")
imod_remove_cross_fade :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	script.end_cross_fade(vm.ctx.ws, opt_num_arg(L, 1, 1))
	return 0
}
