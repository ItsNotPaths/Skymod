package esm

// Decoders of quests, dialogue lines, scenes, story manager nodes and AI packages (xEdit). Forms are
// remapped through `fm`. A text is its subrecord, because the string tables are the caller's. Conditions
// are their CTDA run, for `conditions`. Everything borrows the record's fields or is in `allocator`.

import "core:slice"

@(private = "file")
form_at :: proc(d: []u8, off: int, fm: ^Form_Map) -> Form_ID {return remap_form(fm, rd32(d, off))}

@(private = "file")
field_form :: proc(f: Field, fm: ^Form_Map) -> Form_ID {
	raw, _ := field_u32(f)
	return remap_form(fm, raw)
}

// --- QUST ---

Quest :: struct {
	start_game_enabled, run_once: bool, // DNAM
	priority:                     u8, // DNAM
	event:                        [4]u8, // ENAM
	conditions, event_conditions: []Field, // before NEXT, and after it
	stages:                       [dynamic]Quest_Stage,
	objectives:                   [dynamic]Quest_Objective,
}

Quest_Stage :: struct {
	index: u16, // INDX
	flags: u8,
	items: [dynamic]Quest_Stage_Item,
	logs:  [dynamic]Field, // CNAM: the last one with text is the journal's
}

Quest_Stage_Item :: struct {
	flags:      u8, // QSDT
	conditions: []Field,
}

Quest_Objective :: struct {
	index:   u16, // QOBJ
	text:    Field, // NNAM
	targets: [dynamic]Quest_Target,
}

Quest_Target :: struct {
	alias:      i32, // QSTA
	flags:      u8,
	conditions: []Field,
}

// quest_info decodes all but the aliases (quest_aliases). A subrecord belongs to the last INDX or QOBJ before it;
// an index that comes twice is one stage or objective.
quest_info :: proc(fields: []Field, allocator := context.allocator) -> (q: Quest) {
	q.stages = make([dynamic]Quest_Stage, allocator)
	q.objectives = make([dynamic]Quest_Objective, allocator)
	past_next := false
	stage_at, objective_at := -1, -1
	for f, i in fields {
		d := f.data
		stage := &q.stages[stage_at] if stage_at >= 0 else nil
		objective := &q.objectives[objective_at] if objective_at >= 0 else nil
		switch f.type {
		case "DNAM":
			if len(d) >= 2 {q.start_game_enabled, q.run_once = d[0] & 0x01 != 0, d[1] & 0x01 != 0}
			if len(d) >= 3 {q.priority = d[2]}
		case "ENAM":
			if len(d) >= 4 {copy(q.event[:], d[:4])}
		case "CTDA":
			if !past_next && stage == nil && q.conditions == nil {q.conditions = condition_run(fields, i)}
		case "NEXT":
			past_next = true
			q.event_conditions = condition_run(fields, i + 1)
		case "INDX":
			if len(d) < 2 {continue}
			stage_at = 0
			for stage_at < len(q.stages) && q.stages[stage_at].index != rd16(d, 0) {stage_at += 1}
			if stage_at == len(q.stages) {
				append(&q.stages, Quest_Stage{index = rd16(d, 0), items = make([dynamic]Quest_Stage_Item, allocator), logs = make([dynamic]Field, allocator)})
			}
			if len(d) >= 3 {q.stages[stage_at].flags = d[2]}
		case "QSDT":
			if stage != nil && len(d) >= 1 {append(&stage.items, Quest_Stage_Item{d[0], condition_run(fields, i + 1)})}
		case "CNAM":
			if stage != nil {append(&stage.logs, f)}
		case "QOBJ":
			if len(d) < 2 {continue}
			objective_at = 0
			for objective_at < len(q.objectives) && q.objectives[objective_at].index != rd16(d, 0) {objective_at += 1}
			if objective_at == len(q.objectives) {
				append(&q.objectives, Quest_Objective{index = rd16(d, 0), targets = make([dynamic]Quest_Target, allocator)})
			}
		case "NNAM":
			if objective != nil {objective.text = f}
		case "QSTA":
			if objective != nil && len(d) >= 5 {append(&objective.targets, Quest_Target{i32(rd32(d, 0)), d[4], condition_run(fields, i + 1)})}
		}
	}
	return
}

// --- INFO ---

Info :: struct {
	previous:    Form_ID, // PNAM: the INFO above it in its topic
	flags:       u16,
	reset_hours: f32, // ENAM: stored as hours * 2730.625
	favor_level: u8, // CNAM
	links:       []Form_ID, // TCLT: the topics it opens next
	shared:      Form_ID, // DNAM: an INFO whose responses it says
	speaker:     Form_ID, // ANAM
	walk_away:   Form_ID, // TWAT
	prompt:      Field, // RNAM
	responses:   []Response,
	conditions:  []Field,
}

Response :: struct {
	emotion, emotion_value: u32, // TRDT
	number:                 u8,
	sound:                  Form_ID,
	text:                   Field, // NAM1
	speaker_idle:           Form_ID, // SNAM
	listener_idle:          Form_ID, // LNAM
}

dialogue_info :: proc(fields: []Field, fm: ^Form_Map, allocator := context.allocator) -> (info: Info) {
	links := make([dynamic]Form_ID, allocator)
	responses := make([dynamic]Response, allocator)
	for f, i in fields {
		d := f.data
		response := &responses[len(responses) - 1] if len(responses) > 0 else nil
		switch f.type {
		case "ENAM":
			if len(d) >= 4 {info.flags, info.reset_hours = rd16(d, 0), f32(rd16(d, 2)) / 2730.625}
		case "PNAM":
			info.previous = field_form(f, fm)
		case "CNAM":
			if len(d) >= 1 {info.favor_level = d[0]}
		case "TCLT":
			append(&links, field_form(f, fm))
		case "DNAM":
			info.shared = field_form(f, fm)
		case "TRDT":
			r: Response
			if len(d) >= 20 {r = {emotion = rd32(d, 0), emotion_value = rd32(d, 4), number = d[12], sound = form_at(d, 16, fm)}}
			append(&responses, r)
		case "NAM1":
			if response != nil {response.text = f}
		case "SNAM":
			if response != nil {response.speaker_idle = field_form(f, fm)}
		case "LNAM":
			if response != nil {response.listener_idle = field_form(f, fm)}
		case "CTDA":
			if info.conditions == nil {info.conditions = condition_run(fields, i)}
		case "RNAM":
			info.prompt = f
		case "ANAM":
			info.speaker = field_form(f, fm)
		case "TWAT":
			info.walk_away = field_form(f, fm)
		}
	}
	info.links, info.responses = links[:], responses[:]
	return
}

// --- SCEN ---

Scene :: struct {
	quest:      Form_ID, // PNAM
	flags:      u32, // FNAM
	phases:     []Scene_Phase,
	actors:     []Scene_Actor,
	actions:    []Scene_Action,
	conditions: []Field, // the repeat conditions
}

Scene_Phase :: struct {
	start, completion: []Field,
}

Scene_Actor :: struct {
	alias:    i32, // ALID: the quest alias that plays it
	flags:    u32, // LNAM
	behavior: u32, // DNAM
}

Scene_Action_Kind :: enum u16 {
	Dialogue,
	Package,
	Timer,
}

@(rodata)
SCENE_ACTION_KIND_NAMES := [Scene_Action_Kind]string {
	.Dialogue = "dialogue",
	.Package  = "package",
	.Timer    = "timer",
}

Scene_Action :: struct {
	kind:               Scene_Action_Kind,
	alias:              i32,
	index:              u32, // INAM: IsActionComplete and IsSceneActionComplete name it
	flags:              u32,
	start, end:         u32, // phases, from 0
	topic:              Form_ID, // Dialogue: its info stack
	loop_min, loop_max: f32, // Dialogue: seconds between looping lines
	packages:           []Form_ID, // Package
	seconds:            f32, // Timer
}

// scene_info: an HNAM opens a phase and the next closes it, an ANAM does so for an action. NEXT in a
// phase is where its completion conditions start.
scene_info :: proc(fields: []Field, fm: ^Form_Map, allocator := context.allocator) -> (s: Scene) {
	phases := make([dynamic]Scene_Phase, allocator)
	actors := make([dynamic]Scene_Actor, allocator)
	actions := make([dynamic]Scene_Action, allocator)
	packages := make([dynamic]Form_ID, allocator)
	in_phase, in_action, completing, have_start := false, false, false, false
	for f, i in fields {
		n, _ := field_u32(f)
		action := &actions[len(actions) - 1] if in_action else nil
		actor := &actors[len(actors) - 1] if !in_action && len(actors) > 0 else nil
		switch f.type {
		case "FNAM":
			if in_action {action.flags = n} else {s.flags = n}
		case "HNAM":
			in_phase, completing = !in_phase, false
			if in_phase {append(&phases, Scene_Phase{})}
		case "NEXT":
			completing = in_phase
		case "CTDA":
			if i > 0 && len(condition_run(fields, i - 1)) > 0 {continue} // inside a run already read
			run := condition_run(fields, i)
			switch {
			case completing: phases[len(phases) - 1].completion = run
			case in_phase:   phases[len(phases) - 1].start = run
			case:            s.conditions = run
			}
		case "ALID":
			if in_action {action.alias = i32(n)} else {append(&actors, Scene_Actor{alias = i32(n)})}
		case "LNAM":
			if actor != nil {actor.flags = n}
		case "DNAM":
			if actor != nil {actor.behavior = n}
		case "ANAM":
			if in_action {
				action.packages = slice.clone(packages[:], allocator)
				clear(&packages)
			} else {
				append(&actions, Scene_Action{kind = Scene_Action_Kind(rd16(f.data, 0) if len(f.data) >= 2 else 0)})
				have_start = false
			}
			in_action = !in_action
		case "INAM":
			if in_action {action.index = n}
		case "SNAM": // the start phase, then a timer's seconds
			switch {
			case !in_action:
			case !have_start: action.start, have_start = n, true
			case:             action.seconds, _ = field_f32(f)
			}
		case "ENAM":
			if in_action {action.end = n}
		case "DATA":
			if in_action {action.topic = remap_form(fm, n)}
		case "DMAX":
			if in_action {action.loop_max, _ = field_f32(f)}
		case "DMIN":
			if in_action {action.loop_min, _ = field_f32(f)}
		case "PNAM":
			if in_action {append(&packages, remap_form(fm, n))} else {s.quest = remap_form(fm, n)}
		}
	}
	delete(packages)
	s.phases, s.actors, s.actions = phases[:], actors[:], actions[:]
	return
}

// --- SMBN, SMQN, SMEN ---

Story_Node_Kind :: enum u8 {
	Branch,
	Quest,
	Event,
}

@(rodata)
STORY_NODE_KIND_NAMES := [Story_Node_Kind]string {
	.Branch = "branch",
	.Quest  = "quest",
	.Event  = "event",
}

Story_Node :: struct {
	kind:           Story_Node_Kind,
	parent:         Form_ID, // PNAM
	previous:       Form_ID, // SNAM: the sibling before this one
	flags:          u32, // DNAM
	max_concurrent: u32, // XNAM
	event:          [4]u8, // ENAM
	quests_to_run:  u32, // MNAM
	quests:         []Story_Quest,
	conditions:     []Field,
}

// Story_Quest is one quest a quest node can start, and how long before it may start again.
Story_Quest :: struct {
	quest:       Form_ID,
	reset_hours: f32, // RNAM / 24; 0 = no wait
}

story_node_info :: proc(type: string, fields: []Field, fm: ^Form_Map, allocator := context.allocator) -> (n: Story_Node) {
	switch type {
	case "SMQN": n.kind = .Quest
	case "SMEN": n.kind = .Event
	}
	quests := make([dynamic]Story_Quest, allocator)
	for f, i in fields {
		switch f.type {
		case "PNAM": n.parent = field_form(f, fm)
		case "SNAM": n.previous = field_form(f, fm)
		case "DNAM": n.flags, _ = field_u32(f)
		case "XNAM": n.max_concurrent, _ = field_u32(f)
		case "MNAM": n.quests_to_run, _ = field_u32(f)
		case "ENAM":
			if len(f.data) >= 4 {copy(n.event[:], f.data[:4])}
		case "CTDA":
			if n.conditions == nil {n.conditions = condition_run(fields, i)}
		case "NNAM":
			if len(f.data) >= 4 {append(&quests, Story_Quest{quest = field_form(f, fm)})}
		case "RNAM":
			// Stored in hours * 24 (xEdit scales it by 1/24): vanilla's common 576 is a day.
			if raw, ok := field_f32(f); ok && len(quests) > 0 {quests[len(quests) - 1].reset_hours = raw / 24}
		}
	}
	n.quests = quests[:]
	return
}

// --- PACK ---

Package :: struct {
	flags:           u32, // PKDT general flags
	type:            u8, // 18, or 19 for a template
	interrupt:       Package_Interrupt,
	speed:           Package_Speed,
	interrupt_flags: u16,
	schedule:        Package_Schedule,
	idle:            Package_Idles,
	combat_style:    Form_ID, // CNAM
	owner_quest:     Form_ID, // QNAM
	template:        Form_ID, // PKCU
	inputs:          []Package_Input,
	tree:            []Package_Node,
	conditions:      []Field,
}

Package_Interrupt :: enum u8 {
	None,
	Spectator,
	ObserveDead,
	GuardWarn,
	Combat,
}

@(rodata)
PACKAGE_INTERRUPT_NAMES := [Package_Interrupt]string {
	.None        = "none",
	.Spectator   = "spectator",
	.ObserveDead = "observe_dead",
	.GuardWarn   = "guard_warn",
	.Combat      = "combat",
}

Package_Speed :: enum u8 {
	Walk,
	Jog,
	Run,
	FastWalk,
}

@(rodata)
PACKAGE_SPEED_NAMES := [Package_Speed]string {
	.Walk     = "walk",
	.Jog      = "jog",
	.Run      = "run",
	.FastWalk = "fast_walk",
}

// Package_Schedule is PSDT; -1 is any. Month and date are never set in vanilla.
Package_Schedule :: struct {
	month, day_of_week, date, hour, minute: i8,
	duration:                               u32, // minutes
}

Package_Idles :: struct {
	flags: u8, // IDLF
	timer: f32, // IDLT
	idles: []Form_ID, // IDLA
}

Package_Input_Kind :: enum u8 {
	Unknown,
	Bool,
	Int,
	Float,
	ObjectList,
	Location,
	SingleRef,
	TargetSelector,
	Topic,
}

@(rodata)
PACKAGE_INPUT_KIND_NAMES := [Package_Input_Kind]string {
	.Unknown        = "unknown",
	.Bool           = "bool",
	.Int            = "int",
	.Float          = "float",
	.ObjectList     = "object_list",
	.Location       = "location",
	.SingleRef      = "single_ref",
	.TargetSelector = "target_selector",
	.Topic          = "topic",
}

Package_Input :: struct {
	index: u8, // UNAM: the slot tree nodes (PKC2) and instances name
	kind:  Package_Input_Kind,
	value: Package_Value,
}

Package_Value :: union {
	bool,
	i32,
	f32, // Float and ObjectList
	Package_Location,
	Package_Target, // SingleRef and TargetSelector
	Package_Topic,
}

Package_Location_Kind :: enum i32 {
	NearRef,
	InCell,
	NearPackageStart,
	NearEditorLoc,
	ObjectID,
	ObjectType,
	NearLinkedRef,
	AtPackageLoc,
	AliasRef,
	AliasLoc,
	Unknown10,
	Unknown11,
	NearSelf,
}

// Package_Location is PLDT. `form` for NearRef, InCell, ObjectID, NearLinkedRef (a keyword);
// `value` for ObjectType and the alias kinds.
Package_Location :: struct {
	kind:   Package_Location_Kind,
	form:   Form_ID,
	value:  i32,
	radius: i32,
}

Package_Target_Kind :: enum i32 {
	SpecificRef,
	ObjectID,
	ObjectType,
	LinkedRef,
	RefAlias,
	Unknown5,
	Self,
}

// Package_Target is PTDA. `form` for SpecificRef, ObjectID, LinkedRef (a keyword); `value` for
// ObjectType and RefAlias.
Package_Target :: struct {
	kind:  Package_Target_Kind,
	form:  Form_ID,
	value: i32,
	count: i32, // count or distance
}

// Package_Topic is PDTO or TPIC: a topic, or a 4-char topic subtype.
Package_Topic :: struct {
	topic:   Form_ID,
	subtype: [4]u8,
}

Package_Branch :: enum u8 {
	Procedure,
	Sequence,
	Stacked,
	Simultaneous,
	Random,
}

@(rodata)
PACKAGE_BRANCH_NAMES := [Package_Branch]string {
	.Procedure    = "procedure",
	.Sequence     = "sequence",
	.Stacked      = "stacked",
	.Simultaneous = "simultaneous",
	.Random       = "random",
}

// Package_Node is one tree node in pre-order: its children start at i+1 and each next child starts
// at the previous one's `end`.
Package_Node :: struct {
	branch:            Package_Branch,
	procedure:         string, // PNAM; "" on a branch
	end:               u32, // one past this node's subtree
	flags:             u32, // PRCB
	success_completes: bool, // FNAM
	inputs:            [dynamic]u8, // PKC2: the input indexes the procedure reads, in its order; 0xFF none
	conditions:        []Field,
	override:          Maybe(Package_Flag_Override), // PFO2
}

Package_Flag_Override :: struct {
	set_flags, clear_flags:         u32,
	set_interrupt, clear_interrupt: u16,
	speed:                          Package_Speed,
}

@(private = "file")
Pack_Section :: enum {
	Head,
	Inputs, // after PKCU
	Tree, // after XNAM
	Rest, // a template's input names (UNAM/BNAM/PNAM), then begin, end and change idles and topics (POBA)
}

package_info :: proc(fields: []Field, fm: ^Form_Map, allocator := context.allocator) -> (p: Package) {
	inputs := make([dynamic]Package_Input, allocator)
	tree := make([dynamic]Package_Node, allocator)
	children := make([dynamic]u32, allocator) // PRCB branch counts, parallel to tree
	defer delete(children)
	section := Pack_Section.Head
	unam := 0 // input UNAMs read so far
	for f, i in fields {
		d := f.data
		switch f.type {
		case "PKCU":
			section = .Inputs
			if len(d) >= 8 {p.template = form_at(d, 4, fm)}
		case "XNAM":
			section = .Tree
		case "POBA":
			section = .Rest
		}
		switch section {
		case .Head:
			decode_package_head(&p, fields, i, fm, allocator)
		case .Inputs:
			if f.type == "ANAM" {
				append(&inputs, Package_Input{kind = input_kind(cstr(d))})
			} else if f.type == "UNAM" {
				if unam < len(inputs) && len(d) >= 1 {inputs[unam].index = d[0]}
				unam += 1
			} else if len(inputs) > 0 {
				decode_input_value(&inputs[len(inputs) - 1], f, fm)
			}
		case .Tree:
			if f.type == "UNAM" {
				section = .Rest
			} else if f.type == "ANAM" {
				append(&tree, Package_Node{branch = branch_kind(cstr(d)), inputs = make([dynamic]u8, allocator)})
				append(&children, 0)
			} else if len(tree) > 0 {
				if f.type == "PRCB" && len(d) >= 8 {children[len(children) - 1] = rd32(d, 0)}
				decode_node_field(&tree[len(tree) - 1], fields, i)
			}
		case .Rest:
		}
	}
	for i := 0; i < len(tree); i = close_subtree(tree[:], children[:], i) {}
	p.inputs, p.tree = inputs[:], tree[:]
	return
}

@(private = "file")
decode_package_head :: proc(p: ^Package, fields: []Field, i: int, fm: ^Form_Map, allocator := context.allocator) {
	f := fields[i]
	d := f.data
	switch f.type {
	case "PKDT":
		if len(d) < 10 {break}
		p.flags, p.type = rd32(d, 0), d[4]
		p.interrupt, p.speed = Package_Interrupt(d[5]), Package_Speed(d[6])
		p.interrupt_flags = rd16(d, 8)
	case "PSDT":
		if len(d) < 12 {break}
		p.schedule = {i8(d[0]), i8(d[1]), i8(d[2]), i8(d[3]), i8(d[4]), rd32(d, 8)}
	case "CTDA":
		if p.conditions == nil {p.conditions = condition_run(fields, i)}
	case "IDLF":
		if len(d) >= 1 {p.idle.flags = d[0]}
	case "IDLT":
		p.idle.timer, _ = field_f32(f)
	case "IDLA":
		p.idle.idles = make([]Form_ID, len(d) / 4, allocator)
		for &idle, k in p.idle.idles {idle = form_at(d, k * 4, fm)}
	case "CNAM":
		p.combat_style = field_form(f, fm)
	case "QNAM":
		p.owner_quest = field_form(f, fm)
	}
}

@(private = "file")
decode_node_field :: proc(n: ^Package_Node, fields: []Field, i: int) {
	f := fields[i]
	d := f.data
	switch f.type {
	case "CTDA":
		if n.conditions == nil {n.conditions = condition_run(fields, i)}
	case "PRCB":
		if len(d) >= 8 {n.flags = rd32(d, 4)}
	case "PNAM":
		n.procedure = cstr(d)
	case "FNAM":
		n.success_completes = len(d) >= 1 && d[0] != 0
	case "PKC2":
		if len(d) >= 1 {append(&n.inputs, d[0])}
	case "PFO2":
		if len(d) >= 13 {n.override = Package_Flag_Override{rd32(d, 0), rd32(d, 4), rd16(d, 8), rd16(d, 10), Package_Speed(d[12])}}
	}
}

@(private = "file")
input_kind :: proc(s: string) -> Package_Input_Kind {
	switch s {
	case "Bool":           return .Bool
	case "Int":            return .Int
	case "Float":          return .Float
	case "ObjectList":     return .ObjectList
	case "Location":       return .Location
	case "SingleRef":      return .SingleRef
	case "TargetSelector": return .TargetSelector
	case "Topic":          return .Topic
	}
	return .Unknown
}

@(private = "file")
branch_kind :: proc(s: string) -> Package_Branch {
	switch s {
	case "Sequence":     return .Sequence
	case "Stacked":      return .Stacked
	case "Simultaneous": return .Simultaneous
	case "Random":       return .Random
	}
	return .Procedure
}

@(private = "file")
decode_input_value :: proc(input: ^Package_Input, f: Field, fm: ^Form_Map) {
	d := f.data
	switch f.type {
	case "CNAM":
		#partial switch input.kind {
		case .Bool:
			if len(d) >= 1 {input.value = d[0] != 0}
		case .Int:
			if len(d) >= 4 {input.value = i32(rd32(d, 0))}
		case .Float, .ObjectList:
			if v, ok := field_f32(f); ok {input.value = v}
		}
	case "PLDT":
		if len(d) < 12 {break}
		l := Package_Location{kind = Package_Location_Kind(rd32(d, 0)), radius = i32(rd32(d, 8))}
		#partial switch l.kind {
		case .NearRef, .InCell, .ObjectID, .NearLinkedRef:
			l.form = form_at(d, 4, fm)
		case:
			l.value = i32(rd32(d, 4))
		}
		input.value = l
	case "PTDA":
		if len(d) < 12 {break}
		t := Package_Target{kind = Package_Target_Kind(rd32(d, 0)), count = i32(rd32(d, 8))}
		#partial switch t.kind {
		case .SpecificRef, .ObjectID, .LinkedRef:
			t.form = form_at(d, 4, fm)
		case:
			t.value = i32(rd32(d, 4))
		}
		input.value = t
	case "PDTO":
		if len(d) < 8 {break}
		t: Package_Topic
		if rd32(d, 0) == 0 {t.topic = form_at(d, 4, fm)} else {copy(t.subtype[:], d[4:8])}
		input.value = t
	case "TPIC":
		if len(d) >= 4 {input.value = Package_Topic{topic = form_at(d, 0, fm)}}
	}
}

// close_subtree sets `end` on node i and its subtree; returns that end.
@(private = "file")
close_subtree :: proc(tree: []Package_Node, children: []u32, i: int) -> int {
	next := i + 1
	for _ in 0 ..< children[i] {
		if next >= len(tree) {break}
		next = close_subtree(tree, children, next)
	}
	tree[i].end = u32(next)
	return next
}
