package unit_tests

// NIF bhk* collision parser regression guard (ROADMAP §2e / physics). Hermetic +
// SYNTHETIC: hand-builds a complete minimal Skyrim-LE NIF whose root node carries a
// collision chain NiNode → bhkCollisionObject → bhkRigidBodyT → bhkBoxShape, then
// checks parse_collision recovers the box with the right half-extents (×HAVOK_SCALE)
// and the rigid-body-T translation applied at the spec offset. REAL correctness is
// the `nifdump --collision` sweep over the install (synthetic only proves the field
// order we assume is read back consistently).

import "core:encoding/endian"
import "core:mem"
import "core:slice"
import "core:testing"
import "../../src/formats/nif"

@(test)
test_collision_box :: proc(t: ^testing.T) {
	data := build_collision_nif({box_block(MAT_STONE)})

	h, hok := nif.parse_header(data)
	testing.expect(t, hok, "parse header")
	defer nif.destroy_header(&h)
	testing.expect_value(t, h.num_blocks, u32(4))

	col := nif.parse_collision(data, &h)
	defer nif.destroy_collision(&col)

	testing.expect_value(t, len(col.shapes), 1)
	testing.expect_value(t, col.unhandled, 0)
	if len(col.shapes) != 1 {return}
	s := col.shapes[0]
	testing.expect_value(t, s.kind, nif.Collision_Kind.Box)
	testing.expect_value(t, s.material, MAT_STONE)

	// Box dimensions (1,2,3) Havok units → half-extents × HAVOK_SCALE.
	hs := nif.HAVOK_SCALE
	expect_near(t, s.half_extents.x, 1 * hs, "box half x")
	expect_near(t, s.half_extents.y, 2 * hs, "box half y")
	expect_near(t, s.half_extents.z, 3 * hs, "box half z")

	// bhkRigidBodyT translation (10,0,0) Havok units → × HAVOK_SCALE in the placement.
	expect_near(t, s.transform[0, 3], 10 * hs, "body translation x")
	expect_near(t, s.transform[1, 3], 0, "body translation y")
	expect_near(t, s.transform[2, 3], 0, "body translation z")
	// Identity rotation → orthonormal upper-left (diagonal ~1).
	expect_near(t, s.transform[0, 0], 1, "rotation m00")
	expect_near(t, s.transform[1, 1], 1, "rotation m11")
}

@(private = "file")
expect_near :: proc(t: ^testing.T, got, want: f32, msg: string) {
	d := got - want
	if d < 0 {d = -d}
	testing.expectf(t, d < 0.01, "%s: got %f want %f", msg, got, want)
}

// Arbitrary non-zero ids: the parser must pass them through unchanged.
@(private = "file")
MAT_STONE :: u32(3741512247)
@(private = "file")
MAT_WOOD :: u32(500811281)

@(test)
test_collision_shape_materials :: proc(t: ^testing.T) {
	expect_shape(t, {box_block(MAT_STONE)}, .Box, MAT_STONE)
	expect_shape(t, {sphere_block(MAT_STONE)}, .Sphere, MAT_STONE)
	expect_shape(t, {capsule_block(MAT_STONE)}, .Capsule, MAT_STONE)
	expect_shape(t, {convex_block(MAT_STONE)}, .Convex, MAT_STONE)
	expect_shape(t, {strips_block(MAT_STONE, FIRST_SHAPE + 1), strips_data_block()}, .Mesh, MAT_STONE)
}

@(test)
test_collision_transform_material :: proc(t: ^testing.T) {
	for type in ([2]string{"bhkConvexTransformShape", "bhkTransformShape"}) {
		wrapper := transform_block(type, FIRST_SHAPE + 1, MAT_WOOD)
		expect_shape(t, {wrapper, box_block(0)}, .Box, MAT_WOOD)
		expect_shape(t, {wrapper, box_block(MAT_STONE)}, .Box, MAT_STONE)
	}
}

@(test)
test_collision_mesh_mixed_materials :: proc(t: ^testing.T) {
	// The mesh emits one big triangle, then three chunk triangles (two strip, one list).
	expect_mesh(t, {MAT_STONE, MAT_WOOD}, 0, 1, MAT_STONE, {MAT_STONE, MAT_WOOD, MAT_WOOD, MAT_WOOD})
	expect_mesh(t, {0, MAT_WOOD}, 0, 1, MAT_WOOD, {0, MAT_WOOD, MAT_WOOD, MAT_WOOD})
	// An index past the material table means no material.
	expect_mesh(t, {MAT_STONE}, 0, 7, MAT_STONE, {MAT_STONE, 0, 0, 0})
}

@(test)
test_collision_mesh_uniform_material :: proc(t: ^testing.T) {
	expect_mesh(t, {MAT_STONE, MAT_WOOD}, 1, 1, MAT_WOOD, nil)
	expect_mesh(t, {MAT_STONE, MAT_STONE}, 0, 1, MAT_STONE, nil)
	expect_mesh(t, {}, 0, 0, 0, nil)
}

// Every truncated mesh must parse or fail with no leak, and keep one material per triangle.
@(test)
test_collision_frees_all_memory :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	context.allocator = mem.tracking_allocator(&track)

	mesh := mesh_data_block({MAT_STONE, MAT_WOOD}, 0, 1)
	mixed := 0
	for n in 0 ..= len(mesh.data) {
		col := parse_shapes(t, {mesh_block(FIRST_SHAPE + 1), {mesh.type, mesh.data[:n]}})
		for s in col.shapes {
			if len(s.tri_materials) == 0 {continue}
			mixed += 1
			testing.expect_value(t, len(s.tri_materials), len(s.indices) / 3)
		}
		nif.destroy_collision(&col)
	}
	testing.expect(t, mixed > 0, "a mixed mesh must be in the sweep")
	testing.expect_value(t, len(track.allocation_map), 0)
	testing.expect_value(t, len(track.bad_free_array), 0)
}

@(private = "file")
parse_shapes :: proc(t: ^testing.T, shapes: []Block) -> nif.Collision {
	data := build_collision_nif(shapes)
	h, ok := nif.parse_header(data)
	testing.expect(t, ok, "parse header")
	defer nif.destroy_header(&h)
	return nif.parse_collision(data, &h)
}

@(private = "file")
expect_shape :: proc(
	t: ^testing.T, shapes: []Block, kind: nif.Collision_Kind, material: u32, tri_materials: []u32 = nil, loc := #caller_location,
) {
	col := parse_shapes(t, shapes)
	defer nif.destroy_collision(&col)
	testing.expect_value(t, len(col.shapes), 1, loc = loc)
	if len(col.shapes) != 1 {return}
	s := col.shapes[0]
	testing.expect_value(t, s.kind, kind, loc = loc)
	testing.expect_value(t, s.material, material, loc = loc)
	testing.expectf(t, slice.equal(s.tri_materials, tri_materials), "tri_materials: got %v want %v", s.tri_materials, tri_materials, loc = loc)
	if len(tri_materials) > 0 {
		testing.expect_value(t, len(s.indices) / 3, len(tri_materials), loc = loc)
	}
}

@(private = "file")
expect_mesh :: proc(
	t: ^testing.T, mats: []u32, big_mat, chunk_mat: u32, material: u32, tri_materials: []u32, loc := #caller_location,
) {
	blocks := []Block{mesh_block(FIRST_SHAPE + 1), mesh_data_block(mats, big_mat, chunk_mat)}
	expect_shape(t, blocks, .Mesh, material, tri_materials, loc)
}

// --- fixtures (temp-allocated) ---

@(private = "file")
Block :: struct {
	type: string,
	data: []u8,
}

@(private = "file")
FIRST_SHAPE :: 3 // block index of the first shape in build_collision_nif

@(private = "file")
new_buf :: proc() -> [dynamic]u8 {return make([dynamic]u8, context.temp_allocator)}

// convex_base starts a shape block: material @0, radius @4, zeros up to `size`.
@(private = "file")
convex_base :: proc(material: u32, size: int) -> [dynamic]u8 {
	b := new_buf()
	cput_u32(&b, material)
	cput_f32(&b, 0.05)
	resize(&b, size)
	return b
}

@(private = "file")
box_block :: proc(material: u32) -> Block {
	b := convex_base(material, 16)
	cput_floats(&b, 1, 2, 3, 0) // dimensions @16, unused float
	return {"bhkBoxShape", b[:]}
}

@(private = "file")
sphere_block :: proc(material: u32) -> Block {
	b := convex_base(material, 8)
	return {"bhkSphereShape", b[:]}
}

@(private = "file")
capsule_block :: proc(material: u32) -> Block {
	b := convex_base(material, 16)
	cput_floats(&b, 0, 0, 0, 0.5) // point 1, radius 1
	cput_floats(&b, 0, 0, 1, 0.5) // point 2, radius 2
	return {"bhkCapsuleShape", b[:]}
}

@(private = "file")
convex_block :: proc(material: u32) -> Block {
	b := convex_base(material, 32)
	cput_u32(&b, 4) // num verts
	cput_floats(&b, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0)
	return {"bhkConvexVerticesShape", b[:]}
}

@(private = "file")
transform_block :: proc(type: string, child: i32, material: u32) -> Block {
	b := new_buf()
	cput_i32(&b, child)
	cput_u32(&b, material)
	resize(&b, 20) // radius, padding
	cput_floats(&b, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
	return {type, b[:]}
}

@(private = "file")
strips_block :: proc(material: u32, data_ref: i32) -> Block {
	b := convex_base(material, 48)
	cput_u32(&b, 1) // num strips data
	cput_i32(&b, data_ref)
	return {"bhkNiTriStripsShape", b[:]}
}

// strips_data_block is one triangle.
@(private = "file")
strips_data_block :: proc() -> Block {
	b := new_buf()
	cput_i32(&b, 0) // group id
	cput_u16(&b, 3) // num verts
	append(&b, 0, 0, 1) // keep flags, compress flags, has vertices
	cput_floats(&b, 0, 0, 0, 1, 0, 0, 0, 1, 0)
	cput_u16(&b, 0) // vector flags
	cput_u32(&b, 0) // reserved
	append(&b, 0) // has normals
	cput_floats(&b, 0, 0, 0, 1) // center, radius
	append(&b, 0) // has colors
	cput_u16(&b, 0) // consistency flags
	cput_i32(&b, -1) // additional data
	cput_u16s(&b, 1, 1, 3) // num triangles, num strips, strip length
	append(&b, 1) // has points
	cput_u16s(&b, 0, 1, 2)
	return {"NiTriStripsData", b[:]}
}

@(private = "file")
mesh_block :: proc(data_ref: i32) -> Block {
	b := new_buf()
	resize(&b, 52)
	cput_i32(&b, data_ref)
	return {"bhkCompressedMeshShape", b[:]}
}

// mesh_data_block has one bad big triangle (dropped), one good one, and one chunk: a strip of
// two triangles, then a list of one.
@(private = "file")
mesh_data_block :: proc(mats: []u32, big_mat, chunk_mat: u32) -> Block {
	b := new_buf()
	resize(&b, 54) // index bits/masks, error, aabb, welding + material type
	for _ in 0 ..< 3 {cput_u32(&b, 0)} // materials 32/16/8
	cput_u32(&b, u32(len(mats)))
	for m in mats {
		cput_u32(&b, m)
		cput_u32(&b, 1) // HavokFilter
	}
	cput_u32(&b, 0) // named materials
	cput_u32(&b, 0) // chunk transforms

	cput_u32(&b, 3) // big verts
	cput_floats(&b, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0)
	cput_u32(&b, 2) // big tris
	for last in ([2]u16{99, 2}) {
		cput_u16s(&b, 0, 1, last)
		cput_u32(&b, big_mat)
		cput_u16(&b, 0) // welding
	}

	cput_u32(&b, 1) // chunks
	cput_floats(&b, 0, 0, 0, 0) // origin
	cput_u32(&b, chunk_mat)
	cput_u16s(&b, 0, 0) // reference, transform index
	cput_u32(&b, 12) // vertex components
	cput_u16s(&b, 0, 0, 0, 1000, 0, 0, 0, 1000, 0, 1000, 1000, 0)
	cput_u32(&b, 7) // indices
	cput_u16s(&b, 0, 1, 2, 3, 0, 1, 2)
	cput_u32(&b, 1) // strips
	cput_u16(&b, 4)
	cput_u32(&b, 0) // welding
	return {"bhkCompressedMeshShapeData", b[:]}
}

// build_collision_nif assembles a complete NIF: header → NiNode w/ a collision ref,
// bhkCollisionObject, bhkRigidBodyT, then `shapes` (the body owns the first) → footer (root = 0).
@(private = "file")
build_collision_nif :: proc(shapes: []Block) -> []u8 {
	// --- block 0: NiNode "Root", collision ref = block 1, no children ---
	n0 := new_buf()
	cput_i32(&n0, 0) // Name → strings[0] "Root"
	cput_u32(&n0, 0) // num extra data
	cput_i32(&n0, -1) // controller
	cput_u32(&n0, 0) // flags
	cput_floats(&n0, 0, 0, 0) // translation
	cput_floats(&n0, 1, 0, 0, 0, 1, 0, 0, 0, 1) // rotation (identity)
	cput_f32(&n0, 1) // scale
	cput_i32(&n0, 1) // collision object → block 1
	cput_u32(&n0, 0) // num children

	// --- block 1: bhkCollisionObject → body = block 2 ---
	n1 := new_buf()
	cput_i32(&n1, 0) // Target (back-ptr)
	cput_u16(&n1, 1) // Flags (bhkCOFlags)
	cput_i32(&n1, 2) // Body → block 2

	// --- block 2: bhkRigidBodyT: shape @0, translation @52, rotation @68 ---
	n2 := new_buf()
	cput_i32(&n2, FIRST_SHAPE) // Shape (bhkWorldObject.Shape, first field)
	resize(&n2, 52) // filter/world/entity cinfo, unused here
	cput_floats(&n2, 10, 0, 0, 0) // translation @52 (vec4)
	cput_floats(&n2, 0, 0, 0, 1) // rotation @68 (quat xyzw)

	blocks := make([dynamic]Block, context.temp_allocator)
	append(&blocks, Block{"NiNode", n0[:]}, Block{"bhkCollisionObject", n1[:]}, Block{"bhkRigidBodyT", n2[:]})
	append(&blocks, ..shapes)

	// --- header ---
	b := new_buf()
	append(&b, ..transmute([]u8)string("Gamebryo File Format, Version 20.2.0.7\n"))
	cput_u32(&b, 0x14020007) // version
	append(&b, 1) // little-endian
	cput_u32(&b, 12) // user version
	cput_u32(&b, u32(len(blocks)))
	cput_u32(&b, 83) // BS version
	append(&b, 0, 0, 0) // export info: 3 empty short strings

	cput_u16(&b, u16(len(blocks))) // num block types (one per block)
	for bl in blocks {cput_sized(&b, bl.type)}
	for i in 0 ..< len(blocks) {cput_u16(&b, u16(i))} // per-block type index
	for bl in blocks {cput_u32(&b, u32(len(bl.data)))} // sizes

	cput_u32(&b, 1) // num strings
	cput_u32(&b, 4) // max string length
	cput_sized(&b, "Root")
	cput_u32(&b, 0) // num groups

	for bl in blocks {append(&b, ..bl.data)}

	// --- footer: 1 root, block 0 ---
	cput_u32(&b, 1)
	cput_i32(&b, 0)
	return b[:]
}

@(private = "file")
cput_floats :: proc(b: ^[dynamic]u8, vs: ..f32) {
	for v in vs {cput_f32(b, v)}
}

@(private = "file")
cput_u16s :: proc(b: ^[dynamic]u8, vs: ..u16) {
	for v in vs {cput_u16(b, v)}
}

@(private = "file")
cput_u16 :: proc(b: ^[dynamic]u8, v: u16) {
	t: [2]u8
	endian.put_u16(t[:], .Little, v)
	append(b, ..t[:])
}

@(private = "file")
cput_u32 :: proc(b: ^[dynamic]u8, v: u32) {
	t: [4]u8
	endian.put_u32(t[:], .Little, v)
	append(b, ..t[:])
}

@(private = "file")
cput_i32 :: proc(b: ^[dynamic]u8, v: i32) {cput_u32(b, transmute(u32)v)}

@(private = "file")
cput_f32 :: proc(b: ^[dynamic]u8, v: f32) {cput_u32(b, transmute(u32)v)}

@(private = "file")
cput_sized :: proc(b: ^[dynamic]u8, s: string) {
	cput_u32(b, u32(len(s)))
	append(b, ..transmute([]u8)s)
}
