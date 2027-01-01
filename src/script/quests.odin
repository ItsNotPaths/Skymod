package script

// Rules over quests and their aliases: start, stop, reset, stages and objectives. The state lives in
// the worldstate quest store; the VM runs the queued fragments (ws.quest_steps).

import "core:slice"
import "../conditions"
import "../formats/esm"
import "../formid"
import "../gamedb"
import "../worldstate"

// ── run-state ────────────────────────────────────────────────────────────────

// request_start is Quest.Start. A quest with a story manager event starts only
// through the story manager (CK wiki, Quest Data Tab).
request_start :: proc(c: ^Call, quest: Form_ID) -> bool {
	return !story_only(c, quest) && start_quest(c, quest)
}

@(private = "file")
story_only :: proc(c: ^Call, quest: Form_ID) -> bool {
	qb, _ := gamedb.quest_baseline_of(c.db, quest)
	return qb.event != {}
}

// start_quest starts a quest the way Quest.Start and the story manager both do: its aliases fill in
// order, and a required alias that cannot fill fails the start; then it resets, unless Run Once.
// `event` is the story event that started it; the quest keeps it for its handlers, aliases and
// conditions. False when the quest runs already or cannot start.
start_quest :: proc(c: ^Call, quest: Form_ID, event: ^Story_Event = nil) -> bool {
	if worldstate.quest_running(c.ws, c.db, quest) {return false}
	if event != nil {c.ws.quest_events[quest] = event^}
	worldstate.quest_set_running(c.ws, quest, true)
	if !fill_aliases(c, quest) {
		worldstate.quest_set_running(c.ws, quest, false)
		clear_aliases(c, quest)
		return false
	}
	if event != nil {append(&c.ws.story_quests, quest)}
	if reset_quest(c, quest) {worldstate.quest_set_running(c.ws, quest, true)}
	queue_stages(c, quest, gamedb.STAGE_START_UP)
	start_quest_scenes(c, quest)
	return true
}

// request_stop runs the shut-down stages first, while the aliases are still filled; stop_quest
// follows them (the VM runs both once the native returns). A quest that is stopped, or stopping
// already, ignores it: shut-down stages often call Stop themselves.
request_stop :: proc(c: ^Call, quest: Form_ID) {
	if !worldstate.quest_running(c.ws, c.db, quest) {return}
	for step in c.ws.quest_steps {
		if step.quest == quest && step.stop {return}
	}
	queue_stages(c, quest, gamedb.STAGE_SHUT_DOWN)
	append(&c.ws.quest_steps, worldstate.Quest_Step{quest = quest, stop = true})
}

// stop_quest empties a quest's aliases and ends its registrations.
stop_quest :: proc(c: ^Call, quest: Form_ID) {
	worldstate.quest_set_running(c.ws, quest, false)
	worldstate.unregister_all(c.ws, quest)
	clear_aliases(c, quest)
}

// reset_quest puts a quest back to its start: stopped, no stages done, and its and its aliases'
// scripts at their start values, to run OnInit again. A Run Once quest never resets (CK wiki,
// Quest Data Tab). Reports whether it reset.
reset_quest :: proc(c: ^Call, quest: Form_ID) -> bool {
	qb, _ := gamedb.quest_baseline_of(c.db, quest)
	if qb.run_once {return false}
	worldstate.quest_reset(c.ws, quest)
	worldstate.forget_scripts(c.ws, quest)
	for a in (c.db.form_scripts[quest] or_else {}).aliases {
		if h, ok := formid.alias_handle(quest, u32(a.owner.alias)); ok {worldstate.forget_scripts(c.ws, h)}
	}
	append(&c.ws.reset_quests, quest)
	return true
}

complete_quest :: proc(c: ^Call, quest: Form_ID) {
	worldstate.quest_set_completed(c.ws, quest, true)
}

// ── stages and objectives ────────────────────────────────────────────────────

// set_stage sets a stage, starting the quest first if it is not running.
// Its fragments run inside the script's call (CK: the function "will also wait for those fragments to finish
// running before returning"). False, and nothing runs, for a stage that is not defined or is done
// already. Stage validation is skipped when the quest's baseline is unknown (synthetic DB).
set_stage :: proc(c: ^Call, quest: Form_ID, stage: u16) -> bool {
	if exists, known := gamedb.quest_stage_exists(c.db, quest, stage); known && !exists {return false}
	if worldstate.quest_is_stage_done(c.ws, quest, stage) {return false}
	if !worldstate.quest_running(c.ws, c.db, quest) && !request_start(c, quest) {return false}
	worldstate.quest_set_stage(c.ws, quest, stage)
	append(&c.ws.quest_steps, worldstate.Quest_Step{quest = quest, stage = stage})
	return true
}

// queue_stages queues the fragments of every stage of `quest` that has `flag`, in stage order.
queue_stages :: proc(c: ^Call, quest: Form_ID, flag: u8) {
	qb, _ := gamedb.quest_baseline_of(c.db, quest)
	stages := make([dynamic]u16, 0, 2, context.temp_allocator)
	for index, st in qb.stages {
		if st.flags & flag != 0 {append(&stages, index)}
	}
	slice.sort(stages[:])
	for index in stages {append(&c.ws.quest_steps, worldstate.Quest_Step{quest = quest, stage = index})}
}

// flag_all_objectives reaches the full baseline
// (QOBJ) set when known, unioned with any the overlay already touched (so custom/synthetic objectives
// without a baseline entry still get flagged, and no-baseline quests degrade to touched-only).
flag_all_objectives :: proc(c: ^Call, quest: Form_ID, flag: worldstate.Objective_Flag) {
	if qb, ok := gamedb.quest_baseline_of(c.db, quest); ok {
		for obj in qb.objectives {worldstate.quest_set_objective(c.ws, quest, obj, flag, true)}
	}
	worldstate.quest_set_all_objectives(c.ws, quest, flag)
}

// objective_targets are the refs filling an objective's target aliases whose conditions pass, in
// QSTA order. Conditions run on the target ref. Temp-allocated.
// (hole quest-markers :tags (ui quest) :sev gap) Nothing draws these yet: no compass or map markers, and TARGET_IGNORES_LOCKS is unread.
objective_targets :: proc(c: ^Call, quest: Form_ID, objective: u16) -> []Form_ID {
	qb, _ := gamedb.quest_baseline_of(c.db, quest)
	ts, ok := qb.objective_targets[objective]
	if !ok {return nil}
	out := make([dynamic]Form_ID, context.temp_allocator)
	for t in ts {
		ref := worldstate.alias_ref(c.ws, quest, t.alias)
		if ref == 0 {continue}
		ctx := condition_context(c, ref, 0, quest)
		if conditions.all(&ctx, t.conditions) {append(&out, ref)}
	}
	return out[:]
}

// ── aliases ──────────────────────────────────────────────────────────────────

// quest_alias is the handle of a quest's alias, 0 when the quest has no such alias.
quest_alias :: proc(c: ^Call, quest: Form_ID, id: u32) -> Form_ID {
	if _, ok := gamedb.quest_alias(c.db, quest, id); !ok {return 0}
	h, _ := formid.alias_handle(quest, id)
	return h
}

// enter_alias puts `form` in alias `h`. The ref keeps the alias's items, and its display name
// unless the alias clears it; its spells last while it stays (CK "Quest Alias Tab"). PlayerRef
// stays in the alias; the actor it stands for now gets the items and name.
enter_alias :: proc(c: ^Call, h, form: Form_ID) {
	leave_alias(c, h)
	worldstate.fill_alias(c.ws, h, form)
	if form == 0 {return}
	form := worldstate.resolve(c.ws, form)
	quest, a := alias_data(c, h)
	for e in a.items {give_items(c, form, e.item, e.count)}
	if m, ok := gamedb.message_of(c.db, a.display_name); ok {
		worldstate.set_display_name(c.ws, form, worldstate.fill_tags(c.ws, c.db, m.title, quest, form))
	}
	sync_holder(c, form)
}

// leave_alias empties alias `h`.
leave_alias :: proc(c: ^Call, h: Form_ID) {
	form := worldstate.resolve(c.ws, c.ws.aliases[h])
	if form == 0 {return}
	worldstate.clear_alias(c.ws, h)
	if _, a := alias_data(c, h); a.flags & esm.ALIAS_CLEARS_NAME != 0 && a.display_name != 0 {
		worldstate.clear_display_name(c.ws, form)
	}
	sync_holder(c, form)
}

// clear_aliases empties a stopping quest's aliases and stops their update and animation registrations.
clear_aliases :: proc(c: ^Call, quest: Form_ID) {
	for a in gamedb.quest_aliases_of(c.db, quest) {
		h, ok := formid.alias_handle(quest, a.id)
		if !ok {continue}
		leave_alias(c, h)
		worldstate.unregister_all(c.ws, h)
	}
}

@(private = "file")
alias_data :: proc(c: ^Call, h: Form_ID) -> (Form_ID, gamedb.Quest_Alias) {
	quest, id, _ := formid.alias_key(h)
	a, _ := gamedb.quest_alias(c.db, quest, id)
	return quest, a
}

// sync_holder starts or ends an actor's alias abilities.
@(private = "file")
sync_holder :: proc(c: ^Call, form: Form_ID) {
	if gamedb.is_actor(c.db, worldstate.ref_base(c.ws, c.db, form)) {sync_constant_effects(c, form)}
}
