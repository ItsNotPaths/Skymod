package script_lua

// world.<Class>.<Method> over math, sound, visual effects, weather and dialogue. An instance verb
// takes its receiver as argument 1.
// (hole world-misc-split :tags script :sev struct) world_misc.odin mixes five domains (math, sound, visuals, weather, dialogue); split by domain.

import "core:c"
import "core:math"
import "core:math/rand"
import lua "../../../vendor/lua"
import script ".."
import "../../audio"
import "../../gamedb"
import "../../worldstate"

@(private)
WORLD_MISC_VERBS := [?]Class_Verb {
	{"Math", "abs", math_abs},
	{"Math", "acos", math_acos},
	{"Math", "asin", math_asin},
	{"Math", "atan", math_atan},
	{"Math", "Ceiling", math_ceiling},
	{"Math", "cos", math_cos},
	{"Math", "DegreesToRadians", math_degrees_to_radians},
	{"Math", "Floor", math_floor},
	{"Math", "pow", math_pow},
	{"Math", "RadiansToDegrees", math_radians_to_degrees},
	{"Math", "sin", math_sin},
	{"Math", "sqrt", math_sqrt},
	{"Math", "tan", math_tan},
	{"Utility", "RandomInt", utility_random_int},
	{"Utility", "RandomFloat", utility_random_float},

	{"Sound", "Play", sound_play},
	{"Sound", "IsPlaying", sound_is_playing},
	{"Sound", "StopInstance", sound_stop_instance},
	{"Sound", "SetInstanceVolume", sound_set_instance_volume},
	{"ObjectReference", "CreateDetectionEvent", objref_create_detection_event},
	{"MusicType", "Add", musictype_add},
	{"MusicType", "Remove", musictype_remove},
	{"SoundCategory", "Mute", soundcategory_mute},
	{"SoundCategory", "UnMute", soundcategory_unmute},
	{"SoundCategory", "Pause", soundcategory_pause},
	{"SoundCategory", "UnPause", soundcategory_unpause},
	{"SoundCategory", "SetVolume", soundcategory_set_volume},
	{"SoundCategory", "SetFrequency", soundcategory_set_frequency},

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

	{"Weather", "GetCurrentWeather", weather_get_current},
	{"Weather", "GetOutgoingWeather", weather_get_outgoing},
	{"Weather", "GetCurrentWeatherTransition", weather_get_transition},
	{"Weather", "GetSkyMode", weather_get_sky_mode},
	{"Weather", "FindWeather", weather_find},
	{"Weather", "ReleaseOverride", weather_release_override},
	{"Weather", "SetActive", weather_set_active},
	{"Weather", "ForceActive", weather_force_active},
	{"Weather", "GetClassification", weather_get_classification},

	{"TopicInfo", "GetOwningQuest", topicinfo_get_owning_quest},
	{"ObjectReference", "IsInDialogueWithPlayer", objref_is_in_dialogue_with_player},
	{"Actor", "GetDialogueTarget", actor_get_dialogue_target},
	{"Actor", "SetPlayerTeammate", actor_set_player_teammate},
	{"Actor", "IsPlayerTeammate", actor_is_player_teammate},
	{"Actor", "AllowPCDialogue", actor_allow_pc_dialogue},
}

// ── Math and Utility (no receiver) ───────────────────────────────────────────
// Papyrus angles are in degrees.

@(private = "file")
math_abs :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.abs(opt_num_arg(L, 1)))}
@(private = "file")
math_acos :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(math.acos(opt_num_arg(L, 1))))}
@(private = "file")
math_asin :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(math.asin(opt_num_arg(L, 1))))}
@(private = "file")
math_atan :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(math.atan(opt_num_arg(L, 1))))}
@(private = "file")
math_ceiling :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_int(L, i32(math.ceil(opt_num_arg(L, 1))))}
@(private = "file")
math_cos :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.cos(math.to_radians(opt_num_arg(L, 1))))}
@(private = "file")
math_degrees_to_radians :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_radians(opt_num_arg(L, 1)))}
@(private = "file")
math_floor :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_int(L, i32(math.floor(opt_num_arg(L, 1))))}
@(private = "file")
math_pow :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.pow(opt_num_arg(L, 1), opt_num_arg(L, 2)))}
@(private = "file")
math_radians_to_degrees :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.to_degrees(opt_num_arg(L, 1)))}
@(private = "file")
math_sin :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.sin(math.to_radians(opt_num_arg(L, 1))))}
@(private = "file")
math_sqrt :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.sqrt(opt_num_arg(L, 1)))}
@(private = "file")
math_tan :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, math.tan(math.to_radians(opt_num_arg(L, 1))))}

// RandomInt(aiMin = 0, aiMax = 100): both ends inclusive; a reversed range swaps.
@(private = "file")
utility_random_int :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	lo, hi := opt_int_arg(L, 1), opt_int_arg(L, 2, 100)
	if lo > hi {lo, hi = hi, lo}
	return push_int(L, lo + i32(rand.int63_max(i64(hi) - i64(lo) + 1)))
}

// RandomFloat(afMin = 0, afMax = 1): a reversed range swaps.
@(private = "file")
utility_random_float :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	lo, hi := opt_num_arg(L, 1), opt_num_arg(L, 2, 1)
	if lo > hi {lo, hi = hi, lo}
	return push_num(L, lo + rand.float32() * (hi - lo))
}

// ── sound ────────────────────────────────────────────────────────────────────
// An instance ID is an audio handle. With no audio device every sound verb is silent.

// Play(akSource) gives the instance ID, 0 when nothing plays. No source plays flat.
@(private = "file")
sound_play :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	ws, db := vm.ctx.ws, vm.ctx.db
	if vm.ctx.audio == nil {return push_int(L, 0)}
	at: Maybe([3]f32)
	src := opt_ref_arg(vm, 2)
	if src != 0 {at = worldstate.ref_pos(ws, db, src)}
	id := audio.play_descriptor(vm.ctx.audio, vm.ctx.vfs, db, db.sound_markers[opt_ref_arg(vm, 1)], at, ws, src if src != 0 else ws.player)
	return push_int(L, i32(id))
}

@(private = "file")
handle_arg :: proc(L: ^lua.State, i: c.int) -> audio.Handle {
	return audio.Handle(opt_int_arg(L, i))
}

// IsPlaying(aiInstanceID) is ours and has no receiver.
@(private = "file")
sound_is_playing :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, vm.ctx.audio != nil && audio.playing(vm.ctx.audio, handle_arg(L, 1)))
}

@(private = "file")
sound_stop_instance :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if vm.ctx.audio != nil {audio.stop(vm.ctx.audio, handle_arg(L, 1))}
	return 0
}

@(private = "file")
sound_set_instance_volume :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if vm.ctx.audio != nil {audio.set_volume(vm.ctx.audio, handle_arg(L, 1), opt_num_arg(L, 2, 1))}
	return 0
}

// CreateDetectionEvent(akOwner, aiSoundLevel = 0)
@(private = "file")
objref_create_detection_event :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.make_noise(vm.ctx.ws, vm.ctx.db, owner = opt_ref_arg(vm, 2), at = opt_ref_arg(vm, 1), loudness = f32(opt_int_arg(L, 3)))
	return 0
}

@(private = "file")
musictype_add :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if vm.ctx.audio != nil {audio.music_add(vm.ctx.audio, opt_ref_arg(vm, 1))}
	return 0
}

@(private = "file")
musictype_remove :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	if vm.ctx.audio != nil {audio.music_remove(vm.ctx.audio, opt_ref_arg(vm, 1))}
	return 0
}

// set_category changes only what is given.
@(private = "file")
set_category :: proc(vm: ^VM, volume: Maybe(f32) = nil, frequency: Maybe(f32) = nil, muted: Maybe(bool) = nil, paused: Maybe(bool) = nil) -> c.int {
	if vm.ctx.audio != nil {audio.category_set(vm.ctx.audio, opt_ref_arg(vm, 1), volume, frequency, muted, paused)}
	return 0
}

@(private = "file")
soundcategory_mute :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_category(vm, muted = true)}
@(private = "file")
soundcategory_unmute :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_category(vm, muted = false)}
@(private = "file")
soundcategory_pause :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_category(vm, paused = true)}
@(private = "file")
soundcategory_unpause :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_category(vm, paused = false)}
@(private = "file")
soundcategory_set_volume :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_category(vm, volume = opt_num_arg(L, 2, 1))}
@(private = "file")
soundcategory_set_frequency :: proc(vm: ^VM, L: ^lua.State) -> c.int {return set_category(vm, frequency = opt_num_arg(L, 2, 1))}

// ── visual effects ───────────────────────────────────────────────────────────
// (hole camera-shake :tags vfx :sev gap) Game.ShakeCamera and ShakeController do nothing: main's camera does not shake and no pad rumbles.
// (hole screen-fade :tags (vfx ui) :sev gap) Game.FadeOutGame does nothing: main draws no fade over the frame.
// (hole impact-pick :tags (vfx physics) :sev gap) PlayImpactEffect plays at the node, not where its pick ray (afPickDir, afPickLength) meets a surface, and a plugin gets no surface material to choose the IPDS entry.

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

// ── weather ──────────────────────────────────────────────────────────────────
// Only SetActive, ForceActive and GetClassification have a receiver.

@(private = "file")
weather_get_current :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_opt_ref(L, vm.ctx.ws.weather.current)}
@(private = "file")
weather_get_outgoing :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_opt_ref(L, vm.ctx.ws.weather.outgoing)}
@(private = "file")
weather_get_transition :: proc(vm: ^VM, L: ^lua.State) -> c.int {return push_num(L, vm.ctx.ws.weather.transition)}

// GetSkyMode: 1 = interior, 3 = full sky.
@(private = "file")
weather_get_sky_mode :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, 1 if vm.ctx.ws.weather.inside else 3)
}

// FindWeather(auiType): 0 pleasant, 1 cloudy, 2 rainy, 3 snow.
@(private = "file")
weather_find :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, worldstate.find_weather(vm.ctx.ws, vm.ctx.db, gamedb.Weather_Class(opt_int_arg(L, 1, -1) + 1)))
}

@(private = "file")
weather_release_override :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.release_weather_override(vm.ctx.ws)
	return 0
}

// SetActive(abOverride = false, abAccelerate = false)
@(private = "file")
weather_set_active :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.request_weather(vm.ctx.ws, opt_ref_arg(vm, 1), override = opt_bool_arg(L, 2), instant = opt_bool_arg(L, 3))
	return 0
}

// ForceActive(abOverride = false) skips the transition.
@(private = "file")
weather_force_active :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.request_weather(vm.ctx.ws, opt_ref_arg(vm, 1), override = opt_bool_arg(L, 2), instant = true)
	return 0
}

// GetClassification: -1 none, then as FindWeather.
@(private = "file")
weather_get_classification :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_int(L, i32(gamedb.weather_classification(vm.ctx.db, opt_ref_arg(vm, 1))) - 1)
}

// ── dialogue ─────────────────────────────────────────────────────────────────

@(private = "file")
topicinfo_get_owning_quest :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	db := vm.ctx.db
	return push_opt_ref(L, db.topics[db.infos[opt_ref_arg(vm, 1)].topic].quest)
}

@(private = "file")
self_talks_to_player :: proc(vm: ^VM) -> bool {
	self := opt_ref_arg(vm, 1)
	return self != 0 && vm.ctx.ws.talking == self
}

@(private = "file")
objref_is_in_dialogue_with_player :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, self_talks_to_player(vm))
}

// GetDialogueTarget: only the player's conversation exists, so the target is the player or None.
@(private = "file")
actor_get_dialogue_target :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_opt_ref(L, vm.ctx.ws.player if self_talks_to_player(vm) else 0)
}

// (hole teammate-behavior :tags (ai player) :sev gap) a teammate is only a saved flag that dialogue reads, and a summoned or raised actor (worldstate.command) only fights: neither follows, shares crimes or uses the player's commands, and SetNoFavorAllowed has nothing to read it. Leaning (not final): a Follow package the engine applies, so mods can change it; out of combat that is A* with the player as the goal.
// SetPlayerTeammate(abTeammate = true, abCanDoFavor = true)
@(private = "file")
actor_set_player_teammate :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_in_set(&vm.ctx.ws.teammates, opt_ref_arg(vm, 1), opt_bool_arg(L, 2, true))
	return 0
}

@(private = "file")
actor_is_player_teammate :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	return push_bool(L, opt_ref_arg(vm, 1) in vm.ctx.ws.teammates)
}

// AllowPCDialogue(abTalk = true): false and the actor will not talk to the player.
@(private = "file")
actor_allow_pc_dialogue :: proc(vm: ^VM, L: ^lua.State) -> c.int {
	worldstate.set_in_set(&vm.ctx.ws.no_pc_dialogue, opt_ref_arg(vm, 1), !opt_bool_arg(L, 2, true))
	return 0
}
