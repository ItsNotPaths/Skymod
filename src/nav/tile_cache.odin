package nav

// Per-cell navmesh tiles: what the queries need, computed once per cell and cached. A worker thread
// builds them when enable_async ran; else the caller does.
//
//   sync_cells (sim)  ─reqs→  build_tile (worker)  ─ready→  sync_cells (sim)

import "base:runtime"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:sync"
import "core:thread"
import "../formats/esm"
import "../gamedb"

MAX_CACHED_TILES :: 64
MAX_GRID_DIM :: 32
BUCKET_SIZE :: f32(256)
GRID_PAD :: f32(1) // slack on every bucket lookup, so float rounding never hides a triangle

// Nav_Tile is one cell's navmeshes, immutable once built. The per-triangle slices run over `meshes` in order.
Nav_Tile :: struct {
	cell:           Form_ID,
	gen:            u64, // the cell's obstacle generation it was built against
	meshes:         []gamedb.Navmesh, // the geometry is borrowed from gamedb
	centers:        [][3]f32,
	areas:          []f32, // area2: twice the signed XY area
	blocked:        []bool, // under an obstacle
	lo, hi:         [2]f32,
	grid_w, grid_h: i32,
	inv_cell:       f32,
	bucket_off:     []i32, // bucket i is bucket_tris[bucket_off[i]:bucket_off[i + 1]]
	bucket_tris:    []Tri, // {mesh in the tile, triangle}, in every bucket the triangle overlaps
}

// Mesh_Tile_Ref places a mesh of a Path_Mesh in its tile.
Mesh_Tile_Ref :: struct {
	tile:      ^Nav_Tile,
	mesh:      i32, // in tile.meshes
	first_tri: int, // in the tile's per-triangle slices
}

// Obstacle blocks the triangles its box touches, in any space. Remove it when its space unloads.
Obstacle :: struct {
	id:     u64,
	lo, hi: [3]f32,
}

@(private)
Tile_Req :: struct {
	db:        ^gamedb.DB,
	cell:      Form_ID,
	gen:       u64,
	obstacles: []Obstacle, // owned, so the worker reads no sim state
}

Tile_Cache :: struct {
	// sim side
	home:       runtime.Allocator, // holds the cache itself
	tile_alloc: runtime.Allocator, // holds what crosses threads
	db:         ^gamedb.DB,
	active:     [dynamic]Form_ID, // the cells the last sync asked for
	tiles:      map[Form_ID]^Nav_Tile,
	lru:        [dynamic]Form_ID, // the cached cells, oldest use first
	obstacles:  map[u64]Obstacle,
	cell_gen:   map[Form_ID]u64,
	inflight:   map[Form_ID]u64, // the newest generation asked of the worker
	dirty:      bool, // the Path_Mesh no longer matches the active tiles
	worker:     ^thread.Thread,
	// shared, under mu
	mu:         sync.Mutex,
	sema:       sync.Sema, // counts requests, plus the shutdown wake
	drained:    sync.Cond,
	reqs:       [dynamic]Tile_Req,
	ready:      [dynamic]^Nav_Tile,
	running:    bool,
	busy:       bool,
}

// enable_async starts the tile worker. `alloc` must be thread-safe. Tiles built before it are dropped.
enable_async :: proc(m: ^Path_Mesh, alloc: runtime.Allocator) {
	c := cache_of(m)
	if c.worker != nil {return}
	clear_mesh(m)
	clear(&c.active)
	clear(&c.lru)
	for _, t in c.tiles {destroy_tile(t, c.tile_alloc)}
	clear(&c.tiles)
	c.tile_alloc = alloc
	c.reqs = make([dynamic]Tile_Req, alloc)
	c.ready = make([dynamic]^Nav_Tile, alloc)
	c.running = true
	c.worker = thread.create(worker_proc)
	c.worker.data = c
	thread.start(c.worker)
}

// sync_cells makes the mesh the ready tiles of `cells`. With a worker it never waits: a cell joins
// m.cells once its tile lands, and a stale tile serves until its replacement does.
sync_cells :: proc(m: ^Path_Mesh, db: ^gamedb.DB, cells: []Form_ID) {
	c := cache_of(m)
	refresh(m, db, cells, c.worker != nil)
}

// rebuild is sync_cells, but every tile is ready on return.
rebuild :: proc(m: ^Path_Mesh, db: ^gamedb.DB, cells: []Form_ID) {
	refresh(m, db, cells, false)
}

// set_obstacle adds or moves an obstacle. The next sync_cells sees it once the tiles under it are rebuilt.
set_obstacle :: proc(m: ^Path_Mesh, db: ^gamedb.DB, id: u64, lo, hi: [3]f32) {
	c := cache_of(m)
	if db != nil {c.db = db}
	now := Obstacle{id, lo, hi}
	old, moved := c.obstacles[id]
	if moved && old == now {return}
	c.obstacles[id] = now
	invalidate(c, old if moved else now, now)
}

remove_obstacle :: proc(m: ^Path_Mesh, id: u64) {
	if m.cache == nil || id not_in m.cache.obstacles {return}
	_, old := delete_key(&m.cache.obstacles, id)
	invalidate(m.cache, old)
}

// flush waits for the worker to finish every request and puts the results in the mesh.
flush :: proc(m: ^Path_Mesh) {
	c := m.cache
	if c == nil || c.worker == nil {return}
	sync.mutex_lock(&c.mu)
	for len(c.reqs) > 0 || c.busy {sync.cond_wait(&c.drained, &c.mu)}
	sync.mutex_unlock(&c.mu)
	drain(c)
	settle(m, c)
}

destroy :: proc(m: ^Path_Mesh) {
	if m.cache != nil {destroy_cache(m.cache)}
	delete(m.cells)
	delete(m.meshes)
	delete(m.by_form)
	delete(m.mesh_tile)
	m^ = {}
}

// build_tile only reads the db's navmeshes, so any thread can run it.
build_tile :: proc(db: ^gamedb.DB, cell: Form_ID, gen: u64, obstacles: []Obstacle, alloc: runtime.Allocator) -> ^Nav_Tile {
	t := new(Nav_Tile, alloc)
	t.cell, t.gen = cell, gen
	t.meshes = slice.clone(gamedb.navmeshes_in(db, cell), alloc)
	n := 0
	for nm in t.meshes {n += len(nm.tris)}
	t.centers = make([][3]f32, n, alloc)
	t.areas = make([]f32, n, alloc)
	t.blocked = make([]bool, n, alloc)
	t.lo, t.hi = max(f32), min(f32)
	i := 0
	for &nm in t.meshes {
		for tri in nm.tris {
			a, b, c := corners(&nm, tri)
			t.centers[i] = (a + b + c) / 3
			t.areas[i] = area2(a, b, c)
			lo, hi := linalg.min(linalg.min(a, b), c), linalg.max(linalg.max(a, b), c)
			for o in obstacles {t.blocked[i] |= overlaps(lo, hi, o.lo, o.hi)}
			t.lo, t.hi = linalg.min(t.lo, lo.xy), linalg.max(t.hi, hi.xy)
			i += 1
		}
	}
	build_grid(t, alloc)
	return t
}

destroy_tile :: proc(t: ^Nav_Tile, alloc: runtime.Allocator) {
	delete(t.meshes, alloc)
	delete(t.centers, alloc)
	delete(t.areas, alloc)
	delete(t.blocked, alloc)
	delete(t.bucket_off, alloc)
	delete(t.bucket_tris, alloc)
	free(t, alloc)
}

// --- grid ---

@(private = "file")
build_grid :: proc(t: ^Nav_Tile, alloc: runtime.Allocator) {
	extent := linalg.max(t.hi - t.lo, [2]f32{}) // an empty tile's bounds are inverted
	t.inv_cell = 1 / max(BUCKET_SIZE, extent.x / MAX_GRID_DIM, extent.y / MAX_GRID_DIM)
	t.grid_w = min(i32(extent.x * t.inv_cell) + 1, MAX_GRID_DIM)
	t.grid_h = min(i32(extent.y * t.inv_cell) + 1, MAX_GRID_DIM)
	buckets := t.grid_w * t.grid_h
	t.bucket_off = make([]i32, buckets + 1, alloc)
	for &nm in t.meshes {
		for tri in nm.tris {
			first, last := tri_buckets(t, &nm, tri)
			for y in first.y ..= last.y {
				for x in first.x ..= last.x {t.bucket_off[y * t.grid_w + x] += 1}
			}
		}
	}
	for i in 1 ..= buckets {t.bucket_off[i] += t.bucket_off[i - 1]}
	t.bucket_tris = make([]Tri, t.bucket_off[buckets], alloc)
	// each offset is its bucket's end here; filling backwards leaves it at the start
	for &nm, mi in t.meshes {
		for tri, ti in nm.tris {
			first, last := tri_buckets(t, &nm, tri)
			for y in first.y ..= last.y {
				for x in first.x ..= last.x {
					off := &t.bucket_off[y * t.grid_w + x]
					off^ -= 1
					t.bucket_tris[off^] = {i32(mi), i32(ti)}
				}
			}
		}
	}
}

@(private = "file")
tri_buckets :: proc(t: ^Nav_Tile, nm: ^gamedb.Navmesh, tri: esm.Nav_Tri) -> (first, last: [2]i32) {
	a, b, c := corners(nm, tri)
	lo, hi := linalg.min(linalg.min(a, b), c), linalg.max(linalg.max(a, b), c)
	return bucket_at(t, lo.xy - GRID_PAD), bucket_at(t, hi.xy + GRID_PAD)
}

// bucket_at is the bucket under p, or the nearest one when p is off the grid.
@(private)
bucket_at :: proc(t: ^Nav_Tile, p: [2]f32) -> [2]i32 {
	at := (p - t.lo) * t.inv_cell
	return {i32(clamp(at.x, 0, f32(t.grid_w - 1))), i32(clamp(at.y, 0, f32(t.grid_h - 1)))}
}

@(private)
bucket :: proc(t: ^Nav_Tile, x, y: i32) -> []Tri {
	i := y * t.grid_w + x
	return t.bucket_tris[t.bucket_off[i]:t.bucket_off[i + 1]]
}

// bounds_gap is how far p is from the tile's bounds, 0 inside.
@(private)
bounds_gap :: proc(t: ^Nav_Tile, p: [2]f32) -> f32 {
	return linalg.length(linalg.max(linalg.max(t.lo - p, p - t.hi), [2]f32{}))
}

// ring_gap is the least distance from p to a bucket more than k rings away from `at`.
@(private)
ring_gap :: proc(t: ^Nav_Tile, p: [2]f32, at: [2]i32, k: i32) -> f32 {
	size := 1 / t.inv_cell
	gap := math.INF_F32
	if at.x - k > 0 {gap = min(gap, p.x - (t.lo.x + f32(at.x - k) * size))}
	if at.y - k > 0 {gap = min(gap, p.y - (t.lo.y + f32(at.y - k) * size))}
	if at.x + k < t.grid_w - 1 {gap = min(gap, t.lo.x + f32(at.x + k + 1) * size - p.x)}
	if at.y + k < t.grid_h - 1 {gap = min(gap, t.lo.y + f32(at.y + k + 1) * size - p.y)}
	return gap
}

@(private)
overlaps :: proc(a_lo, a_hi, b_lo, b_hi: [$N]f32) -> bool {
	for i in 0 ..< N {if a_lo[i] > b_hi[i] || b_lo[i] > a_hi[i] {return false}}
	return true
}

// --- cache ---

@(private = "file")
cache_of :: proc(m: ^Path_Mesh) -> ^Tile_Cache {
	if m.cache == nil {
		m.cache = new(Tile_Cache)
		m.cache.home, m.cache.tile_alloc = context.allocator, context.allocator
	}
	return m.cache
}

@(private = "file")
destroy_cache :: proc(c: ^Tile_Cache) {
	if c.worker != nil {
		sync.mutex_lock(&c.mu)
		c.running = false
		sync.mutex_unlock(&c.mu)
		sync.sema_post(&c.sema)
		thread.join(c.worker)
		thread.destroy(c.worker)
	}
	for req in c.reqs {delete(req.obstacles, c.tile_alloc)}
	for t in c.ready {destroy_tile(t, c.tile_alloc)}
	for _, t in c.tiles {destroy_tile(t, c.tile_alloc)}
	delete(c.reqs)
	delete(c.ready)
	delete(c.tiles)
	delete(c.active)
	delete(c.lru)
	delete(c.obstacles)
	delete(c.cell_gen)
	delete(c.inflight)
	free(c, c.home)
}

@(private = "file")
refresh :: proc(m: ^Path_Mesh, db: ^gamedb.DB, cells: []Form_ID, async: bool) {
	c := cache_of(m)
	c.db = db
	if !slice.equal(c.active[:], cells) {
		clear(&c.active)
		append(&c.active, ..cells)
		c.dirty = true
	}
	drain(c)
	for cell in cells {
		if t, cached := c.tiles[cell]; cached && t.gen == c.cell_gen[cell] {continue}
		if async {
			request(c, cell)
		} else {
			install(c, build_tile(db, cell, c.cell_gen[cell], obstacle_list(c, context.temp_allocator), c.tile_alloc))
		}
	}
	settle(m, c)
}

// drain installs what the worker finished.
@(private = "file")
drain :: proc(c: ^Tile_Cache) {
	if len(c.inflight) == 0 {return}
	sync.mutex_lock(&c.mu)
	done := slice.clone(c.ready[:], context.temp_allocator)
	clear(&c.ready)
	sync.mutex_unlock(&c.mu)
	for t in done {
		if c.inflight[t.cell] == t.gen {delete_key(&c.inflight, t.cell)}
		install(c, t)
	}
}

// install caches a tile in place of the cell's older one, or destroys it when it is out of date.
@(private = "file")
install :: proc(c: ^Tile_Cache, t: ^Nav_Tile) {
	old, cached := c.tiles[t.cell]
	if t.gen < c.cell_gen[t.cell] || cached && old.gen >= t.gen {
		destroy_tile(t, c.tile_alloc)
		return
	}
	if cached {destroy_tile(old, c.tile_alloc)}
	c.tiles[t.cell] = t
	touch(c, t.cell)
	if slice.contains(c.active[:], t.cell) {c.dirty = true}
}

// settle stitches the active tiles into the mesh, if they changed, and evicts past the cap.
@(private = "file")
settle :: proc(m: ^Path_Mesh, c: ^Tile_Cache) {
	if c.dirty {
		clear_mesh(m)
		for cell in c.active {
			t, cached := c.tiles[cell]
			if !cached || cell in m.cells {continue}
			touch(c, cell)
			m.cells[cell] = true
			first := 0
			for nm, i in t.meshes {
				m.by_form[nm.form] = len(m.meshes)
				append(&m.meshes, nm)
				append(&m.mesh_tile, Mesh_Tile_Ref{t, i32(i), first})
				first += len(nm.tris)
			}
		}
		c.dirty = false
	}
	for i := 0; i < len(c.lru) && len(c.tiles) > MAX_CACHED_TILES; {
		cell := c.lru[i]
		if slice.contains(c.active[:], cell) {
			i += 1
			continue
		}
		destroy_tile(c.tiles[cell], c.tile_alloc)
		delete_key(&c.tiles, cell)
		ordered_remove(&c.lru, i)
	}
}

@(private = "file")
clear_mesh :: proc(m: ^Path_Mesh) {
	clear(&m.cells)
	clear(&m.meshes)
	clear(&m.by_form)
	clear(&m.mesh_tile)
}

@(private = "file")
touch :: proc(c: ^Tile_Cache, cell: Form_ID) {
	if i, found := slice.linear_search(c.lru[:], cell); found {ordered_remove(&c.lru, i)}
	append(&c.lru, cell)
}

// invalidate ages every tile a changed obstacle box touches. A tile not built yet has no bounds, so it ages too.
@(private = "file")
invalidate :: proc(c: ^Tile_Cache, changed: ..Obstacle) {
	stale := make(map[Form_ID]bool, context.temp_allocator)
	for cell, t in c.tiles {
		for o in changed {if overlaps(t.lo, t.hi, o.lo.xy, o.hi.xy) {stale[cell] = true}}
	}
	for cell in c.active {if cell not_in c.tiles {stale[cell] = true}}
	for cell in c.inflight {if cell not_in c.tiles {stale[cell] = true}}
	for cell in stale {
		c.cell_gen[cell] += 1
		if c.worker != nil && slice.contains(c.active[:], cell) {request(c, cell)}
	}
}

@(private = "file")
obstacle_list :: proc(c: ^Tile_Cache, alloc: runtime.Allocator) -> []Obstacle {
	out := make([]Obstacle, len(c.obstacles), alloc)
	i := 0
	for _, o in c.obstacles {
		out[i] = o
		i += 1
	}
	return out
}

// --- worker ---

// request asks the worker for the cell's current generation, in place of an older request still queued.
@(private = "file")
request :: proc(c: ^Tile_Cache, cell: Form_ID) {
	gen := c.cell_gen[cell]
	if asked, ok := c.inflight[cell]; ok && asked == gen {return}
	c.inflight[cell] = gen
	req := Tile_Req{c.db, cell, gen, obstacle_list(c, c.tile_alloc)}
	sync.mutex_guard(&c.mu)
	for &queued in c.reqs {
		if queued.cell == cell {
			delete(queued.obstacles, c.tile_alloc)
			queued = req
			return
		}
	}
	append(&c.reqs, req)
	sync.sema_post(&c.sema)
}

@(private = "file")
worker_proc :: proc(th: ^thread.Thread) {
	c := (^Tile_Cache)(th.data)
	for {
		sync.sema_wait(&c.sema)
		sync.mutex_lock(&c.mu)
		if !c.running {
			sync.mutex_unlock(&c.mu)
			return
		}
		req := pop_front(&c.reqs)
		c.busy = true
		sync.mutex_unlock(&c.mu)

		t := build_tile(req.db, req.cell, req.gen, req.obstacles, c.tile_alloc)
		delete(req.obstacles, c.tile_alloc)

		sync.mutex_lock(&c.mu)
		append(&c.ready, t)
		c.busy = false
		if len(c.reqs) == 0 {sync.cond_broadcast(&c.drained)}
		sync.mutex_unlock(&c.mu)
	}
}
