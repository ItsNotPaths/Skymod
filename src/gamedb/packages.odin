package gamedb

// AI packages (PACK, xEdit). A template (PKDT type 19) holds the procedure tree and default
// inputs; an instance names its template (PKCU) and stores only the inputs it overrides.

import "base:runtime"
import "core:slice"
import "core:strings"
import "../formats/esm"

// (hole package-unknowns :tags (records ai) :sev polish) unsourced PACK fields kept raw: general flag names (only bits 10 and 13 read), PSDT day-of-week values 7-10 (31 packs), IDLF bits, PRCB bit 1, the ObjectList CNAM float (0 or 350), location types 10/11 (9 BYOHUrchin_AlesanRunner*), and which of PatrolAndHunt's two PFO2 wins (the last is kept).
PACK_ONCE_PER_DAY :: 1 << 10 // once finished, not picked again that day
PACK_PREFERRED_SPEED :: 1 << 13 // `speed` counts only with this general flag
PACK_TEMPLATE :: 19 // PKDT type; 18 is a package

Package_Interrupt :: esm.Package_Interrupt
Package_Speed :: esm.Package_Speed
Package_Schedule :: esm.Package_Schedule
Package_Idles :: esm.Package_Idles
Package_Input :: esm.Package_Input
Package_Input_Kind :: esm.Package_Input_Kind
Package_Value :: esm.Package_Value
Package_Location :: esm.Package_Location
Package_Location_Kind :: esm.Package_Location_Kind
Package_Target :: esm.Package_Target
Package_Target_Kind :: esm.Package_Target_Kind
Package_Topic :: esm.Package_Topic
Package_Branch :: esm.Package_Branch
Package_Flag_Override :: esm.Package_Flag_Override

Package :: struct {
	flags:           u32, // PKDT general flags
	type:            u8, // PACK_TEMPLATE or 18
	interrupt:       Package_Interrupt,
	speed:           Package_Speed,
	interrupt_flags: u16,
	schedule:        Package_Schedule,
	conditions:      []Condition, // owned
	idle:            Package_Idles,
	combat_style:    Form_ID, // CNAM
	owner_quest:     Form_ID, // QNAM
	template:        Form_ID, // PKCU; 0 on a template or a self-contained package
	inputs:          []Package_Input, // owned; an instance holds only its overrides
	tree:            []Package_Node, // owned; empty on an instance
}

PACK_BRANCH_REPEAT :: 0x1 // PRCB: repeat when complete

// Package_Node is one tree node in pre-order: its children start at i+1 and each next child starts
// at the previous one's `end`.
Package_Node :: struct {
	branch:            Package_Branch,
	procedure:         string, // PNAM (owned); "" on a branch
	end:               u32, // one past this node's subtree
	flags:             u32, // PRCB
	success_completes: bool, // FNAM
	inputs:            []u8, // PKC2: the input indexes the procedure reads, in its order; 0xFF none (owned)
	conditions:        []Condition, // owned
	override:          Maybe(Package_Flag_Override), // PFO2
}

@(private)
index_package :: proc(db: ^DB, rec: esm.Record, fm: ^esm.Form_Map) {
	fl, backing, ok := esm.fields(rec)
	if !ok {return}
	defer delete(fl)
	defer if backing != nil {delete(backing)}
	index_edid(db, rec.form_id, fl)

	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	raw := esm.package_info(fl, fm, context.temp_allocator)
	p := Package {
		flags           = raw.flags,
		type            = raw.type,
		interrupt       = raw.interrupt,
		speed           = raw.speed,
		interrupt_flags = raw.interrupt_flags,
		schedule        = raw.schedule,
		conditions      = index_conditions(db, raw.conditions, fm),
		idle            = {raw.idle.flags, raw.idle.timer, slice.clone(raw.idle.idles, db.allocator)},
		combat_style    = raw.combat_style,
		owner_quest     = raw.owner_quest,
		template        = raw.template,
		inputs          = slice.clone(raw.inputs, db.allocator),
		tree            = make([]Package_Node, len(raw.tree), db.allocator),
	}
	for n, i in raw.tree {
		p.tree[i] = {
			branch            = n.branch,
			procedure         = strings.clone(n.procedure, db.allocator),
			end               = n.end,
			flags             = n.flags,
			success_completes = n.success_completes,
			inputs            = slice.clone(n.inputs[:], db.allocator),
			conditions        = index_conditions(db, n.conditions, fm),
			override          = n.override,
		}
	}
	put(db, &db.packages, rec.form_id, p)
}

package_of :: proc(db: ^DB, pack: Form_ID) -> (Package, bool) {
	return db.packages[pack]
}

package_template_of :: proc(db: ^DB, pack: Form_ID) -> Form_ID {
	return db.packages[pack].template
}

// package_tree is the procedure tree a package runs: its template's, else its own.
package_tree :: proc(db: ^DB, pack: Form_ID) -> []Package_Node {
	p := db.packages[pack]
	if p.template != 0 {return db.packages[p.template].tree}
	return p.tree
}

// package_input is a package's input `index`: its own override, else its template's default.
package_input :: proc(db: ^DB, pack: Form_ID, index: u8) -> (Package_Input, bool) {
	p := db.packages[pack]
	for input in p.inputs {
		if input.index == index {return input, true}
	}
	for input in (db.packages[p.template] or_else {}).inputs {
		if input.index == index {return input, true}
	}
	return {}, false
}

// Override_Packages are FLSTs of packages that replace an actor's own in one situation.
Override_Packages :: struct {
	combat:     Form_ID, // ECOR
	spectator:  Form_ID, // SPOR
	// (hole corpse-guard-warn-overrides :tags ai :sev polish) OCOR and GWOR are decoded and never run: no vanilla record sets one, and nothing says when an actor observes a corpse or a guard warn long enough to run a package.
	corpse:     Form_ID, // OCOR
	guard_warn: Form_ID, // GWOR
}

// actor_overrides is an actor base's override lists, through its AI packages template flag.
actor_overrides :: proc(db: ^DB, base: Form_ID, pick: Form_ID = 0) -> Override_Packages {
	return template_part(db, base, esm.ACBS_TEMPLATE_AI_PACKAGES, pick).overrides
}

// override_packages reads an alias's or an NPC_'s override lists.
@(private)
override_packages :: proc(fl: []esm.Field, fm: ^esm.Form_Map) -> (o: Override_Packages) {
	if f, ok := esm.subrecord_formid(fl, "ECOR"); ok {o.combat = esm.remap_form(fm, f)}
	if f, ok := esm.subrecord_formid(fl, "SPOR"); ok {o.spectator = esm.remap_form(fm, f)}
	if f, ok := esm.subrecord_formid(fl, "OCOR"); ok {o.corpse = esm.remap_form(fm, f)}
	if f, ok := esm.subrecord_formid(fl, "GWOR"); ok {o.guard_warn = esm.remap_form(fm, f)}
	return
}

// actor_packages is an actor base's own PKID list and its DPLT default package list, each through
// its template flag; `pick` stands in for a leveled template.
actor_packages :: proc(db: ^DB, base: Form_ID, pick: Form_ID = 0) -> (own, defaults: []Form_ID) {
	own = template_part(db, base, esm.ACBS_TEMPLATE_AI_PACKAGES, pick).packages
	defaults, _ = form_list_of(db, template_part(db, base, esm.ACBS_TEMPLATE_DEF_PACK_LIST, pick).default_packages)
	return
}

@(private)
free_package :: proc(db: ^DB, p: Package) {
	free_conditions(db, p.conditions)
	delete(p.idle.idles, db.allocator)
	delete(p.inputs, db.allocator)
	for n in p.tree {
		delete(n.procedure, db.allocator)
		delete(n.inputs, db.allocator)
		free_conditions(db, n.conditions)
	}
	delete(p.tree, db.allocator)
}
