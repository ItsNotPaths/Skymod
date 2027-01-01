package assetdb

// Background destruction of evicted models and textures, so an eviction never stalls the main thread.

import "base:runtime"
import "core:sync"
import "core:thread"

import "../render"

Unref_Item :: union {
	^Model,
	render.Texture,
}

// Unref_Queue lives on the heap: the worker holds its address, and a Cache moves by value.
Unref_Queue :: struct {
	r:       ^render.Renderer,
	alloc:   runtime.Allocator, // thread-safe; owns the queue and every queued model
	worker:  ^thread.Thread,
	sema:    sync.Sema, // one post per item, plus one for shutdown
	mu:      sync.Mutex, // guards every field below
	drained: sync.Cond, // no item queued or in release
	items:   [dynamic]Unref_Item,
	running: bool,
	busy:    bool,
	released_models, released_textures: int,
}

@(private)
unref_create :: proc(r: ^render.Renderer, alloc: runtime.Allocator) -> ^Unref_Queue {
	q := new(Unref_Queue, alloc)
	q.r = r
	q.alloc = alloc
	q.items = make([dynamic]Unref_Item, alloc)
	q.running = true
	q.worker = thread.create(unref_worker)
	q.worker.data = q
	thread.start(q.worker)
	return q
}

// unref_destroy returns after every queued item is released.
@(private)
unref_destroy :: proc(q: ^Unref_Queue) {
	sync.mutex_lock(&q.mu)
	q.running = false
	sync.mutex_unlock(&q.mu)
	sync.sema_post(&q.sema)
	thread.join(q.worker)
	thread.destroy(q.worker)
	for item in q.items {release_unref_item(q.r, item, q.alloc)} // defensive: the worker drains first
	delete(q.items)
	free(q, q.alloc)
}

@(private)
unref_push :: proc(q: ^Unref_Queue, item: Unref_Item) {
	sync.mutex_lock(&q.mu)
	append(&q.items, item)
	sync.mutex_unlock(&q.mu)
	sync.sema_post(&q.sema)
}

// unref_flush waits until every evicted item is released.
unref_flush :: proc(c: ^Cache) {
	q := c.unref
	if q == nil {return}
	sync.mutex_lock(&q.mu)
	defer sync.mutex_unlock(&q.mu)
	for len(q.items) > 0 || q.busy {sync.cond_wait(&q.drained, &q.mu)}
}

// unref gives up an item the cache no longer maps. The caller must not touch it afterward.
@(private)
unref :: proc(c: ^Cache, item: Unref_Item) {
	if c.unref != nil {
		unref_push(c.unref, item)
	} else {
		release_unref_item(c.r, item, c.entry_alloc)
	}
}

@(private)
release_unref_item :: proc(r: ^render.Renderer, item: Unref_Item, alloc: runtime.Allocator) {
	switch v in item {
	case ^Model:
		free_model_entry(r, v, alloc)
	case render.Texture:
		if r != nil {render.release_texture(r, v)}
	}
}

@(private)
unref_worker :: proc(t: ^thread.Thread) {
	q := (^Unref_Queue)(t.data)
	for {
		sync.sema_wait(&q.sema)

		sync.mutex_lock(&q.mu)
		if len(q.items) == 0 {
			done := !q.running
			sync.mutex_unlock(&q.mu)
			if done {return}
			continue
		}
		item := pop(&q.items)
		q.busy = true
		sync.mutex_unlock(&q.mu)

		release_unref_item(q.r, item, q.alloc)

		sync.mutex_lock(&q.mu)
		switch _ in item {
		case ^Model:
			q.released_models += 1
		case render.Texture:
			q.released_textures += 1
		}
		q.busy = false
		if len(q.items) == 0 {sync.cond_broadcast(&q.drained)}
		sync.mutex_unlock(&q.mu)
	}
}
