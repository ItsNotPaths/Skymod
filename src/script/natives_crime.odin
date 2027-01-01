package script

// Faction relations and crime. Vanilla names the crime natives for the player: a Faction's crime
// gold is ref 0x14's bounty.

import "../formid"
import "../worldstate"

register_crime :: proc(reg: ^Registry) {
	register(reg, "Faction", "GetReaction", n_get_reaction)
	register(reg, "Faction", "SetReaction", n_set_reaction)
	register(reg, "Faction", "ModReaction", n_mod_reaction)
	register(reg, "Faction", "SetEnemy", n_set_enemy)
	register(reg, "Faction", "SetAlly", n_set_ally)
	register(reg, "Faction", "GetCrimeGold", n_get_crime_gold)
	register(reg, "Faction", "GetCrimeGoldViolent", n_get_crime_gold_violent)
	register(reg, "Faction", "GetCrimeGoldNonViolent", n_get_crime_gold_nonviolent)
	register(reg, "Faction", "SetCrimeGold", n_set_crime_gold)
	register(reg, "Faction", "SetCrimeGoldViolent", n_set_crime_gold_violent)
	register(reg, "Faction", "ModCrimeGold", n_mod_crime_gold)
	register(reg, "Faction", "CanPayCrimeGold", n_can_pay_crime_gold)
	register(reg, "Faction", "PlayerPayCrimeGold", n_player_pay_crime_gold)
	register(reg, "Faction", "SetPlayerEnemy", n_set_player_enemy)
	register(reg, "Game", "SetPlayerReportCrime", n_set_player_report_crime)
	register(reg, "Faction", "SendPlayerToJail", n_send_player_to_jail)
	register(reg, "Game", "ServeTime", n_serve_time)
	register(reg, "Actor", "SendAssaultAlarm", n_send_assault_alarm)
	register(reg, "Actor", "StopCombatAlarm", n_stop_combat_alarm)
	register(reg, "Faction", "SendAssaultAlarm", n_faction_send_assault_alarm)
	register(reg, "Actor", "SetPlayerResistingArrest", n_set_player_resisting_arrest)
	register(reg, "Actor", "IsTrespassing", n_is_trespassing)
	register(reg, "ObjectReference", "SendStealAlarm", n_send_steal_alarm)
}

n_get_reaction :: proc(c: ^Call, args: []Value) -> Value {
	r, _ := worldstate.relation(c.ws, c.db, c.self, arg_form(c, args, 0))
	return r.modifier
}

n_set_reaction :: proc(c: ^Call, args: []Value) -> Value {
	set_reaction(c, c.self, arg_form(c, args, 0), arg_i32(args, 1, 0))
	return nil
}

n_mod_reaction :: proc(c: ^Call, args: []Value) -> Value {
	other := arg_form(c, args, 0)
	r, _ := worldstate.relation(c.ws, c.db, c.self, other)
	set_reaction(c, c.self, other, r.modifier + arg_i32(args, 1, 0))
	return nil
}

// SetEnemy(akOther, abSelfIsNeutralToOther = false, abOtherIsNeutralToSelf = false)
n_set_enemy :: proc(c: ^Call, args: []Value) -> Value {
	other := arg_form(c, args, 0)
	set_combat_reaction(c, c.self, other, .Neutral if arg_bool(args, 1, false) else .Enemy)
	set_combat_reaction(c, other, c.self, .Neutral if arg_bool(args, 2, false) else .Enemy)
	return nil
}

// SetAlly(akOther, abSelfIsFriendToOther = false, abOtherIsFriendToSelf = false)
n_set_ally :: proc(c: ^Call, args: []Value) -> Value {
	other := arg_form(c, args, 0)
	set_combat_reaction(c, c.self, other, .Friend if arg_bool(args, 1, false) else .Ally)
	set_combat_reaction(c, other, c.self, .Friend if arg_bool(args, 2, false) else .Ally)
	return nil
}

n_get_crime_gold :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.total(player_bounty(c, c.self))
}

n_get_crime_gold_violent :: proc(c: ^Call, args: []Value) -> Value {
	return player_bounty(c, c.self).violent
}

n_get_crime_gold_nonviolent :: proc(c: ^Call, args: []Value) -> Value {
	return player_bounty(c, c.self).nonviolent
}

n_set_crime_gold :: proc(c: ^Call, args: []Value) -> Value {
	b := player_bounty(c, c.self)
	b.nonviolent = arg_i32(args, 0, 0)
	worldstate.set_faction_bounty(c.ws, c.ws.player, c.self, b)
	return nil
}

n_set_crime_gold_violent :: proc(c: ^Call, args: []Value) -> Value {
	b := player_bounty(c, c.self)
	b.violent = arg_i32(args, 0, 0)
	worldstate.set_faction_bounty(c.ws, c.ws.player, c.self, b)
	return nil
}

// ModCrimeGold(aiAmount, abViolent = false)
n_mod_crime_gold :: proc(c: ^Call, args: []Value) -> Value {
	b := player_bounty(c, c.self)
	if arg_bool(args, 1, false) {b.violent += arg_i32(args, 0, 0)} else {b.nonviolent += arg_i32(args, 0, 0)}
	worldstate.set_faction_bounty(c.ws, c.ws.player, c.self, b)
	return nil
}

n_can_pay_crime_gold :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.inv_count(c.ws, c.db, c.ws.player, formid.GOLD) >= worldstate.total(player_bounty(c, c.self))
}

// PlayerPayCrimeGold(abRemoveStolenItems = true, abGoToJail = true)
n_player_pay_crime_gold :: proc(c: ^Call, args: []Value) -> Value {
	pay_crime_gold(c, c.self, seize_stolen = arg_bool(args, 0, true), to_jail = arg_bool(args, 1, true))
	return nil
}

// SendPlayerToJail(abRemoveInventory = true, abRealJail = true): the guard the player talks to
// takes it in.
n_send_player_to_jail :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.send_to_jail(c.ws, c.db, c.ws.player, c.self, c.ws.talking)
	return nil
}

n_serve_time :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.serve_time(c.ws, c.ws.player)
	return nil
}

n_set_player_enemy :: proc(c: ^Call, args: []Value) -> Value {
	set_player_enemy(c, c.self, arg_bool(args, 0, true))
	return nil
}

n_set_player_report_crime :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.set_reports_crime(c.ws, c.ws.player, arg_bool(args, 0, true))
	return nil
}

n_send_assault_alarm :: proc(c: ^Call, args: []Value) -> Value {
	assault_alarm(c, c.self)
	return nil
}

n_stop_combat_alarm :: proc(c: ^Call, args: []Value) -> Value {
	stop_combat_alarm(c, c.self)
	return nil
}

n_faction_send_assault_alarm :: proc(c: ^Call, args: []Value) -> Value {
	faction_assault_alarm(c, c.self)
	return nil
}

// SendStealAlarm(akThief)
n_send_steal_alarm :: proc(c: ^Call, args: []Value) -> Value {
	steal_alarm(c, c.self, arg_form(c, args, 0))
	return nil
}

n_set_player_resisting_arrest :: proc(c: ^Call, args: []Value) -> Value {
	resist_arrest(c, c.self)
	return nil
}

n_is_trespassing :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.is_trespassing(c.ws, c.db, c.self)
}
