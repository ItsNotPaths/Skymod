package script

// Actor store natives (mydocs/scripting-natives.md §B): actor values + faction/relationship ranks.
// `self` is the actor. Relationships aren't indexed yet, so an unset relationship reads 0.

import "core:log"
import "../actorstate"
import "../gamedb"
import "../worldstate"

register_actor :: proc(reg: ^Registry) {
	register(reg, "Actor", "StartDeferredKill", n_start_deferred_kill)
	register(reg, "Actor", "EndDeferredKill", n_end_deferred_kill)
	register(reg, "Actor", "SetCriticalStage", n_set_critical_stage)
	register(reg, "Actor", "AttachAshPile", n_attach_ash_pile)
	register(reg, "ObjectReference", "SetActorCause", n_set_actor_cause)
	// Actor values.
	register(reg, "Actor", "GetActorValue", n_get_av)
	register(reg, "Actor", "GetBaseActorValue", n_get_base_av)
	register(reg, "Actor", "GetActorValueMax", n_get_av_max)
	register(reg, "Actor", "GetActorValuePercentage", n_get_av_pct)
	register(reg, "Actor", "SetActorValue", n_set_av)
	register(reg, "Actor", "ModActorValue", n_mod_av)
	register(reg, "Actor", "ForceActorValue", n_force_av)
	register(reg, "Actor", "DamageActorValue", n_damage_av)
	register(reg, "Actor", "RestoreActorValue", n_restore_av)
	register(reg, "Actor", "SetActorValueCap", n_set_av_cap)

	// Perks. The store IS the whole truth — a perk is never baseline data, so presence in the
	// overlay set means having it. Also backs CTDA function 448 (src/conditions).
	register(reg, "Actor", "AddPerk", n_add_perk)
	register(reg, "Actor", "RemovePerk", n_remove_perk)
	register(reg, "Actor", "HasPerk", n_has_perk)

	// Faction membership + rank.
	register(reg, "Actor", "IsInFaction", n_is_in_faction)
	register(reg, "Actor", "SetFactionRank", n_set_faction_rank)
	register(reg, "Actor", "ModFactionRank", n_mod_faction_rank)
	register(reg, "Actor", "GetFactionRank", n_get_faction_rank)
	register(reg, "Actor", "RemoveFromFaction", n_remove_from_faction)
	register(reg, "Actor", "RemoveFromAllFactions", n_remove_from_all_factions)
	register(reg, "Actor", "GetCrimeFaction", n_get_crime_faction)
	register(reg, "Actor", "SetCrimeFaction", n_set_crime_faction)

	// Relationship rank.
	register(reg, "Actor", "GetRelationshipRank", n_get_rel_rank)
	register(reg, "Actor", "IsSneaking", n_is_sneaking)
	register(reg, "Actor", "StartSneaking", n_start_sneaking)
	register(reg, "Actor", "GetSitState", n_get_sit_state)
	register(reg, "Actor", "GetSleepState", n_get_sleep_state)
	register(reg, "Actor", "SetRelationshipRank", n_set_rel_rank)
	register(reg, "Actor", "SetAllowFlying", n_set_allow_flying)
	register(reg, "Actor", "SetAllowFlyingEx", n_set_allow_flying)
	register(reg, "Actor", "IsAllowedToFly", n_is_allowed_to_fly)
}

// ── actor values ─────────────────────────────────────────────────────────────
// An unknown name warns once; a read gives 0 and a write is dropped.

n_get_av :: proc(c: ^Call, args: []Value) -> Value {
	av, ok := av_arg(c, args)
	if !ok {return f32(0)}
	return worldstate.av_current(c.ws, c.db, c.self, av)
}

n_get_base_av :: proc(c: ^Call, args: []Value) -> Value {
	av, ok := av_arg(c, args)
	if !ok {return f32(0)}
	return worldstate.av_base(c.ws, c.db, c.self, av)
}

n_get_av_max :: proc(c: ^Call, args: []Value) -> Value {
	av, ok := av_arg(c, args)
	if !ok {return f32(0)}
	return worldstate.av_max(c.ws, c.db, c.self, av)
}

// GetActorValuePercentage
n_get_av_pct :: proc(c: ^Call, args: []Value) -> Value {
	av, ok := av_arg(c, args)
	if !ok {return f32(0)}
	return av_percent(c, c.self, av)
}

n_set_av :: proc(c: ^Call, args: []Value) -> Value {
	av, ok := av_arg(c, args)
	if !ok {return nil}
	worldstate.av_set_base(c.ws, c.self, av, arg_f32(args, 1, 0))
	return nil
}

n_mod_av :: proc(c: ^Call, args: []Value) -> Value {
	av, ok := av_arg(c, args)
	if !ok {return nil}
	worldstate.av_mod(c.ws, c.self, av, arg_f32(args, 1, 0))
	return nil
}

n_force_av :: proc(c: ^Call, args: []Value) -> Value {
	av, ok := av_arg(c, args)
	if !ok {return nil}
	worldstate.av_force(c.ws, c.db, c.self, av, arg_f32(args, 1, 0))
	return nil
}

n_damage_av :: proc(c: ^Call, args: []Value) -> Value {
	if av, ok := av_arg(c, args); ok {damage_av(c, c.self, av, arg_f32(args, 1, 0))}
	return nil
}

// SetActorValueCap(asValueName, afCap) is ours: the soft cap training stops at, a skill's or a pool's
// (whose capacity it is).
n_set_av_cap :: proc(c: ^Call, args: []Value) -> Value {
	av, ok := av_arg(c, args)
	if ok && !worldstate.av_set_cap(c.ws, c.self, av, arg_f32(args, 1, gamedb.SKILL_CAP)) {
		log.warnf("script: SetActorValueCap(%q): a static actor value has no cap", av)
	}
	return nil
}

n_restore_av :: proc(c: ^Call, args: []Value) -> Value {
	av, ok := av_arg(c, args)
	if !ok {return nil}
	worldstate.av_restore(c.ws, c.self, av, arg_f32(args, 1, 0))
	return nil
}

@(private)
av_arg :: proc(c: ^Call, args: []Value) -> (string, bool) {
	return resolve_av(c, arg_str(args, 0))
}

// ── faction membership + rank ──────────────────────────────────────────────────

n_is_in_faction :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.in_faction(c.ws, c.db, c.self, arg_form(c, args, 0))
}

// SetFactionRank(akFaction, aiRank) — also the "add to faction" verb (there is no AddToFaction native;
// setting a rank makes the actor a member).
n_set_faction_rank :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.faction_set_rank(c.ws, c.self, arg_form(c, args, 0), arg_i32(args, 1, 0))
	return nil
}

// ModFactionRank(akFaction, aiRankMod)
n_mod_faction_rank :: proc(c: ^Call, args: []Value) -> Value {
	mod_faction_rank(c, c.self, arg_form(c, args, 0), arg_i32(args, 1, 0))
	return nil
}

// GetFactionRank -> rank, or -1 if not in the faction.
n_get_faction_rank :: proc(c: ^Call, args: []Value) -> Value {
	if r, ok := worldstate.faction_rank(c.ws, c.db, c.self, arg_form(c, args, 0)); ok {
		return r
	}
	return i32(-1)
}

n_remove_from_faction :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.faction_remove(c.ws, c.self, arg_form(c, args, 0))
	return nil
}

n_remove_from_all_factions :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.faction_remove_all(c.ws, c.db, c.self)
	return nil
}

n_get_crime_faction :: proc(c: ^Call, args: []Value) -> Value {
	f := worldstate.crime_faction(c.ws, c.db, c.self)
	return f if f != 0 else nil
}

n_set_crime_faction :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.set_crime_faction(c.ws, c.self, arg_form(c, args, 0))
	return nil
}

// ── relationship rank ──────────────────────────────────────────────────────────

n_is_sneaking :: proc(c: ^Call, args: []Value) -> Value {
	return actorstate.current(&c.ws.states, c.self) == actorstate.SNEAK
}

n_get_sit_state :: proc(c: ^Call, args: []Value) -> Value {
	return actorstate.sit_state(&c.ws.states, c.self)
}

n_get_sleep_state :: proc(c: ^Call, args: []Value) -> Value {
	return actorstate.sleep_state(&c.ws.states, c.self)
}

n_start_sneaking :: proc(c: ^Call, args: []Value) -> Value {
	actorstate.request(&c.ws.states, c.self, actorstate.SNEAK)
	return nil
}

// SetAllowFlying(abAllowed = true); SetAllowFlyingEx's first argument is the same.
n_set_allow_flying :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.set_allow_flying(c.ws, c.self, arg_bool(args, 0, true))
	return nil
}

n_is_allowed_to_fly :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.allowed_to_fly(c.ws, c.self)
}

n_get_rel_rank :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.rel_rank(c.ws, c.db, c.self, arg_form(c, args, 0))
}

n_set_rel_rank :: proc(c: ^Call, args: []Value) -> Value {
	worldstate.rel_set(c.ws, c.db, c.self, arg_form(c, args, 0), arg_i32(args, 1, 0))
	return nil
}

// ── perks ───────────────────────────────────────────────────────────────────

n_add_perk :: proc(c: ^Call, args: []Value) -> Value {
	add_perk(c, c.self, arg_form(c, args, 0))
	return nil
}

n_remove_perk :: proc(c: ^Call, args: []Value) -> Value {
	remove_perk(c, c.self, arg_form(c, args, 0))
	return nil
}

n_has_perk :: proc(c: ^Call, args: []Value) -> Value {
	return worldstate.perk_has(c.ws, c.db, c.self, arg_form(c, args, 0))
}

// StartDeferredKill: the actor does not die at 0 Health until EndDeferredKill, which kills it then
// if its Health is still gone (a script's own death sequence).
n_start_deferred_kill :: proc(c: ^Call, args: []Value) -> Value {
	c.ws.deferred_kills[c.self] = true
	return nil
}

n_end_deferred_kill :: proc(c: ^Call, args: []Value) -> Value {
	end_deferred_kill(c, c.self)
	return nil
}

// SetCriticalStage(aiStage)
n_set_critical_stage :: proc(c: ^Call, args: []Value) -> Value {
	set_critical_stage(c, c.self, arg_i32(args, 0, 0))
	return nil
}

// AttachAshPile(akAshPileBase = None): the ash pile the actor leaves at DisintegrateEnd.
n_attach_ash_pile :: proc(c: ^Call, args: []Value) -> Value {
	attach_ash_pile(c, c.self, arg_form(c, args, 0))
	return nil
}

// SetActorCause(akActor): hits and kills by this ref (a trap) count as that actor's.
n_set_actor_cause :: proc(c: ^Call, args: []Value) -> Value {
	if a := arg_form(c, args, 0); a != 0 {c.ws.causes[c.self] = a} else {delete_key(&c.ws.causes, c.self)}
	return nil
}
