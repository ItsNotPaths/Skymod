package worldstate

import "core:math"
import "core:strings"
import "../gamedb"

// Socket is a named point on an actor and the way it faces.
Socket :: struct {
	pos: [3]f32,
	dir: [3]f32, // unit, world space
}

// Socket_Offset places a socket from the feet: `up` and `reach` in actor heights, `right` and
// `forward` in actor radii.
@(private = "file")
Socket_Offset :: struct {
	name:                      string,
	up, right, forward, reach: f32,
}

@(private = "file")
CHEST :: Socket_Offset{name = "chest", up = 0.70}

@(private = "file", rodata)
SOCKETS := [?]Socket_Offset {
	CHEST,
	{name = "feet"},
	{name = "mouth", up = 0.88, forward = 0.55},
	{name = "head", up = 0.92},
	{name = "hand.right", up = 0.65, right = 0.85, forward = 0.50},
	{name = "hand.left", up = 0.65, right = -0.85, forward = 0.50},
	{name = "weapon.tip", up = 0.68, right = 0.85, forward = 0.50, reach = 0.50},
}

// actor_facing is the level unit vector an actor faces: +Y at yaw 0, clockwise from above.
actor_facing :: proc(ws: ^World_State, db: ^gamedb.DB, actor: Form_ID) -> [3]f32 {
	yaw := ref_rot(ws, db, actor).z
	return {math.sin(yaw), math.cos(yaw), 0}
}

// actor_socket finds a socket by name, in any case. An unknown name gives the chest and false.
actor_socket :: proc(ws: ^World_State, db: ^gamedb.DB, actor: Form_ID, name: string) -> (Socket, bool) {
	for s in SOCKETS {
		if strings.equal_fold(s.name, name) {return place_socket(ws, db, actor, s), true}
	}
	return place_socket(ws, db, actor, CHEST), false
}

@(private = "file")
place_socket :: proc(ws: ^World_State, db: ^gamedb.DB, actor: Form_ID, s: Socket_Offset) -> Socket {
	box := actor_box(ws, db, actor)
	if box[1].z <= box[0].z { // a flat OBND
		box = gamedb.HUMAN_BOUNDS
		box *= ref_scale(ws, db, actor)
	}
	size := box[1] - box[0]
	height, radius := size.z, max(size.x, size.y) * 0.5
	fwd := actor_facing(ws, db, actor)
	right := [3]f32{fwd.y, -fwd.x, 0}
	offset := right * (s.right * radius) + fwd * (s.forward * radius + s.reach * height) + {0, 0, s.up * height}
	return {ref_pos(ws, db, actor) + offset, fwd}
}
