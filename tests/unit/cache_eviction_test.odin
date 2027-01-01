package unit_tests

// Eviction must bound what a walk leaves behind, and must never free what someone still holds.
// A test sets the budgets on its own cache, never the package globals: other tests run in parallel.

import "core:fmt"
import "core:mem"
import "core:testing"
import "../../src/assetdb"
import "../../src/gamedb"
import "../../src/models"
import "../../src/render"
import "../../src/world"

@(private = "file")
SHAPE_BYTES :: size_of(assetdb.Shape) // a shape with no vertices costs only itself
@(private = "file")
TEX_BYTES :: 1000

// Read before any test can change the globals.
@(private = "file")
boot_model_budget := assetdb.MODEL_CACHE_BYTES
@(private = "file")
boot_texture_budget := assetdb.TEXTURE_CACHE_BYTES

// Without a GPU device every upload yields a nil handle; the cache's bookkeeping is the real one.
@(private = "file")
no_gpu: render.Renderer

@(private = "file")
tracker_init :: proc(track: ^mem.Tracking_Allocator) -> mem.Allocator {
	mem.tracking_allocator_init(track, context.allocator)
	track.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array
	return mem.tracking_allocator(track)
}

@(private = "file")
tracker_finish :: proc(t: ^testing.T, track: ^mem.Tracking_Allocator) {
	for _, leak in track.allocation_map {
		testing.expectf(t, false, "leaked %d bytes from %v", leak.size, leak.location)
	}
	for bad in track.bad_free_array {
		testing.expectf(t, false, "bad free at %v", bad.location)
	}
	mem.tracking_allocator_destroy(track)
}

@(private = "file")
make_cache :: proc(model_budget, tex_budget: int) -> assetdb.Cache {
	c := assetdb.cache_init(&no_gpu, nil)
	c.model_budget, c.tex_budget = model_budget, tex_budget
	return c
}

// upload puts a model in the cache with one shape per texture, as a finished decode does.
@(private = "file")
upload :: proc(c: ^assetdb.Cache, id: models.ID, textures: ..string) -> (^assetdb.Model, bool) {
	shapes := make([]assetdb.Cpu_Shape, len(textures), context.temp_allocator)
	for path, i in textures {
		mips := make([]render.Tex_Mip, 1, context.temp_allocator)
		mips[0] = {width = 1, height = 1, data = make([]u8, TEX_BYTES, context.temp_allocator)}
		shapes[i] = {diffuse_path = path, diffuse = {ok = true, format = .RGBA8, srgb = true, mips = mips}}
	}
	return assetdb.upload_cpu_model(c, id, {ok = true, shapes = shapes})
}

// hold acquires a model and uploads it when it is not resident, as a loading chunk does.
@(private = "file")
hold :: proc(c: ^assetdb.Cache, id: models.ID, textures: ..string) -> ^assetdb.Model {
	assetdb.model_acquire(c, id)
	if !assetdb.has_model(c, id) {upload(c, id, ..textures)}
	return assetdb.model_ptr(c, id)
}

@(private = "file")
Counts :: struct {
	models, textures, model_bytes, tex_bytes, cold, cold_bytes, tex_cold, tex_cold_bytes: int,
}

@(private = "file")
expect_counts :: proc(t: ^testing.T, c: ^assetdb.Cache, want: Counts, loc := #caller_location) {
	got: Counts
	got.models, got.textures, got.model_bytes, got.tex_bytes, got.cold, got.cold_bytes, got.tex_cold, got.tex_cold_bytes = assetdb.cache_counts(c)
	testing.expect_value(t, got, want, loc = loc)
	expect_texture_refs(t, c, loc)
}

@(private = "file")
expect_texture_refs :: proc(t: ^testing.T, c: ^assetdb.Cache, loc := #caller_location) {
	ok, key, want, got := assetdb.debug_check_texture_refs(c)
	testing.expectf(t, ok, "texture refs of %q: want %d, got %d", key, want, got, loc = loc)
}

@(test)
test_cache_eviction_on_by_default :: proc(t: ^testing.T) {
	testing.expect(t, assetdb.DEFAULT_MODEL_CACHE_MB > 0 && assetdb.DEFAULT_TEXTURE_CACHE_MB > 0, "a stock run evicts")
	testing.expect_value(t, boot_model_budget, assetdb.DEFAULT_MODEL_CACHE_MB * 1024 * 1024)
	testing.expect_value(t, boot_texture_budget, assetdb.DEFAULT_TEXTURE_CACHE_MB * 1024 * 1024)
}

@(test)
test_cache_eviction_walk_plateaus :: proc(t: ^testing.T) {
	CELLS :: 200
	WINDOW :: 5
	WARM_UP :: 50
	COMMON :: models.ID(1_000_000) // in every cell

	track: mem.Tracking_Allocator
	context.allocator = tracker_init(&track)
	defer tracker_finish(t, &track)
	c := make_cache(4 * 2 * SHAPE_BYTES, 3 * TEX_BYTES)
	defer assetdb.cache_destroy(&c)

	// A cell holds its own model, its neighbour's (so models overlap) and the common one. Each model
	// has a texture of its own and one it shares with a run of ten models.
	cell_models :: proc(cell: int) -> [3]models.ID {
		return {models.ID(cell + 1), models.ID(cell + 2), COMMON}
	}
	held: [WINDOW][3]^assetdb.Model
	warm_models, warm_textures, late_models, late_textures: int

	for cell in 0 ..< CELLS {
		for id, i in cell_models(cell) {
			own, shared := fmt.tprintf("own%d.dds", id), fmt.tprintf("shared%d.dds", id / 10)
			held[cell % WINDOW][i] = hold(&c, id, own, shared)
		}
		if cell >= WINDOW - 1 {
			for id in cell_models(cell - WINDOW + 1) {assetdb.model_release(&c, id)}
		}

		for live in max(cell - WINDOW + 2, 0) ..= cell {
			for id, i in cell_models(live) {
				m := assetdb.model_ptr(&c, id)
				testing.expectf(t, m != nil && m == held[live % WINDOW][i], "cell %d: held model %d was evicted", cell, id)
			}
		}
		testing.expect(t, c.cold_bytes <= c.model_budget, "cold models stay in budget")
		testing.expect(t, c.tex_cold_bytes <= c.tex_budget, "cold textures stay in budget")
		expect_texture_refs(t, &c)

		if cell < WARM_UP {
			warm_models, warm_textures = max(warm_models, c.model_bytes), max(warm_textures, c.tex_bytes)
		} else {
			late_models, late_textures = max(late_models, c.model_bytes), max(late_textures, c.tex_bytes)
		}
	}
	testing.expect_value(t, late_models, warm_models)
	testing.expect_value(t, late_textures, warm_textures)
}

@(test)
test_cache_eviction_keeps_pinned_textures :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	context.allocator = tracker_init(&track)
	defer tracker_finish(t, &track)
	c := make_cache(1, TEX_BYTES)
	defer assetdb.cache_destroy(&c)

	// Terrain pins a texture two models use.
	hold(&c, 1, "ground.dds", "ground.dds")
	hold(&c, 2, "ground.dds")
	_, pinned := assetdb.get_texture(&c, "Ground.dds")
	testing.expect(t, pinned, "terrain shares the model's texture")
	// Terrain pins a texture that is already cold.
	hold(&c, 3, "rock.dds")
	assetdb.model_release(&c, 3)
	testing.expect_value(t, len(c.tex_cold), 1)
	_, pinned = assetdb.get_texture(&c, "rock.dds")
	testing.expect(t, pinned, "terrain revives a cold texture")

	c.tex_budget = 1
	assetdb.model_release(&c, 1)
	assetdb.model_release(&c, 2)
	expect_counts(t, &c, {textures = 2, tex_bytes = 2 * TEX_BYTES})

	// A model that comes and goes again must not make them evictable.
	hold(&c, 1, "ground.dds", "rock.dds")
	assetdb.model_release(&c, 1)
	expect_counts(t, &c, {textures = 2, tex_bytes = 2 * TEX_BYTES})
}

@(test)
test_cache_eviction_revive_and_reload :: proc(t: ^testing.T) {
	A, B :: models.ID(1), models.ID(2)
	track: mem.Tracking_Allocator
	context.allocator = tracker_init(&track)
	defer tracker_finish(t, &track)
	c := make_cache(2 * SHAPE_BYTES, TEX_BYTES) // room for one cold model and one cold texture
	defer assetdb.cache_destroy(&c)

	// A's two shapes share one texture.
	a := hold(&c, A, "a.dds", "a.dds")
	one_held := Counts{models = 1, textures = 1, model_bytes = 2 * SHAPE_BYTES, tex_bytes = TEX_BYTES}
	expect_counts(t, &c, one_held)

	assetdb.model_release(&c, A)
	one_cold := one_held
	one_cold.cold, one_cold.cold_bytes = 1, 2 * SHAPE_BYTES
	expect_counts(t, &c, one_cold)
	testing.expect(t, hold(&c, A) == a, "a cold model comes back without a reload")
	expect_counts(t, &c, one_held)

	// B pushes A out: A's texture goes cold, and the reload takes it back.
	assetdb.model_release(&c, A)
	hold(&c, B, "b.dds", "b.dds")
	assetdb.model_release(&c, B)
	testing.expect(t, !assetdb.has_model(&c, A), "the oldest cold model is evicted")
	expect_counts(t, &c, {1, 2, 2 * SHAPE_BYTES, 2 * TEX_BYTES, 1, 2 * SHAPE_BYTES, 1, TEX_BYTES})
	testing.expect(t, hold(&c, A, "a.dds", "a.dds") != nil, "an evicted model reloads")
	expect_counts(t, &c, {2, 2, 4 * SHAPE_BYTES, 2 * TEX_BYTES, 1, 2 * SHAPE_BYTES, 0, 0})

	// With no room at all, both models and both textures go.
	c.model_budget, c.tex_budget = 1, 1
	assetdb.model_release(&c, A)
	expect_counts(t, &c, {})
	hold(&c, A, "a.dds", "a.dds")
	expect_counts(t, &c, one_held)
}

@(test)
test_cache_eviction_upload_returns_no_freed_model :: proc(t: ^testing.T) {
	track: mem.Tracking_Allocator
	context.allocator = tracker_init(&track)
	defer tracker_finish(t, &track)
	c := make_cache(1, 1)
	defer assetdb.cache_destroy(&c)

	m, ok := upload(&c, 1, "a.dds") // its chunk unloaded before the decode landed
	testing.expect(t, m == nil && !ok, "an evicted model is not returned")
	expect_counts(t, &c, {})

	assetdb.model_acquire(&c, 1)
	m, ok = upload(&c, 1, "a.dds")
	testing.expect(t, ok && m != nil && m == assetdb.model_ptr(&c, 1), "a held model is kept whatever its size")
}

@(test)
test_cache_eviction_zero_budget_keeps_all :: proc(t: ^testing.T) {
	COUNT :: 50
	track: mem.Tracking_Allocator
	context.allocator = tracker_init(&track)
	defer tracker_finish(t, &track)
	c := make_cache(0, 0)
	defer assetdb.cache_destroy(&c)

	for id in models.ID(1) ..= COUNT {
		hold(&c, id, fmt.tprintf("%d.dds", id))
		assetdb.model_release(&c, id)
	}
	expect_counts(t, &c, {COUNT, COUNT, COUNT * SHAPE_BYTES, COUNT * TEX_BYTES, COUNT, COUNT * SHAPE_BYTES, 0, 0})
}

// An interior loads its models one by one; a later upload must not evict one the cell already took.
@(test)
test_cache_eviction_spares_loading_cell :: proc(t: ^testing.T) {
	CELL :: gamedb.Form_ID(7)
	A, OTHER :: models.ID(1), models.ID(2)
	track: mem.Tracking_Allocator
	context.allocator = tracker_init(&track)
	defer tracker_finish(t, &track)
	s := world.scene_init(&no_gpu, nil)
	defer world.scene_destroy(&s)
	db: gamedb.DB

	s.cache.model_budget = 0
	upload(&s.cache, A, "a.dds")
	s.cache.model_budget = 1
	refs := []world.Ref_Placement{{form_id = 10, model_id = A, scale = 1}}
	world.load_chunk(&s, &db, CELL, refs, proc(user: rawptr, _: f32) {
		upload((^assetdb.Cache)(user), OTHER, "other.dds") // runs after the cell took A
	}, &s.cache)

	m := assetdb.model_ptr(&s.cache, A)
	testing.expect(t, m != nil && s.chunks[CELL].instances[0].model == m, "the cell's model is still resident")
	ok, msg := world.debug_check_model_refs(&s)
	testing.expect(t, ok, msg)

	world.unload_chunk(&s, CELL)
	testing.expect(t, !assetdb.has_model(&s.cache, A), "the unloaded cell let go of its model")
}
