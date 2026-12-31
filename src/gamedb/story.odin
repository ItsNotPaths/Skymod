package gamedb

// The story manager tree (SMBN branch, SMQN quest and SMEN event nodes). Each node names its parent
// (PNAM) and the sibling before it (SNAM); the event nodes are the roots. An event walks down from
// the root of its type, and a quest node starts its quests (script/story.odin).

import "base:runtime"
import "core:slice"
import "core:strings"
import "../formats/esm"

Story_Node_Kind :: esm.Story_Node_Kind
Story_Quest :: esm.Story_Quest

// Story_Node flags (DNAM). Random and the quest-node bits, from xEdit.
STORY_RANDOM :: 0x0000_0001
STORY_DO_ALL_BEFORE_REPEATING :: 0x0001_0000
STORY_SHARES_EVENT :: 0x0002_0000
STORY_NUM_QUESTS_TO_RUN :: 0x0004_0000

Story_Node :: struct {
	kind:           Story_Node_Kind,
	parent:         Form_ID,
	previous:       Form_ID, // the sibling before this one; 0 for the first
	flags:          u32,
	max_concurrent: u32, // XNAM; 0 = no limit
	conditions:     []Condition, // owned
	event:          [4]u8, // an event node's type ("KILL")
	quests:         []Story_Quest, // a quest node's quests, in order (owned)
	quests_to_run:  u32, // MNAM, with STORY_NUM_QUESTS_TO_RUN
	children:       []Form_ID, // in sibling order, built once every plugin is read (owned)
	edid:           string, // lower case: sibling ties go alphabetically (owned)
}

@(private)
index_story_node :: proc(db: ^DB, rec: esm.Record, fm: ^esm.Form_Map) {
	fl, backing, ok := esm.fields(rec)
	if !ok {return}
	defer delete(fl)
	defer if backing != nil {delete(backing)}

	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	raw := esm.story_node_info(rec.type, fl, fm, context.temp_allocator)
	put(db, &db.story_nodes, rec.form_id, Story_Node {
		kind           = raw.kind,
		parent         = raw.parent,
		previous       = raw.previous,
		flags          = raw.flags,
		max_concurrent = raw.max_concurrent,
		conditions     = index_conditions(db, raw.conditions, fm),
		event          = raw.event,
		quests         = slice.clone(raw.quests, db.allocator),
		quests_to_run  = raw.quests_to_run,
		edid           = strings.to_lower(esm.editor_id(fl), db.allocator),
	})
}

// order_story_nodes gives each node its children, and the tree its roots, in sibling order: each
// chain of previous-sibling links in turn. SNAM is no total order (7 of 117 vanilla parents have
// several chains, or two nodes after one sibling); ties go by editor id.
@(private)
order_story_nodes :: proc(db: ^DB) {
	previous := make(map[Form_ID]Form_ID, len(db.story_nodes), context.temp_allocator)
	by_parent := make(map[Form_ID][dynamic]Form_ID, 256, context.temp_allocator)
	for form, n in db.story_nodes {
		previous[form] = n.previous
		if n.parent not_in by_parent {by_parent[n.parent] = make([dynamic]Form_ID, context.temp_allocator)}
		append(&by_parent[n.parent], form)
	}
	context.user_ptr = db
	for parent, &kids in by_parent {
		slice.sort_by(kids[:], proc(a, b: Form_ID) -> bool {
			db := (^DB)(context.user_ptr)
			return db.story_nodes[a].edid < db.story_nodes[b].edid
		})
		ordered := chain_order(kids[:], previous, db.allocator)
		if parent == 0 {
			db.story_roots = ordered
		} else if n, ok := &db.story_nodes[parent]; ok {
			n.children = ordered
		} else {
			delete(ordered, db.allocator) // a parent no plugin defines
		}
	}
}

story_node_of :: proc(db: ^DB, form: Form_ID) -> (Story_Node, bool) {
	return db.story_nodes[form]
}

@(private)
free_story_node :: proc(db: ^DB, n: Story_Node) {
	free_conditions(db, n.conditions)
	delete(n.edid, db.allocator)
	delete(n.quests, db.allocator)
	delete(n.children, db.allocator)
}
