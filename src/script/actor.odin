package script

// Rules over actors: Health and death, perks, faction rank, disintegration.

import "core:log"
import "../formats/esm"
import "../gamedb"
import "../worldstate"

// resolve_av is an actor value's canonical name. An unknown name warns once.
resolve_av :: proc(c: ^Call, name: string) -> (string, bool) {
	av, ok := worldstate.av_name(c.ws, name)
	if !ok && c.reg != nil {
		k := key_own("av", name, c.reg.allocator)
		if k in c.reg.warned {
			delete(string(k), c.reg.allocator)
		} else {
			c.reg.warned[k] = true
			log.warnf("script: unknown actor value %q", name)
		}
	}
	return av, ok
}

// av_percent is current / max, 1.0 when the max is 0 and always for CarryWeight.
av_percent :: proc(c: ^Call, actor: Form_ID, av: string) -> f32 {
	full := worldstate.av_max(c.ws, c.db, actor, av)
	if av == "CarryWeight" || full == 0 {return 1}
	return worldstate.av_current(c.ws, c.db, actor, av) / full
}

// damage_av damages an actor value; no one is the killer when Health runs out.
damage_av :: proc(c: ^Call, actor: Form_ID, av: string, amount: f32) {
	if av == "Health" {
		damage_health(c, actor, amount, 0)
	} else {
		worldstate.av_damage(c.ws, c.db, actor, av, amount)
	}
}

damage_health :: proc(c: ^Call, actor: Form_ID, amount: f32, attacker: Form_ID) {
	worldstate.av_damage(c.ws, c.db, actor, "Health", amount)
	check_death(c, actor, worldstate.cause(c.ws, attacker))
}

// (hole bleedout :tags (combat unclaimed) :sev gap) an essential actor at 0 Health stands on with no bleedout: fBleedoutDefault 0.15, fBleedoutMin 5, fBleedoutRate 15 and fBleedoutRecover 0.05 are unread, and AllowBleedoutDialogue has nothing to allow.
// check_death kills an actor at 0 Health, unless essential, protected (protected dies only to the
// player) or its kill is deferred. Every way Health drops ends here.
check_death :: proc(c: ^Call, actor: Form_ID, attacker: Form_ID) {
	if worldstate.is_dead(c.ws, c.db, actor) || worldstate.av_current(c.ws, c.db, actor, "Health") > 0 {return}
	if actor in c.ws.deferred_kills {return}
	if worldstate.actor_flag(c.ws, c.db, actor, esm.ACBS_ESSENTIAL) {return}
	if attacker != c.ws.player && worldstate.actor_flag(c.ws, c.db, actor, esm.ACBS_PROTECTED) {return}
	kill(c, actor, attacker)
}

// kill: the Dead flag, the death cry (a DETH bark), OnDying and OnDeath, cleared
// boss locations and the KILL story event. A dead actor does not die again.
// (hole kill-essential :tags combat :sev polish) Kill does not read IsEssential (worldstate.actor_flag); unsourced whether Skyrim refuses, or sends the actor to bleedout.
kill :: proc(c: ^Call, actor, killer: Form_ID) {
	if worldstate.is_dead(c.ws, c.db, actor) {return}
	crime := worldstate.report_crime(c.ws, c.db, killer, actor, .Murder, 0)
	append(&c.ws.deaths, worldstate.Death{actor, killer})
	c.ws.killers[actor] = killer
	worldstate.set_dead(c.ws, actor, worldstate.ref_cell(c.ws, c.db, actor), true)
	// The death cry replaces whatever the actor was about to say.
	#reverse for b, i in c.ws.barks {
		if b.speaker == actor {ordered_remove(&c.ws.barks, i)}
	}
	append(&c.ws.barks, worldstate.Bark{speaker = actor, subtype = worldstate.SUBTYPE_DEATH})
	worldstate.stop_doing(c.ws, c.db, actor)
	worldstate.mark_scene_dirty(c.ws, actor)
	boss_died(c, actor)
	worldstate.queue_story_event(c.ws, {
		type      = worldstate.STORY_KILL,
		ref1      = actor,
		ref2      = killer,
		location1 = worldstate.ref_location(c.ws, c.db, actor),
		value1    = i32(crime),
		value2    = worldstate.rel_rank(c.ws, c.db, actor, c.ws.player),
	})
}

// resurrect: a dead actor lives again at full Health and picks its package anew. Its inventory stays.
resurrect :: proc(c: ^Call, actor: Form_ID) {
	if !worldstate.is_dead(c.ws, c.db, actor) {return}
	worldstate.set_dead(c.ws, actor, worldstate.ref_cell(c.ws, c.db, actor), false)
	delete_key(&c.ws.killers, actor)
	worldstate.av_restore(c.ws, actor, "Health", max(f32))
	c.ws.ai.evaluate[actor] = true
	worldstate.mark_scene_dirty(c.ws, actor)
}

// end_deferred_kill lets `actor` die again, at once if its Health is gone.
end_deferred_kill :: proc(c: ^Call, actor: Form_ID) {
	delete_key(&c.ws.deferred_kills, actor)
	check_death(c, actor, 0)
}

// mod_faction_rank adjusts the rank, from 0 when the actor is not yet a member.
mod_faction_rank :: proc(c: ^Call, actor, faction: Form_ID, delta: i32) {
	rank, _ := worldstate.faction_rank(c.ws, c.db, actor, faction)
	worldstate.faction_set_rank(c.ws, actor, faction, rank + delta)
}

// add_perk: the perk's abilities start and its quest entries set their stages.
add_perk :: proc(c: ^Call, actor, perk: Form_ID) {
	worldstate.perk_add(c.ws, actor, perk)
	p, _ := gamedb.perk_of(c.db, perk)
	for e in p.entries {
		if e.kind == .Quest {set_stage(&Call{ws = c.ws, db = c.db, reg = c.reg}, e.form, u16(e.stage))}
	}
	sync_constant_effects(c, actor)
}

remove_perk :: proc(c: ^Call, actor, perk: Form_ID) {
	worldstate.perk_remove(c.ws, actor, perk)
	sync_constant_effects(c, actor)
}

// set_critical_stage: at DisintegrateEnd the body goes and its ash pile stays, the one
// attach_ash_pile set (DefaultAshPile1 by default).
set_critical_stage :: proc(c: ^Call, actor: Form_ID, stage: i32) {
	cr := c.ws.critical[actor]
	cr.stage = worldstate.Critical_Stage(clamp(stage, 0, i32(worldstate.Critical_Stage.Disintegrate_End)))
	c.ws.critical[actor] = cr
	if cr.stage != .Disintegrate_End {return}
	ash := cr.ash if cr.ash != 0 else gamedb.form_by_editor_id(c.db, "DefaultAshPile1") or_else 0
	if ash != 0 {worldstate.create_ref(c.ws, ash, worldstate.ref_cell(c.ws, c.db, actor), worldstate.ref_pos(c.ws, c.db, actor), worldstate.ref_rot(c.ws, c.db, actor), 1)}
	set_disabled(c, actor, true)
}

attach_ash_pile :: proc(c: ^Call, actor, ash: Form_ID) {
	cr := c.ws.critical[actor]
	cr.ash = ash
	c.ws.critical[actor] = cr
}

// leveled_base is the NPC_ a leveled actor rolled; any other actor answers its base.
leveled_base :: proc(c: ^Call, actor: Form_ID) -> Form_ID {
	if pick := worldstate.actor_pick(c.ws, c.db, actor); pick != 0 {return pick}
	return worldstate.ref_base(c.ws, c.db, actor)
}
