package unit_tests

// Requirement tests for the navmesh tile cache: the sim never waits for a tile, obstacles reroute paths,
// and the tile queries answer as a scan of every triangle does.

import "base:runtime"
import "core:math/linalg"
import "core:math/rand"
import "core:mem"
import "core:slice"
import "core:sync"
import "core:testing"
import "../../src/formats/esm"
import "../../src/gamedb"
import "../../src/nav"

@(private = "file")
CELL :: nav.Form_ID(0x100)
@(private = "file")
MESH :: nav.Form_ID(0x1000)
@(private = "file")
WATER :: u16(esm.NAV_TRI_WATER)

// Rig is a db of made-up navmeshes and a mesh over them. While `gate` is held the worker cannot build,
// so a call that waits for it hangs.
@(private = "file")
Rig :: struct {
	track:  mem.Tracking_Allocator,
	shared: mem.Mutex_Allocator,
	sim:    int,
	gate:   sync.Mutex,
	db:     gamedb.DB,
	mesh:   nav.Path_Mesh,
}

@(private = "file")
rig_init :: proc(r: ^Rig) -> runtime.Allocator {
	mem.tracking_allocator_init(&r.track, context.allocator)
	r.track.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array
	mem.mutex_allocator_init(&r.shared, mem.tracking_allocator(&r.track))
	r.sim = sync.current_thread_id()
	r.db.navmeshes = make(map[nav.Form_ID][dynamic]gamedb.Navmesh, context.temp_allocator)
	return {rig_alloc_proc, r}
}

@(private = "file")
rig_alloc_proc :: proc(data: rawptr, mode: runtime.Allocator_Mode, size, align: int, old: rawptr, old_size: int, loc := #caller_location) -> ([]byte, runtime.Allocator_Error) {
	r := (^Rig)(data)
	if sync.current_thread_id() != r.sim {sync.mutex_guard(&r.gate)}
	return mem.mutex_allocator_proc(&r.shared, mode, size, align, old, old_size, loc)
}

@(private = "file")
rig_finish :: proc(t: ^testing.T, r: ^Rig, loc := #caller_location) {
	nav.destroy(&r.mesh)
	testing.expect_value(t, len(r.track.allocation_map), 0, loc = loc)
	testing.expect_value(t, len(r.track.bad_free_array), 0, loc = loc)
	mem.tracking_allocator_destroy(&r.track)
}

@(private = "file")
add_mesh :: proc(r: ^Rig, cell, form: nav.Form_ID, geo: esm.Navmesh) {
	if cell not_in r.db.navmeshes {r.db.navmeshes[cell] = make([dynamic]gamedb.Navmesh, context.temp_allocator)}
	append(&r.db.navmeshes[cell], gamedb.Navmesh{form, cell, geo})
}

// floor is a grid of square quads, two triangles each. Its east and west borders are portals to the
// floors `east` and `west` of the same shape (0 = open border).
@(private = "file")
floor :: proc(origin: [3]f32, nx, ny: int, size: f32, west := nav.Form_ID(0), east := nav.Form_ID(0)) -> esm.Navmesh {
	verts := make([dynamic][3]f32, context.temp_allocator)
	tris := make([dynamic]esm.Nav_Tri, context.temp_allocator)
	links := make([dynamic]esm.Nav_Edge_Link, context.temp_allocator)
	for y in 0 ..= ny {
		for x in 0 ..= nx {append(&verts, origin + {f32(x) * size, f32(y) * size, 0})}
	}
	for y in 0 ..< ny {
		for x in 0 ..< nx {
			v := u16(y * (nx + 1) + x)
			up := v + u16(nx + 1)
			lower := i16(2 * (y * nx + x))
			upper, row := lower + 1, i16(2 * nx)
			low := esm.Nav_Tri{verts = {v, v + 1, up + 1}, adj = {upper - row if y > 0 else -1, lower + 3 if x < nx - 1 else -1, upper}}
			high := esm.Nav_Tri{verts = {v, up + 1, up}, adj = {lower, lower + row if y < ny - 1 else -1, lower - 2 if x > 0 else -1}}
			if x == nx - 1 && east != 0 {
				low.adj[1], low.flags = i16(len(links)), 1 << 1
				append(&links, esm.Nav_Edge_Link{east, u16(2 * y * nx + 1), .Portal})
			}
			if x == 0 && west != 0 {
				high.adj[2], high.flags = i16(len(links)), 1 << 2
				append(&links, esm.Nav_Edge_Link{west, u16(2 * (y * nx + nx - 1)), .Portal})
			}
			append(&tris, low, high)
		}
	}
	return {verts = verts[:], tris = tris[:], edge_links = links[:]}
}

// corridor puts `n` cells in a row along x, each one quad wide and four long, joined by portals.
@(private = "file")
corridor :: proc(r: ^Rig, n: int) {
	for i in 0 ..< n {
		id := nav.Form_ID(i)
		west := MESH + id - 1 if i > 0 else 0
		east := MESH + id + 1 if i < n - 1 else 0
		add_mesh(r, CELL + id, MESH + id, floor({f32(i) * 4096, 0, 0}, 4, 1, 1024, west, east))
	}
}

@(private = "file")
path_of :: proc(r: ^Rig, from, to: [3]f32) -> (path: [][3]f32, ok: bool) {
	out := make([dynamic][3]f32, context.temp_allocator)
	ok = nav.find_path(&r.mesh, from, to, &out)
	return out[:], ok
}

@(private = "file")
goes_straight :: proc(r: ^Rig, from, to: [3]f32) -> bool {
	path, ok := path_of(r, from, to)
	if !ok || linalg.distance(path[len(path) - 1], to) > 1 {return false}
	walked, at := f32(0), from
	for corner in path {
		walked += linalg.distance(at, corner)
		at = corner
	}
	return walked < linalg.distance(from, to) + 1
}

// avoids is whether the walk from `from` along the path stays out of a box across XY.
@(private = "file")
avoids :: proc(from: [3]f32, path: [][3]f32, lo, hi: [3]f32) -> bool {
	at := from
	for corner in path {
		for i in 0 ..= 256 {
			p := linalg.lerp(at, corner, f32(i) / 256)
			if p.x > lo.x && p.x < hi.x && p.y > lo.y && p.y < hi.y {return false}
		}
		at = corner
	}
	return true
}

@(test)
test_nav_async_sync_cells_never_waits :: proc(t: ^testing.T) {
	r: Rig
	context.allocator = rig_init(&r)
	defer rig_finish(t, &r)
	corridor(&r, 2)
	cells := []nav.Form_ID{CELL, CELL + 1}
	from, to := [3]f32{200, 512, 0}, [3]f32{7900, 512, 0}

	nav.rebuild(&r.mesh, &r.db, cells)
	testing.expect(t, goes_straight(&r, from, to), "rebuild is ready on return")

	nav.enable_async(&r.mesh, context.allocator)
	nav.enable_async(&r.mesh, context.allocator) // the second call does nothing
	sync.mutex_lock(&r.gate)
	nav.sync_cells(&r.mesh, &r.db, cells)
	nav.sync_cells(&r.mesh, &r.db, cells)
	testing.expect_value(t, len(r.mesh.cells), 0) // the worker is stalled, and the call came back
	_, found := path_of(&r, from, to)
	testing.expect(t, !found, "no tile, no path")
	sync.mutex_unlock(&r.gate)

	nav.flush(&r.mesh)
	testing.expect_value(t, len(r.mesh.cells), 2)
	testing.expect(t, goes_straight(&r, from, to), "the path crosses the portal")
	testing.expect(t, goes_straight(&r, to, from), "and back")
}

@(test)
test_nav_async_revisited_cell_is_ready_at_once :: proc(t: ^testing.T) {
	r: Rig
	context.allocator = rig_init(&r)
	defer rig_finish(t, &r)
	corridor(&r, 2)
	from, to := [3]f32{200, 512, 0}, [3]f32{7900, 512, 0}
	nav.enable_async(&r.mesh, context.allocator)
	nav.sync_cells(&r.mesh, &r.db, {CELL, CELL + 1})
	nav.flush(&r.mesh)

	nav.sync_cells(&r.mesh, &r.db, {CELL + 1})
	testing.expect(t, CELL not_in r.mesh.cells, "the cell left the mesh")

	sync.mutex_lock(&r.gate)
	nav.sync_cells(&r.mesh, &r.db, {CELL, CELL + 1})
	testing.expect(t, goes_straight(&r, from, to), "the revisited cell is in without the worker")
	sync.mutex_unlock(&r.gate)
}

@(test)
test_nav_async_cache_is_bounded :: proc(t: ^testing.T) {
	r: Rig
	context.allocator = rig_init(&r)
	defer rig_finish(t, &r)
	N :: nav.MAX_CACHED_TILES + 20
	corridor(&r, N)
	nav.enable_async(&r.mesh, context.allocator)
	visit :: proc(r: ^Rig, cells: []nav.Form_ID) {
		nav.sync_cells(&r.mesh, &r.db, cells)
		nav.flush(&r.mesh)
	}
	for i in 0 ..< N {
		visit(&r, {CELL + nav.Form_ID(i)})
		if i == N / 2 {visit(&r, {CELL})} // used again, so it outlives the cells after it
		testing.expect(t, len(r.mesh.cache.tiles) <= nav.MAX_CACHED_TILES, "over the cap")
	}
	testing.expect(t, CELL in r.mesh.cache.tiles, "a recently used cell stays")
	testing.expect(t, CELL + 1 not_in r.mesh.cache.tiles, "the oldest goes first")

	all := make([]nav.Form_ID, N, context.temp_allocator)
	for &c, i in all {c = CELL + nav.Form_ID(i)}
	visit(&r, all)
	testing.expect_value(t, len(r.mesh.cells), N) // a live cell is never evicted
	visit(&r, {CELL})
	testing.expect_value(t, len(r.mesh.cache.tiles), nav.MAX_CACHED_TILES)
}

@(test)
test_nav_async_obstacle_reroutes :: proc(t: ^testing.T) {
	for async in ([]bool{false, true}) {
		r: Rig
		context.allocator = rig_init(&r)
		defer rig_finish(t, &r)
		add_mesh(&r, CELL, MESH, floor({}, 5, 3, 256))
		if async {nav.enable_async(&r.mesh, context.allocator)}
		ready :: proc(r: ^Rig) {
			nav.sync_cells(&r.mesh, &r.db, {CELL})
			nav.flush(&r.mesh)
		}
		from, to := [3]f32{128, 384, 0}, [3]f32{1152, 384, 0}
		lo, hi := [3]f32{600, 344, -10}, [3]f32{680, 424, 50} // in the middle quad
		ready(&r)
		testing.expect(t, goes_straight(&r, from, to), "open")

		nav.set_obstacle(&r.mesh, &r.db, 1, lo + {0, 0, 500}, hi + {0, 0, 500})
		ready(&r)
		testing.expect(t, goes_straight(&r, from, to), "an obstacle overhead blocks nothing")

		nav.set_obstacle(&r.mesh, &r.db, 1, lo, hi)
		ready(&r)
		path, ok := path_of(&r, from, to)
		testing.expect(t, ok && avoids(from, path, lo, hi), "the path goes around")
		testing.expect(t, linalg.distance(path[len(path) - 1], to) < 1, "and arrives")
		quad := [3]f32{640, 384, 0}
		for p in nav.dry_points_near(&r.mesh, quad, 400) {
			testing.expect(t, abs(p.x - quad.x) > 128 || abs(p.y - quad.y) > 128, "no spot is under the obstacle")
		}

		nav.set_obstacle(&r.mesh, &r.db, 1, {600, 0, -10}, {680, 768, 50}) // wall to wall
		ready(&r)
		_, ok = path_of(&r, from, to)
		testing.expect(t, !ok, "no way through")

		nav.remove_obstacle(&r.mesh, 1)
		ready(&r)
		testing.expect(t, goes_straight(&r, from, to), "open again")
	}
}

@(test)
test_nav_async_obstacle_changes_during_a_build :: proc(t: ^testing.T) {
	r: Rig
	context.allocator = rig_init(&r)
	defer rig_finish(t, &r)
	corridor(&r, 2)
	nav.enable_async(&r.mesh, context.allocator)
	from, to := [3]f32{200, 512, 0}, [3]f32{3900, 512, 0}
	lo, hi := [3]f32{1400, 0, -10}, [3]f32{1600, 1024, 10}

	// the cell leaves before its first tile lands, and the obstacle comes after
	sync.mutex_lock(&r.gate)
	nav.sync_cells(&r.mesh, &r.db, {CELL})
	nav.sync_cells(&r.mesh, &r.db, {CELL + 1})
	nav.set_obstacle(&r.mesh, &r.db, 1, lo, hi)
	sync.mutex_unlock(&r.gate)
	nav.flush(&r.mesh)
	nav.sync_cells(&r.mesh, &r.db, {CELL})
	nav.flush(&r.mesh)
	_, ok := path_of(&r, from, to)
	testing.expect(t, !ok, "the late obstacle blocks")

	// the old tile serves while the worker is stalled, and only the last change counts
	sync.mutex_lock(&r.gate)
	nav.remove_obstacle(&r.mesh, 1)
	nav.sync_cells(&r.mesh, &r.db, {CELL})
	_, ok = path_of(&r, from, to)
	testing.expect(t, CELL in r.mesh.cells && !ok, "the old tile serves")
	nav.set_obstacle(&r.mesh, &r.db, 2, lo, hi)
	nav.remove_obstacle(&r.mesh, 2)
	sync.mutex_unlock(&r.gate)
	nav.flush(&r.mesh)
	testing.expect(t, goes_straight(&r, from, to), "open again")
}

// soup is triangles of every size in no order, some of them water.
@(private = "file")
soup :: proc(origin: [3]f32, n: int) -> esm.Navmesh {
	verts := make([][3]f32, 3 * n, context.temp_allocator)
	tris := make([]esm.Nav_Tri, n, context.temp_allocator)
	for &tri, i in tris {
		at := origin + {rand.float32_range(0, 4096), rand.float32_range(0, 4096), rand.float32_range(0, 600)}
		reach := rand.choice([]f32{40, 300, 2000})
		for &v, k in tri.verts {
			v = u16(3 * i + k)
			verts[v] = at + {rand.float32_range(-reach, reach), rand.float32_range(-reach, reach), rand.float32_range(-20, 20)}
		}
		tri.adj = -1
		if i % 5 == 0 {tri.flags = WATER}
	}
	return {verts = verts, tris = tris}
}

@(test)
test_nav_async_tile_queries_match_a_full_scan :: proc(t: ^testing.T) {
	r: Rig
	context.allocator = rig_init(&r)
	defer rig_finish(t, &r)
	add_mesh(&r, CELL, MESH, soup({-4096, 0, 0}, 300))
	add_mesh(&r, CELL, MESH + 1, soup({-4096, 0, 500}, 100))
	add_mesh(&r, CELL + 1, MESH + 2, floor({0, 0, 0}, 8, 8, 512)) // a point on an edge is a tie
	add_mesh(&r, CELL + 1, MESH + 3, floor({0, 0, 400}, 8, 8, 512))
	add_mesh(&r, CELL + 2, MESH + 4, soup({0, 4096, 0}, 50))
	add_mesh(&r, CELL + 2, MESH + 5, floor({300_000, 4096, 0}, 1, 1, 256)) // sparse: the grid hits its cap
	nav.rebuild(&r.mesh, &r.db, {CELL, CELL + 1, CELL + 2, CELL + 3}) // the last has no navmesh
	testing.expect(t, CELL + 3 in r.mesh.cells, "a cell without a navmesh is loaded too")
	for _, tile in r.mesh.cache.tiles {
		testing.expect(t, tile.grid_w <= nav.MAX_GRID_DIM && tile.grid_h <= nav.MAX_GRID_DIM, "grid over its cap")
	}
	scan := nav.Path_Mesh{meshes = r.mesh.meshes} // no tiles

	points := make([dynamic][3]f32, context.temp_allocator)
	append(&points, [3]f32{1024, 1024, 0}, [3]f32{1024, 1024, 200}, [3]f32{0, 2048, 400}, [3]f32{-50_000, 90_000, 0}, [3]f32{150_000, 4096, 0}, [3]f32{300_100, 4200, 0})
	for _ in 0 ..< 400 {
		append(&points, [3]f32{rand.float32_range(-7000, 7000), rand.float32_range(-3000, 11000), rand.float32_range(-200, 1200)})
	}
	by_xyz :: proc(a, b: [3]f32) -> bool {
		if a.x != b.x {return a.x < b.x}
		if a.y != b.y {return a.y < b.y}
		return a.z < b.z
	}
	for p in points {
		got, got_ok := nav.nearest_tri(&r.mesh, p)
		want, want_ok := nav.nearest_tri(&scan, p)
		testing.expectf(t, got_ok == want_ok && got == want, "nearest_tri at %v: %v, a scan says %v", p, got, want)

		radius := rand.float32_range(50, 3000)
		near, all := nav.dry_points_near(&r.mesh, p, radius), nav.dry_points_near(&scan, p, radius)
		for i in 1 ..< len(near) {testing.expect(t, linalg.distance(near[i - 1], p) <= linalg.distance(near[i], p), "nearest first")}
		slice.sort_by(near, by_xyz)
		slice.sort_by(all, by_xyz)
		testing.expectf(t, slice.equal(near, all), "dry_points_near %v, %v: %d points, a scan says %d", p, radius, len(near), len(all))

		// random_point_near takes a radius across XY, so its picks come from a taller column
		picked, picked_ok := nav.random_point_near(&r.mesh, p, radius)
		_, any_ok := nav.random_point_near(&scan, p, radius)
		testing.expect_value(t, picked_ok, any_ok)
		if picked_ok {
			testing.expect(t, linalg.distance(picked.xy, p.xy) <= radius, "the pick is in the radius")
			testing.expect(t, slice.contains(nav.dry_points_near(&scan, picked, 1), picked), "the pick is a dry centre")
		}
	}
	low, _ := nav.nearest_tri(&r.mesh, {3000, 1000, 150})
	high, _ := nav.nearest_tri(&r.mesh, {3000, 1000, 250})
	testing.expect(t, r.mesh.meshes[low.x].form == MESH + 2 && r.mesh.meshes[high.x].form == MESH + 3, "height picks the floor")
}

@(test)
test_nav_async_random_point_reaches_every_triangle :: proc(t: ^testing.T) {
	r: Rig
	context.allocator = rig_init(&r)
	defer rig_finish(t, &r)
	add_mesh(&r, CELL, MESH, floor({}, 8, 8, 512))
	nav.rebuild(&r.mesh, &r.db, {CELL})
	p := [3]f32{2048, 2048, 0}
	want := nav.dry_points_near(&r.mesh, p, 600)
	drawn := make(map[[3]f32]int, context.temp_allocator)
	DRAWS :: 4000
	for _ in 0 ..< DRAWS {
		point, _ := nav.random_point_near(&r.mesh, p, 600)
		drawn[point] += 1
	}
	testing.expect_value(t, len(drawn), len(want))
	for c in want {testing.expect(t, drawn[c] > DRAWS / len(want) / 2, "equal areas are picked about equally")}
}

@(test)
test_nav_async_destroy_with_jobs_in_flight :: proc(t: ^testing.T) {
	for round in 0 ..< 20 {
		r: Rig
		context.allocator = rig_init(&r)
		defer rig_finish(t, &r)
		corridor(&r, 40)
		cells: [40]nav.Form_ID
		for &c, i in cells {c = CELL + nav.Form_ID(i)}
		nav.enable_async(&r.mesh, context.allocator)
		nav.set_obstacle(&r.mesh, &r.db, 1, {0, 0, 0}, {9000, 100, 10})
		nav.sync_cells(&r.mesh, &r.db, cells[:])
		if round % 2 == 0 {nav.sync_cells(&r.mesh, &r.db, cells[:20])} // some tiles are in the mesh by now
		nav.remove_obstacle(&r.mesh, 1)
	}
}
