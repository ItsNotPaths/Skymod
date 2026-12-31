package conditions

// Named conditions: a registry gives each predicate name a dense index, and a compiler turns CTDA
// lists and inklib values into flat all/any/not trees. Names are read at load time only.

import "base:runtime"
import "core:fmt"
import "core:log"
import "core:mem"
import "core:strings"
import "core:sync"
import "../formats/esm"
import "../gamedb"
import ink "../inklib/bindings"

// ── registry ────────────────────────────────────────────────────────────────────────────────────

Pred_ID :: distinct u16 // index into Registry.preds; 0 = unknown

NO_OPCODE :: max(u16)

Predicate :: struct {
	id:       Pred_ID,
	opcode:   u16, // NO_OPCODE for a predicate that CTDA does not have
	name:     string,
	fn:       Eval, // nil when the engine has no body
	lua_name: string, // set when Lua answers it; owned
}

Registry :: struct {
	allocator: mem.Allocator,
	preds:     [dynamic]Predicate, // by Pred_ID
	by_name:   map[string]Pred_ID, // lower-case names; owned
	by_opcode: [esm.CONDITION_FUNCTION_COUNT]Pred_ID,
}

make_registry :: proc(allocator := context.allocator) -> ^Registry {
	reg := new(Registry, allocator)
	reg.allocator = allocator
	reg.preds = make([dynamic]Predicate, 0, esm.CONDITION_FUNCTION_COUNT, allocator)
	reg.by_name = make(map[string]Pred_ID, allocator)
	append(&reg.preds, Predicate{opcode = NO_OPCODE})
	for f, i in esm.CONDITION_FUNCTIONS {
		if f.name != "" {add_predicate(reg, builtin(u16(i)))}
	}
	return reg
}

destroy_registry :: proc(reg: ^Registry) {
	for p in reg.preds {delete(p.lua_name, reg.allocator)}
	for name in reg.by_name {delete(name, reg.allocator)}
	delete(reg.preds)
	delete(reg.by_name)
	free(reg, reg.allocator)
}

@(private = "file")
shared: struct {
	once: sync.Once,
	reg:  ^Registry,
}

// default_registry holds the built-in predicates for the whole process. It is shared between
// threads, so register Lua predicates in a registry from make_registry.
default_registry :: proc() -> ^Registry {
	sync.once_do(&shared.once, proc() {shared.reg = make_registry(runtime.heap_allocator())})
	return shared.reg
}

// register_lua_predicate lets Lua answer `name`. A built-in name keeps its ID, and its engine body
// wins if it has one.
register_lua_predicate :: proc(reg: ^Registry, name: string) -> Pred_ID {
	id, known := pred_by_name(reg, name)
	if known && (reg.preds[id].fn != nil || reg.preds[id].lua_name != "") {return id}
	lua_name := strings.clone(name, reg.allocator)
	if known {
		reg.preds[id].lua_name = lua_name
		return id
	}
	return add_predicate(reg, {opcode = NO_OPCODE, name = lua_name, lua_name = lua_name})
}

@(private = "file")
add_predicate :: proc(reg: ^Registry, p: Predicate) -> Pred_ID {
	p := p
	p.id = Pred_ID(len(reg.preds))
	append(&reg.preds, p)
	reg.by_name[strings.to_lower(p.name, reg.allocator)] = p.id
	if p.opcode != NO_OPCODE {reg.by_opcode[p.opcode] = p.id}
	return p.id
}

// builtin is the engine's predicate for a CTDA function index.
@(private)
builtin :: proc(function: u16) -> Predicate {
	fn, _ := lookup(function)
	return {opcode = function, name = esm.condition_function(function).name, fn = fn}
}

// ── expressions ─────────────────────────────────────────────────────────────────────────────────

Node_Kind :: enum u8 {
	All, // true when empty
	Any, // false when empty
	Not, // one child
	Leaf,
}

// Leaf is one condition. `function` is the opcode that plugins see: NO_OPCODE when it has none.
Leaf :: struct {
	pred:       Pred_ID,
	using cond: gamedb.Condition,
}

Expr_Node :: struct {
	kind:        Node_Kind,
	first_child: u32, // the children are nodes[first_child:][:count]
	count:       u32,
	leaf:        Leaf,
}

// Compiled_Expr is a tree with its root at nodes[0]; no nodes means no conditions, which passes.
// Leaf texts are borrowed: the conditions or the loaded mods must outlive it.
Compiled_Expr :: struct {
	nodes: []Expr_Node,
}

destroy_compiled :: proc(expr: ^Compiled_Expr, allocator := context.allocator) {
	delete(expr.nodes, allocator)
	expr^ = {}
}

// eval_compiled needs the registry that compiled `expr`.
eval_compiled :: proc(ctx: ^Context, reg: ^Registry, expr: Compiled_Expr) -> bool {
	return len(expr.nodes) == 0 || eval_node(ctx, reg, expr.nodes, 0)
}

@(private = "file")
eval_node :: proc(ctx: ^Context, reg: ^Registry, nodes: []Expr_Node, at: u32) -> bool {
	n := &nodes[at]
	switch n.kind {
	case .All:
		for i in 0 ..< n.count {eval_node(ctx, reg, nodes, n.first_child + i) or_return}
		return true
	case .Any:
		for i in 0 ..< n.count {
			if eval_node(ctx, reg, nodes, n.first_child + i) {return true}
		}
		return false
	case .Not:
		return !eval_node(ctx, reg, nodes, n.first_child)
	case .Leaf:
		return test_predicate(ctx, n.leaf.cond, reg.preds[n.leaf.pred])
	}
	return true
}

// put_group makes nodes[at] a group and returns the index of the first of its `count` new children.
@(private = "file")
put_group :: proc(nodes: ^[dynamic]Expr_Node, at: int, kind: Node_Kind, count: int) -> int {
	first := len(nodes)
	resize(nodes, first + count)
	nodes[at] = {kind = kind, first_child = u32(first), count = u32(count)}
	return first
}

@(private = "file")
finish :: proc(nodes: ^[dynamic]Expr_Node) -> Compiled_Expr {
	shrink(nodes)
	return {nodes[:]}
}

// ── CTDA lists ──────────────────────────────────────────────────────────────────────────────────

// compile_ctda turns a CTDA list into an `all` of its OR runs. A run of one is a plain leaf, and a
// list of one run is that run.
compile_ctda :: proc(reg: ^Registry, conds: []gamedb.Condition, allocator := context.allocator) -> Compiled_Expr {
	if len(conds) == 0 {return {}}
	runs := 0
	for start := 0; start < len(conds); start = run_end(conds, start) {runs += 1}

	nodes := make([dynamic]Expr_Node, 1, 1 + runs + len(conds), allocator)
	at := 0
	if runs > 1 {at = put_group(&nodes, 0, .All, runs)}
	for start := 0; start < len(conds); at += 1 {
		end := run_end(conds, start)
		put_run(reg, &nodes, at, conds[start:end])
		start = end
	}
	return finish(&nodes)
}

// run_end is the index after the OR run at `start`: the flagged conditions and the one that follows.
@(private = "file")
run_end :: proc(conds: []gamedb.Condition, start: int) -> int {
	end := start
	for end < len(conds) - 1 && (.Or in conds[end].flags) {end += 1}
	return end + 1
}

@(private = "file")
put_run :: proc(reg: ^Registry, nodes: ^[dynamic]Expr_Node, at: int, run: []gamedb.Condition) {
	first := at if len(run) == 1 else put_group(nodes, at, .Any, len(run))
	for c, i in run {
		pred, _ := pred_by_opcode(reg, c.function)
		leaf := Leaf{pred, c}
		leaf.flags -= {.Or} // the tree holds the grouping
		nodes[first + i] = {kind = .Leaf, leaf = leaf}
	}
}

// ── inklib values ───────────────────────────────────────────────────────────────────────────────

// Form_Resolver turns a record ID in a "param1", "param2", "global" or "ref" string into a form.
Form_Resolver :: struct {
	data:    rawptr,
	resolve: proc(data: rawptr, id: string) -> (Form_ID, bool),
}

@(private = "file", rodata)
OP_NAMES := [esm.Condition_Op]string {
	.Equal          = "==",
	.NotEqual       = "!=",
	.Greater        = ">",
	.GreaterOrEqual = ">=",
	.Less           = "<",
	.LessOrEqual    = "<=",
}

@(private = "file", rodata)
RUN_ON_NAMES := [esm.Condition_Run_On]string {
	.Subject      = "subject",
	.Target       = "target",
	.Reference    = "reference",
	.CombatTarget = "combat_target",
	.LinkedRef    = "linked_ref",
	.QuestAlias   = "quest_alias",
	.PackageData  = "package_data",
	.EventData    = "event_data",
}

@(private = "file")
Compiler :: struct {
	reg:      ^Registry,
	resolver: Form_Resolver,
	nodes:    [dynamic]Expr_Node,
}

// compile_value compiles a list (an `all` of its elements), or a struct of one of these shapes:
//   {"groups":[...]} or {"items":[...]}, with "mode" "all" (the default) or "any"
//   {"all":[...]}, {"any":[...]} or {"not":x}
//   a leaf: it needs "pred", and tests `== 1` without "op" and "value"
// "negate" inverts a struct. An unknown predicate passes. The schema refuses unknown keys.
// The error is "" on success, and otherwise lives in the temp allocator.
compile_value :: proc(
	reg: ^Registry,
	val: ^ink.Value,
	resolver: Form_Resolver = {},
	allocator := context.allocator,
) -> (
	expr: Compiled_Expr,
	err: string,
) {
	if val == nil {return} // the record has no such field
	c := Compiler{reg, resolver, make([dynamic]Expr_Node, 1, allocator)}
	err = put_value(&c, 0, val)
	if err != "" {
		delete(c.nodes)
		return
	}
	return finish(&c.nodes), ""
}

@(private = "file")
put_value :: proc(c: ^Compiler, at: int, val: ^ink.Value) -> (err: string) {
	#partial switch ink.value_type(val) {
	case .List:
		return put_children(c, at, .All, val)
	case .Struct:
		return put_struct(c, at, val)
	}
	return "a condition must be an object or a list"
}

@(private = "file")
put_struct :: proc(c: ^Compiler, at: int, val: ^ink.Value) -> (err: string) {
	at := at
	if flag := field_of(val, "negate"); flag != nil {
		negate: bool
		if ink.boolean(flag, &negate) != .Done {return `bad "negate"`}
		if negate {at = put_group(&c.nodes, at, .Not, 1)}
	}
	shapes := 0
	for key in ([]string{"groups", "items", "all", "any", "not", "pred"}) {
		if field_of(val, key) != nil {shapes += 1}
	}
	if shapes > 1 {return "a condition object must have only one of groups, items, all, any, not, or pred"}
	for key in ([]string{"groups", "items"}) {
		list := field_of(val, key)
		if list == nil {continue}
		mode, ok := read_mode(val)
		if !ok {return `"mode" must be "all" or "any"`}
		return put_children(c, at, mode, list)
	}
	if list := field_of(val, "all"); list != nil {return put_children(c, at, .All, list)}
	if list := field_of(val, "any"); list != nil {return put_children(c, at, .Any, list)}
	if child := field_of(val, "not"); child != nil {
		return put_value(c, put_group(&c.nodes, at, .Not, 1), child)
	}
	return put_leaf(c, at, val)
}

@(private = "file")
put_children :: proc(c: ^Compiler, at: int, kind: Node_Kind, list: ^ink.Value) -> (err: string) {
	count: u32
	if ink.list_length(list, &count) != .Done {return "a condition group needs a list"}
	first := put_group(&c.nodes, at, kind, int(count))
	for i in 0 ..< count {
		item: ^ink.Value
		ink.list_item(list, i, &item)
		err = put_value(c, first + int(i), item)
		if err != "" {return}
	}
	return
}

@(private = "file", rodata)
LEAF_KEYS := []string {
	"pred", "op", "value", "global", "run_on", "ref", "param1", "param2", "param3", "text",
	"swap", "use_aliases", "use_pack_data",
}

@(private = "file")
put_leaf :: proc(c: ^Compiler, at: int, val: ^ink.Value) -> (err: string) {
	name: string
	leaf := Leaf{cond = {function = NO_OPCODE, value = 1, param3 = -1}}
	for key in LEAF_KEYS {
		field := field_of(val, key)
		if field == nil {continue}
		ok: bool
		switch key {
		case "pred":
			ok = ink.text(field, &name) == .Done
		case "op":
			leaf.op, ok = read_enum(&OP_NAMES, field)
		case "value":
			leaf.value, ok = read_number(field)
		case "global":
			leaf.global, ok = read_form(c.resolver, field)
			leaf.flags += {.Use_Global}
		case "run_on":
			leaf.run_on, ok = read_enum(&RUN_ON_NAMES, field)
		case "ref":
			leaf.reference, ok = read_form(c.resolver, field)
		case "param1":
			leaf.param1, ok = read_form(c.resolver, field)
		case "param2":
			leaf.param2, ok = read_form(c.resolver, field)
		case "param3":
			param: i64
			ok = ink.integer(field, &param) == .Done
			leaf.param3 = i32(param)
		case "text":
			ok = ink.text(field, &leaf.text) == .Done
		case "swap":
			ok = read_flag(&leaf.flags, .Swap, field)
		case "use_aliases":
			ok = read_flag(&leaf.flags, .Use_Aliases, field)
		case "use_pack_data":
			ok = read_flag(&leaf.flags, .Use_Pack_Data, field)
		}
		if !ok {return fmt.tprintf("bad %q", key)}
	}
	if name == "" {return `a condition needs a "pred"`}

	known: bool
	leaf.pred, known = pred_by_name(c.reg, name)
	if known {
		leaf.function = c.reg.preds[leaf.pred].opcode
	} else {
		log.warnf("condition: no predicate %q — treating it as true", name)
	}
	c.nodes[at] = {kind = .Leaf, leaf = leaf}
	return
}

// field_of is nil when the field is unset.
@(private = "file")
field_of :: proc(val: ^ink.Value, key: string) -> (field: ^ink.Value) {
	ink.struct_field(val, key, &field)
	return
}

@(private = "file")
read_mode :: proc(group: ^ink.Value) -> (mode: Node_Kind, ok: bool) {
	field := field_of(group, "mode")
	if field == nil {return .All, true}
	name: string
	ink.text(field, &name)
	switch name {
	case "all":
		return .All, true
	case "any":
		return .Any, true
	}
	return
}

@(private = "file")
read_enum :: proc(names: ^[$E]string, val: ^ink.Value) -> (e: E, ok: bool) {
	text: string
	if ink.text(val, &text) != .Done {return}
	for name, member in names {
		if name == text {return member, true}
	}
	return
}

// read_number takes both number types: ink.decimal refuses an integer value.
@(private = "file")
read_number :: proc(val: ^ink.Value) -> (number: f32, ok: bool) {
	whole: i64
	if ink.integer(val, &whole) == .Done {return f32(whole), true}
	decimal: f64
	ok = ink.decimal(val, &decimal) == .Done
	return f32(decimal), ok
}

@(private = "file")
read_flag :: proc(flags: ^esm.Condition_Flags, flag: esm.Condition_Flag, val: ^ink.Value) -> bool {
	on: bool
	if ink.boolean(val, &on) != .Done {return false}
	if on {flags^ += {flag}}
	return true
}

// read_form reads a number as it is, and a text as a record ID.
@(private = "file")
read_form :: proc(r: Form_Resolver, val: ^ink.Value) -> (form: Form_ID, ok: bool) {
	number: i64
	if ink.integer(val, &number) == .Done {return Form_ID(number), true}
	id: string
	if ink.text(val, &id) != .Done || r.resolve == nil {return}
	return r.resolve(r.data, id)
}
