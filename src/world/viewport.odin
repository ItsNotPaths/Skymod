package world

// The camera, and the one way to draw a scene through it. The game and the editor both call
// render_viewport. Z-up, right-handed (as Skyrim is); yaw turns about +Z.

import "core:math"
import "core:time"
import "../gamedb"
import smath "../math"
import "../render"

Camera :: struct {
	pos:   smath.Vec3,
	yaw:   f32, // radians about +Z
	pitch: f32, // radians, clamped off the poles
}

CAM_FOV_Y :: f32(1.22173) // 70°
// Native Skyrim units (≈70/m): near/far span a whole interior, move speed is a few
// metres/s. D32_FLOAT depth keeps this range precise.
CAM_NEAR :: f32(5.0)
// Far reaches across the streamed/LOD world so distant terrain is visible (≈64 cells).
// The 5..262144 span (~52000:1) would starve distant depth under a forward mapping; we use
// REVERSED-Z (perspective_rh_zo_rev) on the FLOAT depth buffer instead, which spreads
// precision ~uniformly across the range and kills the distant LOD/terrain/water z-fighting.
CAM_FAR :: f32(262144.0)
PITCH_LIMIT :: f32(1.55334) // ~89°
LOOK_SENSITIVITY :: f32(0.0025)
MOVE_SPEED :: f32(400.0)
FAST_MULT :: f32(6.0)

camera_forward :: proc(c: Camera) -> smath.Vec3 {
	cp := math.cos(c.pitch)
	return {cp * math.cos(c.yaw), cp * math.sin(c.yaw), math.sin(c.pitch)}
}

// camera_look applies mouse look. `look` is mouse delta px. Aiming is not simulation — it
// runs every rendered frame, never on the fixed tick, or the view quantizes to 60 Hz.
camera_look :: proc(c: ^Camera, look: [2]f32) {
	c.yaw -= look.x * LOOK_SENSITIVITY
	c.pitch = clamp(c.pitch - look.y * LOOK_SENSITIVITY, -PITCH_LIMIT, PITCH_LIMIT)
}

// camera_fly moves the free camera. `move` is per-axis input in [-1,1]: x=forward, y=right,
// z=up. No solver, so it runs at render rate and needs no interpolation.
camera_fly :: proc(c: ^Camera, move: smath.Vec3, fast: bool, dt: f32) {
	fwd := camera_forward(c^)
	right := smath.normalize3(smath.cross3(fwd, {0, 0, 1}))
	up := smath.Vec3{0, 0, 1}
	step := MOVE_SPEED * (FAST_MULT if fast else 1) * dt
	c.pos += smath.scale3(fwd, move.x * step)
	c.pos += smath.scale3(right, move.y * step)
	c.pos += smath.scale3(up, move.z * step)
}

// camera_update is look + fly together, for the standalone test harnesses that have no tick loop.
camera_update :: proc(c: ^Camera, move: smath.Vec3, look: [2]f32, fast: bool, dt: f32) {
	camera_look(c, look)
	camera_fly(c, move, fast, dt)
}

// camera_ray builds a world-space ray (origin at the eye) through a screen point given in
// normalized device coords (`ndc`: x right, y up, both [-1,1]). Derived from the camera
// basis + FOV so it matches perspective_rh_zo exactly — used to pick the model under the
// mouse cursor (no matrix inverse needed).
camera_ray :: proc(c: Camera, aspect: f32, ndc: [2]f32) -> (origin, dir: smath.Vec3) {
	fwd := camera_forward(c)
	right := smath.normalize3(smath.cross3(fwd, {0, 0, 1}))
	up := smath.cross3(right, fwd) // camera up (matches look_at_rh's u)
	ty := math.tan(CAM_FOV_Y * 0.5)
	tx := ty * aspect
	d := fwd + smath.scale3(right, ndc.x * tx) + smath.scale3(up, ndc.y * ty)
	return c.pos, smath.normalize3(d)
}

camera_view_proj :: proc(c: Camera, aspect: f32) -> smath.Mat4 {
	return camera_proj(aspect) * camera_view(c)
}

camera_view :: proc(c: Camera) -> smath.Mat4 {
	return smath.look_at_rh(c.pos, c.pos + camera_forward(c), {0, 0, 1})
}

camera_proj :: proc(aspect: f32) -> smath.Mat4 {
	return smath.perspective_rh_zo_rev(CAM_FOV_Y, aspect, CAM_NEAR, CAM_FAR)
}

// ── the viewport ─────────────────────────────────────────────────────────────

SKY_COLOR :: [4]f32{0.45, 0.58, 0.78, 1.0} // the clear colour behind the world (no sky yet)

// Viewport_Prof adds up the milliseconds that each exterior pass takes to record.
Viewport_Prof :: struct {
	terrain, near, objdraw, grass, water, effects: f64,
}

Viewport_Options :: struct {
	sky_color:     [4]f32, // zero = SKY_COLOR
	interior:      bool,
	time:          f32, // seconds; moves the water and the effects
	full_radius:   int, // the full-detail bubble in cells: no distant objects or water inside it
	grass_dist:    f32, // 0 = no grass
	show_hitboxes: bool, // needs `db`
	db:            ^gamedb.DB,
}

// Viewport_Hooks draw what is not in the scene. Each can be nil.
Viewport_Hooks :: struct {
	user:         rawptr,
	after_near:   proc(user: rawptr, vp: smath.Mat4), // exterior: after the full-detail cells
	after_opaque: proc(user: rawptr, vp: smath.Mat4), // exterior: before the water and the effects
	after_scene:  proc(user: rawptr, vp: smath.Mat4),
}

// render_viewport draws a scene. Call it between render.frame_acquire and render.end_frame.
render_viewport :: proc(s: ^Scene, r: ^render.Renderer, cam: Camera, opts: Viewport_Options = {}, hooks: Viewport_Hooks = {}, prof: ^Viewport_Prof = nil) {
	cull_begin(s)
	render.scene_begin(r, opts.sky_color if opts.sky_color != {} else SKY_COLOR)
	vp := camera_view_proj(cam, render.aspect(r))
	if opts.interior {
		draw(s, r, vp)
		draw_effects(s, r, vp, opts.time)
	} else {
		unread: Viewport_Prof
		draw_exterior(s, r, cam.pos, vp, opts, hooks, prof if prof != nil else &unread)
	}
	draw_highlight(s, r, vp)
	run_hook(hooks, hooks.after_scene, vp)
	if opts.show_hitboxes && opts.db != nil {
		build_collision_debug(s, opts.db)
		draw_collision_debug(s, r, vp)
	}
}

@(private = "file")
draw_exterior :: proc(s: ^Scene, r: ^render.Renderer, eye: smath.Vec3, vp: smath.Mat4, opts: Viewport_Options, hooks: Viewport_Hooks, prof: ^Viewport_Prof) {
	t := time.tick_now()
	draw_terrain_field(s, r, vp, eye) // the whole world's terrain, under the full-detail cells
	lap(&t, &prof.terrain)
	draw(s, r, vp)
	lap(&t, &prof.near)
	run_hook(hooks, hooks.after_near, vp)

	t = time.tick_now()
	draw_object_lod(s, r, vp, eye, opts.full_radius)
	lap(&t, &prof.objdraw)
	if opts.grass_dist > 0 {draw_grass(s, r, vp, eye, opts.grass_dist)}
	lap(&t, &prof.grass)
	run_hook(hooks, hooks.after_opaque, vp)

	t = time.tick_now()
	draw_water_lod(s, r, vp, eye, opts.full_radius, opts.time)
	draw_water(s, r, vp, eye, opts.time) // near water over distant water
	lap(&t, &prof.water)
	draw_effects(s, r, vp, opts.time) // additive: after everything opaque
	lap(&t, &prof.effects)
}

// lap adds the time since `t` to `total`, and starts the next lap.
@(private = "file")
lap :: proc(t: ^time.Tick, total: ^f64) {
	total^ += time.duration_milliseconds(time.tick_lap_time(t))
}

@(private = "file")
run_hook :: proc(hooks: Viewport_Hooks, hook: proc(user: rawptr, vp: smath.Mat4), vp: smath.Mat4) {
	if hook != nil {hook(hooks.user, vp)}
}
