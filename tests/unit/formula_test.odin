package unit_tests

import "core:math"
import "core:testing"
import "../../src/formula"
import "../../src/gamedb"
import "../../src/records"
import "../../src/worldstate"

@(private = "file")
run :: proc(src: string, vars: []string, values: []f64) -> (f64, string) {
	f, err := formula.compile(src, vars, context.temp_allocator)
	if err != "" {return 0, err}
	return formula.eval(f, values), ""
}

// Precedence, right-binding ^ above unary minus, variables and functions; errors name the problem.
@(test)
test_formula :: proc(t: ^testing.T) {
	cases := []struct {
		src:  string,
		want: f64,
	} {
		{"1 + 2 * 3", 7},
		{"(1 + 2) * 3", 9},
		{"2 ^ 3 ^ 2", 512},
		{"-2 ^ 2", -4},
		{"2 ^ -1", 0.5},
		{"10 - 4 - 3", 3},
		{"m * (1 - t / d)", 25},
		{"clamp(m * 3, 0, 100)", 100},
		{"min(t, d) + max(1, floor(2.7))", 7},
		{"select(t - 6, 1, 2) + select(d, 10, 20)", 12},
		{"320 + (m >= 50) * 880", 1200},
		{"t < 5 or t == 5 and d != 10", 0},
		{"1 + 1 == 2 and 3 > 2", 1},
		{"t <= 5 and -1", 1},
	}
	vars := []string{"t", "m", "d"}
	for c in cases {
		got, err := run(c.src, vars, {5, 50, 10})
		testing.expectf(t, err == "" && math.abs(got - c.want) < 1e-9, "%s = %v (%s), want %v", c.src, got, err, c.want)
	}
	lockpick, _ := run("mult * level ^ curve + offset", {"level", "mult", "offset", "curve"}, {15, 0.25, 300, 1.95})
	testing.expect(t, math.abs(lockpick - 349.1267420446517) < 1e-6, "UESP's Lockpicking 15 -> 16")

	for bad in ([]string{"x + 1", "1 +", "(1", "pow(1, 2)", "1 # 2", "min(1)", "a.b", "f(1)", "radius", "1 = 2", "\"x\""}) {
		_, err := run(bad, vars, {0, 0, 0})
		testing.expectf(t, err != "", "%q should not compile", bad)
	}
}

@(test)
test_formula_unary_plus_and_lets :: proc(t: ^testing.T) {
	f1, err1 := formula.compile("+0.5 + x", {"x"})
	testing.expect_value(t, err1, "")
	defer formula.destroy(&f1)
	testing.expect(t, math.abs(formula.eval(f1, {2.0}) - 2.5) < 1e-6, "+0.5 + x")

	lets := []formula.Binding{
		{name = "a", expr = "x + 1"},
		{name = "b", expr = "a * 2"},
	}
	f2, err2 := formula.compile_with_lets("b + a + +0.5", {"x"}, lets)
	testing.expect_value(t, err2, "")
	defer formula.destroy(&f2)
	testing.expect(t, math.abs(formula.eval(f2, {3.0}) - 12.5) < 1e-6, "let bindings evaluate in order")

	_, err_fwd := formula.compile_with_lets("a", {"x"}, {{name = "a", expr = "b"}, {name = "b", expr = "x"}})
	testing.expect(t, err_fwd != "", "forward ref rejected")
	_, err_empty := formula.compile_with_lets("x", {"x"}, {{name = "", expr = "x"}})
	testing.expect(t, err_empty != "", "empty let name rejected")

	too_many: [formula.MAX_LOCALS + 1]formula.Binding
	for &b in too_many {b = {name = "v", expr = "x"}}
	_, err_cap := formula.compile_with_lets("x", {"x"}, too_many[:])
	testing.expect(t, err_cap != "", "excess let bindings rejected")
}

@(test)
test_inklib_formula_records_override_and_layer :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	db: gamedb.DB
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)

	BASE :: `{"masters":[],"records":[
		{"verb":"define","kind":"formula","id":"bribe_cost",
		 "let":[
		   {"name":"base","expr":"target_level * 10"},
		   {"name":"disc","expr":"player_speech * +0.5"}
		 ],
		 "expr":"max(base - disc, 5)"}
	]}`
	PATCH :: `{"masters":["base"],"records":[
		{"verb":"patch","kind":"formula","id":"bribe_cost","expr":"max(base - disc, 25)"}
	]}`

	loaded, ok := records.open_memory_editable({{"base", BASE}, {"patch", PATCH}})
	testing.expect(t, ok, "open formula mods")
	defer records.close_records(&loaded)

	worldstate.set_records(&ws.content, loaded.state)
	worldstate.load_magic(&ws, &db)

	got := worldstate.calc(&ws, .BribeCost, 1, 2, 10, 15, 0, 1, 0.1, 0.1, 1.4, 0.5)
	testing.expect(t, math.abs(got - 25.0) < 1e-6, "patched inklib formula with inherited let steps")
}
