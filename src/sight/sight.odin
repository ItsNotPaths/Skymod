package sight

// What one ref sees of another, 0..1, at three levels (Mode). The player sees through the camera; an
// NPC through its eyes, facing its heading. Line of sight (CK wiki HasLOS, GetLineOfSight,
// RegisterForLOS) sits on top: three picks at the target's bottom, middle and
// top, any clear one is enough, and an NPC sees only actors. This is a seam (ws.md Workstream H):
// the host answers the queries in Host and calls through Table; a plugin replaces its entries.

import "core:math"
import "../plugin"

Form_ID :: plugin.Form_ID

SEAM :: "skymod_sight"
VERSION :: u32(1)

Mode :: enum u8 {
	Raw, // how much of the target the eye sees along its three picks; cutouts dim, solids block
	Cone, // Raw, counting only picks inside the view cone and range
	Detect, // the viewer's awareness of the target (detection)
}

Ray :: struct {
	from, to: [3]f32,
}

// Hit is one body a ray crosses; the host lists them nearest first.
Hit :: struct {
	owner:  Form_ID, // the ref the body belongs to; 0 = none
	cutout: bool, // an alpha-cutout surface (leaves, a fence) on the sight-only layer
}

MAX_HITS :: 32

// Host is what the engine answers; each proc gets `data` back.
Host :: struct {
	world: ^plugin.World, // a pointer, so World grows without moving this Host's fields
	data:  rawptr,
	eye:   [3]f32, // the player's camera
	vp:    matrix[4, 4]f32, // the player's view-projection
	space: bool, // a physics world to cast rays in
	hits:  proc "c" (data: rawptr, ray: Ray, out: [^]Hit, cap: int) -> int,
}

Table :: struct {
	level:   proc "c" (h: ^Host, viewer, target: Form_ID, mode: Mode) -> f32,
	has_los: proc "c" (h: ^Host, viewer, target: Form_ID) -> bool,
	range:   proc "c" (h: ^Host, viewer: Form_ID) -> f32, // how far an NPC sees
	light:   proc "c" (h: ^Host, ref: Form_ID) -> f32, // how lit the ref stands, 0 dark .. 1 lit
}

BUILTIN :: Table{level_builtin, has_los_builtin, range_builtin, light_builtin}

// NPC_EYE is how high an NPC's eye sits, as a part of its height.
NPC_EYE :: f32(0.9)

// (hole view-cone-source :tags ai :sev polish) unsourced: the NPC view cone is 190 degrees from memory (fDetectionViewCone); Skyrim.esm has no such GMST.
VIEW_CONE :: f32(190)
@(private = "file")
COS_HALF_CONE :: f32(-0.08715574) // cos(190 / 2 deg) = cos(95 deg)

// (hole cutout-cover-source :tags query :sev polish) unsourced: how much one cutout surface (a leaf canopy wall, a fence) hides; a guess.
CUTOUT_COVER :: f32(0.4)

level_builtin :: proc "c" (h: ^Host, viewer, target: Form_ID, mode: Mode) -> f32 {
	switch mode {
	case .Raw:    return seen(h, viewer, target, false)
	case .Cone:   return seen(h, viewer, target, true)
	case .Detect: return h.world.awareness(h.world.data, viewer, target).level
	}
	return 0
}

has_los_builtin :: proc "c" (h: ^Host, viewer, target: Form_ID) -> bool {
	player := h.world.player
	if viewer != player && !ref(h, target).actor {return false}
	return seen(h, viewer, target, viewer == player) > 0
}

// range_builtin is fSneakMaxDistance, times fSneakExteriorDistanceMult outdoors.
range_builtin :: proc "c" (h: ^Host, viewer: Form_ID) -> f32 {
	return range_for(h, ref(h, viewer).interior)
}

@(private = "file")
range_for :: proc "contextless" (h: ^Host, interior: bool) -> f32 {
	r := h.world.setting(h.world.data, "fSneakMaxDistance", 2500)
	if !interior {r *= h.world.setting(h.world.data, "fSneakExteriorDistanceMult", 2.1)}
	return r
}

// (hole light-at-point :tags (query ai unclaimed) :sev gap :needs (day-night)) nothing says how lit a point is (placed lights, sun), so detection cannot weigh light; every point reads fully lit. It runs on the sim: build it from LIGH refs, the cell lighting and the game clock and weather, never from render's lighting state.
light_builtin :: proc "c" (h: ^Host, ref: Form_ID) -> f32 {
	return 1
}

// seen is the mean visibility of the target's three picks; `cone` counts only picks inside its view.
@(private = "file")
seen :: proc "contextless" (h: ^Host, viewer, target: Form_ID, cone: bool) -> f32 {
	t := ref(h, target)
	if !h.space || !t.loaded {return 0}
	is_player := viewer == h.world.player
	eye := h.eye
	reach_sq := f32(0)
	if !is_player {
		v := ref(h, viewer)
		if !v.loaded {return 0}
		eye = v.pos + {0, 0, v.hi.z * NPC_EYE}
		if cone {
			// All three picks share target XY, so reject outside the horizontal cone once.
			dxy := t.pos.xy - eye.xy
			len_xy := math.sqrt(dxy.x * dxy.x + dxy.y * dxy.y)
			if len_xy > 0 && dxy.x * math.sin(v.rot.z) + dxy.y * math.cos(v.rot.z) < COS_HALF_CONE * len_xy {return 0}
			reach := range_for(h, v.interior)
			if len_xy > reach {return 0}
			reach_sq = reach * reach
		}
	}
	sum: f32
	for p in picks(t) {
		if cone {
			if is_player {
				c := h.vp * [4]f32{p.x, p.y, p.z, 1}
				if c.w <= 0 || abs(c.x) > c.w || abs(c.y) > c.w {continue}
			} else {
				d := p - eye
				if d.x * d.x + d.y * d.y + d.z * d.z > reach_sq {continue}
			}
		}
		sum += visibility(h, viewer, target, eye, p)
	}
	return sum / 3
}

// picks are the target's bottom, middle and top, inside its bounds.
@(private = "file")
picks :: proc "contextless" (t: plugin.Ref) -> [3][3]f32 {
	lo, h := t.lo.z, t.hi.z - t.lo.z
	return {t.pos + {0, 0, lo + 0.1 * h}, t.pos + {0, 0, lo + 0.5 * h}, t.pos + {0, 0, lo + 0.9 * h}}
}

// visibility is how much of the ray reaches the target, 0..1: a solid body blocks it, each cutout
// surface dims it.
@(private = "file")
visibility :: proc "contextless" (h: ^Host, viewer, target: Form_ID, from, to: [3]f32) -> f32 {
	buf: [MAX_HITS]Hit
	n := h.hits(h.data, {from, to}, &buf[0], MAX_HITS)
	v := f32(1)
	for hit in buf[:n] {
		if hit.owner == viewer {continue}
		if hit.owner == target {return v}
		if !hit.cutout {return 0}
		v *= 1 - CUTOUT_COVER
	}
	return v
}

@(private = "file")
ref :: proc "contextless" (h: ^Host, r: Form_ID) -> plugin.Ref {
	return h.world.ref(h.world.data, r)
}
