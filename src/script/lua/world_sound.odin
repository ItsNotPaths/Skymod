package script_lua

// world.Sound, MusicType and SoundCategory, and the noise of ObjectReference. An instance verb takes its
// receiver as argument 1.
// An instance ID is an audio handle. With no audio device every sound verb is silent.

import "core:c"
import lua "../../../vendor/lua"
import "../../audio"
import "../../worldstate"

@(private)
WORLD_SOUND_VERBS := [?]Class_Verb {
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
}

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
