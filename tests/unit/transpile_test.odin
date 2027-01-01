package unit_tests

// PEX → Lua transpiler tests. Hermetic + SYNTHETIC: a hand-built big-endian PEX image
// carrying the cases that break a naive emitter — a relative jump landing one past the last
// instruction, a self-cast, a void call, a parameter named after a Lua keyword. Real
// correctness is proven by running tools/pex2lua over the user's own ~14k .pex and checking
// every emitted file with `luac -p` (mydocs/papyrus-transpiler.md).
//
// Writers are file-private, matching the convention in pex_test.odin and esm_test.odin.

import "core:strings"
import "core:testing"
import "../../src/formats/pex"
import "../../src/gamedb"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/transpile"
import "../../src/worldstate"

@(private = "file")
tw16 :: proc(b: ^[dynamic]u8, v: u16) {append(b, u8(v >> 8), u8(v))}

@(private = "file")
tw32 :: proc(b: ^[dynamic]u8, v: u32) {append(b, u8(v >> 24), u8(v >> 16), u8(v >> 8), u8(v))}

@(private = "file")
tw64 :: proc(b: ^[dynamic]u8, v: u64) {
	for s := uint(56); ; s -= 8 {
		append(b, u8(v >> s))
		if s == 0 {break}
	}
}

@(private = "file")
tws :: proc(b: ^[dynamic]u8, s: string) {
	tw16(b, u16(len(s)))
	append(b, ..transmute([]u8)s)
}

@(private = "file")
ti :: proc(b: ^[dynamic]u8, idx: u16) {append(b, 1);tw16(b, idx)} // identifier
@(private = "file")
tn :: proc(b: ^[dynamic]u8, v: i32) {append(b, 3);tw32(b, u32(v))} // integer
@(private = "file")
tb :: proc(b: ^[dynamic]u8, x: bool) {append(b, 5);append(b, x ? 1 : 0)} // bool

// String-table layout for the fixture.
@(private = "file")
T_OBJ :: 0 // "Test"
@(private = "file")
T_PARENT :: 1 // "ScriptObject"
@(private = "file")
T_EMPTY :: 2 // "" — doc, auto-state, default state
@(private = "file")
T_FUNC :: 3 // "Doit"
@(private = "file")
T_BOOL :: 4 // "Bool"
@(private = "file")
T_INT :: 5 // "Int"
@(private = "file")
T_PARAM :: 6 // "end" — a Lua reserved word
@(private = "file")
T_TEMP :: 7 // "::temp0"
@(private = "file")
T_NONE :: 8 // "::NoneVar"
@(private = "file")
T_METHOD :: 9 // "Foo"

// build_transpile_pex writes one object with one function:
//
//   0  CmpGe      ::temp0 end 0
//   1  Cast       ::temp0 ::temp0     -- self-cast, T1 drops it
//   2  JmpF       ::temp0 3           -- relative: target is 2+3 = 5, one PAST the end
//   3  CallMethod Foo Test ::NoneVar  -- void sink, T1 makes it a bare statement
//   4  Return     true
@(private = "file")
build_transpile_pex :: proc(jump_on_int := false) -> []u8 {
	b := make([dynamic]u8)

	tw32(&b, pex.MAGIC)
	append(&b, 3, 2) // major, minor (Special Edition is 3.2)
	tw16(&b, 1) // game id
	tw64(&b, 0x1122_3344)
	tws(&b, "Test.psc")
	tws(&b, "user")
	tws(&b, "machine")

	tw16(&b, 10)
	tws(&b, "Test")
	tws(&b, "ScriptObject")
	tws(&b, "")
	tws(&b, "Doit")
	tws(&b, "Bool")
	tws(&b, "Int")
	tws(&b, "end")
	tws(&b, "::temp0")
	tws(&b, "::NoneVar")
	tws(&b, "Foo")

	// Debug info: one source line per instruction, so the line-comment option has data.
	append(&b, 1) // has_debug
	tw64(&b, 0) // modification time
	tw16(&b, 1) // function count
	tw16(&b, T_OBJ);tw16(&b, T_EMPTY);tw16(&b, T_FUNC)
	append(&b, 0) // function type
	tw16(&b, 5) // instruction count
	for l in u16(10) ..= u16(14) {
		tw16(&b, l)
	}

	tw16(&b, 0) // user-flag count

	tw16(&b, 1) // objects
	tw16(&b, T_OBJ)
	tw32(&b, 0) // size (parser walks sequentially)
	tw16(&b, T_PARENT)
	tw16(&b, T_EMPTY) // doc
	tw32(&b, 0) // user flags
	tw16(&b, T_EMPTY) // auto state
	tw16(&b, 0) // variables
	tw16(&b, 0) // properties
	tw16(&b, 1) // states
	tw16(&b, T_EMPTY) // default state
	tw16(&b, 1) // function count
	tw16(&b, T_FUNC) // named-function prefix

	tw16(&b, T_BOOL) // return type
	tw16(&b, T_EMPTY) // doc
	tw32(&b, 0) // user flags
	append(&b, 0) // flags: instance, not native
	tw16(&b, 1) // params
	tw16(&b, T_PARAM);tw16(&b, T_INT)
	tw16(&b, 2) // locals
	tw16(&b, T_TEMP);tw16(&b, T_BOOL)
	tw16(&b, T_NONE);tw16(&b, T_EMPTY)
	tw16(&b, 5) // instructions

	append(&b, u8(pex.Opcode.CmpGe));ti(&b, T_TEMP);ti(&b, T_PARAM);tn(&b, 0)
	append(&b, u8(pex.Opcode.Cast));ti(&b, T_TEMP);ti(&b, T_TEMP)
	append(&b, u8(pex.Opcode.JmpF));ti(&b, T_PARAM if jump_on_int else T_TEMP);tn(&b, 3)
	append(&b, u8(pex.Opcode.CallMethod));ti(&b, T_METHOD);ti(&b, T_OBJ);ti(&b, T_NONE);tn(&b, 0)
	append(&b, u8(pex.Opcode.Return));tb(&b, true)

	return b[:]
}

@(test)
test_transpile_emits_t0 :: proc(t: ^testing.T) {
	data := build_transpile_pex()
	defer delete(data)
	p, pok := pex.parse(data)
	defer pex.destroy(&p)
	testing.expect(t, pok, "fixture parses")

	// no_inline pins the T0 shape: one statement per instruction, temps left standing.
	src, st := transpile.transpile(&p, transpile.Options{no_inline = true})
	defer delete(src)

	has :: proc(t: ^testing.T, src, want: string) {
		testing.expectf(t, strings.contains(src, want), "missing %q in:\n%s", want, src)
	}

	has(t, src, `local Test = rt.class("Test", "ScriptObject")`)
	has(t, src, `Test.__fn["doit"] = function(self, _kend)`) // reserved word mangled, key folded
	has(t, src, "local __temp0, __NoneVar = false") // locals start at their type's zero
	has(t, src, "__temp0 = _kend >= 0")
	// A jump offset is relative to its own index: 2 + 3 = 5, one past the last instruction.
	has(t, src, "if not __temp0 then goto L5 end")
	has(t, src, "::L5::")
	// `return` may not sit mid-block in Lua.
	has(t, src, "do return true end")

	testing.expect_value(t, st.objects, 1)
	testing.expect_value(t, st.bodied, 1)
	testing.expect_value(t, st.labels, 1)
	testing.expect_value(t, st.instructions, 5)
}

@(test)
test_transpile_t1_cleanups :: proc(t: ^testing.T) {
	data := build_transpile_pex()
	defer delete(data)
	p, _ := pex.parse(data)
	defer pex.destroy(&p)

	src, st := transpile.transpile(&p, transpile.Options{no_inline = true})
	defer delete(src)

	// A void call loses its assignment and becomes a statement.
	// `Test` is no local or parameter, so it resolves as a member of the instance.
	testing.expect(t, strings.contains(src, `rt.call(self.vars["test"], "Foo")`), "bare call")
	testing.expect(t, !strings.contains(src, "__NoneVar = rt.call"), "no sink assignment")
	testing.expect_value(t, st.bare_calls, 1)

	// The self-cast is gone entirely.
	testing.expect(t, !strings.contains(src, "rt.cast"), "self-cast dropped")
	testing.expect_value(t, st.dropped_cast, 1)

	// Five instructions in, one dropped, four statements out.
	testing.expect_value(t, st.statements, 4)
}

@(test)
test_transpile_keeps_debug_lines :: proc(t: ^testing.T) {
	data := build_transpile_pex()
	defer delete(data)
	p, _ := pex.parse(data)
	defer pex.destroy(&p)

	testing.expect(t, p.has_debug, "fixture carries debug info")
	f := p.objects[0].states[0].functions[0]
	testing.expect_value(t, f.instructions[0].line, u16(10))
	testing.expect_value(t, f.instructions[4].line, u16(14))

	// no_inline keeps one statement per instruction, so each line lands where it was read.
	// With T2 on, instruction 0 folds into instruction 2 and its line goes with it.
	opt := transpile.Options{line_comments = true, no_inline = true}
	src, st := transpile.transpile(&p, opt)
	defer delete(src)
	testing.expect(t, strings.contains(src, "-- :10"), "first statement carries its line")
	testing.expect_value(t, st.with_lines, 1)
}

// The reader fixture from pex_test.odin doubles as a second input: a global-free instance
// function whose only call is a callstatic.
@(test)
test_transpile_callstatic :: proc(t: ^testing.T) {
	data := build_pex()
	defer delete(data)
	p, _ := pex.parse(data)
	defer pex.destroy(&p)

	src, st := transpile.transpile(&p)
	defer delete(src)

	testing.expect(
		t,
		strings.contains(src, `__temp0 = rt.static("Game", "GetPlayer")`),
		"callstatic shape",
	)
	testing.expect_value(t, st.labels, 0) // nothing jumps
	testing.expect_value(t, st.statements, 2)
}

@(test)
test_transpile_t2_inlines_temp :: proc(t: ^testing.T) {
	data := build_transpile_pex()
	defer delete(data)
	p, _ := pex.parse(data)
	defer pex.destroy(&p)

	src, st := transpile.transpile(&p)
	defer delete(src)

	// The comparison folds into the jump that reads it, and its temp disappears.
	testing.expectf(
		t,
		strings.contains(src, "if not (_kend >= 0) then goto L5 end"),
		"temp not folded into its reader:\n%s",
		src,
	)
	testing.expect(t, !strings.contains(src, "__temp0 = _kend"), "definition removed")
	testing.expect_value(t, st.inlined, 1)
	testing.expect_value(t, st.statements, 3) // one fewer than the T0 shape
}

// A temp read by a LATER block must keep its definition. Folding it would leave the second
// reader with no value — the condition `exposed` exists to catch.
@(private = "file")
build_escaping_temp_pex :: proc() -> []u8 {
	b := make([dynamic]u8)

	tw32(&b, pex.MAGIC)
	append(&b, 3, 2)
	tw16(&b, 1)
	tw64(&b, 0)
	tws(&b, "Esc.psc");tws(&b, "u");tws(&b, "m")

	tw16(&b, 9)
	tws(&b, "Esc")        // 0
	tws(&b, "ScriptObject") // 1
	tws(&b, "")           // 2
	tws(&b, "Run")        // 3
	tws(&b, "Bool")       // 4
	tws(&b, "Int")        // 5
	tws(&b, "n")          // 6
	tws(&b, "::temp0")    // 7
	tws(&b, "::temp1")    // 8

	append(&b, 0) // no debug
	tw16(&b, 0) // user flags

	tw16(&b, 1)
	tw16(&b, 0);tw32(&b, 0);tw16(&b, 1);tw16(&b, 2);tw32(&b, 0);tw16(&b, 2)
	tw16(&b, 0);tw16(&b, 0) // vars, props
	tw16(&b, 1);tw16(&b, 2);tw16(&b, 1);tw16(&b, 3) // one state, one function "Run"

	tw16(&b, 4);tw16(&b, 2);tw32(&b, 0);append(&b, 0) // -> Bool, doc, flags
	tw16(&b, 1);tw16(&b, 6);tw16(&b, 5) // param n: Int
	tw16(&b, 2);tw16(&b, 7);tw16(&b, 4);tw16(&b, 8);tw16(&b, 4) // locals ::temp0, ::temp1
	tw16(&b, 4) // instructions

	//  0  CmpGe ::temp0 n 0
	//  1  JmpF  ::temp0 2      -- block ends; target is 1+2 = 3
	//  2  Assign ::temp1 true
	//  3  Assign ::temp1 ::temp0   -- LABEL: reads ::temp0 from another block
	append(&b, u8(pex.Opcode.CmpGe));ti(&b, 7);ti(&b, 6);tn(&b, 0)
	append(&b, u8(pex.Opcode.JmpF));ti(&b, 7);tn(&b, 2)
	append(&b, u8(pex.Opcode.Assign));ti(&b, 8);tb(&b, true)
	append(&b, u8(pex.Opcode.Assign));ti(&b, 8);ti(&b, 7)

	return b[:]
}

@(test)
test_transpile_t2_keeps_escaping_temp :: proc(t: ^testing.T) {
	data := build_escaping_temp_pex()
	defer delete(data)
	p, pok := pex.parse(data)
	defer pex.destroy(&p)
	testing.expect(t, pok, "fixture parses")

	src, st := transpile.transpile(&p)
	defer delete(src)

	testing.expectf(
		t,
		strings.contains(src, "__temp0 = n >= 0"),
		"a temp read by a later block must keep its definition:\n%s",
		src,
	)
	testing.expect(t, strings.contains(src, "__temp1 = __temp0"), "the later read still resolves")
	testing.expect_value(t, st.inlined, 0)
}

// build_member_pex writes a named state "Busy" holding one function that reads a member:
//
//   0  CallMethod Foo Self ::NoneVar   -- LE spells the receiver `Self`
//   1  Cast       ::temp0 ::Count_var  -- member read, cast to the Bool local
//   2  CmpEq      ::temp0 ::Count_var 3
//   3  CallParent Run ::NoneVar
//   4  Return     ::temp0
@(private = "file")
build_member_pex :: proc() -> []u8 {
	b := make([dynamic]u8)

	tw32(&b, pex.MAGIC)
	append(&b, 3, 1)
	tw16(&b, 1)
	tw64(&b, 0)
	tws(&b, "Mem.psc");tws(&b, "u");tws(&b, "m")

	tw16(&b, 12)
	tws(&b, "Mem")          // 0
	tws(&b, "ScriptObject") // 1
	tws(&b, "")             // 2
	tws(&b, "Run")          // 3
	tws(&b, "Bool")         // 4
	tws(&b, "Int")          // 5
	tws(&b, "::temp0")      // 6
	tws(&b, "::NoneVar")    // 7
	tws(&b, "Foo")          // 8
	tws(&b, "Self")         // 9
	tws(&b, "::Count_var")  // 10
	tws(&b, "Busy")         // 11

	append(&b, 0) // no debug
	tw16(&b, 0) // user flags

	tw16(&b, 1)
	tw16(&b, 0);tw32(&b, 0);tw16(&b, 1);tw16(&b, 2);tw32(&b, 0);tw16(&b, 2)
	tw16(&b, 1);tw16(&b, 10);tw16(&b, 5);tw32(&b, 0);tn(&b, 3) // var ::Count_var: Int = 3
	tw16(&b, 0) // props
	tw16(&b, 1);tw16(&b, 11);tw16(&b, 1);tw16(&b, 3) // state Busy, one function "Run"

	tw16(&b, 4);tw16(&b, 2);tw32(&b, 0);append(&b, 0) // -> Bool, doc, flags
	tw16(&b, 0) // params
	tw16(&b, 2);tw16(&b, 6);tw16(&b, 4);tw16(&b, 7);tw16(&b, 2) // locals ::temp0 Bool, ::NoneVar
	tw16(&b, 5) // instructions

	append(&b, u8(pex.Opcode.CallMethod));ti(&b, 8);ti(&b, 9);ti(&b, 7);tn(&b, 0)
	append(&b, u8(pex.Opcode.Cast));ti(&b, 6);ti(&b, 10)
	append(&b, u8(pex.Opcode.CmpEq));ti(&b, 6);ti(&b, 10);tn(&b, 3)
	append(&b, u8(pex.Opcode.CallParent));ti(&b, 3);ti(&b, 7);tn(&b, 0)
	append(&b, u8(pex.Opcode.Return));ti(&b, 6)

	return b[:]
}

@(test)
test_transpile_members_states_casts :: proc(t: ^testing.T) {
	data := build_member_pex()
	defer delete(data)
	p, pok := pex.parse(data)
	defer pex.destroy(&p)
	testing.expect(t, pok, "fixture parses")

	src, _ := transpile.transpile(&p)
	defer delete(src)

	has :: proc(t: ^testing.T, src, want: string) {
		testing.expectf(t, strings.contains(src, want), "missing %q in:\n%s", want, src)
	}
	has(t, src, `["::count_var"] = { type = "Int", default = 3 }`)
	has(t, src, `Mem.__states["busy"] = {}`)
	has(t, src, `Mem.__states["busy"]["run"] = function(self)`)
	has(t, src, `rt.call(self, "Foo")`)
	has(t, src, `rt.cast(self.vars["::count_var"], "bool")`)
	has(t, src, `rt.parent(self, "Mem", "Run")`)
	has(t, src, `self.vars["::count_var"] == 3`)
}

// build_none_pex: an untrusted header, a Null member default, a Null store, and an authored
// name that looks like a compiler temp.
//
//   0  Assign ::Ref_var None
//   1  Assign ::temp0 __temp0
@(private = "file")
build_none_pex :: proc() -> []u8 {
	b := make([dynamic]u8)

	tw32(&b, pex.MAGIC)
	append(&b, 3, 2)
	tw16(&b, 1)
	tw64(&b, 0)
	tws(&b, "Evil.psc\nos.exit()");tws(&b, "u");tws(&b, "m")

	tw16(&b, 10)
	tws(&b, "Evil")            // 0
	tws(&b, "ScriptObject")    // 1
	tws(&b, "")                // 2
	tws(&b, "Clear")           // 3
	tws(&b, "None")            // 4
	tws(&b, "Int")             // 5
	tws(&b, "::temp0")         // 6
	tws(&b, "__temp0")         // 7
	tws(&b, "::Ref_var")       // 8
	tws(&b, "ObjectReference") // 9

	append(&b, 0) // no debug
	tw16(&b, 0) // user flags

	tw16(&b, 1)
	tw16(&b, 0);tw32(&b, 0);tw16(&b, 1);tw16(&b, 2);tw32(&b, 0);tw16(&b, 2)
	tw16(&b, 1);tw16(&b, 8);tw16(&b, 9);tw32(&b, 0);append(&b, 0) // var ::Ref_var, no initializer
	tw16(&b, 0) // props
	tw16(&b, 1);tw16(&b, 2);tw16(&b, 1);tw16(&b, 3) // default state, one function "Clear"

	tw16(&b, 4);tw16(&b, 2);tw32(&b, 0);append(&b, 0) // -> None, doc, flags
	tw16(&b, 1);tw16(&b, 7);tw16(&b, 5) // param __temp0 Int
	tw16(&b, 1);tw16(&b, 6);tw16(&b, 5) // local ::temp0 Int
	tw16(&b, 2) // instructions

	append(&b, u8(pex.Opcode.Assign));ti(&b, 8);append(&b, 0)
	append(&b, u8(pex.Opcode.Assign));ti(&b, 6);ti(&b, 7)

	return b[:]
}

@(test)
test_transpile_none_names_header :: proc(t: ^testing.T) {
	data := build_none_pex()
	defer delete(data)
	p, pok := pex.parse(data)
	defer pex.destroy(&p)
	testing.expect(t, pok, "fixture parses")

	src, _ := transpile.transpile(&p, transpile.Options{no_inline = true})
	defer delete(src)

	has :: proc(t: ^testing.T, src, want: string) {
		testing.expectf(t, strings.contains(src, want), "missing %q in:\n%s", want, src)
	}
	has(t, src, "-- transpiled from Evil.psc?os.exit()\n")
	has(t, src, `["::ref_var"] = { type = "ObjectReference", default = nil }`)
	has(t, src, `self.vars["::ref_var"] = nil`)
	has(t, src, `Evil.__fn["clear"] = function(self, _u__temp0)`)
	has(t, src, "local __temp0 = 0")
	has(t, src, "__temp0 = _u__temp0")
}

// A jump that tests an Int directly is cast: Papyrus counts 0 false, Lua counts it true.
@(test)
test_transpile_casts_int_condition :: proc(t: ^testing.T) {
	data := build_transpile_pex(jump_on_int = true)
	defer delete(data)
	p, pok := pex.parse(data)
	defer pex.destroy(&p)
	testing.expect(t, pok, "fixture parses")
	src, _ := transpile.transpile(&p, transpile.Options{no_inline = true})
	defer delete(src)
	testing.expectf(t, strings.contains(src, `if not rt.cast(_kend, "bool") then goto L5 end`), "int jump not cast:\n%s", src)
}

// ── None receivers, arrays and split waits ───────────────────────────────────

@(private = "file")
id :: proc(name: string) -> pex.Value {return {kind = .Identifier, str = name}}
@(private = "file")
num :: proc(i: i32) -> pex.Value {return {kind = .Integer, i = i}}
@(private = "file")
yes :: pex.Value{kind = .Bool, b = true}

// transpile_functions renders a class "Probe" with these functions and the members `::done` (Bool) and
// `::amount_var` (Int, behind the property Amount). `waits` are split at their waits.
@(private = "file")
transpile_functions :: proc(functions: []pex.Function, waits: ..string) -> string {
	opt: transpile.Options
	opt.split = make(map[string][dynamic]u32, context.temp_allocator)
	for &f in functions {
		for name in waits {
			if name != f.name {continue}
			hashes := make([dynamic]u32, context.temp_allocator)
			append(&hashes, pex.function_hash(&f))
			opt.split[strings.concatenate({"probe\t\t", name}, context.temp_allocator)] = hashes
		}
	}
	p := pex.Pex {
		objects = {{
			name = "Probe",
			variables = {{name = "::done", type_name = "Bool"}, {name = "::amount_var", type_name = "Int"}},
			properties = {{name = "Amount", type_name = "Int", flags = 7, auto_var = "::amount_var"}},
			states = {{functions = functions}},
		}},
	}
	src, _ := transpile.transpile(&p, opt, context.temp_allocator)
	return src
}

// run_probe loads the class, then runs `check` with `probe` an instance of it and `other` a live ref.
@(private = "file")
run_probe :: proc(t: ^testing.T, src, check: string, loc := #caller_location) {
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	db: gamedb.DB
	worldstate.sim_enter()
	defer worldstate.sim_leave()
	vm: slua.VM
	testing.expect(t, slua.init(&vm, script.Call{ws = &ws, db = &db}), "VM init", loc = loc)
	defer slua.destroy(&vm)
	testing.expectf(t, slua.do_string(&vm, src), "the chunk loads:\n%s", src, loc = loc)
	setup := `rt, other = require("skymod.rt"), ref(0x1234); probe = rt.instance(ref(0x2000), "Probe");`
	body := strings.concatenate({setup, check}, context.temp_allocator)
	testing.expectf(t, slua.do_string(&vm, body), "the check passes:\n%s", src, loc = loc)
}

// A call or property access on None is skipped, and its destination gets the zero of its type, even when
// the temp held another value.
@(test)
test_transpile_skips_none_receivers :: proc(t: ^testing.T) {
	src := transpile_functions({
		{
			name = "Stage", params = {{"q", "Quest"}}, locals = {{"::temp0", "Int"}},
			instructions = {
				{op = .Assign, args = {id("::temp0"), num(7)}},
				{op = .CallMethod, args = {id("GetStage"), id("q"), id("::temp0")}},
				{op = .Return, args = {id("::temp0")}},
			},
		},
		{
			name = "Linked", params = {{"r", "ObjectReference"}}, locals = {{"::temp0", "ObjectReference"}},
			instructions = {
				{op = .Assign, args = {id("::temp0"), id("self")}},
				{op = .CallMethod, args = {id("GetLinkedRef"), id("r"), id("::temp0"), {}}},
				{op = .Return, args = {id("::temp0")}},
			},
		},
		{
			name = "Off", params = {{"f", "Form"}}, locals = {{"::temp0", "ObjectReference"}, {"::temp1", "Bool"}, {"::NoneVar", "None"}},
			instructions = {
				{op = .Cast, args = {id("::temp0"), id("f")}},
				{op = .CallMethod, args = {id("Disable"), id("::temp0"), id("::NoneVar"), {kind = .Bool}}},
				{op = .Cast, args = {id("::temp0"), id("f")}},
				{op = .CallMethod, args = {id("IsDisabled"), id("::temp0"), id("::temp1")}},
				{op = .Return, args = {id("::temp1")}},
			},
		},
		{
			name = "Raise", params = {{"p", "Probe"}}, locals = {{"::temp0", "Int"}},
			instructions = {
				{op = .PropSet, args = {id("Amount"), id("p"), num(5)}},
				{op = .PropGet, args = {id("Amount"), id("p"), id("::temp0")}},
				{op = .Return, args = {id("::temp0")}},
			},
		},
		{
			name = "Own", locals = {{"::temp0", "Int"}},
			instructions = {
				{op = .PropGet, args = {id("Amount"), id("Self"), id("::temp0")}},
				{op = .CallMethod, args = {id("Raise"), id("self"), id("::temp0"), id("self")}},
				{op = .Return, args = {id("::temp0")}},
			},
		},
	})
	run_probe(t, src, `
		assert(rt.call(probe, "Stage", nil) === 0, "an Int call on None gives 0")
		assert(rawequal(rt.call(probe, "Linked", nil), nil), "an object call on None gives None")
		assert(rt.call(probe, "Off", nil) === false, "a cast receiver that is None is skipped")
		assert(rt.call(probe, "Off", other) === true, "and called when it is not")
		assert(rt.call(probe, "Raise", nil) === 0 and probe.Amount == 0, "a property of None")
		assert(rt.call(probe, "Raise", probe) === 5 and probe.Amount == 5, "a property of a script")
		assert(rt.call(probe, "Own") === 5)`)

	has :: proc(t: ^testing.T, src, want: string) {
		testing.expectf(t, strings.contains(src, want), "missing %q in:\n%s", want, src)
	}
	has(t, src, "\t__temp0 = rt.get(self, \"Amount\")\n") // self is never None: no test
	has(t, src, "\t__temp0 = rt.call(self, \"Raise\", self)\n")
	testing.expect_value(t, strings.count(src, `rt.cast(f, "objectreference")`), 2) // once for each call
}

// Papyrus positions count from 0. None has length 0, and a read that finds nothing gives the element's zero.
@(test)
test_transpile_array_ops :: proc(t: ^testing.T) {
	src := transpile_functions({
		{
			name = "Length", params = {{"a", "Int[]"}}, locals = {{"::temp0", "Int"}},
			instructions = {
				{op = .ArrayLength, args = {id("::temp0"), id("a")}},
				{op = .Return, args = {id("::temp0")}},
			},
		},
		{
			name = "Item", params = {{"a", "Int[]"}, {"i", "Int"}}, locals = {{"::temp0", "Int"}},
			instructions = {
				{op = .ArrayGetElement, args = {id("::temp0"), id("a"), id("i")}},
				{op = .Return, args = {id("::temp0")}},
			},
		},
		{
			name = "Before", params = {{"a", "Actor[]"}, {"i", "Int"}}, locals = {{"::temp0", "Int"}, {"::temp1", "Actor"}},
			instructions = {
				{op = .ISub, args = {id("::temp0"), id("i"), num(1)}},
				{op = .ArrayGetElement, args = {id("::temp1"), id("a"), id("::temp0")}},
				{op = .Return, args = {id("::temp1")}},
			},
		},
		{
			name = "Put", params = {{"a", "Int[]"}, {"i", "Int"}, {"v", "Int"}},
			instructions = {
				{op = .ArraySetElement, args = {id("a"), num(0), id("v")}},
				{op = .ArraySetElement, args = {id("a"), id("i"), id("v")}},
			},
		},
		{
			name = "CastArray", params = {{"a", "Form[]"}}, locals = {{"::temp0", "Int[]"}, {"::temp1", "Int"}, {"::temp2", "Int"}},
			instructions = {
				{op = .Cast, args = {id("::temp0"), id("a")}},
				{op = .ArraySetElement, args = {id("::temp0"), num(0), num(4)}},
				{op = .Cast, args = {id("::temp0"), id("a")}},
				{op = .ArrayGetElement, args = {id("::temp1"), id("::temp0"), num(0)}},
				{op = .Cast, args = {id("::temp0"), id("a")}},
				{op = .ArrayLength, args = {id("::temp2"), id("::temp0")}},
				{op = .IAdd, args = {id("::temp1"), id("::temp1"), id("::temp2")}},
				{op = .Return, args = {id("::temp1")}},
			},
		},
		{
			name = "NullArray", locals = {{"::temp0", "Int"}, {"::temp1", "Int"}},
			instructions = {
				{op = .ArraySetElement, args = {{}, num(0), num(1)}},
				{op = .ArrayGetElement, args = {id("::temp0"), {}, num(0)}},
				{op = .ArrayLength, args = {id("::temp1"), {}}},
				{op = .IAdd, args = {id("::temp0"), id("::temp0"), id("::temp1")}},
				{op = .Return, args = {id("::temp0")}},
			},
		},
	})
	run_probe(t, src, `
		local a, refs = rt.array(3, "int"), rt.array(3, "actor")
		rt.call(probe, "Put", a, 2, 9)
		assert(a[1] == 9 and a[2] == 0 and a[3] == 9 and rt.call(probe, "Length", a) == 3)
		rt.call(probe, "Put", a, 3, 1)
		assert(#a == 3 and a[4] == nil, "a write past the end is dropped")
		assert(rt.call(probe, "Item", a, 2) == 9 and rt.call(probe, "Item", a, 3) === 0)
		refs[2] = other
		assert(rt.call(probe, "Before", refs, 2) == other and rt.call(probe, "Before", refs, 3) == nil)
		assert(rt.call(probe, "Length", refs) == 3, "empty slots count")
		assert(rt.call(probe, "Length", nil) === 0 and rt.call(probe, "Item", nil, 0) === 0, "None reads as empty")
		rt.call(probe, "Put", nil, 0, 1)
		assert(rt.call(probe, "CastArray", a) === 7 and rt.call(probe, "CastArray", nil) === 0)
		assert(rt.call(probe, "NullArray") === 0)`)
	testing.expect_value(t, strings.count(src, `rt.cast(a, "int[]")`), 3) // once per array op, not doubled
}

// The code after a split wait runs once its timer is out, and never before the function was called.
@(test)
test_transpile_split_wait :: proc(t: ^testing.T) {
	src := transpile_functions({{
		name = "later", locals = {{"::NoneVar", "None"}},
		instructions = {
			{op = .CallStatic, args = {id("utility"), id("Wait"), id("::NoneVar"), {kind = .Float, f = 1}}},
			{op = .Assign, args = {id("::done"), yes}},
		},
	}}, "later")
	run_probe(t, src, `
		local function pass(seconds) rt.advance(seconds, 0); rt.tick(1 / 60) end
		pass(5)
		assert(probe.vars["::done"] == false, "nothing waits before the call")
		rt.call(probe, "Later")
		pass(0.5)
		assert(probe.vars["::done"] == false, "still waiting")
		pass(0.6)
		assert(probe.vars["::done"] == true, "the wait is over")
		probe.vars["::done"] = false
		pass(5)
		assert(probe.vars["::done"] == false, "it runs once")`)
}

// ── calls with a Class_Index ─────────────────────────────────────────────────

// The engine's part of the class tree: two natives, a native that Gate overrides, and wrappers of each kind.
@(private = "file")
engine_objects :: proc() -> []pex.Object {
	objects := make([]pex.Object, 3, context.temp_allocator)
	functions := make([]pex.Function, 9, context.temp_allocator)
	copy(functions, []pex.Function{
		{name = "Disable", is_native = true, params = slice_of(pex.Var{"abFadeOut", "Bool"})},
		{name = "IsDisabled", is_native = true, return_type = "Bool"},
		{name = "GetPositionX", is_native = true, return_type = "Float"},
		{name = "SetOpen", is_native = true, params = slice_of(pex.Var{"abOpen", "Bool"})},
		{ // Hide(fade) is Disable(fade)
			name = "Hide", return_type = "None", params = slice_of(pex.Var{"abFade", "Bool"}), locals = slice_of(pex.Var{"::NoneVar", "None"}),
			instructions = slice_of(pex.Instruction{op = .CallMethod, args = slice_of(id("Disable"), id("self"), id("::NoneVar"), id("abFade"))}),
		},
		{ // Vanish() is Hide(false): a wrapper of a wrapper, with a literal argument
			name = "Vanish", return_type = "None", locals = slice_of(pex.Var{"::NoneVar", "None"}),
			instructions = slice_of(pex.Instruction{op = .CallMethod, args = slice_of(id("Hide"), id("self"), id("::NoneVar"), pex.Value{kind = .Bool})}),
		},
		{ // WholeX() is GetPositionX() as Int
			name = "WholeX", return_type = "Int", locals = slice_of(pex.Var{"::temp0", "Float"}, pex.Var{"::temp1", "Int"}),
			instructions = slice_of(
				pex.Instruction{op = .CallMethod, args = slice_of(id("GetPositionX"), id("self"), id("::temp0"))},
				pex.Instruction{op = .Cast, args = slice_of(id("::temp1"), id("::temp0"))},
				pex.Instruction{op = .Return, args = slice_of(id("::temp1"))},
			),
		},
		{ // Toggle(open) is SetOpen(open), which Gate overrides
			name = "Toggle", return_type = "None", params = slice_of(pex.Var{"abOpen", "Bool"}), locals = slice_of(pex.Var{"::NoneVar", "None"}),
			instructions = slice_of(pex.Instruction{op = .CallMethod, args = slice_of(id("SetOpen"), id("self"), id("::NoneVar"), id("abOpen"))}),
		},
		{ // HideTwice calls twice, so it is no wrapper
			name = "HideTwice", return_type = "None", locals = slice_of(pex.Var{"::NoneVar", "None"}),
			instructions = slice_of(
				pex.Instruction{op = .CallMethod, args = slice_of(id("Disable"), id("self"), id("::NoneVar"), yes)},
				pex.Instruction{op = .CallMethod, args = slice_of(id("Disable"), id("self"), id("::NoneVar"), yes)},
			),
		},
	})
	utility := slice_of(
		pex.Function{name = "RandomInt", is_native = true, is_global = true, return_type = "Int", params = slice_of(pex.Var{"aiMin", "Int"}, pex.Var{"aiMax", "Int"})},
		pex.Function{ // RollFrom(min) is RandomInt(min, 4) as Float: a static wrapper with an extra arg and result cast
			name = "RollFrom", is_global = true, return_type = "Float", params = slice_of(pex.Var{"aiMin", "Int"}),
			locals = slice_of(pex.Var{"::temp0", "Int"}, pex.Var{"::temp1", "Float"}),
			instructions = slice_of(
				pex.Instruction{op = .CallStatic, args = slice_of(id("Utility"), id("RandomInt"), id("::temp0"), id("aiMin"), num(4))},
				pex.Instruction{op = .Cast, args = slice_of(id("::temp1"), id("::temp0"))},
				pex.Instruction{op = .Return, args = slice_of(id("::temp1"))},
			),
		},
		pex.Function{name = "Wait", is_native = true, is_global = true, params = slice_of(pex.Var{"afSeconds", "Float"})},
	)
	gate := slice_of(
		pex.Function{
			name = "SetOpen", return_type = "None", params = slice_of(pex.Var{"abOpen", "Bool"}),
			instructions = slice_of(pex.Instruction{op = .Assign, args = slice_of(id("::opened"), id("abOpen"))}),
		},
		pex.Function{ // GateHide() is Disable(false), on a non-engine script so a patch can still edit it
			name = "GateHide", return_type = "None", locals = slice_of(pex.Var{"::NoneVar", "None"}),
			instructions = slice_of(pex.Instruction{op = .CallMethod, args = slice_of(id("Disable"), id("self"), id("::NoneVar"), pex.Value{kind = .Bool})}),
		},
	)
	objects[0] = {name = "ObjectReference", states = slice_of(pex.State{functions = functions})}
	objects[1] = {name = "Utility", states = slice_of(pex.State{functions = utility})}
	objects[2] = {
		name = "Gate", parent = "ObjectReference", states = slice_of(pex.State{functions = gate}),
		variables = slice_of(pex.Variable{name = "::opened", type_name = "Bool"}, pex.Variable{name = "::target", type_name = "ObjectReference"}),
	}
	return objects
}

@(private = "file")
slice_of :: proc(items: ..$T) -> []T {
	out := make([]T, len(items), context.temp_allocator)
	copy(out, items)
	return out
}

// transpile_indexed renders the engine classes and `probe`, each as its own chunk over one index.
@(private = "file")
transpile_indexed :: proc(probe: pex.Object) -> (src, probe_src: string, stats: transpile.Stats) {
	files: [4]pex.Pex
	for o, i in engine_objects() {files[i].objects = slice_of(o)}
	files[3].objects = slice_of(probe)

	idx: transpile.Class_Index
	transpile.index_init(&idx)
	defer transpile.index_destroy(&idx)
	for &p in files {transpile.index_add(&idx, &p)}
	transpile.index_finalize(&idx)

	chunks: [4]string
	for &p, i in files {
		chunks[i], stats = transpile.transpile(&p, {index = &idx}, context.temp_allocator)
		chunks[i] = strings.concatenate({"do local function file()\n", chunks[i], "end file() end\n"}, context.temp_allocator)
	}
	return strings.concatenate(chunks[:], context.temp_allocator), chunks[3], stats
}

@(private = "file")
expect_source :: proc(t: ^testing.T, src: string, wants: ..string, loc := #caller_location) {
	for want in wants {testing.expectf(t, strings.contains(src, want), "missing %q in:\n%s", want, src, loc = loc)}
}

// A call that can only reach one native goes straight to it, through the engine's own wrappers; the receiver's
// None test stays, and the type of a member that only a parent declares is known.
@(test)
test_transpile_direct_calls :: proc(t: ^testing.T) {
	refs := slice_of(pex.Var{"r", "ObjectReference"})
	none := slice_of(pex.Var{"::temp0", "Bool"}, pex.Var{"::NoneVar", "None"})
	src, probe_src, stats := transpile_indexed({
		name = "Probe", parent = "Gate",
		states = slice_of(pex.State{functions = slice_of(
			pex.Function{name = "Off", params = refs, locals = none, instructions = slice_of(
				pex.Instruction{op = .CallMethod, args = slice_of(id("disable"), id("r"), id("::NoneVar"), pex.Value{kind = .Bool})},
				pex.Instruction{op = .CallMethod, args = slice_of(id("IsDisabled"), id("r"), id("::temp0"))},
				pex.Instruction{op = .Return, args = slice_of(id("::temp0"))},
			)},
			pex.Function{name = "VanishTarget", locals = none, instructions = slice_of(
				pex.Instruction{op = .CallMethod, args = slice_of(id("Vanish"), id("::target"), id("::NoneVar"))},
			)},
			pex.Function{name = "HideSelf", locals = none, instructions = slice_of(
				pex.Instruction{op = .CallMethod, args = slice_of(id("Hide"), id("self"), id("::NoneVar"), yes)},
				pex.Instruction{op = .CallMethod, args = slice_of(id("IsDisabled"), id("self"), id("::temp0"))},
				pex.Instruction{op = .Return, args = slice_of(id("::temp0"))},
			)},
			pex.Function{name = "XOf", params = refs, locals = slice_of(pex.Var{"::temp0", "Int"}), instructions = slice_of(
				pex.Instruction{op = .CallMethod, args = slice_of(id("WholeX"), id("r"), id("::temp0"))},
				pex.Instruction{op = .Return, args = slice_of(id("::temp0"))},
			)},
			pex.Function{name = "Roll", locals = slice_of(pex.Var{"::temp0", "Int"}), instructions = slice_of(
				pex.Instruction{op = .CallStatic, args = slice_of(id("utility"), id("randomint"), id("::temp0"), num(4), num(4))},
				pex.Instruction{op = .Return, args = slice_of(id("::temp0"))},
			)},
			pex.Function{name = "RollFloat", locals = slice_of(pex.Var{"::temp0", "Float"}), instructions = slice_of(
				pex.Instruction{op = .CallStatic, args = slice_of(id("Utility"), id("RollFrom"), id("::temp0"), num(4))},
				pex.Instruction{op = .Return, args = slice_of(id("::temp0"))},
			)},
			pex.Function{name = "HideCast", params = slice_of(pex.Var{"f", "Form"}), locals = slice_of(pex.Var{"::temp0", "ObjectReference"}, pex.Var{"::NoneVar", "None"}), instructions = slice_of(
				pex.Instruction{op = .Cast, args = slice_of(id("::temp0"), id("f"))},
				pex.Instruction{op = .CallMethod, args = slice_of(id("Disable"), id("::temp0"), id("::NoneVar"), pex.Value{kind = .Bool})},
			)},
		)}),
	})
	run_probe(t, src, `
		assert(rt.call(probe, "Off", nil) === false, "a direct call on None is skipped")
		assert(rt.call(probe, "Off", other) === true, "a native on a ref")
		probe.vars["::target"] = ref(0x1235)
		rt.call(probe, "VanishTarget")
		assert(rt.call(ref(0x1235), "IsDisabled") === true, "a wrapper of a wrapper")
		assert(rt.call(probe, "HideSelf") === true, "a native on self")
		assert(math.type(rt.call(probe, "XOf", other)) == "integer", "a wrapper's cast of the result stays")
		assert(rt.call(probe, "Roll") == 4, "a global native")
		local rf = rt.call(probe, "RollFloat")
		assert(rf == 4.0 and math.type(rf) == "float", "a static wrapper's extra arg and result cast stay")
		rt.call(probe, "HideCast", ref(0x1236))
		assert(rt.call(ref(0x1236), "IsDisabled") === true, "a direct call on a folded cast")`)
	expect_source(t, probe_src,
		`world.ObjectReference.Disable(r, false)`, // as the class spells it, not the caller
		`world.ObjectReference.Disable(self.vars["::target"], false)`,
		`world.ObjectReference.Disable(self, true)`,
		`world.Utility.RandomInt(4, 4)`,
		`rt.cast(world.Utility.RandomInt(4, 4), "float")`,
		`local __r = rt.cast(f, "objectreference"); if __r then world.ObjectReference.Disable(__r, false)`)
	testing.expect_value(t, stats.direct_calls, 9)
	testing.expect_value(t, stats.script_calls, 0)
}

// A call that a script can answer still goes through rt: a native or a wrapper some class overrides, and a
// function that does more than forward. A wait goes through rt too, which warns of it.
@(test)
test_transpile_keeps_dispatch :: proc(t: ^testing.T) {
	refs := slice_of(pex.Var{"r", "ObjectReference"})
	none := slice_of(pex.Var{"::NoneVar", "None"})
	src, probe_src, stats := transpile_indexed({
		name = "Probe", parent = "Gate",
		states = slice_of(
			pex.State{functions = slice_of(
				pex.Function{name = "Open", params = refs, locals = none, instructions = slice_of(
					pex.Instruction{op = .CallMethod, args = slice_of(id("SetOpen"), id("r"), id("::NoneVar"), yes)},
				)},
				pex.Function{name = "ToggleOn", params = refs, locals = none, instructions = slice_of(
					pex.Instruction{op = .CallMethod, args = slice_of(id("Toggle"), id("r"), id("::NoneVar"), yes)},
				)},
				pex.Function{name = "HideTwiceOn", params = refs, locals = none, instructions = slice_of(
					pex.Instruction{op = .CallMethod, args = slice_of(id("HideTwice"), id("r"), id("::NoneVar"))},
				)},
				pex.Function{name = "Pause", locals = none, instructions = slice_of(
					pex.Instruction{op = .CallStatic, args = slice_of(id("Utility"), id("Wait"), id("::NoneVar"), pex.Value{kind = .Float, f = 1})},
				)},
				pex.Function{name = "XOf", params = refs, locals = slice_of(pex.Var{"::temp0", "Float"}), instructions = slice_of(
					pex.Instruction{op = .CallMethod, args = slice_of(id("GetPositionX"), id("r"), id("::temp0"))},
					pex.Instruction{op = .Return, args = slice_of(id("::temp0"))},
				)},
				pex.Function{name = "HideGate", params = slice_of(pex.Var{"g", "Gate"}), locals = none, instructions = slice_of(
					pex.Instruction{op = .CallMethod, args = slice_of(id("GateHide"), id("g"), id("::NoneVar"))},
				)},
				pex.Function{name = "HideSelf", params = refs, locals = none, instructions = slice_of(
					pex.Instruction{op = .CallMethod, args = slice_of(id("IsDisabled"), id("r"), id("::NoneVar"))},
				)},
				pex.Function{name = "IsDisabled", is_native = true, return_type = "Bool"},
			)},
			pex.State{name = "Busy", functions = slice_of(
				pex.Function{name = "GetPositionX", return_type = "Float", instructions = slice_of(
					pex.Instruction{op = .Return, args = slice_of(pex.Value{kind = .Float, f = 42})},
				)},
			)},
		),
	})
	run_probe(t, src, `
		local gate = rt.instance(ref(0x3000), "Gate")
		rt.call(probe, "Open", gate)
		assert(gate.vars["::opened"] == true, "the subclass's function runs")
		gate.vars["::opened"] = false
		rt.call(probe, "ToggleOn", ref(0x3000))
		assert(gate.vars["::opened"] == true, "and behind a wrapper, on a bare ref")
		rt.call(probe, "HideTwiceOn", other)
		assert(rt.call(other, "IsDisabled") === true)
		probe.vars["::state"] = "Busy"
		assert(rt.call(probe, "XOf", probe) == 42, "a named state's function runs")`)
	expect_source(t, probe_src,
		`rt.static("Utility", "Wait", 1.0)`,
		`rt.call(g, "GateHide")`,
		`rt.call(r, "IsDisabled")`)
	testing.expect_value(t, stats.direct_calls, 0)
	testing.expect_value(t, stats.script_calls, 7)
}

// goto_object is a class with the compiler's GotoState and handlers that log each change.
@(private = "file")
goto_object :: proc(own_goto: bool) -> pex.Object {
	handler :: proc(name: string, mark: i32) -> pex.Function {
		return {name = name, locals = slice_of(pex.Var{"::temp0", "Int"}), instructions = slice_of(
			pex.Instruction{op = .IMul, args = slice_of(id("::temp0"), id("::log"), num(10))},
			pex.Instruction{op = .IAdd, args = slice_of(id("::log"), id("::temp0"), num(mark))},
		)}
	}
	goto_fn := pex.Function{name = "GotoState", params = slice_of(pex.Var{"newState", "String"}), locals = slice_of(pex.Var{"::NoneVar", "None"})}
	goto_fn.instructions = slice_of(
		pex.Instruction{op = .CallMethod, args = slice_of(id("onEndState"), id("self"), id("::NoneVar"))},
		pex.Instruction{op = .Assign, args = slice_of(id("::State"), id("newState"))},
		pex.Instruction{op = .CallMethod, args = slice_of(id("onBeginState"), id("self"), id("::NoneVar"))},
	)
	if own_goto {goto_fn.instructions = slice_of(pex.Instruction{op = .Assign, args = slice_of(id("::log"), num(99))})}
	return {
		name = "Probe", parent = "Gate",
		variables = slice_of(pex.Variable{name = "::log", type_name = "Int"}),
		states = slice_of(
			pex.State{functions = slice_of(
				goto_fn, handler("OnEndState", 1), handler("OnBeginState", 2),
				pex.Function{name = "Go", params = slice_of(pex.Var{"to", "String"}), locals = slice_of(pex.Var{"::NoneVar", "None"}), instructions = slice_of(
					pex.Instruction{op = .CallMethod, args = slice_of(id("GotoState"), id("self"), id("::NoneVar"), id("to"))},
				)},
			)},
			pex.State{name = "Busy", functions = slice_of(handler("OnEndState", 3), handler("OnBeginState", 4))},
		),
	}
}

@(test)
test_transpile_goto_state :: proc(t: ^testing.T) {
	src, probe_src, stats := transpile_indexed(goto_object(own_goto = false))
	run_probe(t, src, `
		rt.call(probe, "Go", "Busy")
		assert(probe.vars["::log"] == 14 and probe.vars["::state"] == "Busy", "the old state's end, then the new one's begin")
		rt.call(probe, "GotoState", "")
		assert(probe.vars["::log"] == 1432 and probe.vars["::state"] == "", "the same from outside")`)
	expect_source(t, probe_src, `rt.goto_state(self, to)`, `return rt.goto_state(self, newState)`)
	testing.expect_value(t, stats.goto_states, 1)

	own, _, own_stats := transpile_indexed(goto_object(own_goto = true))
	run_probe(t, own, `
		rt.call(probe, "Go", "Busy")
		assert(probe.vars["::log"] == 99 and probe.vars["::state"] == "", "a GotoState that a script wrote runs as written")`)
	testing.expect_value(t, own_stats.goto_states, 0)
}
