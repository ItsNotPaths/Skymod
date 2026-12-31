package conditions

// The host side of the condition function seam (src/condfn).

import "core:strings"
import "core:time"
import "../condfn"
import "../gamedb"
import "../plugin"
import "../worldhost"

table := condfn.BUILTIN // plugins' functions, asked before the engine's
plugin_ms: f64 // time in table.eval since the profile last took it

// ask is the plugins' answer to a condition, else the engine's, else Lua's; answered=false when none
// has one. Plugins know a predicate by its opcode only.
@(private)
ask :: proc(ctx: ^Context, c: gamedb.Condition, p: Predicate, on: Form_ID) -> (value: f32, answered: bool) {
	if c.function != NO_OPCODE {
		a := ask_plugins(ctx, c, on)
		if a.answered {return a.value, true}
	}
	if p.fn != nil {return p.fn(ctx, c, on)}
	if p.lua_name != "" && ctx.lua_pred.eval != nil {
		return ctx.lua_pred.eval(ctx.lua_pred.data, p.lua_name, on, c.param1, c.param2, c.param3, c.text)
	}
	return 0, false
}

@(private = "file")
ask_plugins :: proc(ctx: ^Context, c: gamedb.Condition, on: Form_ID) -> condfn.Answer {
	wd := worldhost.Data{context, ctx.ws, ctx.db}
	w := worldhost.world(&wd)
	h := condfn.Host{&w}
	call := condfn.Call{c.function, on, ctx.subject, ctx.target, ctx.quest, c.param1, c.param2, c.param3, plugin.span(transmute([]u8)c.text)}
	t := time.tick_now()
	a := table.eval(&h, call)
	plugin_ms += time.duration_milliseconds(time.tick_since(t))
	return a
}

// The bridge between predicate names and the opcodes that plugins use.

// pred_by_name ignores case. For load time: it lowers the name in the temp allocator.
pred_by_name :: proc(reg: ^Registry, name: string) -> (Pred_ID, bool) {
	return reg.by_name[strings.to_lower(name, context.temp_allocator)]
}

pred_by_opcode :: proc(reg: ^Registry, opcode: u16) -> (Pred_ID, bool) {
	if int(opcode) >= len(reg.by_opcode) {return 0, false}
	id := reg.by_opcode[opcode]
	return id, id != 0
}

pred_name :: proc(reg: ^Registry, id: Pred_ID) -> string {
	return reg.preds[id].name if int(id) < len(reg.preds) else ""
}

// pred_opcode is NO_OPCODE and false for a predicate that CTDA does not have.
pred_opcode :: proc(reg: ^Registry, id: Pred_ID) -> (u16, bool) {
	opcode := reg.preds[id].opcode if int(id) < len(reg.preds) else NO_OPCODE
	return opcode, opcode != NO_OPCODE
}
