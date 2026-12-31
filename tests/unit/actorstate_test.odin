package unit_tests

import "core:mem"
import "core:testing"
import "../../src/actorstate"

// Names get fixed IDs; an actor sits and stands at once by default; every change is recorded for the host.
@(test)
test_actorstate_model :: proc(t: ^testing.T) {
	m: actorstate.Model
	actorstate.init(&m)
	defer actorstate.destroy(&m)
	testing.expect_value(t, actorstate.state_id(&m, "Sneak"), actorstate.SNEAK)
	dodge := actorstate.state_id(&m, "DodgeRoll")
	testing.expect_value(t, actorstate.state_name(&m, dodge), "DodgeRoll")

	testing.expect(t, actorstate.request(&m, 0xA1, actorstate.SIT), "granted")
	testing.expect_value(t, actorstate.sit_state(&m, 0xA1), actorstate.SEATED)
	actorstate.leave(&m, 0xA1, actorstate.SNEAK)
	testing.expect_value(t, actorstate.current(&m, 0xA1), actorstate.SIT) // leaving a state it is not in does nothing
	actorstate.reset(&m, 0xA1)
	testing.expect_value(t, actorstate.current(&m, 0xA1), actorstate.STAND)

	changes: [dynamic]actorstate.Change
	defer delete(changes)
	actorstate.drain(&m, &changes)
	testing.expect_value(t, len(changes), 2)
	testing.expect_value(t, changes[1], actorstate.Change{0xA1, actorstate.SIT, actorstate.STAND})
	testing.expect_value(t, len(m.changes), 0)
}

@(private = "file")
ACTOR :: actorstate.Form_ID(0xA1)

@(private = "file")
define_swing :: proc(m: ^actorstate.Model) -> actorstate.State_ID {
	return actorstate.define_state(m, {name = "Swing", layer = .Action})
}

@(private = "file")
define_dodge :: proc(m: ^actorstate.Model) -> actorstate.State_ID {
	return actorstate.define_state(m, {name = "DodgeRoll", layer = .Action, duration = 0.4, can_interrupt = false, behavior_id = "state/dodge_roll"})
}

// The seat states with their ways in and out, as a data file would set them.
@(private = "file")
define_seat_transitions :: proc(m: ^actorstate.Model) {
	actorstate.define_state(m, {name = "SitDown", blocks_movement = true, duration = 0.3, sit_step = 2})
	actorstate.define_state(m, {name = "StandUp", blocks_movement = true, duration = 0.3, sit_step = 4})
	actorstate.define_state(m, {name = "WakeUp", blocks_movement = true, can_interrupt = false, duration = 0.5, sleep_step = 4})
	sit, _ := actorstate.state_def(m, actorstate.SIT)
	sit.enter_via, sit.exit_via = actorstate.SIT_DOWN, actorstate.STAND_UP
	actorstate.define_state(m, sit)
	sleep, _ := actorstate.state_def(m, actorstate.SLEEP)
	sleep.exit_via = actorstate.WAKE_UP
	actorstate.define_state(m, sleep)
}

// An actor sneaks, swings and sits at the same time; the end of one leaves the others.
@(test)
test_actorstate_layers_overlap :: proc(t: ^testing.T) {
	m: actorstate.Model
	actorstate.init(&m)
	defer actorstate.destroy(&m)
	swing := define_swing(&m)

	testing.expect(t, actorstate.request(&m, ACTOR, actorstate.SNEAK), "sneaks")
	testing.expect(t, actorstate.request(&m, ACTOR, swing), "swings while sneaking")
	testing.expect(t, actorstate.active(&m, ACTOR, actorstate.SNEAK) && actorstate.active(&m, ACTOR, swing), "both run")
	testing.expect(t, actorstate.active(&m, ACTOR, actorstate.STAND), "still on its feet")
	testing.expect_value(t, actorstate.layer_state(&m, ACTOR, .Action), swing)
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.SNEAK)

	actorstate.leave(&m, ACTOR, swing)
	testing.expect(t, actorstate.active(&m, ACTOR, actorstate.SNEAK) && !actorstate.active(&m, ACTOR, swing), "only the swing ends")

	testing.expect(t, actorstate.request(&m, ACTOR, actorstate.SIT), "sits while sneaking")
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.SIT)
	testing.expect(t, !actorstate.active(&m, ACTOR, actorstate.STAND), "seated")
	testing.expect(t, actorstate.request(&m, ACTOR, actorstate.STAND), "gets up")
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.SNEAK)
}

// A sleeper cannot swing or sneak, and falling asleep ends both. A state that cannot be interrupted keeps the actor awake.
@(test)
test_actorstate_sleep_blocks_layers :: proc(t: ^testing.T) {
	m: actorstate.Model
	actorstate.init(&m)
	defer actorstate.destroy(&m)
	swing, dodge := define_swing(&m), define_dodge(&m)

	actorstate.request(&m, ACTOR, actorstate.SNEAK)
	actorstate.request(&m, ACTOR, dodge)
	testing.expect(t, !actorstate.request(&m, ACTOR, actorstate.SLEEP), "no sleep in the middle of a dodge")
	testing.expect(t, actorstate.active(&m, ACTOR, actorstate.SNEAK), "a refusal changes nothing")
	actorstate.leave(&m, ACTOR, dodge)
	actorstate.request(&m, ACTOR, swing)
	testing.expect(t, actorstate.request(&m, ACTOR, actorstate.SLEEP), "sleeps")
	testing.expect(t, !actorstate.active(&m, ACTOR, actorstate.SNEAK) && !actorstate.active(&m, ACTOR, swing), "sleep ends the sneak and the swing")

	changes: [dynamic]actorstate.Change
	defer delete(changes)
	actorstate.drain(&m, &changes)
	testing.expect(t, !actorstate.request(&m, ACTOR, swing), "no swing asleep")
	testing.expect(t, !actorstate.request(&m, ACTOR, actorstate.SNEAK), "no sneak asleep")
	actorstate.drain(&m, &changes)
	testing.expect_value(t, len(changes), 0)
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.SLEEP)
}

// Sitting down and getting up run as timed steps, with the values GetSitState gives them.
@(test)
test_actorstate_sit_steps :: proc(t: ^testing.T) {
	m: actorstate.Model
	actorstate.init(&m)
	defer actorstate.destroy(&m)
	define_seat_transitions(&m)

	testing.expect(t, actorstate.request(&m, ACTOR, actorstate.SIT), "granted")
	testing.expect_value(t, actorstate.sit_state(&m, ACTOR), 2)
	actorstate.tick(&m, 0.1)
	testing.expect(t, actorstate.request(&m, ACTOR, actorstate.SIT), "asking again is granted")
	actorstate.tick(&m, 0.25)
	testing.expect_value(t, actorstate.sit_state(&m, ACTOR), actorstate.SEATED) // asking again did not start it over
	actorstate.tick(&m, 10)
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.SIT)
	actorstate.leave(&m, ACTOR, actorstate.SIT)
	testing.expect_value(t, actorstate.sit_state(&m, ACTOR), 4)
	actorstate.tick(&m, 0.3)
	testing.expect_value(t, actorstate.sit_state(&m, ACTOR), 0)
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.STAND)

	changes: [dynamic]actorstate.Change
	defer delete(changes)
	actorstate.drain(&m, &changes)
	want := [?]actorstate.State_ID{actorstate.STAND, actorstate.SIT_DOWN, actorstate.SIT, actorstate.STAND_UP, actorstate.STAND}
	if testing.expect_value(t, len(changes), len(want) - 1) {
		for c, i in changes {testing.expect_value(t, c, actorstate.Change{ACTOR, want[i], want[i + 1]})}
	}
}

// An actor that gives up a seat on its way into it does not end up seated.
@(test)
test_actorstate_leave_on_the_way_in :: proc(t: ^testing.T) {
	m: actorstate.Model
	actorstate.init(&m)
	defer actorstate.destroy(&m)
	define_seat_transitions(&m)

	actorstate.request(&m, ACTOR, actorstate.SIT)
	actorstate.leave(&m, ACTOR, actorstate.SIT)
	actorstate.tick(&m, 0.3)
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.STAND)

	actorstate.request(&m, ACTOR, actorstate.SIT)
	testing.expect(t, actorstate.request(&m, ACTOR, actorstate.STAND), "sitting down can be interrupted")
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.STAND)
}

// A sleeper gets out of bed before it stands, moves, or sits somewhere else.
@(test)
test_actorstate_wake_up :: proc(t: ^testing.T) {
	m: actorstate.Model
	actorstate.init(&m)
	defer actorstate.destroy(&m)
	define_seat_transitions(&m)

	actorstate.request(&m, ACTOR, actorstate.SLEEP)
	testing.expect_value(t, actorstate.sleep_state(&m, ACTOR), actorstate.SEATED)
	testing.expect(t, actorstate.request(&m, ACTOR, actorstate.STAND), "granted")
	testing.expect_value(t, actorstate.sleep_state(&m, ACTOR), 4)
	testing.expect(t, !actorstate.can_move(&m, ACTOR), "still in bed")
	testing.expect(t, !actorstate.request(&m, ACTOR, actorstate.SIT), "waking up is not interrupted")
	actorstate.tick(&m, 0.5)
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.STAND)
	testing.expect(t, actorstate.can_move(&m, ACTOR), "up")

	actorstate.request(&m, ACTOR, actorstate.SLEEP)
	actorstate.request(&m, ACTOR, actorstate.SIT)
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.WAKE_UP)
	actorstate.tick(&m, 0.5)
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.SIT_DOWN)
	actorstate.tick(&m, 0.3)
	testing.expect_value(t, actorstate.current(&m, ACTOR), actorstate.SIT)
}

// A mod's dodge roll holds its layer until its time is over; a reset still stops it.
@(test)
test_actorstate_dodge_roll :: proc(t: ^testing.T) {
	m: actorstate.Model
	actorstate.init(&m)
	defer actorstate.destroy(&m)
	swing, dodge := define_swing(&m), define_dodge(&m)

	testing.expect(t, actorstate.request(&m, ACTOR, dodge), "rolls")
	testing.expect(t, !actorstate.request(&m, ACTOR, swing), "no swing during the roll")
	actorstate.tick(&m, 0.2)
	testing.expect(t, actorstate.active(&m, ACTOR, dodge), "still rolling")
	actorstate.tick(&m, 0.25)
	testing.expect(t, !actorstate.active(&m, ACTOR, dodge), "over")
	testing.expect(t, actorstate.request(&m, ACTOR, swing), "swings after the roll")

	testing.expect(t, actorstate.request(&m, ACTOR, dodge), "a swing can be interrupted")
	actorstate.request(&m, ACTOR, actorstate.SNEAK)
	actorstate.reset(&m, ACTOR)
	for layer in actorstate.Layer {testing.expect_value(t, actorstate.layer_state(&m, ACTOR, layer), actorstate.STAND)}
}

// States limit speed and action together, and an undefined property limits nothing.
@(test)
test_actorstate_properties :: proc(t: ^testing.T) {
	m: actorstate.Model
	actorstate.init(&m)
	defer actorstate.destroy(&m)
	swing, dodge := define_swing(&m), define_dodge(&m)
	carry := actorstate.define_state(&m, {name = "Carry", speed_mult = 0.5, blocks_layers = {.Action}})

	actorstate.leave(&m, ACTOR, actorstate.SNEAK) // a standing actor has nothing to leave
	testing.expect_value(t, actorstate.effective_speed_mult(&m, ACTOR), 1)
	testing.expect(t, actorstate.can_move(&m, ACTOR) && actorstate.can_act(&m, ACTOR), "standing is free")
	actorstate.request(&m, ACTOR, swing)
	testing.expect_value(t, actorstate.effective_speed_mult(&m, ACTOR), 1)
	actorstate.request(&m, ACTOR, actorstate.SNEAK)
	testing.expect_value(t, actorstate.effective_speed_mult(&m, ACTOR), 0.6)
	actorstate.request(&m, ACTOR, carry)
	testing.expect_value(t, actorstate.effective_speed_mult(&m, ACTOR), f32(0.6) * 0.5)
	testing.expect(t, !actorstate.can_act(&m, ACTOR) && !actorstate.request(&m, ACTOR, swing), "hands full")
	actorstate.request(&m, ACTOR, actorstate.SIT)
	testing.expect_value(t, actorstate.effective_speed_mult(&m, ACTOR), 0)
	testing.expect(t, !actorstate.can_move(&m, ACTOR) && actorstate.can_act(&m, ACTOR), "seated")
	actorstate.request(&m, ACTOR, actorstate.SLEEP)
	testing.expect_value(t, actorstate.effective_speed_mult(&m, ACTOR), 0)
	testing.expect(t, !actorstate.can_move(&m, ACTOR) && !actorstate.can_act(&m, ACTOR), "asleep")

	def, ok := actorstate.state_def(&m, dodge)
	testing.expect(t, ok, "defined")
	testing.expect_value(t, def.behavior_id, "state/dodge_roll")
	_, ok = actorstate.state_def(&m, 999)
	testing.expect(t, !ok && !actorstate.request(&m, ACTOR, 999), "no such state")
}

// A save keeps every layer of an actor by name, and loading records no change. Nothing leaks, also when a state is defined again.
@(test)
test_actorstate_save_layers :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		m, loaded: actorstate.Model
		actorstate.init(&m)
		defer actorstate.destroy(&m)
		actorstate.init(&loaded)
		defer actorstate.destroy(&loaded)

		define_seat_transitions(&m)
		define_swing(&loaded) // the mod's states get other IDs in the next session
		dodge, loaded_dodge := define_dodge(&m), define_dodge(&loaded)
		testing.expect(t, dodge != loaded_dodge, "IDs differ")
		def, _ := actorstate.state_def(&m, dodge)
		testing.expect_value(t, actorstate.define_state(&m, def), dodge)

		actorstate.request(&m, ACTOR, actorstate.SIT)
		actorstate.tick(&m, 0.3)
		actorstate.request(&m, ACTOR, actorstate.SNEAK)
		actorstate.request(&m, ACTOR, dodge)
		actorstate.request(&m, 0xB2, actorstate.SNEAK)
		actorstate.leave(&m, 0xB2, actorstate.SNEAK)

		rows := actorstate.saved(&m)
		testing.expect_value(t, len(rows), 3) // B2 stands
		for row in rows {actorstate.restore(&loaded, row)}
		testing.expect_value(t, actorstate.layer_state(&loaded, ACTOR, .Posture), actorstate.SIT)
		testing.expect_value(t, actorstate.layer_state(&loaded, ACTOR, .Overlay), actorstate.SNEAK)
		testing.expect_value(t, actorstate.layer_state(&loaded, ACTOR, .Action), loaded_dodge)
		testing.expect_value(t, len(loaded.changes), 0)
	}
	testing.expect_value(t, len(track.allocation_map), 0)
	testing.expect_value(t, len(track.bad_free_array), 0)
}
