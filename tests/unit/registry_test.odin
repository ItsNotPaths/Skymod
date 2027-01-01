package unit_tests

// The native API as scripts call it: world.<Class>.<Fn> (world_*.odin). Hermetic and synthetic, no game
// files. Each declared native can be called, its writes land in the worldstate overlay, its reads see the
// baseline through the overlay, and names fold case.

import "core:os"
import "core:math"
import "core:testing"
import "../../src/conditions"
import "../../src/formats/esm"
import "../../src/formats/pex"
import "../../src/formid"
import "../../src/gamedb"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/worldstate"

@(test)
test_registry_manifest_and_stubs :: proc(t: ^testing.T) {
	vm: slua.VM
	world_vm(t, &vm, {})
	defer world_vm_destroy(&vm)
	testing.expect(t, slua.is_implemented(&vm, "ObjectReference", "Disable"), "Disable implemented")
	// Declared but no body yet -> known, not implemented. (GetWarmthRating has no body yet; swap this
	// if it ever gets one.)
	testing.expect(t, !slua.is_implemented(&vm, "Actor", "GetWarmthRating"), "GetWarmthRating not impl")
	testing.expect(t, slua.do_string(&vm, `local world = require("skymod.world")
		assert(world._is_declared("ObjectReference", "Disable"), "Disable declared")
		assert(world._is_declared("Actor", "GetWarmthRating"), "GetWarmthRating declared")
		local n = 0
		for class, natives in pairs(world._manifest) do
			for fn in pairs(natives) do
				n = n + 1
				assert(type(world[class][fn]) == "function", class .. "." .. fn .. " cannot be called")
			end
		end
		assert(n >= 600, "the whole manifest: " .. n)`), "every declared native has a function")
}

@(test)
test_registry_disable_enable :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB // empty baseline; read-through falls back to defaults
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)

	form := script.Form_ID(0x0001_2345)

	tell(&vm, "ObjectReference", "Disable", form)
	d, ok := worldstate.get(&ws, form)
	testing.expect(t, ok, "delta exists after Disable")
	testing.expect(t, .Disabled in d.live, "Disabled field live")
	testing.expect(t, d.disabled, "disabled = true")

	// case-insensitive dispatch (Papyrus is case-insensitive).
	tell(&vm, "objectreference", "enable", form)
	d2, _ := worldstate.get(&ws, form)
	testing.expect(t, !d2.disabled, "Enable cleared disabled")

	// read-through getter reflects the overlay.
	testing.expect_value(t, ask(&vm, bool, "ObjectReference", "IsDisabled", form), false)
}

@(test)
test_registry_scale_and_player :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)

	form := script.Form_ID(0x0002_2222)

	tell(&vm, "ObjectReference", "SetScale", form, 2.5)
	testing.expect_value(t, ask(&vm, f32, "ObjectReference", "GetScale", form), f32(2.5))

	// Game.GetPlayer is a global (self unused) returning PlayerRef, 0x14, which follows the controlled actor.
	testing.expect_value(t, ask(&vm, script.Form_ID, "Game", "GetPlayer", 0), formid.PLAYER)
}

@(test)
test_registry_unimplemented_and_unknown :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	worldstate.sim_enter()
	defer worldstate.sim_leave()
	vm: slua.VM
	testing.expect(t, slua.init(&vm, {ws = &ws, db = &db}), "VM init")
	defer slua.destroy(&vm)
	NPC :: script.Form_ID(1)

	// Declared-but-unimplemented returns its declared type's zero; None only for objects.
	testing.expect_value(t, ask(&vm, f32, "Actor", "GetWarmthRating", NPC), 0)
	testing.expect_value(t, ask(&vm, i32, "Actor", "GetFactionReaction", NPC), 0)
	testing.expect_value(t, ask(&vm, bool, "Actor", "CanFlyHere", NPC), false) // a condition's 0, as a bool
	testing.expect_value(t, ask(&vm, script.Form_ID, "Actor", "GetForcedLandingMarker", NPC), 0)
	testing.expect(t, pex.is_latent("Utility", "Wait"), "Wait is latent")
	testing.expect(t, !pex.is_latent("Actor", "CanFlyHere"), "CanFlyHere is not latent")

	// A native nothing declares (one of SKSE's) also returns None.
	testing.expect(t, slua.do_string(&vm, `local rt, world = require("skymod.rt"), require("skymod.world")
		assert(not world._is_declared("TotallyNotAClass", "Nope"))
		assert(rt.native("TotallyNotAClass", "Nope", true)() == nil, "a global")
		assert(rt.native("Actor", "Nope", false)(ref(1)) == nil, "a method")
		assert(rt.static("TotallyNotAClass", "Nope") == nil, "a static call")
		assert(rt.call(ref(1), "Nope") == nil, "a method by name")`), "unknown -> None")
}

// Math.* — pure callstatic leaves (degrees convention: sin(90)=1). Spot-checks each shape.
@(test)
test_registry_math :: proc(t: ^testing.T) {
	vm: slua.VM
	world_vm(t, &vm, {})
	defer world_vm_destroy(&vm)
	near :: proc(t: ^testing.T, vm: ^slua.VM, want: f32, fn: string, args: ..any, loc := #caller_location) {
		got := ask(vm, f32, "Math", fn, 0, ..args)
		testing.expectf(t, abs(got - want) < 1e-3, "Math.%s%v = %v, not %v", fn, args, got, want, loc = loc)
	}

	testing.expect(t, slua.is_implemented(&vm, "Math", "sqrt"), "sqrt implemented")
	near(t, &vm, 4, "sqrt", 16)
	near(t, &vm, 3.5, "abs", -3.5)
	near(t, &vm, 1024, "pow", 2, 10)
	near(t, &vm, 1, "sin", 90)
	near(t, &vm, 1, "cos", 0)
	near(t, &vm, math.PI, "DegreesToRadians", 180)
	// Ceiling/Floor return int, case-insensitive dispatch ("math"/"ceiling").
	testing.expect_value(t, ask(&vm, i32, "math", "ceiling", 0, 2.1), 3)
	testing.expect_value(t, ask(&vm, i32, "Math", "Floor", 0, 2.9), 2)
}

// Inventory store: AddItem/RemoveItem/GetItemCount clamp at 0, RemoveAllItems clears, GetGoldAmount.
@(test)
test_registry_inventory :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)

	owner := script.Form_ID(0x0005_0000)
	item := script.Form_ID(0x0000_0A11)
	count :: proc(vm: ^slua.VM, self: script.Form_ID, item: script.Form_ID) -> i32 {
		return ask(vm, i32, "ObjectReference", "GetItemCount", self, item)
	}

	testing.expect_value(t, count(&vm, owner, item), i32(0))
	tell(&vm, "ObjectReference", "AddItem", owner, item, 5)
	tell(&vm, "ObjectReference", "AddItem", owner, item, 3)
	testing.expect_value(t, count(&vm, owner, item), i32(8))
	tell(&vm, "ObjectReference", "RemoveItem", owner, item, 2)
	testing.expect_value(t, count(&vm, owner, item), i32(6))
	// Over-removal clamps at 0.
	tell(&vm, "ObjectReference", "RemoveItem", owner, item, 100)
	testing.expect_value(t, count(&vm, owner, item), i32(0))

	// Gold amount reads the Gold001 count; RemoveAllItems wipes everything.
	tell(&vm, "ObjectReference", "AddItem", owner, formid.GOLD, 250)
	testing.expect_value(t, ask(&vm, i32, "Actor", "GetGoldAmount", owner), i32(250))
	tell(&vm, "ObjectReference", "RemoveAllItems", owner)
	testing.expect_value(t, ask(&vm, i32, "Actor", "GetGoldAmount", owner), i32(0))
}

// Counts start from the base's contents: a container's CNTO, an NPC_'s through its inventory
// template. Leveled entries count as nothing, and a source gives at most what it holds.
@(test)
test_registry_starting_contents :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)

	F :: script.Form_ID
	CHEST, CHEST_BASE, GUARD, GUARD_BASE, TEMPLATE, BAG :: F(0x100), F(0x101), F(0x200), F(0x201), F(0x202), F(0x300)
	ITEM, LEVELED :: F(0xA00), F(0xA01)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	defer {delete(db.ref_by_id);delete(db.containers);delete(db.actors);delete(db.leveled_lists)}
	chest_items := []gamedb.Content_Entry{{ITEM, 4}, {LEVELED, 1}}
	guard_items := []gamedb.Content_Entry{{ITEM, 2}}
	db.ref_by_id[CHEST] = {form_id = CHEST, base = CHEST_BASE}
	db.ref_by_id[GUARD] = {form_id = GUARD, base = GUARD_BASE}
	db.containers[CHEST_BASE] = chest_items
	db.leveled_lists[LEVELED] = {}
	db.actors[GUARD_BASE] = {template = TEMPLATE, template_flags = esm.ACBS_TEMPLATE_INVENTORY}
	db.actors[TEMPLATE] = {inventory = guard_items}

	count :: proc(vm: ^slua.VM, self: script.Form_ID, item: script.Form_ID) -> i32 {
		return ask(vm, i32, "ObjectReference", "GetItemCount", self, item)
	}
	testing.expect_value(t, count(&vm, CHEST, ITEM), i32(4))
	testing.expect_value(t, count(&vm, CHEST, LEVELED), i32(0))
	testing.expect_value(t, count(&vm, GUARD, ITEM), i32(2))

	tell(&vm, "ObjectReference", "RemoveItem", CHEST, ITEM, 10, false, BAG)
	testing.expect_value(t, count(&vm, CHEST, ITEM), i32(0))
	testing.expect_value(t, worldstate.inv_delta(&ws, BAG, ITEM), i32(4))

	tell(&vm, "ObjectReference", "RemoveAllItems", GUARD, BAG)
	testing.expect_value(t, count(&vm, GUARD, ITEM), i32(0))
	testing.expect_value(t, worldstate.inv_delta(&ws, BAG, ITEM), i32(6))
}

// Actor values follow the CK wiki's model: Set moves the base, Mod the max, Damage and Restore only
// the current value, and Force sets the permanent modifier to reach its value.
@(test)
test_registry_actor_value :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)

	actor := script.Form_ID(0x0006_0000)
	get :: proc(vm: ^slua.VM, self: script.Form_ID, fn, name: string) -> f32 {
		return ask(vm, f32, "Actor", fn, self, name)
	}
	act :: proc(vm: ^slua.VM, self: script.Form_ID, fn, name: string, v: f32) {
		tell(vm, "Actor", fn, self, name, v)
	}

	act(&vm, actor, "SetActorValue", "Health", 100)
	act(&vm, actor, "DamageActorValue", "health", 10) // case-insensitive
	testing.expect_value(t, get(&vm, actor, "GetActorValue", "Health"), f32(90)) // "90/100 Health"
	act(&vm, actor, "ModActorValue", "Health", -10)
	testing.expect_value(t, get(&vm, actor, "GetActorValueMax", "Health"), f32(90))
	testing.expect_value(t, get(&vm, actor, "GetBaseActorValue", "Health"), f32(100))
	testing.expect_value(t, get(&vm, actor, "GetActorValuePercentage", "Health"), f32(80) / 90)
	act(&vm, actor, "DamageActorValue", "Health", -20) // a negative amount damages too
	act(&vm, actor, "RestoreActorValue", "Health", 1000) // never past the max
	testing.expect_value(t, get(&vm, actor, "GetActorValue", "Health"), f32(90))

	act(&vm, actor, "SetActorValue", "Health", 125)
	act(&vm, actor, "ForceActorValue", "Health", 0) // "force their health to 0"
	act(&vm, actor, "SetActorValue", "Health", 150) // "their current health will instantly become 25"
	testing.expect_value(t, get(&vm, actor, "GetActorValue", "Health"), f32(25))

	testing.expect_value(t, get(&vm, actor, "GetActorValuePercentage", "Stamina"), f32(1)) // max 0
	act(&vm, actor, "SetActorValue", "CarryWeight", 300)
	act(&vm, actor, "DamageActorValue", "CarryWeight", 100)
	testing.expect_value(t, get(&vm, actor, "GetActorValuePercentage", "CarryWeight"), f32(1))

	act(&vm, actor, "SetActorValue", "NotAnActorValue", 5)
	testing.expect_value(t, get(&vm, actor, "GetActorValue", "NotAnActorValue"), f32(0))
}

// Faction + relationship store: SetFactionRank adds, Mod adjusts, Remove(All), relationship rank.
@(test)
test_registry_faction :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)

	actor := script.Form_ID(0x0007_0000)
	faction := script.Form_ID(0x0000_00AB)
	in_faction :: proc(vm: ^slua.VM, self: script.Form_ID, f: script.Form_ID) -> bool {
		return ask(vm, bool, "Actor", "IsInFaction", self, f)
	}
	rank :: proc(vm: ^slua.VM, self: script.Form_ID, f: script.Form_ID) -> i32 {
		return ask(vm, i32, "Actor", "GetFactionRank", self, f)
	}

	testing.expect_value(t, in_faction(&vm, actor, faction), false)
	testing.expect_value(t, rank(&vm, actor, faction), i32(-1)) // non-member
	tell(&vm, "Actor", "SetFactionRank", actor, faction, 3)
	testing.expect_value(t, in_faction(&vm, actor, faction), true)
	testing.expect_value(t, rank(&vm, actor, faction), i32(3))
	tell(&vm, "Actor", "ModFactionRank", actor, faction, 2)
	testing.expect_value(t, rank(&vm, actor, faction), i32(5))
	tell(&vm, "Actor", "RemoveFromFaction", actor, faction)
	testing.expect_value(t, in_faction(&vm, actor, faction), false)

	// RemoveFromAllFactions drops every membership.
	tell(&vm, "Actor", "SetFactionRank", actor, faction, 1)
	tell(&vm, "Actor", "SetFactionRank", actor, script.Form_ID(0xCD), 1)
	tell(&vm, "Actor", "RemoveFromAllFactions", actor)
	testing.expect_value(t, in_faction(&vm, actor, faction), false)
	testing.expect_value(t, in_faction(&vm, actor, script.Form_ID(0xCD)), false)

	// Relationship rank: default 0 (neutral), then set.
	other := script.Form_ID(0x0008_0000)
	testing.expect_value(t, ask(&vm, i32, "Actor", "GetRelationshipRank", actor, other), i32(0))
	tell(&vm, "Actor", "SetRelationshipRank", actor, other, 4)
	testing.expect_value(t, ask(&vm, i32, "Actor", "GetRelationshipRank", actor, other), i32(4))
}

// Quest baseline ⊕ overlay: an untouched Start-Game-Enabled quest reads running; SetCurrentStageID
// validates the stage against the baseline + requires the quest running; a stage flagged Complete
// completes the quest; an explicit Stop overrides the baseline.
@(test)
test_registry_quest_baseline :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)

	// A baseline: SGE=true, stages {10: not-complete, 20: completes}. (form_kinds not needed — the
	// natives dispatch by explicit class; this exercises the baseline merge, not method resolution.)
	q := script.Form_ID(0x000C_0DE0)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	db.quest_baseline = make(map[gamedb.Form_ID]gamedb.Quest_Baseline)
	complete := []gamedb.Stage_Item{{flags = gamedb.ITEM_COMPLETE_QUEST}}
	stages := make(map[u16]gamedb.Quest_Stage)
	stages[10] = {}
	stages[20] = {items = complete}
	stages[30] = {}
	objectives := make(map[u16]bool)
	objectives[5] = true
	objectives[15] = true
	db.quest_baseline[q] = gamedb.Quest_Baseline{start_game_enabled = true, stages = stages, objectives = objectives}
	defer {delete(stages);delete(objectives);delete(db.quest_baseline)}


	// Untouched SGE quest defers to the baseline → running.
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsRunning", q), true)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsStopped", q), false)

	// SetCurrentStageID: undefined stage 99 → false (no-op); defined stage 10 → true.
	testing.expect_value(t, ask(&vm, bool, "Quest", "SetCurrentStageID", q, 99), false)
	testing.expect_value(t, ask(&vm, bool, "Quest", "SetCurrentStageID", q, 10), true)
	testing.expect_value(t, ask(&vm, i32, "Quest", "GetCurrentStageID", q), i32(10))
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsCompleted", q), false)
	testing.expect_value(t, ask(&vm, bool, "Quest", "SetCurrentStageID", q, 10), false) // done: runs once

	// Reaching a Complete-flagged stage marks the quest completed (baseline stage flag).
	testing.expect_value(t, ask(&vm, bool, "Quest", "SetCurrentStageID", q, 20), true)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsCompleted", q), true)

	// CompleteAllObjectives reaches the baseline (QOBJ) objectives even though none was individually set.
	tell(&vm, "Quest", "CompleteAllObjectives", q)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsObjectiveCompleted", q, 5), true)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsObjectiveCompleted", q, 15), true)

	// Explicit Stop overrides the baseline SGE; SetCurrentStageID starts a stopped quest again.
	tell(&vm, "Quest", "Stop", q)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsRunning", q), false)
	testing.expect_value(t, ask(&vm, bool, "Quest", "SetCurrentStageID", q, 30), true)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsRunning", q), true)
}

// Form-kind method dispatch: a Quest/GlobalVariable/Faction handle resolves methods up its own
// class chain, not the object-ref chain. (The gamedb form→kind indexing is covered in esm_test.)
@(test)
test_method_class_dispatch :: proc(t: ^testing.T) {
	QUEST, GLOBAL, NPC, REF, ACTOR :: script.Form_ID(0x100), script.Form_ID(0x101), script.Form_ID(0x102), script.Form_ID(0x103), script.Form_ID(0x104)
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	db.form_kinds = make(map[gamedb.Form_ID]gamedb.Form_Kind, context.temp_allocator)
	db.form_kinds[QUEST], db.form_kinds[GLOBAL], db.form_kinds[NPC] = .Quest, .Global, .ActorBase
	db.actors = make(map[gamedb.Form_ID]gamedb.Actor_Base, context.temp_allocator)
	db.actors[NPC] = {}
	db.ref_by_id = make(map[gamedb.Form_ID]gamedb.Ref, context.temp_allocator)
	db.ref_by_id[ACTOR] = {form_id = ACTOR, base = NPC}
	worldstate.sim_enter()
	defer worldstate.sim_leave()
	vm: slua.VM
	testing.expect(t, slua.init(&vm, {ws = &ws, db = &db}), "VM init")
	defer slua.destroy(&vm)

	testing.expect(t, slua.do_string(&vm, `local world = require("skymod.world")
		local quest, global, npc, obj, actor = ref(0x100), ref(0x101), ref(0x102), ref(0x103), ref(0x104)
		local function class_of(r, fn) return (world._resolve_class_fn(__class_chain(r), fn)) end
		assert(class_of(quest, "SetCurrentStageID") == "Quest")
		assert(class_of(quest, "GetRecentStageID") == "Quest", "ours, not declared")
		assert(class_of(global, "GetValue") == "GlobalVariable")
		assert(class_of(npc, "GetSex") == "ActorBase")
		assert(class_of(obj, "Disable") == "ObjectReference")
		assert(class_of(obj, "AddSpell") == nil, "a non-actor ref is no actor")
		assert(class_of(obj, "SetCurrentStageID") == nil, "an object ref is no quest")
		assert(class_of(actor, "AddSpell") == "Actor")
		assert(class_of(actor, "Disable") == "ObjectReference")
		local call = require("skymod.rt").call
		call(global, "SetValue", 4)
		assert(call(global, "GetValue") == 4)
		assert(call(quest, "NotARealMethod") == nil, "an unknown method only warns")`), "each kind has its own class")
	testing.expect_value(t, script.class_display(.Weapon), "Weapon")
	testing.expect_value(t, script.class_display(.Unknown), "ObjectReference") // object refs, not "Actor"
}

// A native that stores a form keeps PlayerRef, so what it stored follows a takeover; a native that
// acts at once gets the controlled actor.
@(test)
test_registry_keeps_player_ref :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)

	watcher := script.Form_ID(0x0005_0000)
	tell(&vm, "Form", "RegisterForAnimationEvent", watcher, formid.PLAYER, "FootLeft")
	testing.expect_value(t, len(worldstate.anim_registrants(&ws, ws.player, "footleft")), 1)
	ws.player = script.Form_ID(0x0006_0000) // a takeover
	testing.expect_value(t, len(worldstate.anim_registrants(&ws, ws.player, "footleft")), 1)
	tell(&vm, "Form", "UnregisterForAnimationEvent", watcher, ws.player, "FootLeft")
	testing.expect_value(t, len(worldstate.anim_registrants(&ws, ws.player, "footleft")), 0)

	actor := script.Form_ID(0x0007_0000)
	tell(&vm, "Actor", "PathTo", actor, formid.PLAYER)
	testing.expect_value(t, ws.ai.paths[actor].to, formid.PLAYER)
	testing.expect(t, ask(&vm, bool, "Actor", "IsPathingTo", actor, ws.player), "IsPathingTo the controlled actor")
	tell(&vm, "Actor", "SetRelationshipRank", actor, formid.PLAYER, 2)
	testing.expect_value(t, worldstate.rel_rank(&ws, &db, actor, ws.player), 2)
}

// A-tier stores: globals, actor Kill/IsDead/Resurrect, SetAlpha, PlaceAtMe.
@(test)
test_registry_stores :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)

	glob := script.Form_ID(0x0001_0000)
	// Unset global reads 0; SetValue then GetValue reflects it.
	testing.expect_value(t, ask(&vm, f32, "GlobalVariable", "GetValue", glob), f32(0))
	tell(&vm, "GlobalVariable", "SetValue", glob, 12.5)
	testing.expect_value(t, ask(&vm, f32, "GlobalVariable", "GetValue", glob), f32(12.5))

	// Actor Kill flips Dead; IsDead reads through the overlay (default false before).
	actor := script.Form_ID(0x0002_0000)
	testing.expect_value(t, ask(&vm, bool, "Actor", "IsDead", actor), false)
	tell(&vm, "Actor", "Kill", actor, script.Form_ID(0))
	testing.expect_value(t, ask(&vm, bool, "Actor", "IsDead", actor), true)
	// Resurrect: alive again at full Health.
	worldstate.av_damage(&ws, &db, actor, "Health", 30)
	tell(&vm, "Actor", "Resurrect", actor)
	testing.expect_value(t, ask(&vm, bool, "Actor", "IsDead", actor), false)
	testing.expect_value(t, worldstate.av_current(&ws, &db, actor, "Health"), worldstate.av_max(&ws, &db, actor, "Health"))
	testing.expect(t, actor not_in ws.killers, "the killer is forgotten")

	// SetAlpha is saved ref state; 1 before any.
	testing.expect_value(t, worldstate.alpha(&ws, actor), 1)
	tell(&vm, "Actor", "SetAlpha", actor, 0.1, false)
	testing.expect_value(t, worldstate.alpha(&ws, actor), 0.1)

	// PlaceAtMe mints a created ref of the base form and returns its (0xFF-space) FormID.
	placer := script.Form_ID(0x0003_0000)
	base := script.Form_ID(0x0000_00CF)
	newid := ask(&vm, script.Form_ID, "ObjectReference", "PlaceAtMe", placer, base, 2, false, false)
	testing.expect(t, newid >= formid.CREATED_FORM_BASE, "created ref in the 0xFF space")
	cr, crok := worldstate.get_created(&ws, newid)
	testing.expect(t, crok, "created ref stored")
	testing.expect_value(t, cr.base, base)
	// aiCount=2 spawned two refs; the returned one is the last.
	testing.expect_value(t, newid, formid.CREATED_FORM_BASE + 1)
}

// Quest.* — the store natives end to end.
@(test)
test_registry_quest :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)

	quest := script.Form_ID(0x000C_0DE0)

	// Untouched quest: stage 0, not running, IsStopped true.
	testing.expect_value(t, ask(&vm, i32, "Quest", "GetCurrentStageID", quest), i32(0))
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsRunning", quest), false)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsStopped", quest), true)

	// Start, then advance a stage → running, stage set + marked done.
	testing.expect_value(t, ask(&vm, bool, "Quest", "Start", quest), true)
	testing.expect_value(t, ask(&vm, bool, "Quest", "Start", quest), false) // already running
	tell(&vm, "Quest", "SetCurrentStageID", quest, 30)
	testing.expect_value(t, ask(&vm, i32, "Quest", "GetCurrentStageID", quest), i32(30))
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsStageDone", quest, 30), true)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsStageDone", quest, 31), false)
	// GetCurrentStageID = HIGHEST completed stage, not last set: 30 then a lower 20 still reads 30.
	// GetRecentStageID (skymod extension) = the raw last-set stage → 20.
	tell(&vm, "Quest", "SetCurrentStageID", quest, 20)
	testing.expect_value(t, ask(&vm, i32, "Quest", "GetCurrentStageID", quest), i32(30))
	testing.expect_value(t, ask(&vm, i32, "Quest", "GetRecentStageID", quest), i32(20))
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsStageDone", quest, 20), true)

	// Objectives: set displayed + completed on obj 5; IsObjective* reflects it.
	tell(&vm, "Quest", "SetObjectiveDisplayed", quest, 5, true, false)
	tell(&vm, "Quest", "SetObjectiveCompleted", quest, 5, true)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsObjectiveDisplayed", quest, 5), true)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsObjectiveCompleted", quest, 5), true)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsObjectiveFailed", quest, 5), false)

	// FailAllObjectives reaches the touched objective (adds Failed alongside).
	tell(&vm, "Quest", "FailAllObjectives", quest)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsObjectiveFailed", quest, 5), true)

	// CompleteQuest sets the completed bit; Stop clears running.
	tell(&vm, "Quest", "CompleteQuest", quest)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsCompleted", quest), true)
	tell(&vm, "Quest", "Stop", quest)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsRunning", quest), false)

	// Reset wipes state back to baseline.
	tell(&vm, "Quest", "Reset", quest)
	testing.expect_value(t, ask(&vm, i32, "Quest", "GetCurrentStageID", quest), i32(0))
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsStageDone", quest, 30), false)
	testing.expect_value(t, ask(&vm, bool, "Quest", "IsCompleted", quest), false)
}

// BlockActivation sets the flag the engine reads before its default action; unblocking clears it,
// and the read-back native sees both.
@(test)
test_registry_block_activation :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)

	form := script.Form_ID(0x0001_2345)
	is_blocked :: proc(vm: ^slua.VM, self: script.Form_ID) -> bool {
		return ask(vm, bool, "ObjectReference", "IsActivationBlocked", self)
	}

	testing.expect(t, !is_blocked(&vm, form), "a baseline ref is not blocked")
	tell(&vm, "ObjectReference", "BlockActivation", form) // abBlocked defaults to true
	testing.expect(t, worldstate.activation_blocked(&ws, form), "BlockActivation() blocks")
	testing.expect(t, is_blocked(&vm, form), "IsActivationBlocked reads it")
	tell(&vm, "ObjectReference", "BlockActivation", form, false)
	testing.expect(t, !is_blocked(&vm, form), "BlockActivation(false) unblocks")
}

// Activate queues the request for the app's next tick. It returns whether default processing will
// run: false on a blocked ref, true again when abDefaultProcessingOnly ignores the block.
@(test)
test_registry_activate_queues :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)

	lever := script.Form_ID(0x0001_2345)
	activate :: proc(vm: ^slua.VM, self, by: script.Form_ID, default_only := false) -> bool {
		return ask(vm, bool, "ObjectReference", "Activate", self, by, default_only)
	}

	testing.expect(t, activate(&vm, lever, ws.player), "an unblocked ref will process")
	tell(&vm, "ObjectReference", "BlockActivation", lever)
	testing.expect(t, !activate(&vm, lever, ws.player), "a blocked ref will not")
	testing.expect(t, activate(&vm, lever, ws.player, true), "default-only ignores the block")

	testing.expect_value(t, len(ws.activations), 3)
	testing.expect_value(t, ws.activations[2], worldstate.Activation{target = lever, by = ws.player, default_only = true})
}

// A stub answers its fallback: Papyrus's value where the zero would be wrong, else the zero.
@(test)
test_registry_fallbacks :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)

	testing.expect_value(t, ask(&vm, f32, "Actor", "GetLightLevel", script.Form_ID(1)), f32(100))
	testing.expect_value(t, ask(&vm, bool, "Actor", "IsPlayersLastRiddenHorse", script.Form_ID(1)), false)
	testing.expect(t, slua.do_string(&vm, `local world = require("skymod.world")
		assert(world.Debug.GetPlatformName() == "", "global string stub")
		assert(world.Game.UsingGamepad() == false, "global bool stub")
		assert(world.actor.getlightlevel(ref(1)) == 100, "case-folded lookup")
		assert(rawget(world.Actor, "getlightlevel") == world.Actor.GetLightLevel, "case-folded spelling cached")
		assert(world.actor.getlightlevel(ref(1)) == 100, "cached spelling hits")
		assert(world._resolve_class_fn("Actor", "GetLightLevel") == "Actor", "single-class resolve")`), "stub tags and case cache")
}

// Ref reads over a small world: an interior with a linked chain, and a worldspace whose persistent
// cell holds a ref standing over one grid cell.
@(test)
test_registry_ref_reads :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)

	F :: script.Form_ID
	INT, WORLD, PERSIST, GRID :: F(0x100), F(0x200), F(0x201), F(0x202)
	LOC, WORLD_LOC, KW, DOOR :: F(0x300), F(0x301), F(0x400), F(0x401)
	A, B, C, OUT :: F(0x500), F(0x501), F(0x502), F(0x503)

	db: gamedb.DB
	defer {
		delete(db.cells);delete(db.cell_at_grid);delete(db.world_location)
		delete(db.ref_by_id);delete(db.linked_refs);delete(db.doors)
	}
	db.cells[INT] = {form_id = INT, interior = true, location = LOC}
	db.cells[PERSIST] = {form_id = PERSIST, world_form_id = WORLD}
	db.cells[GRID] = {form_id = GRID, world_form_id = WORLD, has_grid = true}
	db.cell_at_grid[{WORLD, 0, 0}] = GRID
	db.world_location[WORLD] = WORLD_LOC
	db.ref_by_id[A] = {form_id = A, cell_form_id = INT, base = DOOR, rot = {0, 0, math.PI / 2}}
	db.ref_by_id[B] = {form_id = B, cell_form_id = INT, pos = {3, 4, 0}}
	db.ref_by_id[OUT] = {form_id = OUT, cell_form_id = PERSIST, pos = {100, 100, 0}}
	a_links := []gamedb.Linked_Ref{{0, B}, {KW, OUT}}
	b_links := []gamedb.Linked_Ref{{0, C}}
	db.linked_refs[A] = a_links
	db.linked_refs[B] = b_links
	db.doors[DOOR] = true
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)


	testing.expect_value(t, ask(&vm, f32, "ObjectReference", "GetDistance", A, B), f32(5))
	testing.expect_value(t, ask(&vm, f32, "ObjectReference", "GetDistance", A, OUT), worldstate.FAR_DISTANCE)
	testing.expect_value(t, ask(&vm, f32, "ObjectReference", "GetDistance", A, ws.player), worldstate.FAR_DISTANCE)
	worldstate.set_moved(&ws, ws.player, INT, {}, {0, 0, 10})
	testing.expect_value(t, ask(&vm, f32, "ObjectReference", "GetDistance", A, ws.player), f32(10))

	testing.expect_value(t, ask(&vm, F, "ObjectReference", "GetLinkedRef", A), B)
	testing.expect_value(t, ask(&vm, F, "ObjectReference", "GetLinkedRef", A, KW), OUT)
	testing.expect_value(t, ask(&vm, F, "ObjectReference", "GetNthLinkedRef", A, 2), C)
	testing.expect(t, ask(&vm, script.Form_ID, "ObjectReference", "GetNthLinkedRef", A, 3) == 0, "chain ends in None")

	testing.expect(t, abs(ask(&vm, f32, "ObjectReference", "GetAngleZ", A) - 90) < 1e-4, "angle in degrees")
	tell(&vm, "ObjectReference", "SetPosition", B, 7, 8, 9)
	testing.expect_value(t, ask(&vm, f32, "ObjectReference", "GetPositionY", B), f32(8))
	tell(&vm, "ObjectReference", "SetAngle", A, 10, -20, 45)
	tell(&vm, "ObjectReference", "SetPosition", A, 1, 2, 3)
	testing.expect(t, abs(ask(&vm, f32, "ObjectReference", "GetAngleY", A) + 20) < 1e-3 && abs(ask(&vm, f32, "ObjectReference", "GetAngleZ", A) - 45) < 1e-3, "SetPosition keeps SetAngle's facing")
	tell(&vm, "ObjectReference", "MoveTo", B, A, 0, 0, 0, true)
	testing.expect(t, abs(ask(&vm, f32, "ObjectReference", "GetAngleX", B) - 10) < 1e-3, "MoveTo matches the target's facing")

	testing.expect(t, ask(&vm, script.Form_ID, "ObjectReference", "GetWorldSpace", A) == 0, "an interior has no worldspace")
	testing.expect_value(t, ask(&vm, F, "ObjectReference", "GetWorldSpace", OUT), WORLD)
	testing.expect_value(t, ask(&vm, F, "ObjectReference", "GetCurrentLocation", A), LOC)
	testing.expect_value(t, ask(&vm, F, "ObjectReference", "GetCurrentLocation", OUT), WORLD_LOC)
	testing.expect(t, ask(&vm, script.Form_ID, "ObjectReference", "GetParentCell", OUT) == 0, "an unattached exterior reads None")
	ws.attached[GRID] = make([dynamic]F)
	testing.expect_value(t, ask(&vm, F, "ObjectReference", "GetParentCell", OUT), GRID)
	testing.expect_value(t, ask(&vm, bool, "ObjectReference", "Is3DLoaded", OUT), true)

	testing.expect_value(t, ask(&vm, F, "ObjectReference", "GetBaseObject", A), DOOR)
	testing.expect_value(t, ask(&vm, i32, "ObjectReference", "GetOpenState", A), i32(3))
	tell(&vm, "ObjectReference", "SetOpen", A, true)
	testing.expect_value(t, ask(&vm, i32, "ObjectReference", "GetOpenState", A), i32(1))
	testing.expect_value(t, ask(&vm, i32, "ObjectReference", "GetOpenState", B), i32(0))
}

// Base-form reads: keywords through a ref's base, form lists with added forms, the location tree
// and its keyword data, race, and the game time from its global.
@(test)
test_registry_form_reads :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)

	F :: script.Form_ID
	REF, BASE, KW, LIST, X, Y, Z :: F(0x500), F(0x501), F(0x400), F(0x600), F(0x601), F(0x602), F(0x603)
	HOLD, CITY, ACTOR, NPC, RACE :: F(0x700), F(0x701), F(0x800), F(0x801), F(0x802)

	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	defer {
		delete(db.ref_by_id);delete(db.keywords);delete(db.form_lists)
		delete(db.locations);delete(db.actors);delete(db.global_values)
	}
	kws := []F{KW}
	members := []F{X, Y}
	db.ref_by_id[REF] = {form_id = REF, base = BASE}
	db.ref_by_id[ACTOR] = {form_id = ACTOR, base = NPC}
	db.keywords[BASE] = kws
	db.form_lists[LIST] = members
	db.locations[CITY] = {parent = HOLD}
	db.actors[NPC] = {race = RACE}
	db.global_values[formid.GAME_DAYS_PASSED] = 3.5

	testing.expect_value(t, ask(&vm, bool, "Form", "HasKeyword", REF, KW), true)
	testing.expect_value(t, ask(&vm, F, "Actor", "GetRace", ACTOR), RACE)

	tell(&vm, "FormList", "AddForm", LIST, Z)
	testing.expect_value(t, ask(&vm, i32, "FormList", "GetSize", LIST), i32(3))
	testing.expect_value(t, ask(&vm, F, "FormList", "GetAt", LIST, 2), Z)
	testing.expect_value(t, ask(&vm, bool, "FormList", "HasForm", LIST, Y), true)
	tell(&vm, "FormList", "Revert", LIST)
	testing.expect_value(t, ask(&vm, bool, "FormList", "HasForm", LIST, Z), false)

	testing.expect_value(t, ask(&vm, bool, "Location", "IsChild", CITY, HOLD), true)
	tell(&vm, "Location", "SetKeywordData", CITY, KW, 2)
	testing.expect_value(t, ask(&vm, f32, "Location", "GetKeywordData", CITY, KW), f32(2))

	testing.expect_value(t, ask(&vm, f32, "Utility", "GetCurrentGameTime", 0), f32(3.5))
}

// MoveToWhenUnloaded waits while either location is loaded (an attached cell in it or in a child
// of it), and moves when the cell detaches.
@(test)
test_move_to_when_unloaded :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)

	F :: script.Form_ID
	HERE, THERE, HOLD, CITY, FAR, REF, TARGET :: F(0x100), F(0x101), F(0x300), F(0x301), F(0x302), F(0x500), F(0x501)

	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	defer {delete(db.cells);delete(db.locations);delete(db.ref_by_id)}
	db.cells[HERE] = {form_id = HERE, interior = true, location = CITY}
	db.cells[THERE] = {form_id = THERE, interior = true, location = FAR}
	db.locations[CITY] = {parent = HOLD}
	db.ref_by_id[REF] = {form_id = REF, cell_form_id = HERE}
	db.ref_by_id[TARGET] = {form_id = TARGET, cell_form_id = THERE, pos = {1, 2, 3}}

	testing.expect_value(t, ask(&vm, bool, "Location", "IsLoaded", HOLD), false)
	ws.attached[HERE] = make([dynamic]F)
	testing.expect_value(t, ask(&vm, bool, "Location", "IsLoaded", HOLD), true)

	tell(&vm, "ObjectReference", "MoveToWhenUnloaded", REF, TARGET, 0, 0, 10)
	testing.expect(t, REF in ws.pending_moves, "waits while its location is loaded")
	script.settle_moves(&db, &ws)
	testing.expect(t, REF in ws.pending_moves, "still attached, still waiting")

	delete(ws.attached[HERE])
	delete_key(&ws.attached, HERE)
	script.settle_moves(&db, &ws)
	testing.expect(t, REF not_in ws.pending_moves, "moved once both unloaded")
	d, _ := worldstate.get(&ws, REF)
	testing.expect_value(t, d.cell, THERE)
	testing.expect_value(t, d.pos, [3]f32{1, 2, 13})
}

// Game.GetFormFromFile puts a plugin-local id in the plugin's slot, whatever the case of its name;
// a plugin that is not loaded gives None.
@(test)
test_registry_get_form_from_file :: proc(t: ^testing.T) {
	db: gamedb.DB
	db.plugin_slots = make(map[string]u32)
	defer delete(db.plugin_slots)
	db.plugin_slots["dawnguard.esm"] = 2
	vm: slua.VM
	world_vm(t, &vm, {db = &db})
	defer world_vm_destroy(&vm)

	testing.expect_value(t, ask(&vm, script.Form_ID, "Game", "GetFormFromFile", 0, 0x016691, "Dawnguard.esm"), script.Form_ID(0x2_0001_6691))
	testing.expect_value(t, ask(&vm, script.Form_ID, "Game", "GetFormFromFile", 0, 0x016691, "Nope.esp"), 0)
}

// The camera is one distance: the wheel ramps it and skips the gap between first person and the
// closest third person. The natives set it, and it saves.
@(test)
test_registry_camera :: proc(t: ^testing.T) {
	cam: worldstate.Camera
	worldstate.zoom(&cam, out = false)
	testing.expect_value(t, cam.dist, 0)
	worldstate.zoom(&cam, out = true)
	testing.expect_value(t, cam.dist, worldstate.THIRD_MIN)
	worldstate.zoom(&cam, out = true)
	testing.expect_value(t, cam.dist, worldstate.THIRD_MIN + worldstate.ZOOM_STEP)
	for _ in 0 ..< 20 {worldstate.zoom(&cam, out = true)}
	testing.expect_value(t, cam.dist, worldstate.THIRD_MAX)
	cam.dist = worldstate.THIRD_MIN
	worldstate.zoom(&cam, out = false)
	testing.expect(t, worldstate.first_person(cam), "in from the closest third person is first person")

	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	NPC :: script.Form_ID(0x700)

	tell(&vm, "Game", "ForceThirdPerson", 0)
	tell(&vm, "Game", "SetCameraTarget", 0, NPC)
	path := "test_camera.skysave"
	defer os.remove(path)
	testing.expect(t, worldstate.save_to_file(&ws, path, {save_number = 1}), "save")
	ws.camera = {}
	_, ok := worldstate.load_from_file(&ws, path)
	testing.expect(t, ok, "load")
	testing.expect_value(t, ws.camera, worldstate.Camera{dist = worldstate.THIRD_MIN, target = NPC})
	tell(&vm, "Game", "ForceFirstPerson", 0)
	testing.expect(t, worldstate.first_person(ws.camera), "first person")
}

// Words of power: taught is not unlocked. Beast form and the vampire and werewolf states are kept,
// and all of it saves.
@(test)
test_registry_magic_state :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	WORD, NPC :: script.Form_ID(0x602), script.Form_ID(0x700)

	tell(&vm, "Game", "TeachWord", 0, WORD)
	testing.expect(t, worldstate.word_taught(&ws, ws.player, WORD), "taught")
	testing.expect_value(t, ask(&vm, bool, "Game", "IsWordUnlocked", 0, WORD), false)
	tell(&vm, "Game", "UnlockWord", 0, WORD)
	tell(&vm, "Game", "SetBeastForm", 0, true)
	tell(&vm, "Actor", "SendVampirismStateChanged", NPC, true)
	tell(&vm, "Actor", "SendLycanthropyStateChanged", NPC, true)
	tell(&vm, "Actor", "SendLycanthropyStateChanged", NPC, false)

	path := "test_magic_state.skysave"
	defer os.remove(path)
	testing.expect(t, worldstate.save_to_file(&ws, path, {save_number = 1}), "save")
	_, ok := worldstate.load_from_file(&ws, path)
	testing.expect(t, ok, "load")
	testing.expect_value(t, ask(&vm, bool, "Game", "IsWordUnlocked", 0, WORD), true)
	testing.expect(t, ws.beast_form && NPC in ws.vampires && NPC not_in ws.werewolves, "beast form, vampire, not a werewolf")
}

// Casting (the scaffold): the spell in a hand costs its magicka and lands at once, a Self spell on
// the caster; a caster that cannot pay casts nothing.
@(test)
test_cast_hand :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	CASTER, HEAL, MGEF :: script.Form_ID(0x700), script.Form_ID(0x800), script.Form_ID(0x900)
	db.equip_slots = make(map[gamedb.Form_ID]gamedb.Equip_Slot, context.temp_allocator)
	db.equip_slots[HEAL] = {kind = .Spell, etyp = gamedb.EQUP_LEFT_HAND}
	db.spells = make(map[gamedb.Form_ID]gamedb.Spell, context.temp_allocator)
	db.spells[HEAL] = {info = {cost = 30, cast_type = .Fire_And_Forget, delivery = .Self}, effects = []gamedb.Magic_Effect_Ref{{effect = MGEF, duration = 1}}}
	worldstate.av_set_base(&ws, CASTER, "Magicka", 50)
	worldstate.equip(&ws, &db, CASTER, HEAL)
	c := script.Call{ws = &ws, db = &db}

	testing.expect(t, script.cast_hand(&c, CASTER, .LeftHand, 0), "cast")
	testing.expect_value(t, worldstate.av_current(&ws, &db, CASTER, "Magicka"), 20)
	testing.expect_value(t, len(worldstate.effects_on(&ws, CASTER)), 1)
	testing.expect(t, !script.cast_hand(&c, CASTER, .LeftHand, 0), "cannot pay")
}

// A location is cleared once every one of its Boss refs is dead (CK IsCleared).
@(test)
test_boss_death_clears_location :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	LOC, BOSS_A, BOSS_B :: script.Form_ID(0xB00), script.Form_ID(0xB01), script.Form_ID(0xB02)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	db.locations = make(map[gamedb.Form_ID]gamedb.Location)
	defer delete(db.locations)
	specials := []gamedb.Special_Ref{{formid.LOC_REF_BOSS, BOSS_A}, {formid.LOC_REF_BOSS, BOSS_B}}
	db.locations[LOC] = {special_refs = specials}

	tell(&vm, "Actor", "Kill", BOSS_A)
	testing.expect_value(t, ask(&vm, bool, "Location", "IsCleared", LOC), false)
	tell(&vm, "Actor", "Kill", BOSS_B)
	testing.expect_value(t, ask(&vm, bool, "Location", "IsCleared", LOC), true)
	e := ws.story_events[len(ws.story_events) - 1]
	testing.expect(t, e.type == worldstate.STORY_KILL && e.ref1 == BOSS_B, "a death is a KILL story event")
}

// Courier.RemoveRef waits while the courier talks to the player, then gives the item.
@(test)
test_courier_waits_for_dialogue :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	COURIER, BAG, LETTER :: script.Form_ID(0xC01), script.Form_ID(0xC02), script.Form_ID(0xC03)
	c := script.Call{ws = &ws, db = &db}
	script.move_items(&c, {base = LETTER, to = BAG, count = 1})
	ws.talking = COURIER
	tell(&vm, "Courier", "RemoveRef", 0, COURIER, BAG, LETTER, true, script.Form_ID(0))
	script.tick_courier(&c)
	testing.expect_value(t, worldstate.inv_count(&ws, &db, ws.player, LETTER), i32(0))
	ws.talking = 0
	script.tick_courier(&c)
	testing.expect_value(t, worldstate.inv_count(&ws, &db, ws.player, LETTER), i32(1))
	e := ws.story_events[len(ws.story_events) - 1]
	testing.expect(t, e.type == worldstate.STORY_ADD_ITEM && e.value1 == 0 && e.ref2 == BAG, "a script's give is AIPL, acquire type none")
	script.move_items(&c, {base = LETTER, to = ws.player, count = 1, via = .World})
	e = ws.story_events[len(ws.story_events) - 1]
	testing.expect_value(t, e.value1, i32(4)) // picked up from the world
}

// A placed actor is in its NPC_'s factions (the ref, not only the base, answers).
@(test)
test_placed_actor_factions :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	REF, NPC, SHOP :: gamedb.Form_ID(0xD01), gamedb.Form_ID(0xD02), gamedb.Form_ID(0xD03)
	db: gamedb.DB
	db.ref_by_id = make(map[gamedb.Form_ID]gamedb.Ref)
	db.actors = make(map[gamedb.Form_ID]gamedb.Actor_Base)
	defer {delete(db.ref_by_id);delete(db.actors)}
	db.ref_by_id[REF] = {form_id = REF, base = NPC}
	db.actors[NPC] = {factions = []gamedb.Faction_Membership{{SHOP, 0}}}
	testing.expect(t, worldstate.in_faction(&ws, &db, REF, SHOP), "the ref is in its base's faction")
	testing.expect_value(t, len(worldstate.actor_factions_now(&ws, &db, REF)), 1)
}

// Query natives read the stores their setters write, and a condition reads the same one.
@(test)
test_registry_queries :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	NPC :: script.Form_ID(0x0001_0000)
	LIST :: script.Form_ID(0x0001_0001)
	FACTION :: script.Form_ID(0x0001_0002)
	db.actors = make(map[gamedb.Form_ID]gamedb.Actor_Base)
	db.factions = make(map[gamedb.Form_ID]gamedb.Faction)
	defer {delete(db.actors);delete(db.factions)}
	db.actors[NPC] = {flags = esm.ACBS_ESSENTIAL}
	db.factions[FACTION] = {}

	testing.expect_value(t, ask(&vm, i32, "FormList", "Find", LIST, NPC), i32(-1))
	worldstate.add_to_list(&ws, LIST, NPC)
	testing.expect_value(t, ask(&vm, i32, "FormList", "Find", LIST, NPC), i32(0))

	actor := worldstate.create_ref(&ws, NPC, 0, {}, {}, 1)
	testing.expect_value(t, ask(&vm, bool, "Actor", "IsEssential", actor), true)
	tell(&vm, "ActorBase", "SetEssential", NPC, false)
	testing.expect_value(t, ask(&vm, bool, "Actor", "IsEssential", actor), false)
	tell(&vm, "Actor", "SetGhost", actor, true)
	testing.expect_value(t, ask(&vm, bool, "Actor", "IsGhost", actor), true)
	testing.expect_value(t, ask(&vm, bool, "ActorBase", "IsInvulnerable", NPC), false)
	ctx := conditions.Context{db = &db, ws = &ws, subject = actor}
	ghost := []gamedb.Condition{{function = 237, op = .Equal, value = 1}}
	testing.expect(t, conditions.all(&ctx, ghost), "GetIsGhost reads SetGhost")

	tell(&vm, "ObjectReference", "SetFactionOwner", script.Form_ID(0x0001_0003), FACTION)
	testing.expect_value(t, ask(&vm, script.Form_ID, "ObjectReference", "GetFactionOwner", script.Form_ID(0x0001_0003)), FACTION)
	testing.expect_value(t, ask(&vm, script.Form_ID, "ObjectReference", "GetActorOwner", script.Form_ID(0x0001_0003)), script.Form_ID(0))

	worldstate.advance_clock(&ws, 2, 20)
	testing.expect_value(t, ask(&vm, f32, "Utility", "GetCurrentRealTime", 0), f32(2))

	CHILD :: script.Form_ID(0x0001_0004)
	db.relationships = make(map[[2]gamedb.Form_ID]gamedb.Relationship)
	defer delete(db.relationships)
	db.relationships[{NPC, CHILD}] = {association = formid.ASSOC_PARENT_CHILD, parent = NPC}
	testing.expect_value(t, ask(&vm, bool, "Actor", "HasParentRelationship", NPC, CHILD), true)
	testing.expect_value(t, ask(&vm, bool, "Actor", "HasParentRelationship", CHILD, NPC), false)
}

// A condition function answers a stub native of its name only when the native returns a bool or a
// number: never an implemented one, never one a script expects a form from.
@(test)
test_condition_stands_in :: proc(t: ^testing.T) {
	db: gamedb.DB
	vm: slua.VM
	testing.expect(t, slua.init(&vm, {db = &db}), "VM init")
	defer slua.destroy(&vm)
	testing.expect(t, slua.do_string(&vm, `local world = require("skymod.world")
		assert(world._is_condition("Actor", "IsSprinting"), "a bool stub")
		assert(not world._is_condition("Actor", "GetEquippedShout"), "an implemented native")
		assert(not world._is_condition("Actor", "GetWarmthRating"), "no condition of that name")
		assert(world.Actor.IsSprinting(ref(1)) == false, "condition stand-in without a world")
		assert(world.Form.GetGoldValue("no_such_form") == 0, "string ref arg without a world")
		local strict = setmetatable({}, { __index = function() error("should not fire") end })
		assert(ref(1) ~= strict, "papyrus_form rawgets .form")
		for class, natives in pairs(world._manifest) do
			for fn, ret in pairs(natives) do
				local number = ret == "b" or ret == "i" or ret == "f"
				local want = number and not world._is_implemented(class, fn) and __has_condition(fn)
				assert(world._is_condition(class, fn) == want, class .. "." .. fn)
			end
		end`), "conditions stand in for bool and number stubs alone")
}
