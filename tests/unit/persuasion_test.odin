package unit_tests

// Requirements for persuasion, intimidation, bribery, text tags, Lua verbs, and save round-trips.

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import "../../src/conditions"
import "../../src/dialogue"
import "../../src/formid"
import "../../src/gamedb"
import "../../src/records"
import slua "../../src/script/lua"
import "../../src/worldstate"

@(private = "file")
add_perk_entry :: proc(ws: ^worldstate.World_State, perk: worldstate.Form_ID, point: gamedb.Entry_Point, fn: gamedb.Perk_Function, value: f32) {
	entries := make([dynamic]worldstate.Perk_Entry, 1)
	entries[0] = {point = point, func = fn, value = value}
	ws.content.perk_defs[perk] = {name = strings.clone("test_perk"), entries = entries}
	worldstate.perk_add(ws, ws.player, perk)
}

@(test)
test_persuasion_bribe_cost_perk_and_gold :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB

	NPC, PERK :: worldstate.Form_ID(0x101), worldstate.Form_ID(0x201)
	ws.levels[ws.player] = {level = 10}
	ws.levels[NPC] = {level = 20}
	worldstate.av_set_base(&ws, ws.player, "Speechcraft", 40)
	worldstate.av_set_base(&ws, NPC, "Speechcraft", 20)
	worldstate.av_set_base(&ws, NPC, "Morality", 2)

	// max(10 + 20*0.1 - (40 - 20 - 100)*0.03, 0)^1.5 * 1.0 * (2*1.0 + 1) = (14.4)^1.5 * 3 = 163.92...
	want_base := i32(math.pow(f64(14.4), 1.5) * 3.0)
	cost := worldstate.bribe_amount(&ws, &db, NPC)
	testing.expect_value(t, cost, want_base)

	// will_bribe_succeed requires player gold >= bribe_amount.
	worldstate.inv_add(&ws, ws.player, formid.GOLD, cost - 1)
	testing.expect(t, !worldstate.will_bribe_succeed(&ws, &db, NPC), "one gold short fails")
	worldstate.inv_add(&ws, ws.player, formid.GOLD, 1)
	testing.expect(t, worldstate.will_bribe_succeed(&ws, &db, NPC), "exact gold succeeds")

	// Mod_Bribe_Amount perk halves the bribe cost.
	add_perk_entry(&ws, PERK, .Mod_Bribe_Amount, .Multiply_Value, 0.5)
	halved := worldstate.bribe_amount(&ws, &db, NPC)
	testing.expect_value(t, halved, i32(f32(math.pow(f64(14.4), 1.5) * 3.0) * 0.5))

	// Lua Actor.GetBribeAmount reports the same value.
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	testing.expect_value(t, ask(&vm, i32, "Actor", "GetBribeAmount", NPC), halved)
}

@(test)
test_persuasion_intimidate_confidence_tiers_and_perk :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB

	NPC, PERK :: worldstate.Form_ID(0x102), worldstate.Form_ID(0x202)
	// Equal speechcraft => score = 1.0^1.5 * player_level = 10; target_level = 10.
	// Thresholds by confidence tier: 0=0, 1=5, 2=10, 3=15, 4=1000.
	ws.levels[ws.player] = {level = 10}
	ws.levels[NPC] = {level = 10}
	worldstate.av_set_base(&ws, ws.player, "Speechcraft", 30)
	worldstate.av_set_base(&ws, NPC, "Speechcraft", 30)

	expected := [5]bool{true, true, true, false, false}
	for want, tier in expected {
		worldstate.av_set_base(&ws, NPC, "Confidence", f32(tier))
		testing.expectf(t, worldstate.will_intimidate_succeed(&ws, &db, NPC) == want, "tier %d expected %v", tier, want)
	}

	// Mod_Player_Intimidation perk (2x) raises score from 10 to 20, beating Brave (15) but not Foolhardy (1000).
	add_perk_entry(&ws, PERK, .Mod_Player_Intimidation, .Multiply_Value, 2.0)
	worldstate.av_set_base(&ws, NPC, "Confidence", 3)
	testing.expect(t, worldstate.will_intimidate_succeed(&ws, &db, NPC), "2x perk intimidates Brave")
	worldstate.av_set_base(&ws, NPC, "Confidence", 4)
	testing.expect(t, !worldstate.will_intimidate_succeed(&ws, &db, NPC), "Foolhardy still resists")

	// Lua Actor.WillIntimidateSucceed matches.
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	worldstate.av_set_base(&ws, NPC, "Confidence", 3)
	testing.expect_value(t, ask(&vm, bool, "Actor", "WillIntimidateSucceed", NPC), true)
	worldstate.av_set_base(&ws, NPC, "Confidence", 4)
	testing.expect_value(t, ask(&vm, bool, "Actor", "WillIntimidateSucceed", NPC), false)
}

@(test)
test_persuasion_state_exclusion_expiry_and_save :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	db.settings = make(map[string]gamedb.Game_Setting)
	defer delete(db.settings)
	db.settings["iainumberdaystostaybribed"] = i32(2)
	db.settings["iainumberdaystostayintimidated"] = i32(1)

	worldstate.start_clock(&ws, 201, 7, 17, 12, 0)
	start := worldstate.current_day(&ws)
	NPC1, NPC2 :: worldstate.Form_ID(0x301), worldstate.Form_ID(0x302)

	// Bribe queues STORY_BRIBE and lasts through start + 2 days.
	worldstate.set_bribed(&ws, &db, NPC1, true)
	testing.expect(t, worldstate.is_bribed(&ws, NPC1), "bribed on day 0")
	testing.expect(t, !worldstate.is_intimidated(&ws, NPC1), "not intimidated")
	testing.expect_value(t, len(ws.story_events), 1)
	testing.expect(t, ws.story_events[0].type == worldstate.STORY_BRIBE && ws.story_events[0].ref1 == NPC1, "queued STORY_BRIBE")

	// Clearing the non-matching kind does not clear bribed.
	worldstate.set_intimidated(&ws, &db, NPC1, false)
	testing.expect(t, worldstate.is_bribed(&ws, NPC1), "clearing intimidated keeps bribed")

	// Setting intimidated replaces bribed (mutual exclusion) and queues STORY_INTIMIDATE.
	worldstate.set_intimidated(&ws, &db, NPC1, true)
	testing.expect(t, worldstate.is_intimidated(&ws, NPC1), "now intimidated")
	testing.expect(t, !worldstate.is_bribed(&ws, NPC1), "bribed replaced")
	testing.expect_value(t, len(ws.story_events), 2)
	testing.expect(t, ws.story_events[1].type == worldstate.STORY_INTIMIDATE && ws.story_events[1].ref1 == NPC1, "queued STORY_INTIMIDATE")

	// Lua verbs SetBribed/IsBribed and SetIntimidated/IsIntimidated work with default true and explicit false.
	{
		vm: slua.VM
		world_vm(t, &vm, {ws = &ws, db = &db})
		defer world_vm_destroy(&vm)
		NPC3 :: worldstate.Form_ID(0x303)
		tell(&vm, "Actor", "SetBribed", NPC2)
		testing.expect_value(t, ask(&vm, bool, "Actor", "IsBribed", NPC2), true)
		testing.expect_value(t, ask(&vm, bool, "Actor", "IsIntimidated", NPC1), true)
		tell(&vm, "Actor", "SetIntimidated", NPC3)
		testing.expect_value(t, ask(&vm, bool, "Actor", "IsIntimidated", NPC3), true)
		tell(&vm, "Actor", "SetIntimidated", NPC3, false)
		testing.expect_value(t, ask(&vm, bool, "Actor", "IsIntimidated", NPC3), false)
	}

	// v4 save/load round-trip preserves persuasion state and expiry days.
	path := "/tmp/skymod_persuasion_test.skysave"
	defer os.remove(path)
	testing.expect(t, worldstate.save_to_file(&ws, path, {save_number = 1}), "save v4")
	loaded: worldstate.World_State
	worldstate.init(&loaded)
	defer worldstate.destroy(&loaded)
	_, ok := worldstate.load_from_file(&loaded, path)
	testing.expect(t, ok, "load v4")
	testing.expect(t, worldstate.is_intimidated(&loaded, NPC1), "intimidated survives save")
	testing.expect(t, worldstate.is_bribed(&loaded, NPC2), "bribed survives save")
	testing.expect_value(t, worldstate.current_day(&loaded), start)

	// Advance 1 day: both still active (until_day = start + 1 and start + 2).
	worldstate.skip_game_time(&loaded, 24)
	testing.expect(t, worldstate.is_intimidated(&loaded, NPC1), "intimidated still active on day +1")
	testing.expect(t, worldstate.is_bribed(&loaded, NPC2), "bribed still active on day +1")

	// Advance another day (+2 total): intimidated expired, bribed still active.
	worldstate.skip_game_time(&loaded, 24)
	testing.expect(t, !worldstate.is_intimidated(&loaded, NPC1), "intimidated expired on day +2")
	testing.expect(t, worldstate.is_bribed(&loaded, NPC2), "bribed still active on day +2")

	// Advance another day (+3 total): bribed expired.
	worldstate.skip_game_time(&loaded, 24)
	testing.expect(t, !worldstate.is_bribed(&loaded, NPC2), "bribed expired on day +3")

	// Explicit clear removes matching state immediately.
	worldstate.set_bribed(&ws, &db, NPC2, false)
	testing.expect(t, !worldstate.is_bribed(&ws, NPC2), "explicit clear")
}

@(test)
test_persuasion_text_tags_bribe_and_crime_gold :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	db.topics = make(map[gamedb.Form_ID]gamedb.Topic)
	db.infos = make(map[gamedb.Form_ID]gamedb.Info)
	defer {delete(db.topics); delete(db.infos)}

	GUARD, FACTION, Q, TOPIC, INFO :: worldstate.Form_ID(0x401), worldstate.Form_ID(0x402), worldstate.Form_ID(0x403), worldstate.Form_ID(0x404), worldstate.Form_ID(0x405)
	ws.levels[ws.player] = {level = 5}
	ws.levels[GUARD] = {level = 10}
	worldstate.av_set_base(&ws, ws.player, "Speechcraft", 25)
	worldstate.av_set_base(&ws, GUARD, "Speechcraft", 15)
	worldstate.av_set_base(&ws, GUARD, "Morality", 1)

	worldstate.set_crime_faction(&ws, GUARD, FACTION)
	worldstate.set_faction_bounty(&ws, ws.player, FACTION, {violent = 250, nonviolent = 40})

	cost := worldstate.bribe_amount(&ws, &db, GUARD)
	testing.expect(t, cost > 0, "positive bribe cost")

	// Without speaker, tags resolve to 0.
	testing.expect_value(t, worldstate.fill_tags(&ws, &db, "<BribeCost>/<CrimeGold>", Q), "0/0")

	// With speaker, tags resolve to bribe_amount and total crime bounty.
	want := fmt.tprintf("Pay %d gold or %d bounty", cost, 290)
	testing.expect_value(t, worldstate.fill_tags(&ws, &db, "Pay <BribeCost> gold or <CrimeGold> bounty", Q, speaker = GUARD), want)

	// dialogue.prompt and dialogue.line_text pass speaker through.
	responses := []gamedb.Response{{text = "Bounty is <CrimeGold> gold."}}
	db.topics[TOPIC] = {quest = Q}
	db.infos[INFO] = {topic = TOPIC, prompt = "Bribe (<BribeCost> gold)", responses = responses}
	ctx := conditions.Context{ws = &ws, db = &db}
	testing.expect_value(t, dialogue.prompt(&ctx, GUARD, INFO), fmt.tprintf("Bribe (%d gold)", cost))
	testing.expect_value(t, dialogue.line_text(&ctx, GUARD, INFO, 0), "Bounty is 290 gold.")
}

@(test)
test_persuasion_inklib_formula_override :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB

	NPC :: worldstate.Form_ID(0x501)
	ws.levels[ws.player] = {level = 1}
	ws.levels[NPC] = {level = 12}

	MOD :: `{"masters":[],"records":[
		{"verb":"define","kind":"formula","id":"bribe_cost","expr":"target_level * 25 + 7"}
	]}`
	loaded, ok := records.open_memory_editable({{"mod", MOD}})
	testing.expect(t, ok, "open formula mod")
	defer records.close_records(&loaded)

	worldstate.set_records(&ws.content, loaded.state)
	worldstate.load_magic(&ws, &db)

	testing.expect_value(t, worldstate.bribe_amount(&ws, &db, NPC), i32(12 * 25 + 7))
}

@(test)
test_persuasion_conditions :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB

	NPC :: worldstate.Form_ID(0x601)
	ws.levels[ws.player] = {level = 10}
	ws.levels[NPC] = {level = 10}
	worldstate.av_set_base(&ws, ws.player, "Speechcraft", 30)
	worldstate.av_set_base(&ws, NPC, "Speechcraft", 30)
	worldstate.av_set_base(&ws, NPC, "Confidence", 2) // Average: score 10 >= 10

	ctx := conditions.Context{db = &db, ws = &ws, subject = NPC, target = ws.player}
	expect_cond :: proc(t: ^testing.T, ctx: ^conditions.Context, fn: u16, want: f32, msg: string) {
		c := []gamedb.Condition{{function = fn, op = .Equal, value = want}}
		testing.expect(t, conditions.all(ctx, c), msg)
	}

	// CTDA 655 (GetIntimidateSuccess) & CTDA 654 (GetBribeSuccess).
	expect_cond(t, &ctx, 655, 1, "GetIntimidateSuccess true for Average")
	worldstate.av_set_base(&ws, NPC, "Confidence", 3)
	expect_cond(t, &ctx, 655, 0, "GetIntimidateSuccess false for Brave")

	expect_cond(t, &ctx, 654, 0, "GetBribeSuccess false without gold")
	worldstate.inv_add(&ws, ws.player, formid.GOLD, worldstate.bribe_amount(&ws, &db, NPC))
	expect_cond(t, &ctx, 654, 1, "GetBribeSuccess true with gold")

	// CTDA 402 (IsBribedbyPlayer), 116 (IsIntimidatedbyPlayer), 638 (IsInFriendStateWithPlayer).
	expect_cond(t, &ctx, 402, 0, "not bribed initially")
	expect_cond(t, &ctx, 116, 0, "not intimidated initially")
	expect_cond(t, &ctx, 638, 0, "not friend initially")

	worldstate.set_bribed(&ws, &db, NPC, true)
	expect_cond(t, &ctx, 402, 1, "IsBribedbyPlayer true")
	expect_cond(t, &ctx, 638, 1, "bribed counts as friend state")

	worldstate.set_intimidated(&ws, &db, NPC, true)
	expect_cond(t, &ctx, 402, 0, "bribed cleared when intimidated")
	expect_cond(t, &ctx, 116, 1, "IsIntimidatedbyPlayer true")
	expect_cond(t, &ctx, 638, 1, "intimidated counts as friend state")
}
