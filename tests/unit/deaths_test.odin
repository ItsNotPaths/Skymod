package unit_tests

import "core:testing"
import "../../src/gamedb"
import "../../src/script"
import slua "../../src/script/lua"
import "../../src/worldstate"

// A deferred kill holds death at 0 Health until it ends; a trap's hits count as its cause's; at
// DisintegrateEnd the body goes and its ash pile is left.
@(test)
test_death_reads :: proc(t: ^testing.T) {
	VICTIM, TRAP, SETTER, ASH :: gamedb.Form_ID(0xA1), gamedb.Form_ID(0xB1), gamedb.Form_ID(0xC1), gamedb.Form_ID(0xD1)
	db: gamedb.DB
	ws: worldstate.World_State
	worldstate.init(&ws)
	defer worldstate.destroy(&ws)
	vm: slua.VM
	world_vm(t, &vm, {ws = &ws, db = &db})
	defer world_vm_destroy(&vm)
	worldstate.av_set_base(&ws, VICTIM, "Health", 10)
	c := script.Call{self = VICTIM, ws = &ws, db = &db}

	tell(&vm, "Actor", "StartDeferredKill", VICTIM)
	script.damage_health(&c, VICTIM, 20, TRAP)
	testing.expect(t, !worldstate.is_dead(&ws, &db, VICTIM), "deferred")
	tell(&vm, "ObjectReference", "SetActorCause", TRAP, SETTER)
	tell(&vm, "Actor", "EndDeferredKill", VICTIM)
	testing.expect(t, worldstate.is_dead(&ws, &db, VICTIM), "dies once the deferral ends")

	worldstate.av_set_base(&ws, 0xA2, "Health", 10)
	other := script.Call{self = 0xA2, ws = &ws, db = &db}
	script.damage_health(&other, 0xA2, 20, TRAP)
	testing.expect_value(t, ws.killers[0xA2], SETTER) // the trap's kill is its setter's

	tell(&vm, "Actor", "AttachAshPile", VICTIM, ASH)
	tell(&vm, "Actor", "SetCriticalStage", VICTIM, 4)
	testing.expect(t, !worldstate.ref_enabled(&ws, &db, VICTIM), "the body goes")
	found := false
	for _, cr in ws.created {found ||= cr.base == ASH}
	testing.expect(t, found, "its ash pile stays")
}
