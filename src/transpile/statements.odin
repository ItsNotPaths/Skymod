package transpile

// One PEX instruction becomes one Lua statement (tier T0), minus the T1 drops and the T2
// definitions folded into their reader.
//
// Every engine-facing operation goes through the `rt` table. The transpiler never decides
// what `rt` does — see the contract table in mydocs/papyrus-transpiler.md. With a Class_Index, a call that
// can only reach one native goes to `world` instead.

import "core:fmt"
import "core:slice"
import "core:strings"
import "../formats/pex"

// emit_stmt writes one statement and reports whether anything was written. A T1 drop writes
// nothing and returns false.
@(private)
emit_stmt :: proc(e: ^Emitter, idx: int, ins: pex.Instruction) -> bool {
	if is_noop(ins) {
		if ins.op == .Cast {
			e.stats.dropped_cast += 1 // compiler padding around a short-circuit
		}
		return false
	}

	sbprint(e, "\t")
	write_stmt(e, idx, ins)
	if e.opt.line_comments && ins.line != 0 {
		sbprintf(e, " -- :%d", ins.line)
	}
	sbprint(e, "\n")
	return true
}

@(private)
write_stmt :: proc(e: ^Emitter, idx: int, ins: pex.Instruction) {
	// Anything T2 could fold renders as `dest = <expression>`, so the expression half is
	// shared with the inliner.
	if inlinable_op(ins.op) {
		write_value(e, arg(ins, 0))
		sbprint(e, " = ")
		write_rhs(e, idx, ins)
		return
	}

	#partial switch ins.op {
	case .Jmp:
		t, _ := jump_target(idx, ins)
		sbprintf(e, "goto L%d", t)
	case .JmpT:
		t, _ := jump_target(idx, ins)
		sbprint(e, "if ")
		write_condition(e, arg(ins, 0), idx)
		sbprintf(e, " then goto L%d end", t)
	case .JmpF:
		t, _ := jump_target(idx, ins)
		sbprint(e, "if not ")
		write_condition(e, arg(ins, 0), idx)
		sbprintf(e, " then goto L%d end", t)

	// callmethod <name> <self> <dest> <args...>
	case .CallMethod:
		write_call_method(e, ins, idx)

	// callstatic <class> <name> <dest> <args...>
	case .CallStatic:
		write_call_dest(e, arg(ins, 2))
		write_call_static(e, ins, idx)

	// callparent <name> <dest> <args...>. The calling class names where the lookup starts: from
	// the middle of a three-level chain, self's own class would start too low.
	case .CallParent:
		e.stats.script_calls += 1
		write_call_dest(e, arg(ins, 1))
		sbprint(e, "rt.parent(self, ")
		write_lua_string(e, e.obj.name)
		sbprint(e, ", ")
		write_lua_string(e, ident_of(arg(ins, 0)))
		write_rest(e, ins, 2, idx)
		sbprint(e, ")")

	// A bare `return` may not sit mid-block in Lua, so every one gets its own block.
	case .Return:
		v := arg(ins, 0)
		if v.kind == .Null {
			sbprint(e, "do return end")
		} else {
			sbprint(e, "do return ")
			write_read(e, v, idx)
			sbprint(e, " end")
		}

	// propget <name> <obj> <dest> / propset <name> <obj> <value>
	case .PropGet:
		write_member_op(e, ins, "rt.get", arg(ins, 2), 3, idx)
	case .PropSet:
		write_member_op(e, ins, "rt.set", nil, 2, idx)

	// The element type fills the new slots: an int[] starts as zeros, not None.
	case .ArrayCreate:
		write_value(e, arg(ins, 0))
		sbprint(e, " = rt.array(")
		write_read(e, arg(ins, 1), idx)
		sbprint(e, ", ")
		write_key(e, strings.trim_suffix(dest_type(e, arg(ins, 0)), "[]"))
		sbprint(e, ")")
	case .ArrayGetElement:
		arr := arg(ins, 1)
		bound := arr.kind != .Identifier || is_folded(e, arr, idx)
		if bound {
			sbprint(e, "do local __a = ")
			write_read(e, arr, idx)
			sbprint(e, "; ")
		}
		write_value(e, arg(ins, 0))
		sbprint(e, " = ")
		if bound {
			sbprint(e, "__a and __a")
		} else {
			write_value(e, arr)
			sbprint(e, " and ")
			write_value(e, arr)
		}
		write_array_index(e, arg(ins, 2), idx)
		// A read of None or out of range gives the element type's zero.
		if zero := type_zero(dest_type(e, arg(ins, 0))); zero != NONE {
			sbprint(e, " or ")
			sbprint(e, zero)
		}
		if bound {sbprint(e, " end")}
	case .ArraySetElement:
		arr := arg(ins, 0)
		bound := arr.kind != .Identifier || is_folded(e, arr, idx)
		if bound {
			sbprint(e, "do local __a = ")
			write_read(e, arr, idx)
			sbprint(e, "; if __a then __a")
		} else {
			sbprint(e, "if ")
			write_value(e, arr)
			sbprint(e, " then ")
			write_value(e, arr)
		}
		write_array_index(e, arg(ins, 1), idx)
		sbprint(e, " = ")
		write_read(e, arg(ins, 2), idx)
		sbprint(e, bound ? " end end" : " end")
	// arrayfind <array> <dest> <value> <start>
	case .ArrayFindElement:
		write_assign_call(
			e, arg(ins, 1), "rt.afind", {arg(ins, 0), arg(ins, 2), arg(ins, 3)}, idx,
		)
	case .ArrayRFindElement:
		write_assign_call(
			e, arg(ins, 1), "rt.arfind", {arg(ins, 0), arg(ins, 2), arg(ins, 3)}, idx,
		)
	}
}

// write_rhs renders the value half of an assignment — the piece T2 folds into a reader.
@(private)
write_rhs :: proc(e: ^Emitter, idx: int, ins: pex.Instruction) {
	#partial switch ins.op {
	case .IAdd, .FAdd:
		write_binary(e, ins, "+", idx)
	case .ISub, .FSub:
		write_binary(e, ins, "-", idx)
	case .IMul, .FMul:
		write_binary(e, ins, "*", idx)
	case .FDiv:
		write_binary(e, ins, "/", idx)
	// The engine's Lua gives `==` Papyrus semantics (build/lua-03-strict-eq.patch, build/lua-04-casefold-eq.patch).
	case .CmpEq:
		write_binary(e, ins, "==", idx)
	case .CmpLt:
		write_binary(e, ins, "<", idx)
	case .CmpLe:
		write_binary(e, ins, "<=", idx)
	case .CmpGt:
		write_binary(e, ins, ">", idx)
	case .CmpGe:
		write_binary(e, ins, ">=", idx)

	// Papyrus integer division truncates toward zero. Lua's // rounds down, so -7/2 would
	// give -4 where Papyrus gives -3.
	case .IDiv:
		write_call(e, "rt.idiv", {arg(ins, 1), arg(ins, 2)}, idx)
	case .IMod:
		write_call(e, "rt.imod", {arg(ins, 1), arg(ins, 2)}, idx)
	case .StrCat:
		write_call(e, "rt.concat", {arg(ins, 1), arg(ins, 2)}, idx)
	// The target type is the destination's declared type; Papyrus conditions are
	// cast-then-JmpF, so without it the runtime cannot tell a Bool test from an Int one.
	case .Cast:
		sbprint(e, "rt.cast(")
		write_read(e, arg(ins, 1), idx)
		write_cast_type(e, dest_type(e, arg(ins, 0)))
	case .ArrayLength:
		arr := arg(ins, 1)
		if is_folded(e, arr, idx) {
			write_call(e, "rt.alen", {arr}, idx)
		} else {
			sbprint(e, "(")
			write_value(e, arr)
			sbprint(e, " and #")
			write_value(e, arr)
			sbprint(e, " or 0)")
		}

	case .Not:
		sbprint(e, "not ")
		write_read(e, arg(ins, 1), idx)
	case .INeg, .FNeg:
		sbprint(e, "-")
		write_read(e, arg(ins, 1), idx)
	case .Assign:
		write_read(e, arg(ins, 1), idx)
	}
}

// dest_type is the declared type of a name: a local or parameter, else a member. "" for a member only an
// ancestor declares, when there is no index to see it in.
@(private)
dest_type :: proc(e: ^Emitter, v: pex.Value) -> string {
	if v.kind != .Identifier {return ""}
	if e.fn != nil {
		if type, ok := declared_type(e.fn^, v.str); ok {return type}
	}
	for m in e.obj.variables {
		if strings.equal_fold(m.name, v.str) {return m.type_name}
	}
	return e.opt.index != nil ? index_var_type(e.opt.index, e.obj.parent, v.str) : ""
}

@(private)
write_cast_type :: proc(e: ^Emitter, type: string) {
	sbprint(e, ", ")
	write_key(e, type)
	sbprint(e, ")")
}

// write_condition renders a jump's condition. The compiler usually casts to Bool first, but a
// jump can test an Int, Float or String directly (4 sites in SE), and Lua counts 0 and "" true.
@(private)
write_condition :: proc(e: ^Emitter, v: pex.Value, at: int) {
	switch strings.to_lower(dest_type(e, v), context.temp_allocator) {
	case "int", "float", "string":
		sbprint(e, "rt.cast(")
		write_read(e, v, at)
		sbprint(e, ", \"bool\")")
	case:
		write_read(e, v, at)
	}
}

// write_read renders one value in a READ position. When T2 folded the instruction that
// defined it, the definition's expression goes here instead.
@(private)
write_read :: proc(e: ^Emitter, v: pex.Value, at: int) {
	if v.kind == .Identifier {
		if def, ok := find_def(e, v.str, at); ok {
			ins := e.fn.instructions[def]
			paren := needs_parens(ins.op)
			if paren {
				sbprint(e, "(")
			}
			write_rhs(e, def, ins)
			if paren {
				sbprint(e, ")")
			}
			return
		}
	}
	write_value(e, v)
}

// find_def looks back through the current block for the folded definition of `name`. A live
// write to the name ends the search — that value was not folded.
@(private)
find_def :: proc(e: ^Emitter, name: string, at: int) -> (def: int, ok: bool) {
	if e.fn == nil || e.dropped == nil || at <= 0 || at >= len(e.fn.instructions) {
		return 0, false
	}
	for k := at - 1; k >= e.block_lo[at]; k -= 1 {
		ins := e.fn.instructions[k]
		if e.dropped[k] {
			if d, dok := dest_ident(ins); dok && d == name {
				return k, true
			}
			continue
		}
		if writes_name(ins, name) {
			return 0, false
		}
	}
	return 0, false
}

@(private)
write_binary :: proc(e: ^Emitter, ins: pex.Instruction, op: string, idx: int) {
	write_read(e, arg(ins, 1), idx)
	sbprint(e, " ")
	sbprint(e, op)
	sbprint(e, " ")
	write_read(e, arg(ins, 2), idx)
}

@(private)
write_call :: proc(e: ^Emitter, fn: string, args: []pex.Value, idx: int) {
	sbprint(e, fn)
	sbprint(e, "(")
	for a, i in args {
		if i > 0 {
			sbprint(e, ", ")
		}
		write_read(e, a, idx)
	}
	sbprint(e, ")")
}

@(private)
write_assign_call :: proc(
	e: ^Emitter,
	dest: pex.Value,
	fn: string,
	args: []pex.Value,
	idx: int,
) {
	write_value(e, dest)
	sbprint(e, " = ")
	write_call(e, fn, args, idx)
}

@(private)
is_folded :: proc(e: ^Emitter, v: pex.Value, at: int) -> bool {
	if v.kind != .Identifier {return false}
	_, ok := find_def(e, v.str, at)
	return ok
}

@(private)
write_call_method :: proc(e: ^Emitter, ins: pex.Instruction, idx: int) {
	recv, name, dest := arg(ins, 1), ident_of(arg(ins, 0)), arg(ins, 2)
	on_self := is_self_value(recv)
	if e.opt.index != nil {
		if on_self && !e.opt.index.own_goto && len(ins.args) == 4 && strings.equal_fold(name, GOTO_STATE) {
			e.stats.goto_states += 1
			write_call_dest(e, dest)
			write_call(e, "rt.goto_state", {recv, arg(ins, 3)}, idx)
			return
		}
		type := on_self ? e.obj.name : dest_type(e, recv)
		if call, ok := index_resolve_method(e.opt.index, type, name); ok {
			e.stats.direct_calls += 1
			write_member_op(e, ins, call, dest, 3, idx)
			return
		}
	}
	e.stats.script_calls += 1
	write_member_op(e, ins, "rt.call", dest, 3, idx)
}

@(private)
write_call_static :: proc(e: ^Emitter, ins: pex.Instruction, idx: int) {
	class, name := ident_of(arg(ins, 0)), ident_of(arg(ins, 1))
	if e.opt.index != nil {
		if call, ok := index_resolve_static(e.opt.index, class, name); ok {
			e.stats.direct_calls += 1
			args := slice.concatenate([][]pex.Value{ins.args[min(3, len(ins.args)):], call.extra}, context.temp_allocator)
			cast_result := call.result != "" && !is_nonevar(arg(ins, 2))
			if cast_result {sbprint(e, "rt.cast(")}
			write_call(e, fmt.tprintf("world.%s.%s", call.class, call.fn), args, idx)
			if cast_result {write_cast_type(e, call.result)}
			return
		}
	}
	e.stats.script_calls += 1
	sbprint(e, "rt.static(")
	write_lua_string(e, class)
	sbprint(e, ", ")
	write_lua_string(e, name)
	write_rest(e, ins, 3, idx)
	sbprint(e, ")")
}

@(private = "file")
Member_Op :: union #no_nil {
	string,
	Direct_Call,
}

// write_member_op writes an operation on a receiver: rt.call, rt.get or rt.set, or a direct call. Papyrus
// skips the operation when the receiver is None, and the destination gets its type's zero; only `self` needs
// no test. A nil `dest` is an operation with no result. A folded receiver is evaluated once, into `__r`.
@(private)
write_member_op :: proc(e: ^Emitter, ins: pex.Instruction, op: Member_Op, dest: Maybe(pex.Value), rest: int, idx: int) {
	recv := arg(ins, 1)
	dest, has_dest := dest.?
	has_value := has_dest && !is_nonevar(dest)
	guarded := !is_self_value(recv)
	folded := is_folded(e, recv, idx)

	if folded {
		sbprint(e, "do local __r = ")
		write_read(e, recv, idx)
		sbprint(e, "; if __r then ")
	} else if guarded {
		sbprint(e, "if ")
		write_value(e, recv)
		sbprint(e, " then ")
	}

	if has_dest {write_call_dest(e, dest)}
	switch target in op {
	case Direct_Call:
		cast_result := target.result != "" && has_value
		if cast_result {sbprint(e, "rt.cast(")}
		sbprintf(e, "world.%s.%s(", target.class, target.fn)
		if folded {sbprint(e, "__r")} else {write_value(e, recv)}
		write_rest(e, ins, rest, idx)
		for v in target.extra {
			sbprint(e, ", ")
			write_value(e, v)
		}
		sbprint(e, ")")
		if cast_result {write_cast_type(e, target.result)}
	case string:
		sbprintf(e, "%s(", target)
		if folded {sbprint(e, "__r")} else {write_value(e, recv)}
		sbprint(e, ", ")
		write_lua_string(e, ident_of(arg(ins, 0)))
		write_rest(e, ins, rest, idx)
		sbprint(e, ")")
	}

	if guarded && has_value {
		sbprint(e, " else ")
		write_value(e, dest)
		sbprint(e, " = ")
		sbprint(e, type_zero(dest_type(e, dest)))
	}
	if guarded {sbprint(e, " end")}
	if folded {sbprint(e, " end")}
}

// write_array_index writes the Lua index of a Papyrus position, which counts from 0.
@(private)
write_array_index :: proc(e: ^Emitter, pos: pex.Value, idx: int) {
	if pos.kind == .Integer {
		sbprintf(e, "[%d]", int(pos.i) + 1)
		return
	}
	sbprint(e, "[")
	write_read(e, pos, idx)
	sbprint(e, " + 1]")
}

// write_call_dest writes the `dest = ` prefix, or nothing when the call's result goes to the
// void sink — which makes it a bare statement (T1).
@(private)
write_call_dest :: proc(e: ^Emitter, dest: pex.Value) {
	if is_nonevar(dest) {
		e.stats.bare_calls += 1
		return
	}
	write_value(e, dest)
	sbprint(e, " = ")
}

// write_rest writes the variadic call arguments that follow the fixed prefix.
@(private)
write_rest :: proc(e: ^Emitter, ins: pex.Instruction, from: int, idx: int) {
	for i in from ..< len(ins.args) {
		sbprint(e, ", ")
		write_read(e, ins.args[i], idx)
	}
}
