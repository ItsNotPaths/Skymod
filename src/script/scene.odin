package script

// Scenes: a quest's scripted run of dialogue and actor actions in phases (SCEN). Quests move
// through them: a scene's phase and end fragments set stages, and 7,426 of 15,037 DIAL topics
// are scene lines. These rules queue them; the VM plays them (slua.tick_scenes).

import "../gamedb"
import "../worldstate"

// scene_start queues `scene` to play from its first phase once its actors are free (the VM runs
// it, slua.tick_scenes). False when its quest does not run; a scene already queued stays as it is.
scene_start :: proc(c: ^Call, scene: Form_ID, force := false) -> bool {
	s, ok := gamedb.scene_of(c.db, scene)
	if !ok || !worldstate.quest_running(c.ws, c.db, s.quest) {return false}
	if scene not_in c.ws.scenes {c.ws.scenes[scene] = {phase = -1, force = force}}
	return true
}

// start_quest_scenes queues the scenes of `quest` that begin when it starts.
start_quest_scenes :: proc(c: ^Call, quest: Form_ID) {
	for scene, s in c.db.scenes {
		if s.quest == quest && s.flags & gamedb.SCENE_BEGIN_ON_QUEST_START != 0 {scene_start(c, scene)}
	}
}
