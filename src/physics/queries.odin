package physics

import "base:runtime"
import "core:math"
import "core:math/linalg"
import "core:slice"

import jolt "../../vendor/joltc-odin"

// Hit is one contact of a swept or overlapping shape with a body.
Hit :: struct {
	target:   u64, // the body's owner, 0 = none
	body:     Body,
	pos:      [3]f32, // world contact point on the body
	normal:   [3]f32, // world surface normal, pointing away from the body
	part:     u32, // sub-shape ID
	material: u32, // Havok material ID, 0 = none
	fraction: f32, // 0..1 along a sweep; 0 for an overlap
	direct:   bool, // a sweep struck it; false for an overlap
}

// Shape casts return every contact of a shape swept from→to, nearest first. A mesh can give several
// per body. A sweep that starts inside a body hits it at fraction 0. Like ray_hits, these are safe
// from any thread while the world does not step.
shape_cast_sphere :: proc(w: ^World, from, to: [3]f32, radius: f32, skip_owner: u64 = 0, include_sensors := false, allocator := context.temp_allocator) -> []Hit {
	return cast_shape(w, {kind = .Sphere, radius = radius}, from, to, IDENTITY_QUAT, skip_owner, include_sensors, allocator)
}

shape_cast_box :: proc(w: ^World, from, to, half_extents: [3]f32, rot := IDENTITY_QUAT, skip_owner: u64 = 0, include_sensors := false, allocator := context.temp_allocator) -> []Hit {
	return cast_shape(w, {kind = .Box, half = half_extents}, from, to, rot, skip_owner, include_sensors, allocator)
}

// The capsule runs along its local Y; pass UPRIGHT to stand it on Z.
shape_cast_capsule :: proc(w: ^World, from, to: [3]f32, radius, half_h: f32, rot := IDENTITY_QUAT, skip_owner: u64 = 0, include_sensors := false, allocator := context.temp_allocator) -> []Hit {
	return cast_shape(w, {kind = .Capsule, radius = radius, half_h = half_h}, from, to, rot, skip_owner, include_sensors, allocator)
}

// Overlaps return each body the volume touches once, at its deepest contact, deepest first.
overlap_sphere :: proc(w: ^World, center: [3]f32, radius: f32, skip_owner: u64 = 0, include_sensors := false, allocator := context.temp_allocator) -> []Hit {
	return overlap_shape(w, {kind = .Sphere, radius = radius}, center, IDENTITY_QUAT, skip_owner, include_sensors, allocator)
}

overlap_box :: proc(w: ^World, center, half_extents: [3]f32, rot := IDENTITY_QUAT, skip_owner: u64 = 0, include_sensors := false, allocator := context.temp_allocator) -> []Hit {
	return overlap_shape(w, {kind = .Box, half = half_extents}, center, rot, skip_owner, include_sensors, allocator)
}

// overlap_cone is a flat-ended cone from `origin`, `length` along `dir`. From WIDE_CONE up a flat end
// would be near endless, so it becomes the part of a sphere of radius `length` within the angle.
overlap_cone :: proc(w: ^World, origin, dir: [3]f32, length, half_angle_rad: f32, skip_owner: u64 = 0, include_sensors := false, allocator := context.temp_allocator) -> []Hit {
	WIDE_CONE :: math.PI * 0.48
	axis := linalg.normalize0(dir)
	if axis == {} || length <= 0 || half_angle_rad <= 0 {return nil}
	if half_angle_rad >= WIDE_CONE {
		min_cos := math.cos(min(half_angle_rad, math.PI))
		return overlap_shape(w, {kind = .Sphere, radius = length}, origin, IDENTITY_QUAT, skip_owner, include_sensors, allocator, axis, min_cos)
	}
	points: [13][3]f32 // the apex stays at zero
	ring := points[1:]
	radius := length * math.tan(half_angle_rad)
	side := linalg.normalize(linalg.orthogonal(axis))
	up := linalg.cross(axis, side)
	for &p, i in ring {
		angle := math.TAU * f32(i) / f32(len(ring))
		p = axis * length + (side * math.cos(angle) + up * math.sin(angle)) * radius
	}
	return overlap_shape(w, {kind = .Hull, points = points[:]}, origin, IDENTITY_QUAT, skip_owner, include_sensors, allocator)
}

// Contact is what a Jolt sweep and overlap result have in common.
@(private)
Contact :: struct {
	body:     Body,
	part:     u32,
	point:    [3]f32, // on the body, relative to the query's base
	axis:     [3]f32, // from the query shape into the body
	depth:    f32,
	fraction: f32,
}

// Raw_Collide_Shape_Result is JPH_CollideShapeResult (joltc.h), which the bindings leave opaque.
@(private)
Raw_Collide_Shape_Result :: struct {
	contactPointOn1:  jolt.Vec3,
	contactPointOn2:  jolt.Vec3,
	penetrationAxis:  jolt.Vec3,
	penetrationDepth: f32,
	subShapeID1:      jolt.SubShapeID,
	subShapeID2:      jolt.SubShapeID,
	bodyID2:          jolt.BodyID,
	shape1FaceCount:  u32,
	shape1Faces:      [^]jolt.Vec3,
	shape2FaceCount:  u32,
	shape2Faces:      [^]jolt.Vec3,
}
#assert(offset_of(Raw_Collide_Shape_Result, bodyID2) == 48)
#assert(size_of(Raw_Collide_Shape_Result) == 80)

@(private)
cast_shape :: proc(w: ^World, shape: Dyn_Shape, from, to: [3]f32, rot: jolt.Quat, skip_owner: u64, include_sensors: bool, allocator: runtime.Allocator) -> []Hit {
	sh := build_sub_shape(shape)
	if sh == nil {return nil}
	defer jolt.Shape_Destroy(sh)

	contacts := make([dynamic]Contact, context.temp_allocator)
	collect :: proc "c" (contacts: rawptr, r: ^jolt.ShapeCastResult) {
		context = runtime.default_context()
		append((^[dynamic]Contact)(contacts), Contact{r.bodyID2, r.subShapeID2, r.contactPointOn2, r.penetrationAxis, r.penetrationDepth, r.fraction})
	}
	xf := to_rmat(from, rot)
	base := to_rvec(from)
	sweep := jolt.Vec3(to - from)
	settings: jolt.ShapeCastSettings
	jolt.ShapeCastSettings_Init(&settings)
	settings.backFaceModeTriangles = .CollideWithBackFaces
	settings.backFaceModeConvex = .CollideWithBackFaces
	settings.returnDeepestPoint = true
	query := jolt.PhysicsSystem_GetNarrowPhaseQuery(w.system)
	callback := (^jolt.CastShapeResultCallback)(rawptr(collect))
	jolt.NarrowPhaseQuery_CastShape2(query, sh, &xf, &sweep, &settings, &base, .AllHit, callback, &contacts, solid_filter(include_sensors), nil, nil, nil)

	drop_owner(w, &contacts, skip_owner)
	slice.sort_by(contacts[:], proc(a, b: Contact) -> bool {return a.fraction < b.fraction})
	return to_hits(w, contacts[:], from, true, allocator)
}

// overlap_shape keeps only the contacts whose direction from `center` is within `min_cos` of `facing`.
@(private)
overlap_shape :: proc(w: ^World, shape: Dyn_Shape, center: [3]f32, rot: jolt.Quat, skip_owner: u64, include_sensors: bool, allocator: runtime.Allocator, facing: [3]f32 = {}, min_cos: f32 = -1) -> []Hit {
	sh := build_sub_shape(shape)
	if sh == nil {return nil}
	defer jolt.Shape_Destroy(sh)

	contacts := make([dynamic]Contact, context.temp_allocator)
	collect :: proc "c" (contacts: rawptr, result: ^jolt.CollideShapeResult) {
		context = runtime.default_context()
		r := (^Raw_Collide_Shape_Result)(result)
		append((^[dynamic]Contact)(contacts), Contact{r.bodyID2, r.subShapeID2, r.contactPointOn2, r.penetrationAxis, r.penetrationDepth, 0})
	}
	com: jolt.Vec3 // Jolt places a colliding shape by its centre of mass, which a cone has off its apex
	jolt.Shape_GetCenterOfMass(sh, &com)
	base := to_rvec(center)
	xf := to_rmat(center, rot)
	xf.column3 += to_rvec(linalg.quaternion_mul_vector3(rot, com))
	scale := jolt.Vec3{1, 1, 1}
	settings: jolt.CollideShapeSettings
	jolt.CollideShapeSettings_Init(&settings)
	settings.backFaceMode = .CollideWithBackFaces
	query := jolt.PhysicsSystem_GetNarrowPhaseQuery(w.system)
	callback := (^jolt.CollideShapeResultCallback)(rawptr(collect))
	jolt.NarrowPhaseQuery_CollideShape2(query, sh, &scale, &xf, &settings, &base, .AllHit, callback, &contacts, solid_filter(include_sensors), nil, nil, nil)

	drop_owner(w, &contacts, skip_owner)
	slice.sort_by(contacts[:], proc(a, b: Contact) -> bool {return a.depth > b.depth})
	seen := make(map[Body]struct{}, context.temp_allocator)
	deepest := make([dynamic]Contact, context.temp_allocator)
	for c in contacts {
		if c.body in seen || linalg.dot(c.point, facing) < min_cos * linalg.length(c.point) {continue}
		seen[c.body] = {}
		append(&deepest, c)
	}
	return to_hits(w, deepest[:], center, false, allocator)
}

@(private)
solid_filter :: proc(include_sensors: bool) -> ^jolt.BroadPhaseLayerFilter {
	return g_solid_and_sensor if include_sensors else g_solid_only
}

@(private)
drop_owner :: proc(w: ^World, contacts: ^[dynamic]Contact, owner: u64) {
	if owner == 0 {return}
	#reverse for c, i in contacts {
		if jolt.BodyInterface_GetUserData(w.bodies, c.body) == owner {unordered_remove(contacts, i)}
	}
}

@(private)
to_hits :: proc(w: ^World, contacts: []Contact, base: [3]f32, direct: bool, allocator: runtime.Allocator) -> []Hit {
	hits := make([]Hit, len(contacts), allocator)
	for c, i in contacts {
		pos := base + c.point
		hits[i] = {
			target   = jolt.BodyInterface_GetUserData(w.bodies, c.body),
			body     = c.body,
			pos      = pos,
			normal   = contact_normal(w, c, pos),
			part     = c.part,
			material = resolve_material(w, c.body, c.part),
			fraction = c.fraction,
			direct   = direct,
		}
	}
	return hits
}

// contact_normal opposes the penetration axis. A zero axis has no direction, so the face decides.
@(private)
contact_normal :: proc(w: ^World, c: Contact, pos: [3]f32) -> [3]f32 {
	normal := linalg.normalize0(-c.axis)
	if normal != {} {return normal}
	if body := jolt.PhysicsSystem_GetBodyPtr(w.system, c.body); body != nil {
		p := to_rvec(pos)
		jolt.Body_GetWorldSpaceSurfaceNormal(body, c.part, &p, &normal)
	}
	return normal
}

@(private)
to_rmat :: proc(pos: [3]f32, rot: jolt.Quat) -> jolt.RMat4 {
	m := pose_matrix({}, rot)
	return {column = {m[0], m[1], m[2]}, column3 = to_rvec(pos)}
}
