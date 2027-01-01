package main

// The game's camera: world's camera under its short names, and the point of view on the sim side.

import smath "../math"
import "../physics"
import "../world"
import "../worldstate"

Camera :: world.Camera
CAM_FOV_Y :: world.CAM_FOV_Y
CAM_NEAR :: world.CAM_NEAR
CAM_FAR :: world.CAM_FAR
PITCH_LIMIT :: world.PITCH_LIMIT
LOOK_SENSITIVITY :: world.LOOK_SENSITIVITY

camera_forward :: world.camera_forward
camera_look :: world.camera_look
camera_fly :: world.camera_fly
camera_update :: world.camera_update
camera_ray :: world.camera_ray
camera_view :: world.camera_view
camera_proj :: world.camera_proj
camera_view_proj :: world.camera_view_proj

// The point of view, sim side: the wheel ramps worldstate.Camera.dist, and the tick works out how
// far back the camera fits.

CAMERA_CLEARANCE :: f32(10) // off the wall that pulled the camera in

// tick_view moves the camera a notch for each ZoomIn and ZoomOut since the last tick.
tick_view :: proc(g: ^Game) {
	in_, was := g.sim.input, g.sim.input_was
	if in_.in_menu || g.sim.interact.grabbing {return} // the grab's wheel sets its reach
	for _ in was.zoom_in ..< in_.zoom_in {worldstate.zoom(&g.sim.ws.camera, out = false)}
	for _ in was.zoom_out ..< in_.zoom_out {worldstate.zoom(&g.sim.ws.camera, out = true)}
}

// camera_boom is how far behind `head` the camera sits: its dist, pulled in before the first solid
// body behind the head.
camera_boom :: proc(g: ^Game, head: smath.Vec3) -> f32 {
	dist := g.sim.ws.camera.dist
	if dist == 0 || g.sim.noclip || g.sim.cur_phys == nil {return 0}
	for h in physics.ray_hits(g.sim.cur_phys, head, head - g.sim.input.aim_dir * dist) {
		if h.owner == u64(g.sim.ws.player) || h.owner == u64(worldstate.resolve(&g.sim.ws, g.sim.ws.camera.target)) {continue}
		return max(h.fraction * dist - CAMERA_CLEARANCE, 0)
	}
	return dist
}
