package unit_tests

// Console REPL (Phase 4) — the native-testing loop itself, tested headless. Proves:
// bare-expression echo, print capture, ref identity + method dispatch through the
// overlay, None as nil, selection-defaulted commands, and the CE preprocessor.
// Synthetic: empty baseline DB, no game files, no imgui.

import "core:strings"
import "core:testing"
import "../../src/gamedb"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/worldstate"
import "../../src/formid"

@(private = "file")
setup :: proc(repl: ^slua.Repl, ws: ^worldstate.World_State, db: ^gamedb.DB) -> bool {
	worldstate.init(ws)
	worldstate.sim_enter()
	return slua.repl_init(repl, script.Call{ws = ws, db = db})
}

@(private = "file")
teardown :: proc(repl: ^slua.Repl, ws: ^worldstate.World_State) {
	slua.repl_destroy(repl)
	worldstate.destroy(ws)
	worldstate.sim_leave()
}

// joined concatenates the captured output lines with '\n' (temp) for easy asserts.
@(private = "file")
joined :: proc(lines: []string) -> string {
	return strings.join(lines, "\n", context.temp_allocator)
}

@(test)
test_repl_expression_echo :: proc(t: ^testing.T) {
	repl: slua.Repl
	ws: worldstate.World_State
	db: gamedb.DB
	testing.expect(t, setup(&repl, &ws, &db), "repl init")
	defer teardown(&repl, &ws)

	testing.expect_value(t, joined(slua.repl_eval(&repl, "1 + 2")), "3")
	testing.expect_value(t, joined(slua.repl_eval(&repl, `print("hi")`)), "hi")
	// An error is captured, not thrown.
	out := joined(slua.repl_eval(&repl, "nope("))
	testing.expect(t, strings.has_prefix(out, "!"), "syntax error captured")
}

@(test)
test_repl_ref_identity_and_dispatch :: proc(t: ^testing.T) {
	repl: slua.Repl
	ws: worldstate.World_State
	db: gamedb.DB
	testing.expect(t, setup(&repl, &ws, &db), "repl init")
	defer teardown(&repl, &ws)

	// The player global and Game.GetPlayer() are the SAME cached userdata → == holds.
	testing.expect_value(t, joined(slua.repl_eval(&repl, "player == Game.GetPlayer()")), "true")

	// A dotted CE line runs the method on the ref and writes the overlay.
	slua.repl_eval(&repl, "player.disable")
	d, found := worldstate.get(&ws, ws.player)
	testing.expect(t, found && .Disabled in d.live && d.disabled, "player.disable wrote overlay")
}

@(test)
test_repl_none_absorption :: proc(t: ^testing.T) {
	repl: slua.Repl
	ws: worldstate.World_State
	db: gamedb.DB
	testing.expect(t, setup(&repl, &ws, &db), "repl init")
	defer teardown(&repl, &ws)

	// None is nil, so a method call on it is an error the console prints.
	testing.expect_value(t, joined(slua.repl_eval(&repl, "None")), "nil")
	testing.expect(t, strings.has_prefix(joined(slua.repl_eval(&repl, "None:Whatever()")), "! "), "a call on None prints an error")
	// ref(0) is nil (a null form reads as None everywhere).
	testing.expect_value(t, joined(slua.repl_eval(&repl, "ref(0)")), "nil")
}

@(test)
test_repl_selection_default :: proc(t: ^testing.T) {
	repl: slua.Repl
	ws: worldstate.World_State
	db: gamedb.DB
	testing.expect(t, setup(&repl, &ws, &db), "repl init")
	defer teardown(&repl, &ws)

	// cmd.disable() with no arg acts on the current selection (CE semantics).
	form := script.Form_ID(0x0004_4444)
	slua.repl_set_selection(&repl, form)
	slua.repl_eval(&repl, "cmd.disable()")
	d, found := worldstate.get(&ws, form)
	testing.expect(t, found && .Disabled in d.live, "cmd.disable() targeted the selection")

	// The native ALSO enqueues the form for deferred live-apply (decision #3): the overlay write
	// alone is invisible; this is what makes the app's per-frame drain hide the resident instance.
	pending := worldstate.pending_scene(&ws)
	found_pending := false
	for f in pending {
		if f == form {found_pending = true}
	}
	testing.expect(t, found_pending, "disable enqueued the form for deferred scene-apply")

	// A ref echoes as [Class 0xFORMID …]; the selection's id shows up in tostring.
	out := joined(slua.repl_eval(&repl, "sel"))
	testing.expect(t, strings.contains(out, "00044444"), "sel prints its form id")

	// End-to-end CE wiring: a BARE `enable` (no parens) preprocesses to cmd.enable()
	// → overlay, flipping the Disabled delta off.
	slua.repl_eval(&repl, "enable")
	d2, _ := worldstate.get(&ws, form)
	testing.expect(t, .Disabled in d2.live && !d2.disabled, "bare CE `enable` re-enabled the selection")

	// `prid <id>` selects a ref by form id (the preprocessor wraps the hex in ref()).
	slua.repl_eval(&repl, "prid 0x000539a8")
	sout := joined(slua.repl_eval(&repl, "sel"))
	testing.expect(t, strings.contains(sout, "000539A8"), "prid selected the ref by id")
}

// End-to-end quest dispatch: a bare form handle whose gamedb kind is Quest resolves methods up the
// {Quest, Form} chain — the console path for save debugging. Without the form-kind map, GetCurrentStageID
// would miss the object-ref chain and be an unknown method.
@(test)
test_repl_quest_dispatch :: proc(t: ^testing.T) {
	repl: slua.Repl
	ws: worldstate.World_State
	// A DB that classifies one form as a Quest (form_kinds is a plain field — no full ESM build needed).
	quest := gamedb.Form_ID(0x000C_0DE0)
	db: gamedb.DB
	db.form_kinds = make(map[gamedb.Form_ID]gamedb.Form_Kind)
	db.form_kinds[quest] = .Quest
	defer delete(db.form_kinds)

	testing.expect(t, setup(&repl, &ws, &db), "repl init")
	defer teardown(&repl, &ws)

	// Set a stage through a bare quest handle, then read it back — routes to Quest.*, not ObjectReference.
	slua.repl_eval(&repl, "q = ref(0x000C0DE0)")
	slua.repl_eval(&repl, `cmd.call(q, "SetCurrentStageID", 30)`)
	testing.expect_value(t, worldstate.quest_stage(&ws, quest), u16(30))
	testing.expect_value(t, joined(slua.repl_eval(&repl, `cmd.call(q, "GetCurrentStageID")`)), "30")
	// The skymod extension is reachable the same way.
	slua.repl_eval(&repl, `cmd.call(q, "SetCurrentStageID", 20)`)
	testing.expect_value(t, joined(slua.repl_eval(&repl, `cmd.call(q, "GetCurrentStageID")`)), "30") // highest
	testing.expect_value(t, joined(slua.repl_eval(&repl, `cmd.call(q, "GetRecentStageID")`)), "20") // last-set
}

// Each built-in verb runs as a player types it, on the ref it names or on the selection.
@(test)
test_repl_verbs :: proc(t: ^testing.T) {
	repl: slua.Repl
	ws: worldstate.World_State
	BOX, QUEST :: gamedb.Form_ID(0x44444), gamedb.Form_ID(0xC0DE0)
	db: gamedb.DB
	db.form_kinds = make(map[gamedb.Form_ID]gamedb.Form_Kind, context.temp_allocator)
	db.form_kinds[QUEST] = .Quest
	testing.expect(t, setup(&repl, &ws, &db), "repl init")
	defer teardown(&repl, &ws)

	testing.expect_value(t, joined(slua.repl_eval(&repl, "disable")), "! no ref: nothing is selected")
	slua.repl_set_selection(&repl, BOX)
	slua.repl_eval(&repl, "setscale 2")
	testing.expect_value(t, joined(slua.repl_eval(&repl, "getscale")), "2.0")

	testing.expect(t, !strings.has_prefix(joined(slua.repl_eval(&repl, "setstage 0xC0DE0 30")), "!"), "setstage")
	testing.expect_value(t, joined(slua.repl_eval(&repl, "getstage 0xC0DE0")), "30")
	for line in ([]string{"startquest 0xC0DE0", "completequest 0xC0DE0", "stopquest 0xC0DE0", "resetquest 0xC0DE0", "moveto player", "kill", "delete"}) {
		out := joined(slua.repl_eval(&repl, line))
		testing.expectf(t, !strings.has_prefix(out, "!"), "%s: %s", line, out)
	}
}

@(test)
test_preprocess_ce_shapes :: proc(t: ^testing.T) {
	tmp := context.temp_allocator
	// No-arg toggles + help.
	testing.expect_value(t, slua.preprocess("tcl", tmp), "cmd.noclip()")
	testing.expect_value(t, slua.preprocess("TGM", tmp), "cmd.god()")
	testing.expect_value(t, slua.preprocess("help", tmp), "cmd.help()")
	// Bare CE selection verbs → cmd.* (act on sel).
	testing.expect_value(t, slua.preprocess("disable", tmp), "cmd.disable()")
	testing.expect_value(t, slua.preprocess("markfordelete", tmp), "cmd.delete()")
	testing.expect_value(t, slua.preprocess("setscale 2", tmp), "cmd.scale(2)")
	// Ref-arg CE commands: bare hex args wrap in ref(); decimals pass through.
	testing.expect_value(t, slua.preprocess("moveto 0x14", tmp), "cmd.moveto(ref(0x14))")
	testing.expect_value(t, slua.preprocess("prid 0x1a26f", tmp), "cmd.prid(ref(0x1a26f))")
	testing.expect_value(t, slua.preprocess("setstage MQ101 10", tmp), `cmd.setstage(ref("MQ101"), 10)`)
	testing.expect_value(t, slua.preprocess("moveto player", tmp), "cmd.moveto(player)")
	// Bare hex alone echoes a ref.
	testing.expect_value(t, slua.preprocess("0x1a26f", tmp), "ref(0x1a26f)")
	// Dotted obj.method with a hex form arg + a decimal count.
	testing.expect_value(t, slua.preprocess("player.additem 0xf 100", tmp), `cmd.call(player, "additem", ref(0xf), 100)`)
	testing.expect_value(t, slua.preprocess("sel.setscale 2", tmp), `cmd.call(sel, "setscale", 2)`)
	testing.expect_value(t, slua.preprocess("0x1a26f.disable", tmp), `cmd.call(ref(0x1a26f), "disable")`)
	// Anything Lua-shaped ('(' or '=') passes through untouched — never mangled.
	testing.expect_value(t, slua.preprocess("print(1+2)", tmp), "print(1+2)")
	testing.expect_value(t, slua.preprocess("cmd.disable(sel)", tmp), "cmd.disable(sel)")
	testing.expect_value(t, slua.preprocess("x = 5", tmp), "x = 5")
}

// `wait <hours>` skips game time and prints the new date; the skip is owed to the next tick.
@(test)
test_repl_wait :: proc(t: ^testing.T) {
	repl: slua.Repl
	ws: worldstate.World_State
	db: gamedb.DB
	testing.expect(t, setup(&repl, &ws, &db), "repl init")
	defer teardown(&repl, &ws)

	worldstate.start_clock(&ws, 201, 7, 17, 8, 1)
	testing.expect_value(t, joined(slua.repl_eval(&repl, "time")), "17 Last Seed, 4E 201, 08:00")
	testing.expect_value(t, joined(slua.repl_eval(&repl, "wait 24.5")), "18 Last Seed, 4E 201, 08:30")
	testing.expect_value(t, ws.clock.skipped, 24.5)
}
