package unit_tests

// Eviction must free each cold model and texture exactly once, on the worker or in place.

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import "../../src/assetdb"
import "../../src/models"

@(private = "file")
MODEL_BYTES :: 100
@(private = "file")
TEX_BYTES :: 1000

@(private = "file")
Locked_Tracker :: struct {
	track:      mem.Tracking_Allocator,
	mu:         sync.Mutex,
	slow_frees: bool, // keeps the worker behind the main thread
}

@(private = "file")
locked_tracker_proc :: proc(
	data: rawptr,
	mode: mem.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	loc := #caller_location,
) -> ([]byte, mem.Allocator_Error) {
	lt := (^Locked_Tracker)(data)
	if lt.slow_frees && mode == .Free {time.sleep(100 * time.Microsecond)}
	sync.mutex_guard(&lt.mu)
	return mem.tracking_allocator_proc(&lt.track, mode, size, alignment, old_memory, old_size, loc)
}

@(private = "file")
tracker_init :: proc(lt: ^Locked_Tracker) -> mem.Allocator {
	heap := runtime.heap_allocator()
	mem.tracking_allocator_init(&lt.track, heap, heap)
	lt.track.bad_free_callback = mem.tracking_allocator_bad_free_callback_add_to_array
	return {locked_tracker_proc, lt}
}

@(private = "file")
tracker_finish :: proc(t: ^testing.T, lt: ^Locked_Tracker, name: string) {
	for _, leak in lt.track.allocation_map {
		testing.expectf(t, false, "%s: leaked %d bytes from %v", name, leak.size, leak.location)
	}
	for bad in lt.track.bad_free_array {
		testing.expectf(t, false, "%s: bad free at %v", name, bad.location)
	}
	mem.tracking_allocator_destroy(&lt.track)
}

// The budgets are package globals and tests run in parallel, so one fixture holds them at a time.
@(private = "file")
budget_mu: sync.Mutex

// Fixture tracks the main thread's allocator and the entry allocator apart: a free with the wrong one
// is a bad free.
@(private = "file")
Fixture :: struct {
	main, entry:              Locked_Tracker,
	main_alloc, entry_alloc:  mem.Allocator,
	old_models, old_textures: int,
}

@(private = "file")
fixture_init :: proc(f: ^Fixture, model_budget, texture_budget: int) {
	f.main_alloc = tracker_init(&f.main)
	f.entry_alloc = tracker_init(&f.entry)
	sync.mutex_lock(&budget_mu)
	f.old_models, f.old_textures = assetdb.MODEL_CACHE_BYTES, assetdb.TEXTURE_CACHE_BYTES
	assetdb.MODEL_CACHE_BYTES, assetdb.TEXTURE_CACHE_BYTES = model_budget, texture_budget
}

@(private = "file")
fixture_finish :: proc(t: ^testing.T, f: ^Fixture) {
	assetdb.MODEL_CACHE_BYTES, assetdb.TEXTURE_CACHE_BYTES = f.old_models, f.old_textures
	sync.mutex_unlock(&budget_mu)
	tracker_finish(t, &f.main, "main allocator")
	tracker_finish(t, &f.entry, "entry allocator")
}

// add_held_model makes a model resident with its own texture and one holder. Odd IDs get u32 indices.
@(private = "file")
add_held_model :: proc(c: ^assetdb.Cache, id: models.ID) {
	path := fmt.tprintf("textures\\%d.dds", id)
	c.textures[strings.concatenate({path, "|s"})] = {refs = 1, bytes = TEX_BYTES}
	c.tex_bytes += TEX_BYTES

	alloc := c.entry_alloc
	m := new(assetdb.Model, alloc)
	m.id = id
	m.bytes = MODEL_BYTES
	m.shapes = make([]assetdb.Shape, 2, alloc)
	m.shapes[0].diffuse_path = strings.clone(path, alloc)
	m.shapes[1].diffuse_path = strings.clone("", alloc)
	m.pick_pos = make([][3]u16, 3, alloc)
	if id % 2 == 1 {
		m.pick_idx32 = make([]u32, 3, alloc)
	} else {
		m.pick_idx16 = make([]u16, 3, alloc)
	}
	m.pick_shape = make([]u16, 1, alloc)
	m.shape_body = make([]int, 2, alloc)
	c.loaded[id] = m
	c.model_bytes += m.bytes
	assetdb.model_acquire(c, id)
}

@(private = "file")
evict_models :: proc(c: ^assetdb.Cache, count: int) {
	for i in 1 ..= count {add_held_model(c, models.ID(i))}
	for i in 1 ..= count {assetdb.model_release(c, models.ID(i))}
}

@(private = "file")
expect_empty :: proc(t: ^testing.T, c: ^assetdb.Cache) {
	n_models, n_textures, model_bytes, tex_bytes, cold, cold_bytes, tex_cold, tex_cold_bytes := assetdb.cache_counts(c)
	testing.expect_value(t, n_models, 0)
	testing.expect_value(t, n_textures, 0)
	testing.expect_value(t, model_bytes, 0)
	testing.expect_value(t, tex_bytes, 0)
	testing.expect_value(t, cold, 0)
	testing.expect_value(t, cold_bytes, 0)
	testing.expect_value(t, tex_cold, 0)
	testing.expect_value(t, tex_cold_bytes, 0)
}

@(test)
test_assetdb_unref_worker_frees_evicted :: proc(t: ^testing.T) {
	COUNT :: 16
	f: Fixture
	fixture_init(&f, 1, 1)
	defer fixture_finish(t, &f)
	context.allocator = f.main_alloc
	c := assetdb.cache_init(nil, nil, unref_alloc = f.entry_alloc)
	defer assetdb.cache_destroy(&c)

	evict_models(&c, COUNT)
	expect_empty(t, &c) // before the flush: the tallies do not wait for the worker

	assetdb.unref_flush(&c)
	testing.expect_value(t, c.unref.released_models, COUNT)
	testing.expect_value(t, c.unref.released_textures, COUNT)
}

@(test)
test_assetdb_unref_survives_cache_move :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f, 1, 1)
	defer fixture_finish(t, &f)
	context.allocator = f.main_alloc

	Holder :: struct {
		cache: assetdb.Cache,
	}
	original := assetdb.cache_init(nil, nil, unref_alloc = f.entry_alloc)
	holder := Holder{cache = original}
	original = {}
	defer assetdb.cache_destroy(&holder.cache)

	evict_models(&holder.cache, 4)
	assetdb.unref_flush(&holder.cache)
	expect_empty(t, &holder.cache)
	testing.expect_value(t, holder.cache.unref.released_models, 4)
}

@(test)
test_assetdb_unref_destroy_drains_burst :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f, 1, 1)
	defer fixture_finish(t, &f) // finds any item the shutdown dropped
	context.allocator = f.main_alloc
	f.entry.slow_frees = true
	c := assetdb.cache_init(nil, nil, unref_alloc = f.entry_alloc)

	evict_models(&c, 64)
	add_held_model(&c, 65) // still resident at shutdown
	assetdb.cache_destroy(&c)
}

@(test)
test_assetdb_unref_keeps_reacquired_model :: proc(t: ^testing.T) {
	A, B :: models.ID(1), models.ID(2)
	f: Fixture
	fixture_init(&f, MODEL_BYTES, TEX_BYTES) // room for one cold model
	defer fixture_finish(t, &f)
	context.allocator = f.main_alloc
	c := assetdb.cache_init(nil, nil, unref_alloc = f.entry_alloc)
	defer assetdb.cache_destroy(&c)
	add_held_model(&c, A)
	add_held_model(&c, B)
	a := assetdb.model_ptr(&c, A)

	assetdb.model_release(&c, A)
	assetdb.model_acquire(&c, A)
	assetdb.model_release(&c, B) // would evict A if A were still cold
	assetdb.unref_flush(&c)
	testing.expect(t, assetdb.model_ptr(&c, A) == a, "a re-acquired model stays resident")
	testing.expect_value(t, c.unref.released_models, 0)

	assetdb.model_release(&c, A)
	assetdb.unref_flush(&c)
	testing.expect(t, assetdb.has_model(&c, A) && !assetdb.has_model(&c, B), "the oldest cold model goes first")
	testing.expect_value(t, c.unref.released_models, 1)
}

@(test)
test_assetdb_unref_sync_fallback :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f, 1, 1)
	defer fixture_finish(t, &f)
	context.allocator = f.main_alloc
	c := assetdb.cache_init(nil, nil)
	defer assetdb.cache_destroy(&c)
	testing.expect(t, c.unref == nil, "no worker without unref_alloc")

	evict_models(&c, 1) // grows the cache's own maps and lists
	before := f.main.track.current_memory_allocated
	evict_models(&c, 1)
	expect_empty(t, &c)
	testing.expect_value(t, f.main.track.current_memory_allocated, before) // freed in place
	assetdb.unref_flush(&c) // no-op
}
