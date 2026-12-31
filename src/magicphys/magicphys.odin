package magicphys

// Magic physicality: the body a spell takes in the world once cast, how it moves while it lives,
// and whom it reaches. This is a seam (ws.md Workstream M): the host hands in the casts since the
// last tick and the live bodies; the model moves them, asks the host what a segment strikes, and
// answers through the host procs, applied after tick returns. A plugin replaces Table.tick.

import "core:math"
import "../magic"
import "../plugin"

Form_ID :: plugin.Form_ID

SEAM :: "skymod_magicphys"
VERSION :: u32(2) // 2: Shape.impulse, Input.queries

Body_ID :: distinct u32 // the host's; 0 = none

// Primitive is a spell's shape. Every vanilla delivery maps to one: Aimed Missile,
// Arrow and Lobber, and Target_Location (an invisible one whose landing places the rune, wall or
// summon), to Projectile; Aimed Beam and Target_Actor to Beam; Aimed Flame and Cone to Spray; Self
// with an area, and an explosion where a beam or projectile lands, to Aura. Self without an area and
// Contact (a weapon or unarmed hit carries it) have none.
// First-pass draft: wired to Jolt sweeps, overlaps and impulses, but the body/volume contract is
// open to revise as spell delivery and zones mature.
// (hole world-bodies :tags (arch magic physics unclaimed) :sev gap) first-pass draft wired to Jolt sweeps, overlaps and sensor zones; keep open to refine the unified body/volume and Lua delivery contract before locking it down.
Primitive :: enum u8 {
	None, // lands on the target at once
	Beam, // a segment to the first thing it strikes, at once
	Spray, // a cone from the caster whose front travels out to its range
	Projectile, // a sphere flying from the caster
	Aura, // a sphere around the caster, or around where a beam or projectile landed
}

Shape :: struct {
	kind:    Primitive,
	range:   f32, // units: a beam's or spray's length, how far a projectile flies
	speed:   f32, // units/s: a projectile's, or a spray's front; 0 = at once
	gravity: f32, // a projectile's; 1 = world gravity (a lobber)
	radius:  f32, // a beam's or projectile's thickness, an aura's size
	spread:  f32, // a spray's half angle, radians
	burst:   f32, // the radius of the aura where a beam or projectile lands; 0 = none
	lasts:   f32, // seconds a spray or aura stays; 0 = one tick
	place:   bool, // it lands where it strikes, actor or not: a rune, wall or summon (Target_Location)
	held:    bool, // it lives while the caster holds the cast (concentration)
	follow:  bool, // it moves with the caster's anchor
	impulse: f32, // units/s it pushes an actor it hits; 0 = none
}

// Def is a spell's shape as content wrote it.
Def :: struct {
	shape:  Shape,
	anchor: cstring, // where on the caster it leaves ("chest", "hand.right")
}

// Cast is a spell leaving its caster.
Cast :: struct {
	spell, caster, target: Form_ID, // target: what the caster aims at; 0 = nothing
	from, aim:             [3]f32, // where it leaves the caster, and the unit direction it leaves in
}

Body :: struct {
	id:            Body_ID,
	spell, caster: Form_ID,
	shape:         Shape,
	pos, dir, vel: [3]f32,
	reach:         f32, // how far a spray's front has come
	age:           f32, // seconds since it was made
}

Anchor :: struct {
	pos, dir: [3]f32,
}

// Strike is what a segment meets first.
Strike :: struct {
	hit:   bool,
	other: Form_ID, // 0 = the static world
	pos:   [3]f32,
}

// Sweep_Hit is a Strike with the surface it met. A thin ray gives no normal.
Sweep_Hit :: struct {
	using strike: Strike,
	normal:       [3]f32, // away from what was struck
	part:         u32, // sub-shape
	material:     u32, // Havok material, 0 = none
}

Volume_Kind :: enum u8 {
	Sphere,
	Box,
	Cone,
}

Volume_Query :: struct {
	kind:       Volume_Kind,
	pos:        [3]f32, // the centre, or a cone's apex
	dir:        [3]f32, // a cone's axis
	half:       [3]f32, // a box's half extents
	radius:     f32, // a sphere's
	length:     f32, // a cone's
	half_angle: f32, // a cone's, radians
	skip:       Form_ID, // 0 = nobody
}

Volume_Hit :: struct {
	other:          Form_ID, // 0 = the static world
	pos, normal:    [3]f32,
	part, material: u32,
}

// Queries are the physics a host may also answer, with Host.data. Without sweep, Host.strike
// answers; without overlap, the actors' centres do; without impulse, nothing is pushed.
Queries :: struct {
	sweep:   proc "c" (data: rawptr, from, to: [3]f32, radius: f32, skip: Form_ID) -> Sweep_Hit,
	overlap: proc "c" (data: rawptr, q: Volume_Query, out: [^]Volume_Hit, cap: u32) -> u32, // actors first
	impulse: proc "c" (data: rawptr, target: Form_ID, pos, vel: [3]f32),
}

// Host is what the engine answers and takes; each proc gets `data` back.
Host :: struct {
	world:  ^plugin.World, // a pointer, so World grows without moving this Host's fields
	data:   rawptr,
	def:    proc "c" (data: rawptr, spell: Form_ID) -> Def,
	anchor: proc "c" (data: rawptr, actor: Form_ID, name: cstring) -> Anchor,
	strike: proc "c" (data: rawptr, from, to: [3]f32, radius: f32, skip: Form_ID) -> Strike,
	spawn:  proc "c" (data: rawptr, b: Body) -> Body_ID, // b.id is ignored
	put:    proc "c" (data: rawptr, b: Body), // the body's next state
	remove: proc "c" (data: rawptr, id: Body_ID),
	hit:    proc "c" (data: rawptr, h: magic.Hit), // lands the spell on h.target
	place:  proc "c" (data: rawptr, spell, caster: Form_ID, pos: [3]f32), // lands it at a point
}

Input :: struct {
	host:    Host,
	table:   ^Table,
	dt:      f32,
	gravity: [3]f32, // the world's, units/s²
	actors:  plugin.Span(plugin.Actor), // the loaded actors: sprays and auras test them
	casts:   plugin.Span(Cast),
	bodies:  plugin.Span(Body), // as of the last tick
	queries: Queries,
}

Table :: struct {
	tick: proc "c" (inp: ^Input),
}

BUILTIN :: Table{tick_builtin}

// tick_builtin launches this tick's casts and moves the live bodies. A beam strikes at once; a
// projectile strikes along each tick's step; a spray's front hits each actor in its cone as it
// passes them; an aura hits the actors inside it. A spray or aura that lasts hits everyone inside
// again each whole second. A beam or projectile that lands leaves an aura of its burst radius, which
// skips the actor it struck.
tick_builtin :: proc "c" (inp: ^Input) {
	h := inp.host
	for c in plugin.items(inp.casts) {
		d := h.def(h.data, c.spell)
		b := Body{spell = c.spell, caster = c.caster, shape = d.shape, pos = c.from, dir = c.aim}
		switch d.shape.kind {
		case .None:
			if c.target != 0 {h.hit(h.data, {c.spell, c.caster, c.target, true})}
		case .Beam, .Projectile:
			if d.shape.kind == .Projectile && d.shape.speed > 0 {
				b.vel = c.aim * d.shape.speed
				step(inp, &b)
			} else if s := sweep(inp, c.from, c.from + c.aim * d.shape.range, d.shape.radius, c.caster); s.hit {
				land(inp, b, s)
			}
		case .Spray, .Aura:
			step(inp, &b)
		}
	}
	for b in plugin.items(inp.bodies) {
		b := b
		step(inp, &b)
	}
}

// step moves a body one tick and hits what it reaches; a new body (id 0) spawns if it lives on.
@(private = "file")
step :: proc "contextless" (inp: ^Input, b: ^Body) {
	h := inp.host
	sh := b.shape
	if sh.follow {
		a := h.anchor(h.data, b.caster, h.def(h.data, b.spell).anchor)
		b.pos, b.dir = a.pos, a.dir
	}
	was, age := b.age, b.age + inp.dt
	alive: bool
	switch sh.kind {
	case .None, .Beam:
	case .Projectile:
		to := b.pos + b.vel * inp.dt
		if s := sweep(inp, b.pos, to, sh.radius, b.caster); s.hit {
			land(inp, b^, s)
		} else {
			b.pos, b.vel = to, b.vel + inp.gravity * sh.gravity * inp.dt
			alive = sh.speed > 0 && age * sh.speed < sh.range
		}
	case .Spray:
		front := sh.range if sh.speed <= 0 else min(b.reach + sh.speed * inp.dt, sh.range)
		pulse := b.id != 0 && math.floor(age) > math.floor(was)
		if pulse || front > b.reach {
			cone := Volume_Query{kind = .Cone, pos = b.pos, dir = b.dir, length = front, half_angle = sh.spread, skip = b.caster}
			in_front, in_passed: [MAX_REACHED]Form_ID
			ids := reached(inp, cone, &in_front)
			cone.length = 0 if pulse else b.reach
			passed := reached(inp, cone, &in_passed)
			for id in ids {if !has(passed, id) {touch(inp, b^, id)}}
		}
		b.reach = front
		alive = front < sh.range || age < sh.lasts
	case .Aura:
		if b.id == 0 || math.floor(age) > math.floor(was) {burst(inp, b^, sh.radius, 0)}
		alive = age < sh.lasts
	}
	b.age = age
	switch {
	case !alive && b.id != 0: h.remove(h.data, b.id)
	case alive && b.id == 0:  h.spawn(h.data, b^)
	case alive:               h.put(h.data, b^)
	}
}

// land is a beam or projectile striking: a placing shape lands at the point; otherwise the actor
// struck is hit, then its burst goes off there.
@(private = "file")
land :: proc "contextless" (inp: ^Input, b: Body, s: Sweep_Hit) {
	h := inp.host
	if b.shape.place {
		h.place(h.data, b.spell, b.caster, s.pos)
		return
	}
	struck := s.other if is_actor(inp, s.other) else 0
	if struck != 0 {
		h.hit(h.data, {b.spell, b.caster, struck, true})
		push(inp, b, struck, s.pos, b.dir)
	}
	if b.shape.burst > 0 {
		at := b
		off := s.normal if s.normal != {} else -b.dir
		at.pos = s.pos + off * 16 // off the surface it struck, so the surface does not hide the actors
		burst(inp, at, b.shape.burst, struck)
	}
}

// burst touches every actor but the caster and `skip` within `radius` of the body.
@(private = "file")
burst :: proc "contextless" (inp: ^Input, b: Body, radius: f32, skip: Form_ID) {
	found: [MAX_REACHED]Form_ID
	for id in reached(inp, {kind = .Sphere, pos = b.pos, radius = radius, skip = b.caster}, &found) {
		if id != skip {touch(inp, b, id)}
	}
}

// touch hits an actor in the body's volume, and pushes it outward, unless an object hides it.
@(private = "file")
touch :: proc "contextless" (inp: ^Input, b: Body, id: Form_ID) {
	h := inp.host
	chest := h.anchor(h.data, id, "").pos
	if !sees(inp, b.pos, chest, b.caster) {return}
	h.hit(h.data, {b.spell, b.caster, id, false})
	push(inp, b, id, chest, unit(chest - b.pos))
}

@(private = "file")
push :: proc "contextless" (inp: ^Input, b: Body, id: Form_ID, pos, dir: [3]f32) {
	if b.shape.impulse > 0 && inp.queries.impulse != nil {inp.queries.impulse(inp.host.data, id, pos, dir * b.shape.impulse)}
}

@(private = "file")
sweep :: proc "contextless" (inp: ^Input, from, to: [3]f32, radius: f32, skip: Form_ID) -> Sweep_Hit {
	h := inp.host
	if inp.queries.sweep != nil {return inp.queries.sweep(h.data, from, to, radius, skip)}
	return {strike = h.strike(h.data, from, to, radius, skip)}
}

MAX_REACHED :: 128 // actors one volume can reach

// reached is the actors in a volume, each once, written to `out`.
@(private = "file")
reached :: proc "contextless" (inp: ^Input, q: Volume_Query, out: ^[MAX_REACHED]Form_ID) -> []Form_ID {
	n := 0
	if inp.queries.overlap != nil {
		hits: [MAX_REACHED]Volume_Hit
		count := inp.queries.overlap(inp.host.data, q, &hits[0], MAX_REACHED)
		for v in hits[:min(count, MAX_REACHED)] {
			if v.other == q.skip || !is_actor(inp, v.other) || has(out[:n], v.other) {continue}
			out[n] = v.other
			n += 1
		}
		return out[:n]
	}
	for a in plugin.items(inp.actors) {
		if n == MAX_REACHED {break}
		if a.id == q.skip || !holds(q, a.pos) {continue}
		out[n] = a.id
		n += 1
	}
	return out[:n]
}

// holds is whether a point is in a sphere or cone.
@(private = "file")
holds :: proc "contextless" (q: Volume_Query, p: [3]f32) -> bool {
	d := p - q.pos
	dist := length(d)
	if q.kind != .Cone {return dist <= q.radius}
	return dist > 0 && dist <= q.length && dot(d, q.dir) / dist >= math.cos(q.half_angle)
}

// sees is whether no object stands between two points; actors do not block.
@(private = "file")
sees :: proc "contextless" (inp: ^Input, from, to: [3]f32, caster: Form_ID) -> bool {
	s := inp.host.strike(inp.host.data, from, to, 0, caster)
	return !s.hit || is_actor(inp, s.other)
}

@(private = "file")
is_actor :: proc "contextless" (inp: ^Input, id: Form_ID) -> bool {
	if id == 0 {return false}
	for a in plugin.items(inp.actors) {if a.id == id {return true}}
	return false
}

@(private = "file")
has :: proc "contextless" (ids: []Form_ID, id: Form_ID) -> bool {
	for have in ids {if have == id {return true}}
	return false
}

@(private = "file")
dot :: proc "contextless" (a, b: [3]f32) -> f32 {return a.x * b.x + a.y * b.y + a.z * b.z}

@(private = "file")
length :: proc "contextless" (v: [3]f32) -> f32 {return math.sqrt(dot(v, v))}

@(private = "file")
unit :: proc "contextless" (v: [3]f32) -> [3]f32 {
	l := length(v)
	return v / l if l > 0 else {}
}
