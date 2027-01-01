package script

// Call is what a gameplay rule in this package works on: the world, its baseline, and who it is about.
//
// The Papyrus fence. What keeps legacy scripts running is a compatibility layer over the engine's. New
// systems use the engine layer, and nothing in it needs the other.
//   Papyrus: papyrus_ids.odin here; in lua/, papyrus.odin, rt.odin, rt.lua, params.lua, the instances and
//     their events (instances, events, fragments, scenes, transitions, triggers, barks, procedures, loader's
//     scripts, persist's members) and the console.
//   Engine: in lua/, lua.odin, ref.odin, world_*.odin, stubs.lua, behaviors.odin, hooks.odin and
//     handlers.odin. A VM from init_behaviors has these alone. The shared drivers (start_game, tick_effects,
//     sync_refs) skip script instances there (push_rt_fn).
//   Rules that both layers call (check_death, source_item) are in the domain files of this package.

import "../audio"
import "../conditions"
import "../gamedb"
import "../vfs"
import "../worldstate"

Form_ID :: gamedb.Form_ID

Call :: struct {
	self:       Form_ID,                 // the receiver; 0 (no form) for global calls
	ws:         ^worldstate.World_State, // mutation target (the overlay)
	db:         ^gamedb.DB,              // baseline, for read-through
	ids:        ^Papyrus_IDs,            // what GetFormFromFile's ids name; nil for none
	quest_vars: conditions.Quest_Vars,   // quest script members for conditions; set by the VM
	audio:      ^audio.Audio,            // nil: every sound verb is silent
	vfs:        ^vfs.VFS,                // where sounds are read from
}

// condition_context asks conditions about `subject` and `target`, with this call's stores.
condition_context :: proc(c: ^Call, subject, target: Form_ID, quest: Form_ID = 0) -> conditions.Context {
	return {db = c.db, ws = c.ws, subject = subject, target = target, quest = quest, quest_vars = c.quest_vars}
}

// REF_CLASS_CHAIN is the method-resolution order of an object ref, most-derived class first, and of a form
// with no kind of its own. The chains are package-level so class_chain's slices are stable.
REF_CLASS_CHAIN := []string{"Actor", "ObjectReference", "Form"}

// EFFECT_CLASS_CHAIN: ActiveMagicEffect extends nothing in Papyrus.
EFFECT_CLASS_CHAIN := []string{"ActiveMagicEffect"}

// KIND_CHAIN is the order for each kind of form: its own class (gamedb.class_name), then Form.
KIND_CHAIN := [gamedb.Form_Kind][2]string {
	.Unknown            = {"ObjectReference", "Form"}, // unused — Unknown uses REF_CLASS_CHAIN
	.Quest              = {gamedb.class_name(.Quest), "Form"},
	.Global             = {gamedb.class_name(.Global), "Form"},
	.Faction            = {gamedb.class_name(.Faction), "Form"},
	.ActorBase          = {gamedb.class_name(.ActorBase), "Form"},
	.Weapon             = {gamedb.class_name(.Weapon), "Form"},
	.Potion             = {gamedb.class_name(.Potion), "Form"},
	.Ingredient         = {gamedb.class_name(.Ingredient), "Form"},
	.Scroll             = {gamedb.class_name(.Scroll), "Form"},
	.Spell              = {gamedb.class_name(.Spell), "Form"},
	.Enchantment        = {gamedb.class_name(.Enchantment), "Form"},
	.Keyword            = {gamedb.class_name(.Keyword), "Form"},
	.FormList           = {gamedb.class_name(.FormList), "Form"},
	.MagicEffect        = {gamedb.class_name(.MagicEffect), "Form"},
	.Location           = {gamedb.class_name(.Location), "Form"},
	.Weather            = {gamedb.class_name(.Weather), "Form"},
	.Cell_              = {gamedb.class_name(.Cell_), "Form"},
	.Sound              = {gamedb.class_name(.Sound), "Form"},
	.VisualEffect       = {gamedb.class_name(.VisualEffect), "Form"},
	.EffectShader       = {gamedb.class_name(.EffectShader), "Form"},
	.Scene              = {gamedb.class_name(.Scene), "Form"},
	.ImageSpaceModifier = {gamedb.class_name(.ImageSpaceModifier), "Form"},
	.LeveledItem        = {gamedb.class_name(.LeveledItem), "Form"},
	.Message            = {gamedb.class_name(.Message), "Form"},
	.MusicType          = {gamedb.class_name(.MusicType), "Form"},
	.SoundCategory      = {gamedb.class_name(.SoundCategory), "Form"},
	.ShaderParticleGeometry= {gamedb.class_name(.ShaderParticleGeometry), "Form"},
	.Package            = {gamedb.class_name(.Package), "Form"},
	.LeveledSpell       = {gamedb.class_name(.LeveledSpell), "Form"},
	.LeveledActor       = {gamedb.class_name(.LeveledActor), "Form"},
	.TopicInfo          = {gamedb.class_name(.TopicInfo), "Form"},
	.Topic              = {gamedb.class_name(.Topic), "Form"},
	.Light              = {gamedb.class_name(.Light), "Form"},
	.Armor              = {gamedb.class_name(.Armor), "Form"},
	.Ref_Alias          = {gamedb.class_name(.Ref_Alias), "Alias"},
	.Location_Alias     = {gamedb.class_name(.Location_Alias), "Alias"},
	.Active_Effect      = {"ActiveMagicEffect", "ActiveMagicEffect"}, // unused — see EFFECT_CLASS_CHAIN
}

// class_chain is the method-resolution order of a form's kind.
class_chain :: proc(kind: gamedb.Form_Kind) -> []string {
	#partial switch kind {
	case .Unknown:       return REF_CLASS_CHAIN
	case .Active_Effect: return EFFECT_CLASS_CHAIN
	}
	return KIND_CHAIN[kind][:]
}

// class_display is the class a ref prints as: "ObjectReference" for an object ref, not its chain's "Actor".
class_display :: proc(kind: gamedb.Form_Kind) -> string {return gamedb.class_name(kind)}
