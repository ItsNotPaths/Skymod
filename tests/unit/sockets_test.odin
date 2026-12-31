package unit_tests

import "core:math"
import "core:math/linalg"
import "core:testing"
import "../../src/gamedb"
import smath "../../src/math"
import "../../src/worldstate"

@(private = "file") FEET :: [3]f32{100, -200, 50}
@(private = "file") NAMES :: [?]string{"chest", "mouth", "hand.right", "hand.left", "weapon.tip", "head", "feet"}

@(private = "file")
Stage :: struct {
	db:    gamedb.DB,
	ws:    worldstate.World_State,
	actor: gamedb.Form_ID,
}

// stage_init places a human-sized actor at FEET. The caller destroys s.ws.
@(private = "file")
stage_init :: proc(s: ^Stage, yaw: f32 = 0, base: gamedb.Form_ID = 0x100) {
	worldstate.init(&s.ws)
	s.actor = worldstate.create_ref(&s.ws, base, 0, FEET, {0, 0, yaw}, 1)
}

@(private = "file")
socket :: proc(t: ^testing.T, s: ^Stage, name: string, loc := #caller_location) -> worldstate.Socket {
	sock, ok := worldstate.actor_socket(&s.ws, &s.db, s.actor, name)
	testing.expectf(t, ok, "%q is a socket", name, loc = loc)
	return sock
}

@(private = "file")
expect_vec :: proc(t: ^testing.T, got, want: [3]f32, what: string, loc := #caller_location) {
	testing.expectf(t, linalg.distance(got, want) < 0.01, "%s: got %v, want %v", what, got, want, loc = loc)
}

// Each socket is where its body part is, on an actor that faces +Y (its right is +X).
@(test)
test_sockets_layout :: proc(t: ^testing.T) {
	s: Stage
	stage_init(&s)
	defer worldstate.destroy(&s.ws)

	box := worldstate.actor_box(&s.ws, &s.db, s.actor)
	for name in NAMES {
		sock := socket(t, &s, name)
		expect_vec(t, sock.dir, {0, 1, 0}, name)
		up := sock.pos.z - FEET.z
		testing.expectf(t, up >= 0 && up <= box[1].z - box[0].z, "%s is between the feet and the top", name)
	}

	chest, mouth, head := socket(t, &s, "chest").pos, socket(t, &s, "mouth").pos, socket(t, &s, "head").pos
	right, left, tip := socket(t, &s, "hand.right").pos, socket(t, &s, "hand.left").pos, socket(t, &s, "weapon.tip").pos
	expect_vec(t, socket(t, &s, "feet").pos, FEET, "feet")
	expect_vec(t, chest, worldstate.actor_chest(&s.ws, &s.db, s.actor), "chest")
	testing.expect(t, mouth.z > chest.z && mouth.y > chest.y, "the mouth is above the chest and forward")
	testing.expect(t, head.z > mouth.z, "the head is above the mouth")
	testing.expect(t, right.x > chest.x && left.x < chest.x, "each hand is on its own side")
	expect_vec(t, (right + left) / 2, {chest.x, right.y, right.z}, "the hands mirror each other")
	testing.expect(t, tip.y > right.y && tip.x > chest.x, "the weapon's tip is past the right hand")
}

// A turned actor's sockets turn with it, the way its model does.
@(test)
test_sockets_turn_with_actor :: proc(t: ^testing.T) {
	still, turned: Stage
	stage_init(&still)
	defer worldstate.destroy(&still.ws)
	stage_init(&turned, math.PI / 2)
	defer worldstate.destroy(&turned.ws)

	expect_vec(t, socket(t, &turned, "chest").dir, {1, 0, 0}, "a quarter turn faces +X")
	model := smath.trs({}, {0, 0, math.PI / 2}, 1)
	for name in NAMES {
		a, b := socket(t, &still, name), socket(t, &turned, name)
		offset := a.pos - FEET
		expect_vec(t, b.pos - FEET, (model * [4]f32{offset.x, offset.y, offset.z, 0}).xyz, name)
		expect_vec(t, b.dir, (model * [4]f32{a.dir.x, a.dir.y, a.dir.z, 0}).xyz, name)
	}
}

@(test)
test_sockets_scale_with_actor :: proc(t: ^testing.T) {
	s: Stage
	stage_init(&s)
	defer worldstate.destroy(&s.ws)

	before: [len(NAMES)]worldstate.Socket
	for name, i in NAMES {before[i] = socket(t, &s, name)}
	worldstate.set_scale(&s.ws, s.actor, 0, 2)
	for name, i in NAMES {
		after := socket(t, &s, name)
		expect_vec(t, after.pos - FEET, (before[i].pos - FEET) * 2, name)
		expect_vec(t, after.dir, before[i].dir, name)
	}
}

// A caller with a bad name still gets a usable point, and can tell.
@(test)
test_sockets_unknown_name_gives_chest :: proc(t: ^testing.T) {
	s: Stage
	stage_init(&s, 1)
	defer worldstate.destroy(&s.ws)

	chest := socket(t, &s, "chest")
	for name in ([]string{"", "tail"}) {
		sock, ok := worldstate.actor_socket(&s.ws, &s.db, s.actor, name)
		testing.expectf(t, !ok, "%q is no socket", name)
		testing.expect_value(t, sock, chest)
	}
}

@(test)
test_sockets_ignore_case :: proc(t: ^testing.T) {
	s: Stage
	stage_init(&s)
	defer worldstate.destroy(&s.ws)
	testing.expect_value(t, socket(t, &s, "Hand.Right"), socket(t, &s, "hand.right"))
}

// An actor whose record gives a flat box gets human-sized sockets, not ones at its feet.
@(test)
test_sockets_flat_bounds :: proc(t: ^testing.T) {
	FLAT :: gamedb.Form_ID(0x200)
	human, flat: Stage
	stage_init(&human)
	defer worldstate.destroy(&human.ws)
	stage_init(&flat, base = FLAT)
	defer worldstate.destroy(&flat.ws)
	flat.db.actors = make(map[gamedb.Form_ID]gamedb.Actor_Base, context.temp_allocator)
	flat.db.actors[FLAT] = {bounds = {{-10, -10, 0}, {10, 10, 0}}}
	for st in ([]^Stage{&human, &flat}) {worldstate.set_scale(&st.ws, st.actor, 0, 1.5)}

	for name in NAMES {expect_vec(t, socket(t, &flat, name).pos, socket(t, &human, name).pos, name)}
}
