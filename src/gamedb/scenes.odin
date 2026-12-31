package gamedb

// Scenes (SCEN, xEdit): a quest's phases, the aliases that act in them, and the actions each alias
// runs from a start phase to an end phase (CK Scenes Tab).

import "base:runtime"
import "core:slice"
import "../formats/esm"

// Scene flags (FNAM).
SCENE_BEGIN_ON_QUEST_START :: 0x01
SCENE_STOP_QUEST_ON_END :: 0x02
SCENE_REPEAT_WHILE_TRUE :: 0x08
SCENE_INTERRUPTIBLE :: 0x10

Scene :: struct {
	quest:      Form_ID, // PNAM
	flags:      u32,
	phases:     []Scene_Phase, // owned
	actors:     []Scene_Actor, // owned
	actions:    []Scene_Action, // owned
	conditions: []Condition, // the repeat conditions (owned)
}

Scene_Phase :: struct {
	start, completion: []Condition, // owned; no completion conditions = end when its actions are done
}

// Scene actor flags (LNAM) and behaviour flags (DNAM).
SCENE_ACTOR_NO_PLAYER_ACTIVATION :: 0x1
SCENE_ACTOR_OPTIONAL :: 0x2
SCENE_DEATH_END :: 0x02
SCENE_DIALOGUE_PAUSE :: 0x10
SCENE_DIALOGUE_END :: 0x20

Scene_Actor :: esm.Scene_Actor
Scene_Action :: esm.Scene_Action
Scene_Action_Kind :: esm.Scene_Action_Kind

// Scene action flags (FNAM).
SCENE_ACTION_LOOPING :: 0x10000

@(private)
index_scene :: proc(db: ^DB, rec: esm.Record, fm: ^esm.Form_Map) {
	fl, backing, ok := esm.fields(rec)
	if !ok {return}
	defer delete(fl)
	defer if backing != nil {delete(backing)}

	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	raw := esm.scene_info(fl, fm, context.temp_allocator)
	s := Scene {
		quest      = raw.quest,
		flags      = raw.flags,
		phases     = make([]Scene_Phase, len(raw.phases), db.allocator),
		actors     = slice.clone(raw.actors, db.allocator),
		actions    = slice.clone(raw.actions, db.allocator),
		conditions = index_conditions(db, raw.conditions, fm),
	}
	for p, i in raw.phases {s.phases[i] = {index_conditions(db, p.start, fm), index_conditions(db, p.completion, fm)}}
	for &a in s.actions {a.packages = slice.clone(a.packages, db.allocator)}
	put(db, &db.scenes, rec.form_id, s)
}

scene_of :: proc(db: ^DB, scene: Form_ID) -> (Scene, bool) {
	return db.scenes[scene]
}

@(private)
free_scene :: proc(db: ^DB, s: Scene) {
	for p in s.phases {
		free_conditions(db, p.start)
		free_conditions(db, p.completion)
	}
	delete(s.phases, db.allocator)
	delete(s.actors, db.allocator)
	for a in s.actions {delete(a.packages, db.allocator)}
	delete(s.actions, db.allocator)
	free_conditions(db, s.conditions)
}
