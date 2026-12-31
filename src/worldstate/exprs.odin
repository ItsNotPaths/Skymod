package worldstate

// Compiled conditions, as the magic definitions hold them. The conditions package sits above this one, so
// it sets expr_api, and only it knows what an Expr points to.

import "../gamedb"
import ink "../inklib/bindings"

Expr :: distinct rawptr // nil always holds

// Expr_Ask is what an expression is asked about.
Expr_Ask :: struct {
	subject, target: Form_ID,
	effect:          Form_ID, // the magic effect of the spell `subject`, whose keywords and school answer for it
}

Expr_Api :: struct {
	compile:  proc(ws: ^World_State, db: ^gamedb.DB, val: ^ink.Value) -> (expr: Expr, err: string),
	holds:    proc(ws: ^World_State, db: ^gamedb.DB, expr: Expr, ask: Expr_Ask) -> bool,
	answered: proc(expr: Expr) -> bool, // the engine has a body for each of its predicates
	free:     proc(expr: Expr),
}

expr_api: Expr_Api

expr_holds :: proc(ws: ^World_State, db: ^gamedb.DB, expr: Expr, ask: Expr_Ask) -> bool {
	return expr == nil || expr_api.holds(ws, db, expr, ask)
}

@(private)
free_expr :: proc(expr: Expr) {
	if expr != nil {expr_api.free(expr)}
}
