package script

// Rules over faction relations and the player's crimes against a faction.

import "../formats/esm"
import "../formid"
import "../gamedb"
import "../worldstate"

// ── relations ────────────────────────────────────────────────────────────────

// set_reaction sets the modifier of how `faction` treats `other`, keeping its combat reaction.
set_reaction :: proc(c: ^Call, faction, other: Form_ID, modifier: i32) {
	r, _ := worldstate.relation(c.ws, c.db, faction, other)
	r.modifier = modifier
	worldstate.set_relation(c.ws, faction, other, r)
}

// set_combat_reaction sets how `faction` treats `other` in combat, keeping its modifier.
set_combat_reaction :: proc(c: ^Call, faction, other: Form_ID, reaction: esm.Combat_Reaction) {
	r, _ := worldstate.relation(c.ws, c.db, faction, other)
	r.combat = reaction
	worldstate.set_relation(c.ws, faction, other, r)
}

// ── bounty and arrest ────────────────────────────────────────────────────────

player_bounty :: proc(c: ^Call, faction: Form_ID) -> worldstate.Bounty {
	return worldstate.wanted(c.ws, c.ws.player, faction).bounty
}

// pay_crime_gold: the gold goes, the bounty
// clears and the stolen things go to the jail's evidence chest (UESP: "all stolen items in your
// possession will be seized"); `to_jail` takes the player outside the faction's jail (UESP:
// "transport outside the nearest jail").
pay_crime_gold :: proc(c: ^Call, faction: Form_ID, seize_stolen := true, to_jail := true) {
	move_items(c, {base = formid.GOLD, from = c.ws.player, count = worldstate.total(player_bounty(c, faction))})
	worldstate.pay_bounty(c.ws, c.db, c.ws.player, faction)
	if seize_stolen {
		f, _ := worldstate.faction(c.ws, c.db, faction)
		for s in worldstate.inv_stacks(c.ws, c.db, c.ws.player) {
			if s.stolen {move_items(c, {base = s.item, from = c.ws.player, to = f.stolen_chest, count = s.count, stolen = true})}
		}
	}
	if _, outside, ok := worldstate.jail_spots(c.ws, c.db, faction); ok && to_jail {
		worldstate.relocate(c.ws, c.ws.player, outside.cell, outside.pos, outside.rot)
	}
}

set_player_enemy :: proc(c: ^Call, faction: Form_ID, enemy: bool) {
	w := worldstate.wanted(c.ws, c.ws.player, faction)
	w.enemy = enemy
	worldstate.set_wanted(c.ws, c.ws.player, faction, w)
}

// resist_arrest: the player resists this guard; its crime faction attacks the player.
resist_arrest :: proc(c: ^Call, guard: Form_ID) {
	if faction := worldstate.crime_faction(c.ws, c.db, guard); faction != 0 {set_player_enemy(c, faction, true)}
}

// ── alarms ───────────────────────────────────────────────────────────────────

// assault_alarm: `victim` was assaulted by the player; it reports it and fights back.
assault_alarm :: proc(c: ^Call, victim: Form_ID) {
	worldstate.report_crime(c.ws, c.db, c.ws.player, victim, .Assault, 0)
	worldstate.strike(c.ws, victim, c.ws.player)
}

// faction_assault_alarm: every loaded member of `faction` attacks the player.
faction_assault_alarm :: proc(c: ^Call, faction: Form_ID) {
	for actor in c.ws.ai.loaded {
		if actor != c.ws.player && worldstate.in_faction(c.ws, c.db, actor, faction) {worldstate.ask_combat(c.ws, actor, c.ws.player)}
	}
}

// stop_combat_alarm: `actor` and everyone fighting it stop.
stop_combat_alarm :: proc(c: ^Call, actor: Form_ID) {
	worldstate.ask_combat(c.ws, actor, 0)
	for other, target in c.ws.ai.fighting {
		if target == actor {worldstate.ask_combat(c.ws, other, 0)}
	}
}

// steal_alarm: `thief` stole `ref` (an item or a container) from its owner.
steal_alarm :: proc(c: ^Call, ref, thief: Form_ID) {
	victim := worldstate.robbed(c.ws, c.db, thief, ref)
	if victim == 0 {victim = worldstate.owner(c.ws, c.db, ref)}
	value, _ := gamedb.value_of(c.db, worldstate.ref_base(c.ws, c.db, ref))
	worldstate.report_crime(c.ws, c.db, thief, victim, .Steal, value)
}
