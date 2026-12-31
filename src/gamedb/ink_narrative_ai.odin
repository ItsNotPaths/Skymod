package gamedb

// Loads the quests, dialogue, scenes, story manager, AI packages and messages of the merged inklib records,
// in place of what the plugins' walk indexed.

import "core:strings"
import "../formats/esm"
import ink "../inklib/bindings"

@(private = "file", rodata)
LOADERS := [?]Kind_Loader {
	{"quest", .Quest, {.Name, .Voice_Edid}, load_quest},
	{"dialogue_branch", .Unknown, {}, load_branch},
	{"dialogue_topic", .Topic, {.Name, .Voice_Edid}, load_topic},
	{"scene", .Scene, {}, load_scene},
	{"story_node", .Unknown, {}, load_story_node},
	{"ai_package", .Package, {}, load_package},
	{"message", .Message, {}, load_message},
}

// load_narrative_ai fills the DB from `state` (load_records).
load_narrative_ai :: proc(db: ^DB, state: ^ink.State, forms: map[string]string) {load_records(db, state, forms, fill_narrative_ai)}

@(private)
fill_narrative_ai :: proc(l: ^Links) {
	drop_narrative_ai(l.db)
	load_kinds(l, LOADERS[:])
	order_story_nodes(l.db)
	index_alias_fills(l.db)
}

@(private = "file")
conditions_of :: proc(l: ^Links, r: ^$R, name := "conditions") -> []Condition {return read_conditions(l, ink.get(r, name))}

// ── quests ───────────────────────────────────────────────────────────────────

@(private = "file")
load_quest :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	db := l.db
	qb := Quest_Baseline {
		start_game_enabled  = bool_of(r, "start_game_enabled"),
		run_once            = bool_of(r, "run_once"),
		priority            = int_of(r, "priority", u8),
		event               = tag_of(r, "event"),
		dialogue_conditions = conditions_of(l, r),
		event_conditions    = conditions_of(l, r, "event_conditions"),
		stages              = make(map[u16]Quest_Stage, db.allocator),
		objectives          = make(map[u16]bool, db.allocator),
		stage_log           = make(map[u16]string, db.allocator),
		objective_text      = make(map[u16]string, db.allocator),
		objective_targets   = make(map[u16][]Objective_Target, db.allocator),
		aliases             = read_each(l, ink.children(r, "quest_alias"), read_alias),
	}
	for c in ink.children(r, "quest_stage") {
		items := read_each(l, ink.items(ink.get(c, "items")), read_stage_item)
		add_stage(db, &qb, int_of(c, "stage_index", u16), int_of(c, "flags", u8), items, own_text(l, c, "log"))
	}
	for c in ink.children(r, "quest_objective") {
		targets := read_each(l, ink.items(ink.get(c, "targets")), read_target)
		add_objective(db, &qb, int_of(c, "obj_index", u16), own_text(l, c, "text"), targets)
	}
	put(db, &db.quest_baseline, form, qb)
}

@(private = "file")
read_stage_item :: proc(l: ^Links, v: ^ink.Value) -> Stage_Item {return {int_of(v, "flags", u8), conditions_of(l, v)}}

@(private = "file")
read_target :: proc(l: ^Links, v: ^ink.Value) -> Objective_Target {
	return {int_of(v, "alias", i32), int_of(v, "flags", u8), conditions_of(l, v)}
}

@(private = "file")
read_alias :: proc(l: ^Links, r: ^ink.Record) -> Quest_Alias {
	return {
		id           = int_of(r, "alias_id", u32),
		location     = bool_of(r, "location"),
		flags        = int_of(r, "flags", u32),
		fill         = ink.as_choice(ink.get(r, "fill"), &esm.ALIAS_FILL_NAMES),
		target       = link_of(l, r, "target"),
		alias        = int_of(r, "alias", i32, -1),
		force_into   = int_of(r, "force_into", i32, -1),
		event_member = int_of(r, "event_member", i32),
		create_in    = bool_of(r, "create_in"),
		create_level = int_of(r, "create_level", u32),
		conditions   = conditions_of(l, r),
		factions     = link_list(l, ink.get(r, "factions"), "faction"),
		keywords     = link_list(l, ink.get(r, "keywords"), "keyword"),
		packages     = link_list(l, ink.get(r, "packages"), "ai_package"),
		overrides    = overrides_of(l, r),
		spells       = link_list(l, ink.get(r, "spells"), "spell"),
		items        = contents_from(l, ink.get(r, "items")),
		display_name = link_of(l, r, "display_name", "message"),
		name         = own_text(l, r, "name"),
	}
}

// ── dialogue ─────────────────────────────────────────────────────────────────

@(private = "file")
load_branch :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	l.db.branches[form] = {
		quest    = link_of(l, r, "quest", "quest"),
		category = int_of(r, "category", u32),
		flags    = int_of(r, "flags", u32),
		start    = link_of(l, r, "start_topic", "dialogue_topic"),
	}
}

@(private = "file")
load_topic :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	db := l.db
	lines := ink.children(r, "dialogue_info") // in `after` order
	infos := make([]Form_ID, len(lines), db.allocator)
	for line, i in lines {
		infos[i] = record_link(l, line)
		db.form_kinds[infos[i]] = .TopicInfo
		put(db, &db.infos, infos[i], read_info(l, line, form))
	}
	put(db, &db.topics, form, Topic {
		priority     = number_of(r, "priority", 50),
		branch       = link_of(l, r, "branch", "dialogue_branch"),
		quest        = link_of(l, r, "quest", "quest"),
		category     = int_of(r, "category", u8),
		subtype      = int_of(r, "subtype", u16),
		subtype_name = tag_of(r, "subtype_name"),
		do_all       = bool_of(r, "do_all"),
		infos        = infos,
	})
}

@(private = "file")
read_info :: proc(l: ^Links, r: ^ink.Record, topic: Form_ID) -> Info {
	return {
		topic       = topic,
		previous    = link_of(l, r, "after", "dialogue_info"),
		flags       = int_of(r, "flags", u16),
		reset_hours = number_of(r, "reset_hours"),
		favor_level = int_of(r, "favor_level", u8),
		links       = link_list(l, ink.get(r, "links"), "dialogue_topic"),
		shared      = link_of(l, r, "shared", "dialogue_info"),
		responses   = read_each(l, ink.items(ink.get(r, "responses")), read_response),
		conditions  = conditions_of(l, r),
		prompt      = own_text(l, r, "prompt"),
		speaker     = link_of(l, r, "speaker", "actor_base"),
		walk_away   = link_of(l, r, "walk_away", "dialogue_topic"),
	}
}

@(private = "file")
read_response :: proc(l: ^Links, v: ^ink.Value) -> Response {
	return {
		emotion       = int_of(v, "emotion", u32),
		emotion_value = int_of(v, "emotion_value", u32),
		number        = int_of(v, "number", u8),
		sound         = link_of(l, v, "sound"),
		text          = own_text(l, v, "text"),
		speaker_idle  = link_of(l, v, "speaker_idle"),
		listener_idle = link_of(l, v, "listener_idle"),
	}
}

// ── scenes ───────────────────────────────────────────────────────────────────

@(private = "file")
load_scene :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	put(l.db, &l.db.scenes, form, Scene {
		quest      = link_of(l, r, "quest", "quest"),
		flags      = int_of(r, "flags", u32),
		conditions = conditions_of(l, r),
		phases     = read_each(l, ink.items(ink.get(r, "phases")), read_phase),
		actors     = read_each(l, ink.items(ink.get(r, "actors")), read_scene_actor),
		actions    = read_each(l, ink.items(ink.get(r, "actions")), read_scene_action),
	})
}

@(private = "file")
read_phase :: proc(l: ^Links, v: ^ink.Value) -> Scene_Phase {return {conditions_of(l, v, "start"), conditions_of(l, v, "completion")}}

@(private = "file")
read_scene_actor :: proc(l: ^Links, v: ^ink.Value) -> Scene_Actor {
	return {int_of(v, "alias", i32), int_of(v, "flags", u32), int_of(v, "behavior", u32)}
}

@(private = "file")
read_scene_action :: proc(l: ^Links, v: ^ink.Value) -> Scene_Action {
	return {
		kind     = ink.as_choice(ink.get(v, "action_kind"), &esm.SCENE_ACTION_KIND_NAMES),
		alias    = int_of(v, "alias", i32),
		index    = int_of(v, "index", u32),
		flags    = int_of(v, "flags", u32),
		start    = int_of(v, "start", u32),
		end      = int_of(v, "end", u32),
		topic    = link_of(l, v, "topic", "dialogue_topic"),
		loop_min = number_of(v, "loop_min"),
		loop_max = number_of(v, "loop_max"),
		packages = link_list(l, ink.get(v, "packages"), "ai_package"),
		seconds  = number_of(v, "seconds"),
	}
}

// ── story manager ────────────────────────────────────────────────────────────

@(private = "file")
load_story_node :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	put(l.db, &l.db.story_nodes, form, Story_Node {
		kind           = ink.as_choice(ink.get(r, "node_kind"), &esm.STORY_NODE_KIND_NAMES),
		parent         = link_of(l, r, "parent_node", "story_node"),
		previous       = link_of(l, r, "after_node", "story_node"),
		flags          = int_of(r, "flags", u32),
		max_concurrent = int_of(r, "max_concurrent", u32),
		conditions     = conditions_of(l, r),
		event          = tag_of(r, "event"),
		quests         = read_each(l, ink.children(r, "story_node_quest"), read_story_quest),
		quests_to_run  = int_of(r, "quests_to_run", u32),
		edid           = strings.to_lower(ink.as_text(ink.get(r, "editor_id")), l.db.allocator),
	})
}

@(private = "file")
read_story_quest :: proc(l: ^Links, r: ^ink.Record) -> Story_Quest {return {link_of(l, r, "quest", "quest"), number_of(r, "reset_hours")}}

// ── AI packages ──────────────────────────────────────────────────────────────

@(private = "file")
load_package :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	put(l.db, &l.db.packages, form, Package {
		flags           = int_of(r, "flags", u32),
		type            = int_of(r, "package_type", u8),
		interrupt       = ink.as_choice(ink.get(r, "interrupt"), &esm.PACKAGE_INTERRUPT_NAMES),
		speed           = ink.as_choice(ink.get(r, "speed"), &esm.PACKAGE_SPEED_NAMES),
		interrupt_flags = int_of(r, "interrupt_flags", u16),
		schedule        = read_schedule(ink.get(r, "schedule")),
		conditions      = conditions_of(l, r),
		idle            = {int_of(r, "idle_flags", u8), number_of(r, "idle_timer"), link_list(l, ink.get(r, "idles"))},
		combat_style    = link_of(l, r, "combat_style"),
		owner_quest     = link_of(l, r, "quest", "quest"),
		template        = link_of(l, r, "template", "ai_package"),
		inputs          = read_each(l, ink.items(ink.get(r, "inputs")), read_input),
		tree            = read_each(l, ink.items(ink.get(r, "tree")), read_node),
	})
}

// read_schedule: a part that is unset is any (-1).
@(private = "file")
read_schedule :: proc(v: ^ink.Value) -> Package_Schedule {
	return {
		month       = int_of(v, "month", i8, -1),
		day_of_week = int_of(v, "day_of_week", i8, -1),
		date        = int_of(v, "date", i8, -1),
		hour        = int_of(v, "hour", i8, -1),
		minute      = int_of(v, "minute", i8, -1),
		duration    = int_of(v, "duration", u32),
	}
}

@(private = "file")
read_input :: proc(l: ^Links, v: ^ink.Value) -> Package_Input {
	in_ := Package_Input {
		index = int_of(v, "index", u8),
		kind  = ink.as_choice(ink.get(v, "input_kind"), &esm.PACKAGE_INPUT_KIND_NAMES),
	}
	switch in_.kind {
	case .Unknown:
	case .Bool:
		in_.value = bool_of(v, "val_bool")
	case .Int:
		in_.value = int_of(v, "val_int", i32)
	case .Float, .ObjectList:
		in_.value = number_of(v, "val_float")
	case .Location:
		in_.value = Package_Location {
			kind   = int_of(v, "loc_kind", Package_Location_Kind),
			form   = link_of(l, v, "loc_form"),
			value  = int_of(v, "loc_value", i32),
			radius = int_of(v, "loc_radius", i32),
		}
	case .SingleRef, .TargetSelector:
		in_.value = Package_Target {
			kind  = int_of(v, "target_kind", Package_Target_Kind),
			form  = link_of(l, v, "target_form"),
			value = int_of(v, "target_value", i32),
			count = int_of(v, "target_count", i32),
		}
	case .Topic:
		in_.value = Package_Topic{link_of(l, v, "topic", "dialogue_topic"), tag_of(v, "topic_subtype")}
	}
	return in_
}

@(private = "file")
read_node :: proc(l: ^Links, v: ^ink.Value) -> Package_Node {
	inputs := make([]u8, len(ink.items(ink.get(v, "inputs"))), l.db.allocator)
	bytes_of(v, "inputs", inputs)
	n := Package_Node {
		branch            = ink.as_choice(ink.get(v, "branch"), &esm.PACKAGE_BRANCH_NAMES),
		procedure         = own_text(l, v, "procedure"),
		end               = int_of(v, "end", u32),
		flags             = int_of(v, "flags", u32),
		success_completes = bool_of(v, "success_completes"),
		inputs            = inputs,
		conditions        = conditions_of(l, v),
	}
	if bool_of(v, "has_override") {
		n.override = Package_Flag_Override {
			set_flags       = int_of(v, "set_flags", u32),
			clear_flags     = int_of(v, "clear_flags", u32),
			set_interrupt   = int_of(v, "set_interrupt", u16),
			clear_interrupt = int_of(v, "clear_interrupt", u16),
			speed           = ink.as_choice(ink.get(v, "override_speed"), &esm.PACKAGE_SPEED_NAMES),
		}
	}
	return n
}

// ── messages ─────────────────────────────────────────────────────────────────

@(private = "file")
load_message :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	flags := int_of(r, "flags", u32)
	put(l.db, &l.db.messages, form, Message {
		title        = own_text(l, r, "name"),
		body         = own_text(l, r, "description"),
		buttons      = read_each(l, ink.items(ink.get(r, "buttons")), read_button),
		quest        = link_of(l, r, "quest", "quest"),
		display_time = int_of(r, "display_time", u32),
		message_box  = flags & MESSAGE_BOX != 0,
		auto_display = flags & MESSAGE_AUTO_DISPLAY != 0,
	})
}

@(private = "file")
read_button :: proc(l: ^Links, v: ^ink.Value) -> string {return strings.clone(ink.as_text(v), l.db.allocator)}
