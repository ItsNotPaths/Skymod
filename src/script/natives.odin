package script

// The implemented native hot set — the call-frequency leaders from the validated
// corpus histogram (see pex-reader-built memory), the ones that map cleanly onto
// the existing worldstate overlay. The long tail stays auto-stubbed (registry.odin)
// until a real script needs it; verbs that need a store we don't have yet
// (inventory, quest stages, actor values, quest aliases) are intentionally absent
// so they log as "unimplemented" rather than silently no-op.

import "core:log"
import "../gamedb"
import smath "../math"
// (hole anim-natives :tags (animation unclaimed) :sev blocker :needs (animation)) PlayAnimation (296) + PlayAnimationAndWait (309) — no animation system. An absent subsystem's completion predicate must answer DONE or rewrites poll forever.
// (hole anim-natives :tags (animation unclaimed) :sev blocker) the script side rides this subsystem — a guard needs a testable "is this clip done", and whether PlayAnimation completes in one tick is an animation decision. Rewrite those scripts here, not before.

// Stubbed writes that no native can read back, so no guard can test them. Each needs a paired
// read (mydocs/script-rewrite.md step 2 item 2; the `bucket` column of natives-classified.tsv).
// (hole ai-reads :tags ai :sev gap) no read for SetNotShowOnStealthMeter, SetAllowFlyingMountLandingRequests.
// (hole physics-reads :tags physics :sev gap) no read for SetMotionType, StopTranslation (no IsTranslating), TetherToHorse, Add/RemoveHavokConstraints.
// (hole cell-reads :tags world :sev gap) no read for Cell.SetPublic.
// (hole camera-reads :tags (render unclaimed) :sev gap :needs (view-model)) no camera read for ForceFirstPerson/ForceThirdPerson, SetCameraTarget, ShowFirstPersonGeometry.
// (hole sit-rotation-read :tags (animation unclaimed) :sev gap :needs (animation)) no read for SetSittingRotation.
// (hole save-request-read :tags save :sev gap) no read for RequestSave/RequestAutoSave (queued; nothing says the save ran).
// (hole model-request-read :tags assets :sev gap) no read for RequestModel (queued; nothing says the model loaded).
// (hole ui-reads :tags ui :sev gap) no read for SetInChargen, AddAchievement, Quest.UpdateCurrentInstanceGlobal.
// (hole ini-reads :tags script :sev polish) no read for the four SetINI*; no vanilla or CC script calls them, so only mods notice.

import "../worldstate"
import "../formid"

register_builtins :: proc(reg: ^Registry) {
	// ObjectReference — the instance-method bulk of the corpus.
	register(reg, "ObjectReference", "Disable", n_disable)
	register(reg, "ObjectReference", "Enable", n_enable)
	register(reg, "ObjectReference", "IsDisabled", n_is_disabled)
	register(reg, "ObjectReference", "Is3DLoaded", n_is_3d_loaded)
	register(reg, "ObjectReference", "SetScale", n_set_scale)
	register(reg, "ObjectReference", "GetScale", n_get_scale)
	register(reg, "ObjectReference", "Delete", n_delete)
	register(reg, "ObjectReference", "DeleteWhenAble", n_delete_when_able)
	register(reg, "ObjectReference", "MoveToWhenUnloaded", n_move_to_when_unloaded)
	register(reg, "ObjectReference", "MoveTo", n_move_to)
	register(reg, "ObjectReference", "Lock", n_lock)
	register(reg, "ObjectReference", "IsLocked", n_is_locked)
	register(reg, "ObjectReference", "SetOpen", n_set_open)
	register(reg, "ObjectReference", "Activate", n_activate)
	register(reg, "Form", "RegisterForSingleUpdate", n_register_single_update)
	register(reg, "Form", "RegisterForUpdate", n_register_update)
	register(reg, "Form", "UnregisterForUpdate", n_unregister_for_update)
	register(reg, "Form", "RegisterForSingleUpdateGameTime", n_register_single_update_game_time)
	register(reg, "Form", "RegisterForUpdateGameTime", n_register_update_game_time)
	register(reg, "Form", "UnregisterForUpdateGameTime", n_unregister_for_update_game_time)
	register(reg, "Form", "RegisterForAnimationEvent", n_register_anim_event)
	register(reg, "Form", "UnregisterForAnimationEvent", n_unregister_anim_event)
	for class in ([?]string{"Form", "Alias", "ActiveMagicEffect"}) {
		register(reg, class, "RegisterForLOS", n_register_los)
		register(reg, class, "RegisterForSingleLOSGain", n_register_single_los_gain)
		register(reg, class, "RegisterForSingleLOSLost", n_register_single_los_lost)
		register(reg, class, "UnregisterForLOS", n_unregister_los)
	}
	register(reg, "ObjectReference", "BlockActivation", n_block_activation)
	register(reg, "ObjectReference", "IsActivationBlocked", n_is_activation_blocked)
	register(reg, "ObjectReference", "SetDestroyed", n_set_destroyed)
	register(reg, "ObjectReference", "ClearDestruction", n_clear_destruction)
	register(reg, "ObjectReference", "DamageObject", n_damage_object)
	register(reg, "ObjectReference", "GetCurrentDestructionStage", n_get_current_destruction_stage)

	// Game / Debug — the top globals (callstatic), self is unused (0).
	register(reg, "Game", "GetPlayer", n_get_player)
	register(reg, "Game", "ForceFirstPerson", proc(c: ^Call, args: []Value) -> Value {c.ws.camera.dist = 0; return nil})
	register(reg, "Game", "ForceThirdPerson", proc(c: ^Call, args: []Value) -> Value {c.ws.camera.dist = max(c.ws.camera.dist, worldstate.THIRD_MIN); return nil})
	register(reg, "Game", "SetCameraTarget", n_set_camera_target)
	register(reg, "Game", "GetFormFromFile", n_get_form_from_file)
	register(reg, "Debug", "Trace", n_trace)
	register(reg, "Debug", "Notification", n_notification)

	register(reg, "Message", "Show", n_message_show)
	register(reg, "Message", "Answer", n_message_answer)
	register(reg, "Actor", "ShowGiftMenu", n_show_gift_menu)

	// No handler runs inside a menu: a world-pausing menu stops the ticks (mydocs/script-api.md section 7).
	register(reg, "Utility", "IsInMenuMode", n_is_in_menu_mode)

	// Skymod facts a rewritten script waits on (mydocs/script-api.md section 4); not Papyrus natives.
	register(reg, "ObjectReference", "IsAnimRunning", n_is_anim_running)
	register(reg, "Game", "IsVideoPlaying", n_is_video_playing)

	register_math(reg) // Math.* — pure callstatic leaves
	register_sound(reg) // Sound / SoundCategory — the audio device
	register_quest(reg) // Quest.* — the quest-state store
	register_story(reg) // Keyword.SendStoryEvent — the story manager
	register_dialogue(reg) // who talks to the player, a topic info's quest
	register_scene(reg) // Scene.Start — scenes
	register_alias(reg) // quest aliases
	register_stores(reg) // GlobalVariable / Actor life / PlaceAtMe (A-tier overlay)
	register_inventory(reg) // ObjectReference/Actor inventory store
	register_actor(reg) // Actor values + faction/relationship store
	register_crime(reg) // faction relations and bounties
	register_ai(reg)
	register_ref_reads(reg) // position, links, cell and location of a ref
	register_forms(reg) // FormList, Location, keywords, race, game time
	register_reset(reg) // cell and ref reset, cleared locations
	register_magic(reg) // spells start and end scripted magic effects
	register_projectiles(reg) // Weapon.Fire
	register_levels(reg) // encounter zone levels for mods
	register_weather(reg)
	register_visuals(reg) // effect shaders, art, impacts, image space modifiers
	register_equip(reg) // what actors wear and hold
	register_leveling(reg) // skill XP, levels, perk points
	register_query(reg) // reads over records and the stores their setters write
	register_find(reg) // Game.FindClosest* / FindRandom* over the loaded refs
}

// ── ObjectReference verbs (write through the overlay) ────────────────────────

n_disable :: proc(c: ^Call, args: []Value) -> Value {
	set_disabled(c, c.self, true)
	return nil
}

n_enable :: proc(c: ^Call, args: []Value) -> Value {
	set_disabled(c, c.self, false)
	return nil
}

n_is_disabled :: proc(c: ^Call, args: []Value) -> Value {
	return !worldstate.ref_enabled(c.ws, c.db, c.self)
}

// n_is_3d_loaded: an enabled ref whose cell is attached to the player's scene.
n_is_3d_loaded :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.ref_3d_loaded(c.ws, c.db, c.self)
}

n_register_single_update :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.register_update(&c.ws.updates, c.self, arg_f32(args, 0, 0), false)
	return nil
}

n_register_update :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.register_update(&c.ws.updates, c.self, arg_f32(args, 0, 0), true)
	return nil
}

n_unregister_for_update :: proc(c: ^Call, args: []Value) -> Value {
	delete_key(&c.ws.updates, c.self)
	return nil
}

n_register_single_update_game_time :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.register_update(&c.ws.game_updates, c.self, arg_f32(args, 0, 0), false)
	return nil
}

n_register_update_game_time :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.register_update(&c.ws.game_updates, c.self, arg_f32(args, 0, 0), true)
	return nil
}

n_unregister_for_update_game_time :: proc(c: ^Call, args: []Value) -> Value {
	delete_key(&c.ws.game_updates, c.self)
	return nil
}

// RegisterForAnimationEvent(akSender, asEventName): true, as nothing here can fail to register.
n_set_camera_target :: proc(c: ^Call, args: []Value) -> Value {
	c.ws.camera.target = arg_form(c, args, 0)
	return nil
}

n_register_anim_event :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.register_anim_event(c.ws, arg_form(c, args, 0), c.self, arg_str(args, 1))
	return true
}

n_unregister_anim_event :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.unregister_anim_event(c.ws, arg_form(c, args, 0), c.self, arg_str(args, 1))
	return nil
}

n_register_los :: proc(c: ^Call, args: []Value) -> Value {return register_los(c, args, .Both)}
n_register_single_los_gain :: proc(c: ^Call, args: []Value) -> Value {return register_los(c, args, .Gain)}
n_register_single_los_lost :: proc(c: ^Call, args: []Value) -> Value {return register_los(c, args, .Lost)}

register_los :: proc(c: ^Call, args: []Value, mode: worldstate.Los_Mode) -> Value {
	worldstate.register_los(c.ws, c.self, arg_form(c, args, 0), arg_form(c, args, 1), mode)
	return nil
}

n_unregister_los :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.unregister_los(c.ws, c.self, arg_form(c, args, 0), arg_form(c, args, 1))
	return nil
}

n_activate :: proc(c: ^Call, args: []Value) -> Value {
	return activate_ref(c, c.self, arg_form(c, args, 0), arg_bool(args, 1, false))
}

n_block_activation :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.set_activation_blocked(c.ws, c.self, worldstate.ref_cell(c.ws, c.db, c.self), arg_bool(args, 0, true))
	return nil
}

n_is_activation_blocked :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.activation_blocked(c.ws, c.self)
}

n_set_destroyed :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.destroy_object(c.ws, c.db, c.self, arg_bool(args, 0, true))
	return nil
}

n_clear_destruction :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.destroy_object(c.ws, c.db, c.self, false)
	return nil
}

// DamageObject(afDamage)
n_damage_object :: proc(c: ^Call, args: []Value) -> Value {
	damage_object(c, c.self, arg_f32(args, 0, 0))
	return nil
}

// GetCurrentDestructionStage: the stage's index; 0 when it is in none.
n_get_current_destruction_stage :: proc(c: ^Call, args: []Value) -> Value {
	stage, _ := worldstate.destruction_stage(c.ws, c.db, c.self)
	return max(stage, 0)
}

n_set_scale :: proc(c: ^Call, args: []Value) -> Value {
	set_scale(c, c.self, arg_f32(args, 0, 1))
	return nil
}

n_get_scale :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.ref_scale(c.ws, c.db, c.self)
}

n_delete :: proc(c: ^Call, args: []Value) -> Value {
	delete_ref(c, c.self)
	return nil
}

// DeleteWhenAble: the converted ObjectReference.psc loop is replaced by objectreference.patch.lua
// (script-api.md section 5).
n_delete_when_able :: proc(c: ^Call, args: []Value) -> Value {
	delete_when_able(c, c.self)
	return nil
}

// MoveTo(akTarget, afXOffset, afYOffset, afZOffset, abMatchRotation).
n_move_to :: proc(c: ^Call, args: []Value) -> Value {
	move_to(c, c.self, arg_form(c, args, 0), move_offset(args), arg_bool(args, 4, true))
	return nil
}

move_offset :: proc(args: []Value) -> smath.Vec3 {
	return {arg_f32(args, 1, 0), arg_f32(args, 2, 0), arg_f32(args, 3, 0)}
}

// MoveToWhenUnloaded: the converted Wait(5) loop is replaced by objectreference.patch.lua
// (script-api.md section 5).
n_move_to_when_unloaded :: proc(c: ^Call, args: []Value) -> Value {
	move_when_unloaded(c, c.self, arg_form(c, args, 0), move_offset(args))
	return nil
}

n_lock :: proc(c: ^Call, args: []Value) -> Value {
	lock_ref(c, c.self, arg_bool(args, 0, true))
	return nil
}

n_is_locked :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.is_locked(c.ws, c.db, c.self)
}

n_set_open :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.set_open(c.ws, c.self, worldstate.ref_cell(c.ws, c.db, c.self), arg_bool(args, 0, true))
	return nil
}

// ── Game / Debug globals ─────────────────────────────────────────────────────

// GetFormFromFile(aiFormID, asFilename): an imported record's form, else a loaded plugin's.
n_get_form_from_file :: proc(c: ^Call, args: []Value) -> Value {
	id, file := u32(arg_i32(args, 0, 0)), arg_str(args, 1)
	if form, ok := resolve_plugin_form(c.reg, id, file); ok {return form}
	if form, ok := gamedb.form_from_file(c.db, id, file); ok {return form}
	return nil
}

n_get_player :: proc(c: ^Call, args: []Value) -> Value {
	return formid.PLAYER
}

n_is_in_menu_mode :: proc(c: ^Call, args: []Value) -> Value {
	return false
}

// (hole anim-natives :tags (animation unclaimed) :sev blocker) IsAnimRunning(asAnim) reads false; no behaviour graph plays, so a rewritten animation wait ends at once.
n_is_anim_running :: proc(c: ^Call, args: []Value) -> Value {
	return false
}

// (hole video-player :tags ui :sev gap :needs video-converter) IsVideoPlaying(asFile) reads false; there is no video player, so a wait on a Bink ends at once.
n_is_video_playing :: proc(c: ^Call, args: []Value) -> Value {
	return false
}

n_trace :: proc(c: ^Call, args: []Value) -> Value {
	log.infof("[papyrus] %s", arg_str(args, 0))
	return nil
}

n_notification :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.notify(c.ws, arg_str(args, 0))
	return nil
}

// ── Message ──────────────────────────────────────────────────────────────────

n_message_show :: proc(c: ^Call, args: []Value) -> Value {
	values: [9]f32
	for &v, i in values {v = arg_f32(args, i, 0)}
	show_message(c, c.self, values)
	return i32(0)
}

// n_message_answer is the button picked on the last box of this message, -1 while none: not asked,
// or asked before a load.
n_message_answer :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.answer(c.ws, c.self)
}

// (hole gift-menu :tags (ui player) :sev gap) no gift menu screen: ShowGiftMenu shows nothing and returns 0 items given, so a follower or child gift ends at once.
n_show_gift_menu :: proc(c: ^Call, args: []Value) -> Value {
	return i32(0)
}

// ── read-through helpers (baseline ⊕ overlay) ────────────────────────────────

// ── arg coercion (Value union → concrete, with defaults) ─────────────────────

@(private)
arg_f32 :: proc(args: []Value, i: int, fallback: f32) -> f32 {
	if i < len(args) {
		#partial switch v in args[i] {
		case f32:
			return v
		case i32:
			return f32(v)
		}
	}
	return fallback
}

@(private)
arg_i32 :: proc(args: []Value, i: int, fallback: i32) -> i32 {
	if i < len(args) {
		#partial switch v in args[i] {
		case i32:
			return v
		case f32:
			return i32(v)
		}
	}
	return fallback
}

@(private)
arg_form :: proc(c: ^Call, args: []Value, i: int) -> Form_ID {
	if i >= len(args) {return 0}
	#partial switch v in args[i] {
	case Form_ID: return v
	case string: // a form named by editor id or "File.esm:012FCD" (ws.md Workstream M, Naming)
		f, _ := worldstate.form_by_name(c.ws, c.db, v)
		return f
	}
	return 0
}

@(private)
arg_bool :: proc(args: []Value, i: int, fallback: bool) -> bool {
	if i < len(args) {
		if b, ok := args[i].(bool); ok {
			return b
		}
	}
	return fallback
}

@(private)
arg_str :: proc(args: []Value, i: int) -> string {
	if i < len(args) {
		if s, ok := args[i].(string); ok {
			return s
		}
	}
	return ""
}
