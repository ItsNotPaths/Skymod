package script_lua

// How the engine runs any script function: isolated, under an instruction budget, and timed when the
// profile is on. Behavior callbacks, hooks and Papyrus handlers (rt.lua) all go through run_handler.

import "core:c"
import "core:fmt"
import "core:log"
import "core:slice"
import "core:strings"
import "core:sys/posix"
import lua "../../../vendor/lua"

// HANDLER_BUDGET is the instructions one handler run may take. A Papyrus poll loop (`while !ready;
// Wait(1)`) spins forever while Wait returns at once; the budget stops that handler, not the game.
// (hole lua-memory-stack-guards :tags (arch script) :sev gap) no per-VM memory cap and no lua.checkstack guard before Odin-to-Lua stack pushes; add a custom lua_Alloc memory limit alongside HANDLER_BUDGET and check stack capacity on host calls so a runaway mod cannot OOM or overflow the C stack outside pcall.
@(private = "file")
HANDLER_BUDGET :: 1_000_000
@(private = "file")
COUNT_STEP :: 10_000

@(private = "file")
VM_KEY :: "skymod.vm"

Handler_Time :: struct {
	runs:    int,
	ms, max: f64, // less the handlers it ran inside it
}

Handlers :: struct {
	depth:     int, // handlers running now, one inside the other
	spent:     int, // the innermost one's instructions
	inner:     f64, // ms of the handlers that finished inside the innermost one
	profiling: bool,
	times:     map[string]Handler_Time, // "class.name" -> its time since the last prof_report
}

@(private)
setup_handlers :: proc(vm: ^VM) {
	lua.pushlightuserdata(vm.L, vm)
	lua.setfield(vm.L, lua.REGISTRYINDEX, VM_KEY)
	lua.sethook(vm.L, count_instructions, lua.MASKCOUNT, COUNT_STEP)
}

@(private)
destroy_handlers :: proc(vm: ^VM) {
	clear_times(vm)
	delete(vm.handlers.times)
}

@(private = "file")
count_instructions :: proc "c" (L: ^lua.State, ar: ^lua.Debug) {
	lua.getfield(L, lua.REGISTRYINDEX, VM_KEY)
	h := &(cast(^VM)lua.touserdata(L, -1)).handlers
	lua.pop(L, 1)
	if h.depth == 0 {return}
	h.spent += COUNT_STEP
	if h.spent <= HANDLER_BUDGET {return}
	lua.L_where(L, 0) // a C hook has no level of its own: 0 is the function it stops
	lua.pushstring(L, "instruction budget exceeded")
	lua.concat(L, 2)
	lua.error(L)
}

// run_handler is lua.pcall as a handler. A handler inside another starts its own count and hands it back.
@(private)
run_handler :: proc(vm: ^VM, L: ^lua.State, class, name: string, nargs, nresults: c.int) -> (ok: bool) {
	h := &vm.handlers
	spent, inner, profiling := h.spent, h.inner, h.profiling
	start := now_ms() if profiling else 0
	h.spent, h.inner = 0, 0
	h.depth += 1
	ok = lua.pcall(L, nargs, nresults, 0) == 0
	h.depth -= 1
	h.spent = spent
	if profiling {
		took := now_ms() - start
		add_time(h, class, name, max(took - h.inner, 0))
		h.inner = inner + took
	} else {
		h.inner = inner
	}
	return
}

// __run_handler(class, name, f, ...) is run_handler for rt.lua: it returns what pcall does.
@(private)
rt_run_handler :: proc "c" (L: ^lua.State) -> c.int {
	vm := cast(^VM)lua.touserdata(L, UPVAL_VM)
	context = vm.host_context
	if lua.gettop(L) < 3 {return 0}
	class, name := string(lua.tostring(L, 1)), string(lua.tostring(L, 2)) // on the stack until the end
	ok := run_handler(vm, L, class, name, lua.gettop(L) - 3, lua.MULTRET)
	lua.checkstack(L, 1)
	lua.pushboolean(L, b32(ok))
	lua.replace(L, 2)
	return lua.gettop(L) - 1
}

// warn_once logs a warning the first time `key` comes up.
@(private)
warn_once :: proc(vm: ^VM, key, format: string, args: ..any) {
	if key in vm.warned {return}
	vm.warned[strings.clone(key)] = true
	log.warnf("script: %s", fmt.tprintf(format, ..args))
}

// ── the profile ──────────────────────────────────────────────────────────────

// set_profile turns the per-handler timing of prof_report on or off.
set_profile :: proc(vm: ^VM, on: bool) {vm.handlers.profiling = on}

// prof_report logs the `top` costliest script handlers over the last `ticks` ticks, and starts over.
prof_report :: proc(vm: ^VM, ticks, top: int) {
	h := &vm.handlers
	if !h.profiling || ticks <= 0 {return}
	Entry :: struct {
		key:        string,
		using time: Handler_Time,
	}
	all := make([dynamic]Entry, 0, len(h.times), context.temp_allocator)
	total: f64
	for key, time in h.times {
		append(&all, Entry{key, time})
		total += time.ms
	}
	slice.sort_by(all[:], proc(a, b: Entry) -> bool {return a.ms > b.ms})

	out := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&out, "prof.scripts: total=%.2f", total / f64(ticks))
	for e in all[:min(top, len(all))] {fmt.sbprintf(&out, " %s=%.3f (x%d, max %.2f)", e.key, e.ms / f64(ticks), e.runs, e.max)}
	log.infof("%s (ms avg/%d ticks)", strings.to_string(out), ticks)
	clear_times(vm)
}

@(private = "file")
add_time :: proc(h: ^Handlers, class, name: string, ms: f64) {
	key := strings.concatenate({class, ".", name}, context.temp_allocator)
	if key not_in h.times {h.times[strings.clone(key)] = {}}
	t := &h.times[key]
	t.runs += 1
	t.ms += ms
	t.max = max(t.max, ms)
}

@(private = "file")
clear_times :: proc(vm: ^VM) {
	for key in vm.handlers.times {delete(key)}
	clear(&vm.handlers.times)
}

// now_ms is a steady clock. libc's clock_gettime: time.tick_now on Linux is a raw syscall, ~0.3 us, and
// every handler reads the clock twice.
@(private = "file")
now_ms :: proc() -> f64 {
	ts: posix.timespec
	posix.clock_gettime(.MONOTONIC, &ts)
	return f64(ts.tv_sec) * 1e3 + f64(ts.tv_nsec) * 1e-6
}
