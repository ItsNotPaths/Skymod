package gamedb

// Dialogue records (xEdit): topics (DIAL), the branches that start player topic trees (DLBR), and
// the responses (INFO) a topic offers, each with its conditions and the lines an actor says. A
// topic's INFOs are tried top to bottom; their order is the previous-INFO (PNAM) chain.

import "base:runtime"
import "core:fmt"
import "core:slice"
import "core:strings"
import "../formats/esm"

Topic :: struct {
	priority:     f32, // PNAM
	branch:       Form_ID, // BNAM
	quest:        Form_ID, // QNAM
	category:     u8, // DATA: 0 player, 1 favor, 2 scene, 3 combat, 4 favors, 5 detection, 6 service, 7 misc
	subtype:      u16, // DATA: 0 custom, 14 scene... (SNAM names it: "HELO", "CUST")
	subtype_name: [4]u8,
	do_all:       bool, // DATA: Do All Before Repeating
	infos:        []Form_ID, // in PNAM order, built once every plugin is read (owned)
}

// Branch flags (DNAM).
BRANCH_TOP_LEVEL :: 0x1
BRANCH_BLOCKING :: 0x2
BRANCH_EXCLUSIVE :: 0x4

Branch :: struct {
	quest:    Form_ID,
	category: u32, // TNAM: 0 player, 1 favor
	flags:    u32,
	start:    Form_ID, // SNAM: the starting topic
}

// Info flags (ENAM).
INFO_GOODBYE :: 0x0001
INFO_RANDOM :: 0x0002
INFO_SAY_ONCE :: 0x0004
INFO_REQUIRES_PLAYER_ACTIVATION :: 0x0008
INFO_REFUSAL :: 0x0010
INFO_RANDOM_END :: 0x0020
INFO_INVISIBLE_CONTINUE :: 0x0040
INFO_WALK_AWAY :: 0x0080
INFO_WALK_AWAY_INVISIBLE :: 0x0100
INFO_FORCE_SUBTITLE :: 0x0200

Info :: struct {
	topic:       Form_ID,
	previous:    Form_ID, // PNAM: the INFO above it in its topic
	flags:       u16,
	reset_hours: f32, // ENAM: stored as hours × 2730.625 (xEdit)
	favor_level: u8, // CNAM
	links:       []Form_ID, // TCLT: the topics it opens next (owned)
	shared:      Form_ID, // DNAM: an INFO whose responses it says
	responses:   []Response, // owned
	conditions:  []Condition, // owned
	prompt:      string, // RNAM: the player's line, in place of the topic's text (owned)
	speaker:     Form_ID, // ANAM
	walk_away:   Form_ID, // TWAT
}

Response :: struct {
	emotion:       u32, // TRDT
	emotion_value: u32,
	number:        u8,
	sound:         Form_ID,
	text:          string, // NAM1 (owned)
	speaker_idle:  Form_ID, // SNAM
	listener_idle: Form_ID, // LNAM
}

// voice_path is the voice file of one response, said in voice type `voice`:
// sound\voice\<plugin>\<voice type>\<quest>_<topic>_<info>_<response>.fuz. When the quest and
// topic editor ids together pass 25 characters, the quest's is cut to 10 and the topic's to what
// is left of 25. "" when a part is unknown.
// (hole voice-stale-names :tags (dialogue audio) :sev polish) 117 of the 74,704 SE voice files whose info exists do not match this name: their quest or topic part (mq305, mq00) is not the one the data holds now (mq304). Unsourced whether Skyrim finds them.
voice_path :: proc(db: ^DB, voice: Form_ID, info: Form_ID, number: u8) -> string {
	id := info
	topic := db.infos[id].topic
	quest, vt := db.voice_edids[db.topics[topic].quest], db.voice_edids[voice]
	name := db.voice_edids[topic]
	if vt == "" {return ""}
	if len(quest) + len(name) > 25 {
		quest = quest[:min(len(quest), 10)]
		name = name[:min(len(name), 25 - len(quest))]
	}
	plugin := ""
	for p, slot in db.plugin_slots {
		if slot == u32(id >> 32) {plugin = p}
	}
	if plugin == "" {return ""}
	return fmt.tprintf("sound\\voice\\%s\\%s\\%s_%s_%08x_%d.fuz", plugin, vt, quest, name, u32(id), number)
}

@(private)
index_voice_edid :: proc(db: ^DB, form: Form_ID, fl: []esm.Field) {
	if edid := esm.editor_id(fl); edid != "" {put(db, &db.voice_edids, form, strings.to_lower(edid, db.allocator))}
}

@(private)
index_topic :: proc(db: ^DB, rec: esm.Record, fm: ^esm.Form_Map) {
	fl, backing, ok := esm.fields(rec)
	if !ok {return}
	defer delete(fl)
	defer if backing != nil {delete(backing)}
	index_name(db, rec.form_id, fl) // FULL: the topic's text
	index_voice_edid(db, rec.form_id, fl)
	t := Topic{priority = 50}
	for f in fl {
		switch f.type {
		case "PNAM":
			t.priority, _ = esm.field_f32(f)
		case "BNAM":
			if v, vok := esm.field_u32(f); vok {t.branch = esm.remap_form(fm, v)}
		case "QNAM":
			if v, vok := esm.field_u32(f); vok {t.quest = esm.remap_form(fm, v)}
		case "DATA":
			if len(f.data) >= 4 {
				t.do_all = f.data[0] != 0
				t.category = f.data[1]
				t.subtype = u16(f.data[2]) | u16(f.data[3]) << 8
			}
		case "SNAM":
			if len(f.data) >= 4 {copy(t.subtype_name[:], f.data[:4])}
		}
	}
	put(db, &db.topics, rec.form_id, t)
}

@(private)
index_branch :: proc(db: ^DB, rec: esm.Record, fm: ^esm.Form_Map) {
	fl, backing, ok := esm.fields(rec)
	if !ok {return}
	defer delete(fl)
	defer if backing != nil {delete(backing)}
	b: Branch
	for f in fl {
		v, vok := esm.field_u32(f)
		if !vok {continue}
		switch f.type {
		case "QNAM":
			b.quest = esm.remap_form(fm, v)
		case "TNAM":
			b.category = v
		case "DNAM":
			b.flags = v
		case "SNAM":
			b.start = esm.remap_form(fm, v)
		}
	}
	db.branches[rec.form_id] = b
}

@(private)
index_info :: proc(db: ^DB, rec: esm.Record, topic: Form_ID, fm: ^esm.Form_Map) {
	fl, backing, ok := esm.fields(rec)
	if !ok {return}
	defer delete(fl)
	defer if backing != nil {delete(backing)}
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	raw := esm.dialogue_info(fl, fm, context.temp_allocator)
	info := Info {
		topic       = topic,
		previous    = raw.previous,
		flags       = raw.flags,
		reset_hours = raw.reset_hours,
		favor_level = raw.favor_level,
		links       = slice.clone(raw.links, db.allocator),
		shared      = raw.shared,
		responses   = make([]Response, len(raw.responses), db.allocator),
		conditions  = index_conditions(db, raw.conditions, fm),
		prompt      = strings.clone(resolve_lstring(db, raw.prompt, db.cur_strings), db.allocator),
		speaker     = raw.speaker,
		walk_away   = raw.walk_away,
	}
	for r, i in raw.responses {
		info.responses[i] = {
			emotion       = r.emotion,
			emotion_value = r.emotion_value,
			number        = r.number,
			sound         = r.sound,
			text          = strings.clone(resolve_lstring(db, r.text, db.cur_ilstrings), db.allocator),
			speaker_idle  = r.speaker_idle,
			listener_idle = r.listener_idle,
		}
	}
	put(db, &db.infos, rec.form_id, info)
}

// order_topic_infos gives each topic its INFOs in PNAM order. Runs once every plugin is read.
@(private)
order_topic_infos :: proc(db: ^DB) {
	previous := make(map[Form_ID]Form_ID, len(db.infos), context.temp_allocator)
	by_topic := make(map[Form_ID][dynamic]Form_ID, len(db.topics), context.temp_allocator)
	for form, info in db.infos {
		previous[form] = info.previous
		if info.topic not_in by_topic {by_topic[info.topic] = make([dynamic]Form_ID, context.temp_allocator)}
		append(&by_topic[info.topic], form)
	}
	for topic, &kids in by_topic {
		slice.sort(kids[:])
		if t, ok := &db.topics[topic]; ok {t.infos = chain_order(kids[:], previous, db.allocator)}
	}
}

topic_of :: proc(db: ^DB, topic: Form_ID) -> (Topic, bool) {
	return db.topics[topic]
}

info_of :: proc(db: ^DB, info: Form_ID) -> (Info, bool) {
	return db.infos[info]
}

branch_of :: proc(db: ^DB, branch: Form_ID) -> (Branch, bool) {
	return db.branches[branch]
}

@(private)
free_info :: proc(db: ^DB, info: Info) {
	delete(info.links, db.allocator)
	for r in info.responses {delete(r.text, db.allocator)}
	delete(info.responses, db.allocator)
	free_conditions(db, info.conditions)
	delete(info.prompt, db.allocator)
}

@(private)
free_topic :: proc(db: ^DB, t: Topic) {delete(t.infos, db.allocator)}
