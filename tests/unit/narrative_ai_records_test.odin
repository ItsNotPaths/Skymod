package unit_tests

// Requirement tests for the quests, dialogue, scenes, story manager, AI packages and messages of the inklib
// records: what a plugin says is what gamedb answers once the plugin is imported, and mods add to one record
// side by side.

import "core:fmt"
import "core:mem"
import "core:slice"
import "core:testing"
import "../../src/formats/esm"
import "../../src/formid"
import "../../src/gamedb"
import conv "../../src/installer/converters"

@(private = "file")
Form :: enum u32 {
	Hour = 0x801, // global
	Boss, // actor base
	Tag, // keyword
	Gang, // faction
	Gem,
	Bolt, // spell
	Lists, // form list of packages
	Marker,
	Town, // location
	Sound,
	Idle,
	Style, // combat style
	Quest,
	Other_Quest,
	Branch,
	Topic,
	Next_Topic,
	First, // lines
	Second,
	Third,
	Fourth,
	Fifth,
	Scene,
	Kill, // story nodes
	Murder,
	Theft,
	Nested,
	Assault,
	Template, // packages
	Guard,
	Box, // messages
	Note,
}

@(private = "file")
id_of :: proc(f: Form) -> gamedb.Form_ID {return gamedb.Form_ID(f)}

@(private = "file")
link :: proc(tag: string, f: Form) -> []u8 {return sub(tag, raw(f))}

@(private = "file")
num :: proc(tag: string, n: $T) -> []u8 {return sub(tag, raw(n))}

@(private = "file")
text :: proc(tag, s: string) -> []u8 {return sub(tag, zstr(s))}

@(private = "file")
record :: proc(type: string, form: Form, fields: ..[]u8) -> []u8 {return rec(type, u32(form), edid(fmt.tprintf("Test%v", form)), cat(..fields))}

// at_hour is a condition that a test can tell from the others by its number.
@(private = "file")
at_hour :: proc(hour: f32) -> []u8 {return global_ctda(.Equal, {}, transmute(u32)hour, u32(Form.Hour), .Subject)}

@(private = "file")
expect_hours :: proc(t: ^testing.T, got: []gamedb.Condition, hours: ..f32, loc := #caller_location) {
	same := len(got) == len(hours)
	for h, i in hours {same = same && got[i] == {function = 74, value = h, param1 = u64(Form.Hour), param3 = -1}} // GetGlobalValue
	testing.expectf(t, same, "got %v, want the hours %v", got, hours, loc = loc)
}

@(private = "file")
expect_forms :: proc(t: ^testing.T, got: []gamedb.Form_ID, want: ..Form, loc := #caller_location) {
	same := len(got) == len(want)
	for f, i in want {same = same && got[i] == id_of(f)}
	testing.expectf(t, same, "got %x, want %v", got, want, loc = loc)
}

@(private = "file")
quest_record :: proc() -> []u8 {
	alias :: proc(id: u32, name: string, fields: ..[]u8) -> []u8 {return cat(num("ALST", id), text("ALID", name), cat(..fields), sub("ALED"))}
	return record("QUST", .Quest, text("FULL", "The Quest"), sub("DNAM", {1, 1, 60, 0}), sub("ENAM", transmute([]u8)string("KILL")),
		at_hour(1), sub("NEXT"), at_hour(2),
		sub("INDX", raw(u16(10)), {gamedb.STAGE_START_UP, 0}),
		sub("QSDT", {gamedb.ITEM_COMPLETE_QUEST}), at_hour(3), text("CNAM", "It starts"), sub("QSDT", {0}), at_hour(4), at_hour(5),
		sub("INDX", raw(u16(20)), {gamedb.STAGE_SHUT_DOWN, 0}), sub("QSDT", {gamedb.ITEM_FAIL_QUEST}),
		num("QOBJ", u16(7)), num("FNAM", u32(0)), text("NNAM", "Find the boss"),
		sub("QSTA", raw(i32(3)), {gamedb.TARGET_IGNORES_LOCKS, 0, 0, 0}), at_hour(6), sub("QSTA", raw(i32(1)), {0, 0, 0, 0}),
		alias(3, "Boss", num("FNAM", u32(esm.ALIAS_ESSENTIAL)), link("ALUA", .Boss),
			num("KSIZ", u32(1)), link("KWDA", .Tag), num("COCT", u32(1)), sub("CNTO", raw(Form.Gem), raw(i32(4))),
			link("SPOR", .Lists), link("ECOR", .Lists), link("ALDN", .Note), link("ALFC", .Gang), link("ALPC", .Guard), link("ALPC", .Template), link("ALSP", .Bolt)),
		alias(1, "Near", num("ALFI", i32(3)), num("ALNA", i32(3)), at_hour(7), at_hour(8)),
		num("ALLS", u32(2)), text("ALID", "Place"), link("ALFL", .Town), sub("ALED"),
		alias(4, "Made", link("ALCO", .Boss), sub("ALCA", raw(i16(1)), raw(u16(0x8000))), num("ALCL", u32(2))),
		alias(5, "Theirs", link("ALEQ", .Other_Quest), num("ALEA", i32(9))),
		alias(6, "Sent", sub("ALFE", transmute([]u8)string("KILL")), num("ALFD", u32(0x3152))),
		alias(8, "Held", num("ALFA", i32(2)), link("ALRT", .Tag)),
		alias(9, "Pinned", link("ALFR", .Marker)))
}

// The lines are two chains, written out of order.
@(private = "file")
dialogue_records :: proc() -> []u8 {
	trdt :: proc(emotion, value: u32, number: u8, sound: u32) -> []u8 {return sub("TRDT", raw(emotion), raw(value), raw(u32(0)), {number, 0, 0, 0}, raw(sound), raw(u32(0)))}
	return cat(
		record("DLBR", .Branch, link("QNAM", .Quest), num("TNAM", u32(1)), num("DNAM", u32(gamedb.BRANCH_TOP_LEVEL)), link("SNAM", .Topic)),
		record("DIAL", .Topic, text("FULL", "About the boss"), num("PNAM", f32(70)), link("BNAM", .Branch), link("QNAM", .Quest),
			sub("DATA", {1, 3}, raw(u16(14))), sub("SNAM", transmute([]u8)string("HELO"))),
		grup(esm.GRUP_TOPIC_CHILDREN, u32(Form.Topic),
			info(u32(Form.Fifth), u32(Form.Fourth)),
			info(u32(Form.Second), u32(Form.First), sub("ENAM", raw(u16(gamedb.INFO_GOODBYE | gamedb.INFO_SAY_ONCE)), raw(u16(2731))), sub("CNAM", {2}),
				link("TCLT", .Next_Topic), link("TCLT", .Topic),
				trdt(5, 50, 1, u32(Form.Sound)), text("NAM1", "One."), link("SNAM", .Idle), link("LNAM", .Marker),
				trdt(0, 0, 2, 0), text("NAM1", "Two."),
				at_hour(1), at_hour(2), text("RNAM", "Tell me"), link("ANAM", .Boss), link("TWAT", .Next_Topic)),
			info(u32(Form.First), 0, link("DNAM", .Second)),
			info(u32(Form.Third), u32(Form.Second)),
			info(u32(Form.Fourth), 0)),
		record("DIAL", .Next_Topic))
}

@(private = "file")
scene_record :: proc() -> []u8 {
	action :: proc(kind: u16, alias: i32, index, start, end: u32, fields: ..[]u8) -> []u8 {
		return cat(num("ANAM", kind), text("NAM0", "act"), num("ALID", alias), num("INAM", index), num("FNAM", u32(gamedb.SCENE_ACTION_LOOPING)),
			num("SNAM", start), num("ENAM", end), cat(..fields), sub("ANAM"))
	}
	return record("SCEN", .Scene, num("FNAM", u32(gamedb.SCENE_REPEAT_WHILE_TRUE)),
		sub("HNAM"), text("NAM0", "one"), at_hour(1), sub("NEXT"), at_hour(2), at_hour(3), sub("NEXT"), sub("HNAM"),
		sub("HNAM"), text("NAM0", "two"), sub("NEXT"), sub("NEXT"), sub("HNAM"),
		num("ALID", i32(3)), num("LNAM", u32(gamedb.SCENE_ACTOR_OPTIONAL)), num("DNAM", u32(gamedb.SCENE_DEATH_END)), num("ALID", i32(1)),
		action(0, 3, 1, 0, 1, link("DATA", .Topic), num("DMAX", f32(10)), num("DMIN", f32(2.5))),
		action(1, 1, 2, 1, 1, link("PNAM", .Guard), link("PNAM", .Template)),
		action(2, 3, 3, 0, 0, num("SNAM", f32(4.5))),
		link("PNAM", .Quest), num("INAM", u32(3)), at_hour(4))
}

@(private = "file")
story_records :: proc() -> []u8 {
	return cat(
		record("SMEN", .Kill, num("PNAM", u32(0)), num("SNAM", u32(0)), num("DNAM", u32(gamedb.STORY_RANDOM)), sub("ENAM", transmute([]u8)string("KILL"))),
		record("SMQN", .Theft, link("PNAM", .Kill), link("SNAM", .Murder)),
		record("SMQN", .Murder, link("PNAM", .Kill), num("SNAM", u32(0)), at_hour(1), num("DNAM", u32(gamedb.STORY_NUM_QUESTS_TO_RUN)), num("XNAM", u32(3)), num("MNAM", u32(2)),
			num("QNAM", u32(2)), link("NNAM", .Quest), num("RNAM", f32(576)), link("NNAM", .Other_Quest)),
		record("SMBN", .Nested, link("PNAM", .Kill), link("SNAM", .Theft)),
		record("SMEN", .Assault, num("PNAM", u32(0)), link("SNAM", .Kill), sub("ENAM", transmute([]u8)string("ASSU"))))
}

@(private = "file")
package_records :: proc() -> []u8 {
	pkdt :: proc(flags: u32, type, interrupt, speed: u8, interrupt_flags: u16) -> []u8 {return sub("PKDT", raw(flags), {type, interrupt, speed, 0}, raw(interrupt_flags), raw(u16(0)))}
	psdt :: proc(day, hour, minute: i8, duration: u32) -> []u8 {return sub("PSDT", raw([5]i8{-1, day, 0, hour, minute}), {0, 0, 0}, raw(duration))}
	value :: proc(kind, tag: string, data: ..[]u8) -> []u8 {return cat(text("ANAM", kind), sub(tag, ..data))}
	index :: proc(n: u8) -> []u8 {return sub("UNAM", {n})}
	node :: proc(branch: string, fields: ..[]u8) -> []u8 {return cat(text("ANAM", branch), cat(..fields))}
	return cat(
		record("PACK", .Template, pkdt(4, gamedb.PACK_TEMPLATE, 0, 0, 0), psdt(-1, -1, -1, 0), sub("PKCU", raw([3]u32{11, 0, 1})),
			value("Bool", "CNAM", {1}), value("Int", "CNAM", raw(i32(-6))), value("Float", "CNAM", raw(f32(1.25))), value("ObjectList", "CNAM", raw(f32(350))),
			value("Location", "PLDT", raw(i32(0)), raw(Form.Marker), raw(i32(512))), value("Location", "PLDT", raw(i32(8)), raw(i32(3)), raw(i32(64))),
			value("SingleRef", "PTDA", raw(i32(0)), raw(Form.Marker), raw(i32(0))), value("TargetSelector", "PTDA", raw(i32(2)), raw(i32(11)), raw(i32(5))),
			value("Topic", "PDTO", raw(u32(0)), raw(Form.Topic)), value("Topic", "PDTO", raw(u32(1)), transmute([]u8)string("HELO")), text("ANAM", "Riddle"),
			index(0), index(2), index(4), index(6), index(8), index(10), index(12), index(14), index(16), index(18), index(20),
			sub("XNAM", {1}),
			node("Sequence", sub("PRCB", raw(u32(2)), raw(u32(gamedb.PACK_BRANCH_REPEAT)))),
			node("Procedure", text("PNAM", "Travel"), sub("FNAM", {1}), sub("PKC2", {8}), sub("PKC2", {0xFF})),
			node("Stacked", sub("PRCB", raw(u32(1)), raw(u32(0)))),
			node("Procedure", at_hour(1), text("PNAM", "Wait"), sub("PKC2", {2}), sub("PFO2", raw([2]u32{16, 32}), raw([2]u16{3, 5}), {2, 0, 0, 0})),
			index(0), text("BNAM", "Ready?")),
		record("PACK", .Guard, pkdt(gamedb.PACK_PREFERRED_SPEED, 18, 4, 3, 9), psdt(2, 22, 30, 480), at_hour(2), at_hour(3),
			sub("IDLF", {6}), num("IDLT", f32(7.5)), link("IDLA", .Idle), link("CNAM", .Style), link("QNAM", .Quest), sub("PKCU", raw([3]u32{1, u32(Form.Template), 1})),
			value("Int", "CNAM", raw(i32(12))), index(2), sub("XNAM", {1}), sub("POBA"), link("INAM", .Idle)))
}

// world_plugin has one of each kind.
@(private = "file")
world_plugin :: proc() -> []u8 {
	return plugin_file({},
		record("GLOB", .Hour), record("NPC_", .Boss), record("KYWD", .Tag), record("FACT", .Gang), misc(u32(Form.Gem), "TestGem"), record("SPEL", .Bolt),
		record("FLST", .Lists), misc(u32(Form.Marker), "TestMarker"), record("LCTN", .Town), record("SNDR", .Sound), record("IDLE", .Idle), record("CSTY", .Style),
		quest_record(), record("QUST", .Other_Quest), dialogue_records(), scene_record(), story_records(), package_records(),
		record("MESG", .Box, text("FULL", "Choose"), text("DESC", "Which one?"), link("QNAM", .Quest), num("DNAM", u32(gamedb.MESSAGE_BOX)), text("ITXT", "Yes"), text("ITXT", "No")),
		record("MESG", .Note, text("DESC", "Take care"), num("DNAM", u32(gamedb.MESSAGE_AUTO_DISPLAY)), num("TNAM", u32(4))))
}

// load_world imports the plugin and gives an empty DB its records and those of the authored mods.
@(private = "file")
load_world :: proc(t: ^testing.T, fx: Import_Fixture, loc := #caller_location) -> (db: gamedb.DB) {
	put_file(t, fx, "World.esm", world_plugin())
	stats := run_import(t, fx, "World.esm")
	testing.expect_value(t, stats.skipped, 0, loc)
	records := open_import(t, fx, "world.esm")
	defer conv.close_records(&records) // the DB keeps no view of them
	gamedb.load_all_records(&db, records.state, records.forms, records.blobs_roots)
	return
}

@(private = "file")
expect_named :: proc(t: ^testing.T, db: ^gamedb.DB, form: Form, kind: gamedb.Form_Kind, loc := #caller_location) {
	found, named := gamedb.form_by_editor_id(db, fmt.tprintf("Test%v", form))
	testing.expect(t, named && found == id_of(form), "its editor id names it", loc = loc)
	testing.expect_value(t, db.form_kinds[id_of(form)], kind, loc)
}

@(test)
test_records_quest_keeps_its_stages_and_objectives :: proc(t: ^testing.T) {
	fx := start_import(t, "quests")
	defer finish_import(&fx)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)

	expect_named(t, &db, .Quest, .Quest)
	testing.expect_value(t, db.names[id_of(.Quest)], "The Quest")
	q := db.quest_baseline[id_of(.Quest)]
	testing.expect(t, q.start_game_enabled && q.run_once && q.priority == 60, "flags and priority")
	testing.expect_value(t, string(q.event[:]), "KILL")
	expect_hours(t, q.dialogue_conditions, 1)
	expect_hours(t, q.event_conditions, 2)

	testing.expect_value(t, len(q.stages), 2)
	start, end := q.stages[10], q.stages[20]
	testing.expect(t, start.flags == gamedb.STAGE_START_UP && end.flags == gamedb.STAGE_SHUT_DOWN, "stage flags")
	if testing.expect_value(t, len(start.items), 2) {
		testing.expect_value(t, start.items[0].flags, gamedb.ITEM_COMPLETE_QUEST)
		expect_hours(t, start.items[0].conditions, 3)
		testing.expect_value(t, start.items[1].flags, 0)
		expect_hours(t, start.items[1].conditions, 4, 5)
	}
	testing.expect(t, len(end.items) == 1 && end.items[0].flags == gamedb.ITEM_FAIL_QUEST, "the last stage fails the quest")
	testing.expect_value(t, q.stage_log[10], "It starts")
	testing.expect(t, 20 not_in q.stage_log, "a silent stage has no log")

	testing.expect(t, len(q.objectives) == 1 && q.objectives[7], "objectives")
	testing.expect_value(t, q.objective_text[7], "Find the boss")
	targets := q.objective_targets[7]
	if testing.expect_value(t, len(targets), 2) {
		testing.expect(t, targets[0].alias == 3 && targets[0].flags == gamedb.TARGET_IGNORES_LOCKS && targets[1].alias == 1, "targets in order")
		expect_hours(t, targets[0].conditions, 6)
	}
	other := db.quest_baseline[id_of(.Other_Quest)]
	testing.expect(t, !other.start_game_enabled && len(other.stages) == 0 && len(other.aliases) == 0, "an empty quest is a quest")
}

@(test)
test_records_quest_aliases_keep_their_fills :: proc(t: ^testing.T) {
	fx := start_import(t, "aliases")
	defer finish_import(&fx)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)

	aliases := gamedb.quest_aliases_of(&db, id_of(.Quest))
	ids := make([dynamic]u32, context.temp_allocator)
	for a in aliases {append(&ids, a.id)}
	if !slice.equal(ids[:], []u32{3, 1, 2, 4, 5, 6, 8, 9}) { // they fill in this order
		testing.expectf(t, false, "the aliases are in the plugin's order: %v", ids)
		return
	}
	Fill :: struct {fill: esm.Alias_Fill, target: gamedb.Form_ID, alias, force_into, event_member: i32}
	for want, i in ([]Fill {
			{.Unique_Actor, id_of(.Boss), -1, -1, 0},
			{.Matching, 0, 3, 3, 0},
			{.Specific, id_of(.Town), -1, -1, 0},
			{.Create_Ref, id_of(.Boss), 1, -1, 0},
			{.External, id_of(.Other_Quest), 9, -1, 0},
			{.Matching, 0, -1, -1, 0x3152},
			{.Location_Ref, id_of(.Tag), 2, -1, 0},
			{.Specific, id_of(.Marker), -1, -1, 0},
		}) {
		a := aliases[i]
		testing.expect_value(t, Fill{a.fill, a.target, a.alias, a.force_into, a.event_member}, want)
		testing.expect_value(t, a.location, a.id == 2)
	}
	boss := aliases[0]
	testing.expect(t, boss.name == "Boss" && boss.flags == esm.ALIAS_ESSENTIAL, "name and flags")
	expect_forms(t, boss.factions, .Gang)
	expect_forms(t, boss.keywords, .Tag)
	expect_forms(t, boss.packages, .Guard, .Template)
	expect_forms(t, boss.spells, .Bolt)
	testing.expect(t, slice.equal(boss.items, []gamedb.Content_Entry{{id_of(.Gem), 4}}), "items")
	testing.expect_value(t, boss.overrides, gamedb.Override_Packages{combat = id_of(.Lists), spectator = id_of(.Lists)})
	testing.expect_value(t, boss.display_name, id_of(.Note))
	expect_hours(t, aliases[1].conditions, 7, 8)
	testing.expect(t, aliases[3].create_in && aliases[3].create_level == 2, "made in the container, at its level")
}

// The refs that fills search are the placed refs, so a mod that places an actor makes it one of them.
@(test)
test_records_quests_mark_the_refs_their_aliases_can_hold :: proc(t: ^testing.T) {
	fx := start_import(t, "alias_refs")
	defer finish_import(&fx)
	put_file(t, fx, "World.esm", world_plugin())
	run_import(t, fx, "World.esm")
	put_authored(t, fx, "den", fmt.tprintf(`{{"masters": ["world"], "records": [
		{{"verb": "patch", "kind": "actor_base", "id": "world/testboss", "flags": %d}},
		{{"verb": "define", "kind": "cell", "id": "den/den", "editor_id": "Den", "interior": true}},
		{{"verb": "define", "kind": "placement", "id": "den/boss", "editor_id": "DenBoss", "cell": "den/den", "base": "world/testboss", "ref_kind": "achr", "persistent": true}}]}}`, esm.ACBS_UNIQUE))
	records := open_import(t, fx, "world.esm")
	defer conv.close_records(&records)
	db: gamedb.DB
	defer gamedb.destroy(&db)
	gamedb.load_all_records(&db, records.state, records.forms, records.blobs_roots)

	boss, named := gamedb.form_by_editor_id(&db, "DenBoss")
	testing.expect(t, named && db.unique_refs[id_of(.Boss)] == boss, "a unique actor's ref")
	testing.expect(t, db.alias_targets[boss] && db.alias_targets[id_of(.Marker)], "a unique actor and a named ref")
	testing.expect(t, id_of(.Town) not_in db.alias_targets, "no location")
	testing.expect(t, slice.contains(db.persistent_refs, boss), "a persistent ref")
}

@(test)
test_records_dialogue_keeps_its_order_and_lines :: proc(t: ^testing.T) {
	fx := start_import(t, "dialogue")
	defer finish_import(&fx)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)

	expect_named(t, &db, .Topic, .Topic)
	testing.expect_value(t, db.branches[id_of(.Branch)], gamedb.Branch{id_of(.Quest), 1, gamedb.BRANCH_TOP_LEVEL, id_of(.Topic)})
	topic := db.topics[id_of(.Topic)]
	testing.expect_value(t, db.names[id_of(.Topic)], "About the boss")
	testing.expect(t, topic.priority == 70 && topic.branch == id_of(.Branch) && topic.quest == id_of(.Quest), "topic links")
	testing.expect(t, topic.do_all && topic.category == 3 && topic.subtype == 14 && string(topic.subtype_name[:]) == "HELO", "topic type")
	testing.expect_value(t, db.topics[id_of(.Next_Topic)].priority, 50)
	expect_forms(t, topic.infos, .First, .Second, .Third, .Fourth, .Fifth) // each chain in turn

	info := db.infos[id_of(.Second)]
	testing.expect_value(t, db.form_kinds[id_of(.Second)], gamedb.Form_Kind.TopicInfo)
	testing.expect(t, info.topic == id_of(.Topic) && info.previous == id_of(.First), "its place")
	testing.expect_value(t, info.flags, gamedb.INFO_GOODBYE | gamedb.INFO_SAY_ONCE)
	testing.expect(t, abs(info.reset_hours - 1) < 0.001 && info.favor_level == 2, "reset and favor")
	expect_forms(t, info.links, .Next_Topic, .Topic)
	testing.expect(t, info.speaker == id_of(.Boss) && info.walk_away == id_of(.Next_Topic) && info.prompt == "Tell me", "speaker, walk away and prompt")
	expect_hours(t, info.conditions, 1, 2)
	if testing.expect_value(t, len(info.responses), 2) {
		testing.expect_value(t, info.responses[0], gamedb.Response{5, 50, 1, id_of(.Sound), "One.", id_of(.Idle), id_of(.Marker)})
		testing.expect_value(t, info.responses[1], gamedb.Response{number = 2, text = "Two."})
	}
	testing.expect_value(t, db.infos[id_of(.First)].shared, id_of(.Second))

	VOICE :: gamedb.Form_ID(0xF01)
	db.voice_edids[VOICE] = fmt.aprint("malenord")
	testing.expect_value(t, gamedb.voice_path(&db, VOICE, id_of(.Second), 1), fmt.tprintf("sound\\voice\\world.esm\\malenord\\testquest_testtopic_%08x_1.fuz", u32(Form.Second)))
}

@(test)
test_records_scene_keeps_its_phases_and_actions :: proc(t: ^testing.T) {
	fx := start_import(t, "scenes")
	defer finish_import(&fx)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)

	expect_named(t, &db, .Scene, .Scene)
	s := db.scenes[id_of(.Scene)]
	testing.expect(t, s.quest == id_of(.Quest) && s.flags == gamedb.SCENE_REPEAT_WHILE_TRUE, "quest and flags")
	expect_hours(t, s.conditions, 4)
	if testing.expect_value(t, len(s.phases), 2) { // an empty phase is a phase
		expect_hours(t, s.phases[0].start, 1)
		expect_hours(t, s.phases[0].completion, 2, 3)
		testing.expect(t, len(s.phases[1].start) == 0 && len(s.phases[1].completion) == 0, "the second has no conditions")
	}
	testing.expect(t, slice.equal(s.actors, []gamedb.Scene_Actor{{3, gamedb.SCENE_ACTOR_OPTIONAL, gamedb.SCENE_DEATH_END}, {alias = 1}}), "actors")
	if testing.expect_value(t, len(s.actions), 3) {
		line, walk, wait := s.actions[0], s.actions[1], s.actions[2]
		testing.expect(t, line.kind == .Dialogue && line.alias == 3 && line.index == 1 && line.start == 0 && line.end == 1, "the line")
		testing.expect(t, line.topic == id_of(.Topic) && line.loop_min == 2.5 && line.loop_max == 10 && line.flags == gamedb.SCENE_ACTION_LOOPING, "it loops")
		testing.expect(t, walk.kind == .Package && walk.alias == 1 && walk.index == 2 && walk.start == 1, "the package")
		expect_forms(t, walk.packages, .Guard, .Template)
		testing.expect(t, wait.kind == .Timer && wait.index == 3 && wait.seconds == 4.5, "the timer")
	}
}

@(test)
test_records_story_nodes_keep_their_tree :: proc(t: ^testing.T) {
	fx := start_import(t, "story")
	defer finish_import(&fx)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)

	expect_forms(t, db.story_roots, .Kill, .Assault)
	kill, murder := db.story_nodes[id_of(.Kill)], db.story_nodes[id_of(.Murder)]
	testing.expect(t, kill.kind == .Event && string(kill.event[:]) == "KILL" && kill.flags == gamedb.STORY_RANDOM, "event node")
	expect_forms(t, kill.children, .Murder, .Theft, .Nested)
	testing.expect_value(t, db.story_nodes[id_of(.Nested)].kind, gamedb.Story_Node_Kind.Branch)
	testing.expect(t, murder.kind == .Quest && murder.flags == gamedb.STORY_NUM_QUESTS_TO_RUN && murder.max_concurrent == 3 && murder.quests_to_run == 2, "quest node")
	expect_hours(t, murder.conditions, 1)
	testing.expect(t, slice.equal(murder.quests, []gamedb.Story_Quest{{id_of(.Quest), 24}, {id_of(.Other_Quest), 0}}), "its quests in order")
}

@(test)
test_records_package_keeps_its_inputs_and_tree :: proc(t: ^testing.T) {
	fx := start_import(t, "packages")
	defer finish_import(&fx)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)

	expect_named(t, &db, .Guard, .Package)
	p := db.packages[id_of(.Guard)]
	testing.expect(t, p.flags == gamedb.PACK_PREFERRED_SPEED && p.type == 18 && p.interrupt == .Combat && p.speed == .FastWalk && p.interrupt_flags == 9, "head")
	testing.expect_value(t, p.schedule, gamedb.Package_Schedule{-1, 2, 0, 22, 30, 480})
	testing.expect(t, p.idle.flags == 6 && p.idle.timer == 7.5, "idles")
	expect_forms(t, p.idle.idles, .Idle)
	testing.expect(t, p.combat_style == id_of(.Style) && p.owner_quest == id_of(.Quest) && p.template == id_of(.Template), "links")
	expect_hours(t, p.conditions, 2, 3)

	input :: proc(db: ^gamedb.DB, index: u8) -> gamedb.Package_Value {
		in_, _ := gamedb.package_input(db, id_of(.Guard), index)
		return in_.value
	}
	testing.expect_value(t, input(&db, 2), i32(12)) // its own, in place of the template's -6
	testing.expect_value(t, input(&db, 0), true)
	for want, i in ([]gamedb.Package_Input {
			{0, .Bool, true},
			{2, .Int, i32(-6)},
			{4, .Float, f32(1.25)},
			{6, .ObjectList, f32(350)},
			{8, .Location, gamedb.Package_Location{.NearRef, id_of(.Marker), 0, 512}},
			{10, .Location, gamedb.Package_Location{.AliasRef, 0, 3, 64}},
			{12, .SingleRef, gamedb.Package_Target{.SpecificRef, id_of(.Marker), 0, 0}},
			{14, .TargetSelector, gamedb.Package_Target{.ObjectType, 0, 11, 5}},
			{16, .Topic, gamedb.Package_Topic{topic = id_of(.Topic)}},
			{18, .Topic, gamedb.Package_Topic{subtype = {'H', 'E', 'L', 'O'}}},
			{20, .Unknown, nil},
		}) {
		inputs := db.packages[id_of(.Template)].inputs
		if i < len(inputs) {testing.expect_value(t, inputs[i], want)} else {testing.expectf(t, false, "no input %v", want)}
	}

	tree := gamedb.package_tree(&db, id_of(.Guard)) // the template's
	if !testing.expect_value(t, len(tree), 4) {return}
	testing.expect(t, tree[0].branch == .Sequence && tree[0].end == 4 && tree[0].flags == gamedb.PACK_BRANCH_REPEAT, "root")
	testing.expect(t, tree[1].branch == .Procedure && tree[1].procedure == "Travel" && tree[1].end == 2 && tree[1].success_completes, "travel")
	testing.expect(t, slice.equal(tree[1].inputs, []u8{8, 0xFF}), "travel's inputs")
	testing.expect(t, tree[2].branch == .Stacked && tree[2].end == 4 && tree[3].procedure == "Wait" && tree[3].end == 4, "a branch in a branch")
	expect_hours(t, tree[3].conditions, 1)
	testing.expect_value(t, tree[3].override, gamedb.Package_Flag_Override{16, 32, 3, 5, .Run})
	testing.expect(t, tree[1].override == nil, "only one node overrides flags")
}

@(test)
test_records_message_keeps_its_text_and_buttons :: proc(t: ^testing.T) {
	fx := start_import(t, "messages")
	defer finish_import(&fx)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)

	expect_named(t, &db, .Box, .Message)
	box, note := db.messages[id_of(.Box)], db.messages[id_of(.Note)]
	testing.expect(t, box.title == "Choose" && box.body == "Which one?" && box.quest == id_of(.Quest), "box text")
	testing.expect(t, box.message_box && !box.auto_display && box.display_time == 0, "a box")
	testing.expectf(t, slice.equal(box.buttons, []string{"Yes", "No"}), "Show returns a button's place: %v", box.buttons)
	testing.expect(t, note.title == "" && note.body == "Take care" && !note.message_box && note.auto_display && note.display_time == 4 && len(note.buttons) == 0, "a note")
}

@(private = "file")
RED :: `{"masters": ["world"], "records": [
	{"verb": "define", "kind": "quest_stage", "id": "red/stage", "quest": "world/testquest", "stage_index": 15, "log": "Red's stage",
		"items": [{"flags": 1, "conditions": {"groups": [{"items": [{"pred": "GetGlobalValue", "param1": "world/testhour", "value": 9}]}]}}]},
	{"verb": "define", "kind": "quest_alias", "id": "red/alias", "quest": "world/testquest", "after": "world/testquest/9", "alias_id": 100, "fill": "unique_actor", "target": "world/testboss"},
	{"verb": "define", "kind": "dialogue_info", "id": "red/line", "dialogue_topic": "world/testtopic", "after": "world/000813", "responses": [{"number": 1, "text": "Red."}]},
	{"verb": "define", "kind": "story_node_quest", "id": "red/murder", "story_node": "world/testmurder", "after": "world/testmurder/1", "quest": "red/quest"},
	{"verb": "patch", "kind": "message", "id": "world/testbox", "description": "Which one, red?"},
	{"verb": "patch", "kind": "ai_package", "id": "world/testguard", "schedule": {"hour": 6, "duration": 60}},
	{"verb": "define", "kind": "quest", "id": "red/quest", "editor_id": "RedQuest", "name": "Red Quest", "start_game_enabled": true, "priority": 90},
	{"verb": "define", "kind": "dialogue_topic", "id": "red/topic", "editor_id": "RedTopic", "name": "Red?", "quest": "red/quest"},
	{"verb": "define", "kind": "dialogue_info", "id": "red/topic_line", "dialogue_topic": "red/topic", "responses": [{"text": "Yes, red."}], "links": ["world/testtopic"]},
	{"verb": "define", "kind": "scene", "id": "red/scene", "quest": "red/quest", "phases": [{}], "actors": [{"alias": 0}],
		"actions": [{"action_kind": "dialogue", "alias": 0, "topic": "red/topic"}, {"action_kind": "package", "alias": 0, "packages": ["red/package"]}]},
	{"verb": "define", "kind": "ai_package", "id": "red/package", "quest": "red/quest", "inputs": [{"index": 1, "input_kind": "location", "loc_form": "world/testmarker", "loc_radius": 100}],
		"tree": [{"branch": "procedure", "procedure": "Travel", "end": 1, "inputs": [1]}]}
]}`

@(private = "file")
BLUE :: `{"masters": ["world"], "records": [
	{"verb": "define", "kind": "quest_stage", "id": "blue/stage", "quest": "world/testquest", "stage_index": 25, "log": "Blue's stage"},
	{"verb": "define", "kind": "quest_stage", "id": "blue/more", "quest": "world/testquest", "stage_index": 20, "flags": 4, "items": [{"flags": 1}]},
	{"verb": "define", "kind": "quest_alias", "id": "blue/alias", "quest": "world/testquest", "after": "world/testquest/9", "alias_id": 200, "name": "Blue"},
	{"verb": "define", "kind": "dialogue_info", "id": "blue/line", "dialogue_topic": "world/testtopic", "after": "world/000813", "responses": [{"number": 1, "text": "Blue."}]},
	{"verb": "define", "kind": "story_node_quest", "id": "blue/murder", "story_node": "world/testmurder", "after": "world/testmurder/1", "quest": "world/testother_quest", "reset_hours": 48},
	{"verb": "patch", "kind": "message", "id": "world/testbox", "buttons": ["Blue", "Yes", "No"]}
]}`

@(test)
test_records_mods_add_to_one_story_side_by_side :: proc(t: ^testing.T) {
	fx := start_import(t, "narrative_layers")
	defer finish_import(&fx)
	put_authored(t, fx, "blue", BLUE)
	put_authored(t, fx, "red", RED)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)
	authored :: proc(kind, id: string) -> gamedb.Form_ID {return formid.lua_form(kind, id)}
	red_quest := authored("quest", "red/quest")

	q := db.quest_baseline[id_of(.Quest)]
	testing.expect(t, q.stage_log[10] == "It starts" && q.stage_log[15] == "Red's stage" && q.stage_log[25] == "Blue's stage", "stages of the plugin and both mods")
	if testing.expect_value(t, len(q.stages[15].items), 1) {expect_hours(t, q.stages[15].items[0].conditions, 9)}
	testing.expect_value(t, len(q.stages[20].items), 2) // a mod's stage with an index that is there adds its items
	ids := make([dynamic]u32, context.temp_allocator)
	for a in q.aliases {append(&ids, a.id)}
	testing.expectf(t, len(ids) == 10 && slice.equal(ids[:8], []u32{3, 1, 2, 4, 5, 6, 8, 9}), "the mods' aliases come after the plugin's: %v", ids)
	red_alias, has_red := gamedb.quest_alias(&db, id_of(.Quest), 100)
	testing.expect(t, has_red && red_alias.fill == .Unique_Actor && red_alias.target == id_of(.Boss) && red_alias.alias == -1, "red's alias")
	blue_alias, has_blue := gamedb.quest_alias(&db, id_of(.Quest), 200)
	testing.expect(t, has_blue && blue_alias.name == "Blue" && blue_alias.fill == .None, "blue's alias")

	lines := db.topics[id_of(.Topic)].infos
	testing.expect_value(t, len(lines), 7)
	place :: proc(lines: []gamedb.Form_ID, form: gamedb.Form_ID) -> int {
		at, _ := slice.linear_search(lines, form)
		return at
	}
	for id in ([]string{"red/line", "blue/line"}) {
		at := place(lines, authored("dialogue_info", id))
		testing.expectf(t, place(lines, id_of(.Second)) < at && at < place(lines, id_of(.Fourth)), "%s is in the middle: %x", id, lines)
		testing.expect_value(t, db.infos[authored("dialogue_info", id)].previous, id_of(.Second))
	}
	for pair in ([][2]Form{{.First, .Second}, {.Second, .Third}, {.Third, .Fourth}, {.Fourth, .Fifth}}) {
		testing.expectf(t, place(lines, id_of(pair[0])) < place(lines, id_of(pair[1])), "%v stays above %v", pair[0], pair[1])
	}

	quests := db.story_nodes[id_of(.Murder)].quests
	testing.expect_value(t, len(quests), 4)
	testing.expect(t, slice.contains(quests, gamedb.Story_Quest{red_quest, 0}) && slice.contains(quests, gamedb.Story_Quest{id_of(.Other_Quest), 48}), "quests of both mods")

	box := db.messages[id_of(.Box)]
	testing.expect(t, box.body == "Which one, red?" && len(box.buttons) == 3 && box.title == "Choose", "each mod changes its own part of a message")
	guard := db.packages[id_of(.Guard)]
	testing.expect_value(t, guard.schedule, gamedb.Package_Schedule{-1, -1, -1, 6, -1, 60})
	testing.expect(t, guard.template == id_of(.Template) && len(guard.inputs) == 1, "the rest of the package stays")
}

@(test)
test_records_a_mod_can_bring_its_own_story :: proc(t: ^testing.T) {
	fx := start_import(t, "narrative_authored")
	defer finish_import(&fx)
	put_authored(t, fx, "red", RED)
	db := load_world(t, fx)
	defer gamedb.destroy(&db)

	quest, topic, line := formid.lua_form("quest", "red/quest"), formid.lua_form("dialogue_topic", "red/topic"), formid.lua_form("dialogue_info", "red/topic_line")
	scene, pack := formid.lua_form("scene", "red/scene"), formid.lua_form("ai_package", "red/package")
	found, named := gamedb.form_by_editor_id(&db, "redquest")
	testing.expect(t, named && found == quest && db.names[quest] == "Red Quest", "an authored editor id names its form")
	testing.expect(t, db.quest_baseline[quest].start_game_enabled && db.quest_baseline[quest].priority == 90, "quest")
	testing.expect(t, db.topics[topic].quest == quest && db.topics[topic].priority == 50 && slice.equal(db.topics[topic].infos, []gamedb.Form_ID{line}), "topic")
	testing.expect(t, db.infos[line].topic == topic && len(db.infos[line].responses) == 1 && db.infos[line].responses[0].text == "Yes, red.", "line")
	expect_forms(t, db.infos[line].links, .Topic)
	s := db.scenes[scene]
	if testing.expect(t, s.quest == quest && len(s.phases) == 1 && len(s.actors) == 1 && len(s.actions) == 2, "scene") {
		testing.expect(t, s.actions[0].topic == topic && slice.equal(s.actions[1].packages, []gamedb.Form_ID{pack}), "the scene uses the mod's own records")
	}
	p := db.packages[pack]
	testing.expect(t, p.owner_quest == quest && p.schedule.hour == -1, "a package with no schedule runs at any time")
	testing.expect(t, len(p.inputs) == 1 && p.inputs[0].value == gamedb.Package_Location{form = id_of(.Marker), radius = 100}, "package input")
	testing.expect(t, len(p.tree) == 1 && p.tree[0].procedure == "Travel", "package tree")
	Classed :: struct {form: gamedb.Form_ID, kind: gamedb.Form_Kind}
	for want in ([]Classed{{quest, .Quest}, {topic, .Topic}, {line, .TopicInfo}, {scene, .Scene}, {pack, .Package}}) {
		testing.expect_value(t, db.form_kinds[want.form], want.kind)
	}
}

// A DB that a plugin walk filled takes the records in place of what it had, and frees all of it.
@(test)
test_records_replace_the_plugins_story_and_leak_nothing :: proc(t: ^testing.T) {
	fx := start_import(t, "narrative_replace")
	defer finish_import(&fx)
	world := world_plugin()
	put_file(t, fx, "World.esm", world)
	put_authored(t, fx, "red", RED)
	put_authored(t, fx, "blue", BLUE)
	run_import(t, fx, "World.esm")

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		db := gamedb.build(world)
		defer gamedb.destroy(&db)
		STALE :: gamedb.Form_ID(0xF01)
		db.scenes[STALE] = {actors = make([]gamedb.Scene_Actor, 1)}
		db.messages[STALE] = {body = fmt.aprint("old")}
		records := open_import(t, fx, "world.esm")
		defer conv.close_records(&records)
		for _ in 0 ..< 2 {gamedb.load_all_records(&db, records.state, records.forms, records.blobs_roots)}

		testing.expect(t, STALE not_in db.scenes && STALE not_in db.messages, "a form with no record goes")
		testing.expect_value(t, len(db.topics[id_of(.Topic)].infos), 7)
		expect_forms(t, db.story_roots, .Kill, .Assault)
		testing.expect(t, id_of(.Boss) in db.actors, "the actors load too")
	}
	for _, leak in track.allocation_map {testing.expectf(t, false, "%v leaks %d bytes", leak.location, leak.size)}
	testing.expect_value(t, len(track.bad_free_array), 0)
}
