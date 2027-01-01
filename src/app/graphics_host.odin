package main

// The host side of the graphics seam (src/graphics): the frame each draw gets, the Host queries,
// and the built-in, which draws the loaded scene fullbright with the actor capsules.

import "base:runtime"
import "core:mem"
import "../graphics"
import smath "../math"
import "../models"
import "../plugin"
import "../render"
import "../vfs"
import "../world"
import "../worldhost"
import "../worldstate"

@(private = "file")
Host_Data :: struct {
	ctx: runtime.Context,
	g:   ^Game,
}

// draw_graphics runs the graphics table for this frame. Call between frame_acquire and end_frame.
draw_graphics :: proc(g: ^Game) {
	d := Host_Data{context, g}
	actors := make([dynamic]graphics.Actor, 0, len(g.bridge.snap.actors), context.temp_allocator)
	for v in g.bridge.snap.actors {append(&actors, graphics_actor(g, v))}
	cells := make([dynamic]graphics.Cell, 0, context.temp_allocator)
	for _, &c in drawn_scene(g).chunks {
		append(&cells, graphics.Cell{c.cell_form_id, c.gx, c.gy, !c.has_grid})
	}
	visuals := make([]graphics.Visual, len(g.bridge.snap.visuals), context.temp_allocator)
	for v, i in g.bridge.snap.visuals {
		visuals[i] = v.visual
		visuals[i].node = cstring_temp(text(&g.bridge.snap, v.node))
	}
	f := graphics.Frame {
		host = {&d, host_refs, host_model_path, host_read_file, host_record},
		table = &g.view.graphics,
		device = g.r.device,
		cmd = g.r.frame_cmd,
		target = g.r.present_tex,
		format = u32(g.r.swapchain_format),
		width = g.r.present_w,
		height = g.r.present_h,
		camera = {g.view.cam.pos, camera_view(g.view.cam), camera_proj(render.aspect(&g.r))},
		time = g.elapsed,
		interior = g.fr.in_interior,
		first_person = g.bridge.snap.first_person,
		player = graphics_actor(g, g.bridge.snap.body),
		actors = plugin.span(actors[:]),
		cells = plugin.span(cells[:]),
		visuals = plugin.span(visuals[:]),
	}
	g.view.graphics.draw(&f)
}

// Visual_View is a visual in the snapshot; its node name is in the snapshot's text.
Visual_View :: struct {
	visual: graphics.Visual, // node is nil
	node:   Text_Span,
}

@(private = "file", rodata)
visual_kinds := [worldstate.Visual_Kind]graphics.Visual_Kind {
	.Shader = .Shader,
	.Art    = .Art,
	.Impact = .Impact,
	.Imod   = .Imod,
}

// view_visuals copies the sim's visuals into the snapshot.
view_visuals :: proc(g: ^Game, s: ^Snapshot) {
	clear(&s.visuals)
	now := g.sim.ws.clock.played
	for h, v in g.sim.ws.visuals {
		append(&s.visuals, Visual_View{
			visual = {
				handle = h,
				kind = visual_kinds[v.kind],
				form = v.form,
				ref = v.ref,
				facing = v.facing,
				flags = v.flags,
				pos = v.pos,
				strength = v.strength,
				cross = v.cross,
				fade = v.fade,
				age = f32(now - v.start),
				left = f32(v.until - now) if v.until > 0 else 0,
			},
			node = add_text(s, v.node),
		})
	}
}

// drawn_scene is the scene the camera is in: the interior entered, else the exterior.
@(private = "file")
drawn_scene :: proc(g: ^Game) -> ^world.Scene {
	return g.fr.active_scene if g.fr.in_interior else &g.scene
}

@(private = "file")
graphics_actor :: proc(g: ^Game, v: Actor_View) -> graphics.Actor {
	return {v.form, v.base, blend(v.feet, g.fr.alpha), v.capsule.radius, v.capsule.half_h, v.dead}
}

@(private = "file")
host_refs :: proc "c" (data: rawptr, out: [^]graphics.Ref, cap: int) -> int {
	d := (^Host_Data)(data)
	context = d.ctx
	s := drawn_scene(d.g)
	n := 0
	for _, &c in s.chunks {
		for &inst in c.instances {
			if n < cap {
				out[n] = {inst.form_id, inst.base, c.cell_form_id, u32(inst.model_id), world.instance_world(s, &inst), inst.vis != .Show}
			}
			n += 1
		}
	}
	return n
}

@(private = "file")
host_model_path :: proc "c" (data: rawptr, model: u32) -> cstring {
	context = (^Host_Data)(data).ctx
	return cstring_temp(models.path(models.ID(model)))
}

@(private = "file")
host_read_file :: proc "c" (data: rawptr, path: cstring, out: [^]u8, cap: int) -> int {
	d := (^Host_Data)(data)
	context = d.ctx
	bytes, ok := vfs.read(&d.g.v, string(path), context.temp_allocator)
	if !ok {return -1}
	if len(bytes) <= cap {mem.copy(out, raw_data(bytes), len(bytes))}
	return len(bytes)
}

@(private = "file")
host_record :: proc "c" (data: rawptr, form: graphics.Form_ID, kind: plugin.Record_Kind, out: rawptr) -> bool {
	d := (^Host_Data)(data)
	wd := worldhost.Data{ctx = d.ctx, db = &d.g.db}
	return worldhost.record(&wd, form, kind, out)
}

@(private = "file")
cstring_temp :: proc(s: string) -> cstring {
	b := make([]u8, len(s) + 1, context.temp_allocator)
	copy(b, s)
	return cstring(raw_data(b))
}

GRAPHICS_BUILTIN :: graphics.Table{draw_builtin}

// (hole graphics-gpu-streaming :tags (render unclaimed) :sev polish) the streamer uploads every mesh, texture, terrain and grass batch to the GPU for the built-in, also when a plugin owns graphics and never reads them.
@(private = "file")
draw_builtin :: proc "c" (f: ^graphics.Frame) {
	g := (^Host_Data)(f.host.data).g
	context = (^Host_Data)(f.host.data).ctx
	opts := world.Viewport_Options {
		interior      = g.fr.in_interior,
		time          = f.time,
		full_radius   = g.tuning.full_radius,
		grass_dist    = g.tuning.grass_dist,
		show_hitboxes = g.dev.show_hitboxes,
		db            = &g.db,
	}
	hooks := world.Viewport_Hooks{f, draw_drop_markers, draw_portal, draw_bodies}
	world.render_viewport(drawn_scene(g), &g.r, g.view.cam, opts, hooks, &g.dev.prof.viewport)
}

// The hooks of draw_builtin; `user` is the ^graphics.Frame.

// draw_drop_markers draws a box at each ball of the drop test, blended across the tick.
@(private = "file")
draw_drop_markers :: proc(user: rawptr, vp: smath.Mat4) {
	g := (^Host_Data)((^graphics.Frame)(user).host.data).g
	for i in 0 ..< g.bridge.snap.drops {
		if m, ok := world.posed(&g.bridge.snap.bodies, {0, i32(i)}, g.fr.alpha); ok {render.draw_mesh(&g.r, g.dev.drop_marker, vp, m, {})}
	}
}

// draw_portal draws the nearest interior through its doorway, from a camera moved into the interior's space.
// A wall in front of the door hides it, so it comes after everything opaque.
@(private = "file")
draw_portal :: proc(user: rawptr, vp: smath.Mat4) {
	g := (^Host_Data)((^graphics.Frame)(user).host.data).g
	if !g.interiors_on || !g.interiors.active {return}
	relay := world.relay_view_proj(
		g.interiors.active_portal,
		g.view.cam.pos,
		camera_forward(g.view.cam),
		render.aspect(&g.r),
		CAM_FOV_Y,
		CAM_NEAR,
		CAM_FAR,
		g.tuning.portal_push,
		g.tuning.portal_yaw_off,
	)
	world.interiors_render(&g.interiors, &g.r, vp, relay)
}

@(private = "file")
draw_bodies :: proc(user: rawptr, vp: smath.Mat4) {
	f := (^graphics.Frame)(user)
	draw_actor_bodies((^Host_Data)(f.host.data).g, f, vp)
}
