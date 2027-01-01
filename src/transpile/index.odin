package transpile

// Class_Index is what a call site needs to know of the other scripts: which class declares a method, and
// whether any script overrides it. With it, a call that can only reach one native skips the dispatch of rt.call.
//
// Build: index_init, index_add for each script (the Pex can go right after), index_finalize.

import "core:strings"
import "../formats/pex"

Class_Index :: struct {
	classes:  map[string]Class_Info, // by lowercase name
	names:    strings.Intern,        // owns every string here
	own_goto: bool,                  // some script wrote its own GotoState
}

Class_Info :: struct {
	name:    string,
	parent:  string, // lowercase
	engine:  bool,   // it declares natives
	vars:    []pex.Var, // the members
	methods: [dynamic]Method_Info, // a list, as most scripts have a few: a map each would double the memory
}

Method_Info :: struct {
	name:       string,
	is_native:  bool,
	is_global:  bool,
	overridden: bool, // a named state or a subclass defines it
	wrapper:    ^Wrapper_Target, // nil when the body does more than forward its call
}

// Wrapper_Target is the one call a wrapper makes: its own parameters in order, then `extra`.
Wrapper_Target :: struct {
	class:  string, // lowercase
	fn:     string,
	extra:  []pex.Value, // literals
	result: string, // lowercase type the wrapper casts the result to, "" for none
}

// Direct_Call is the native a call always reaches, as `world` names it. `extra` and `result` come from the
// wrappers on the way; `extra` is in the temp allocator.
Direct_Call :: struct {
	class, fn: string,
	extra:     []pex.Value,
	result:    string,
}

// MAX_CHAIN bounds a walk up the parents or through wrappers: a malformed file can name itself.
@(private)
MAX_CHAIN :: 64

index_init :: proc(idx: ^Class_Index, allocator := context.allocator) {
	idx^ = {}
	idx.classes = make(map[string]Class_Info, allocator)
	strings.intern_init(&idx.names, allocator, allocator)
}

index_destroy :: proc(idx: ^Class_Index) {
	for _, &c in idx.classes {class_destroy(idx, &c)}
	delete(idx.classes)
	strings.intern_destroy(&idx.names)
	idx^ = {}
}

// index_add keeps what it needs of `p` as copies. A class added again replaces the first one.
index_add :: proc(idx: ^Class_Index, p: ^pex.Pex) {
	allocator := idx.classes.allocator
	for &o in p.objects {
		c := Class_Info {
			name   = keep(idx, o.name),
			parent = keep_lower(idx, o.parent),
			vars   = make([]pex.Var, len(o.variables), allocator),
		}
		for v, i in o.variables {c.vars[i] = {keep(idx, v.name), keep(idx, v.type_name)}}
		functions := 0
		for st in o.states {functions += len(st.functions)}
		c.methods = make([dynamic]Method_Info, 0, functions, allocator)
		for st in o.states {
			for f in st.functions {add_method(idx, &c, st.name, f)}
		}
		key := keep_lower(idx, o.name)
		if old, had := &idx.classes[key]; had {class_destroy(idx, old)}
		idx.classes[key] = c
	}
}

// index_finalize marks what is overridden. Call it once, after the last index_add.
index_finalize :: proc(idx: ^Class_Index) {
	for _, &c in idx.classes {
		for &m in c.methods {
			if strings.equal_fold(m.name, GOTO_STATE) {idx.own_goto = true}
			up := c.parent
			for _ in 0 ..< MAX_CHAIN {
				parent := (&idx.classes[up]) or_break
				if hidden := own_method(parent, m.name); hidden != nil {hidden.overridden = true}
				up = parent.parent
			}
		}
	}
}

// index_resolve_method finds the native that recv:fn() always reaches, for a receiver of static type
// `recv_type`.
index_resolve_method :: proc(idx: ^Class_Index, recv_type, fn_name: string) -> (call: Direct_Call, ok: bool) {
	return resolve(idx, recv_type, fn_name, false)
}

// index_resolve_static is index_resolve_method for a global function. A wait never resolves: rt.static
// warns of one that no split covers.
index_resolve_static :: proc(idx: ^Class_Index, class_name, fn_name: string) -> (call: Direct_Call, ok: bool) {
	return resolve(idx, class_name, fn_name, true)
}

// index_var_type is the type of a member that `obj_name` or an ancestor declares, "" for none.
index_var_type :: proc(idx: ^Class_Index, obj_name, var_name: string) -> string {
	name := lower(obj_name)
	for _ in 0 ..< MAX_CHAIN {
		c := (&idx.classes[name]) or_break
		for v in c.vars {if strings.equal_fold(v.name, var_name) {return v.type_name}}
		name = c.parent
	}
	return ""
}

@(private = "file")
resolve :: proc(idx: ^Class_Index, class_name, fn_name: string, global: bool) -> (call: Direct_Call, ok: bool) {
	extra := make([dynamic]pex.Value, context.temp_allocator)
	result := ""
	class, fn := lower(class_name), fn_name
	for _ in 0 ..< MAX_CHAIN {
		c, m := find_method(idx, class, fn)
		if m == nil || m.overridden || m.is_global != global {return}
		if m.is_native {
			if is_wait_name(c.name, m.name) || !is_lua_name(c.name) || !is_lua_name(m.name) {return}
			return {c.name, m.name, extra[:], result}, true
		}
		w := m.wrapper
		// Only the engine's own wrappers are fixed: a .patch.lua can edit any other script's function.
		if w == nil || !c.engine || (w.result != "" && result != "") {return}
		append(&extra, ..w.extra)
		if w.result != "" {result = w.result}
		class, fn = w.class, w.fn
	}
	return
}

@(private = "file")
find_method :: proc(idx: ^Class_Index, class, fn: string) -> (^Class_Info, ^Method_Info) {
	name := class
	for _ in 0 ..< MAX_CHAIN {
		c := (&idx.classes[name]) or_break
		if m := own_method(c, fn); m != nil {return c, m}
		name = c.parent
	}
	return nil, nil
}

@(private = "file")
own_method :: proc(c: ^Class_Info, fn: string) -> ^Method_Info {
	for &m in c.methods {if strings.equal_fold(m.name, fn) {return &m}}
	return nil
}

@(private = "file")
add_method :: proc(idx: ^Class_Index, c: ^Class_Info, state: string, f: pex.Function) {
	if is_generated_goto(f) {return} // every class has one
	m := own_method(c, f.name)
	if m == nil {
		append(&c.methods, Method_Info{name = keep(idx, f.name)})
		m = &c.methods[len(c.methods) - 1]
	}
	if state != "" {
		m.overridden = true
		return
	}
	c.engine ||= f.is_native
	wrapper_destroy(idx, m.wrapper)
	m.is_native, m.is_global = f.is_native, f.is_global
	m.wrapper = nil if f.is_native else wrapper_of(idx, c, f)
}

// wrapper_of is the call `f` forwards to, when that is all it does: it passes its parameters in order, then
// literals, and returns the result, cast at most once, or nothing.
@(private = "file")
wrapper_of :: proc(idx: ^Class_Index, c: ^Class_Info, f: pex.Function) -> ^Wrapper_Target {
	call, extra, result, ok := forwarded_call(f)
	if !ok {return nil}
	w := new(Wrapper_Target, idx.classes.allocator)
	w.class = keep_lower(idx, call.op == .CallStatic ? ident_of(arg(call, 0)) : c.name)
	w.fn = keep(idx, ident_of(arg(call, call.op == .CallStatic ? 1 : 0)))
	w.result = keep_lower(idx, result)
	w.extra = make([]pex.Value, len(extra), idx.classes.allocator)
	for v, i in extra {
		w.extra[i] = v
		w.extra[i].str = keep(idx, v.str)
	}
	return w
}

// forwarded_call runs `f` with its parameters as symbols. Anything but a move or the one call ends it.
@(private = "file")
forwarded_call :: proc(f: pex.Function) -> (call: pex.Instruction, extra: []pex.Value, result: string, ok: bool) {
	RESULT :: pex.Value{kind = .Identifier, str = "::result"}
	CAST_RESULT :: pex.Value{kind = .Identifier, str = "::result", b = true}
	held := make(map[string]pex.Value, context.temp_allocator) // local -> the parameter, literal or result in it
	for p in f.params {held[p.name] = {kind = .Identifier, str = p.name}}
	read :: proc(held: map[string]pex.Value, v: pex.Value) -> (pex.Value, bool) {
		if v.kind != .Identifier {return v, true}
		return held[v.str]
	}

	called, returned, cast_to := false, false, ""
	scan: for ins in f.instructions {
		if is_noop(ins) {continue}
		#partial switch ins.op {
		case .Assign:
			dest, src := arg(ins, 0), arg(ins, 1)
			if dest.kind != .Identifier {return}
			_ = declared_type(f, dest.str) or_return
			held[dest.str] = read(held, src) or_return
		case .Cast:
			dest, src := arg(ins, 0), arg(ins, 1)
			if dest.kind != .Identifier || src.kind != .Identifier {return}
			to := declared_type(f, dest.str) or_return
			from := declared_type(f, src.str) or_return
			v := read(held, src) or_return
			if !strings.equal_fold(from, to) {
				if v != RESULT || cast_to != "" {return}
				v, cast_to = CAST_RESULT, to
			}
			held[dest.str] = v
		case .CallMethod, .CallStatic:
			if called || (ins.op == .CallStatic) != f.is_global {return}
			if ins.op == .CallMethod && !is_self_value(arg(ins, 1)) {return}
			if len(ins.args) < 3 + len(f.params) {return}
			args := make([]pex.Value, len(ins.args) - 3, context.temp_allocator)
			for a, i in ins.args[3:] {
				args[i] = read(held, a) or_return
				is_param := args[i].kind == .Identifier
				if is_param != (i < len(f.params)) || (is_param && args[i].str != f.params[i].name) {return}
			}
			dest := ident_of(arg(ins, 2))
			_ = declared_type(f, dest) or_return
			held[dest] = RESULT
			call, extra, called = ins, args[len(f.params):], true
		case .Return:
			v := read(held, arg(ins, 0)) or_return
			returned = v == RESULT || v == CAST_RESULT
			if v == CAST_RESULT {result = cast_to}
			break scan
		case:
			return
		}
	}
	ok = called && (returned || strings.equal_fold(f.return_type, "none"))
	return
}

@(private = "file")
keep :: proc(idx: ^Class_Index, s: string) -> string {
	kept, _ := strings.intern_get(&idx.names, s)
	return kept
}

@(private = "file")
keep_lower :: proc(idx: ^Class_Index, s: string) -> string {return keep(idx, lower(s))}

@(private = "file")
lower :: proc(s: string) -> string {return strings.to_lower(s, context.temp_allocator)}

@(private = "file")
wrapper_destroy :: proc(idx: ^Class_Index, w: ^Wrapper_Target) {
	if w == nil {return}
	delete(w.extra, idx.classes.allocator)
	free(w, idx.classes.allocator)
}

@(private = "file")
class_destroy :: proc(idx: ^Class_Index, c: ^Class_Info) {
	for m in c.methods {wrapper_destroy(idx, m.wrapper)}
	delete(c.methods)
	delete(c.vars, idx.classes.allocator)
}
