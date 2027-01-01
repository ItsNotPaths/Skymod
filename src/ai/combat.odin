package ai

// The host side of the combat seam (src/combat): each loaded actor's fight, and the mover goal
// that carries it out. A swing is queued for the app to land (worldstate.request_swing).


import "base:runtime"
import "core:math/linalg"
import "../combat"
import "../formats/esm"
import "../gamedb"
import "../plugin"
import "../worldhost"
import "../worldstate"

FLEE_STEP :: f32(512) // how far each flee leg runs

combat_state :: proc(w: ^World, actor: Form_ID) -> combat.State {
	a, ok := w.agents[actor]
	return a.combat.state if ok else .None
}

// set_present is the loaded actors this tick: whom combat and guards
// look at. Every persistent actor has an agent, so the agents are no candidate list.
set_present :: proc(w: ^World, loaded: map[Form_ID]bool) {
	clear(&w.present)
	for a in loaded {append(&w.present, a)}
}

Combat_Host :: struct {
	ctx:  runtime.Context,
	ws:   ^worldstate.World_State,
	db:   ^gamedb.DB,
	sets: [dynamic]combat.Fighter,
}

// tick_combat runs the combat seam for the loaded actors the AI drives, before their packages
// tick. A fight that ends restarts the actor's package.
tick_combat :: proc(w: ^World, ws: ^worldstate.World_State, db: ^gamedb.DB, t: ^combat.Table, actors: []plugin.Actor, dt: f32) {
	for ask in ws.ai.combat_asks {
		if ask.actor == ws.player {continue} // the player fights by hand
		a := agent_of(w, ws, db, ask.actor)
		if ask.target == 0 && a.combat.state != .None {interrupt(w, ask.actor)}
		a.combat = {state = .Combat, target = ask.target} if ask.target != 0 else {}
		track_fighter(w, ask.actor, a)
	}
	clear(&ws.ai.combat_asks)
	dropped := make([dynamic]Form_ID, context.temp_allocator)
	for id in w.active_fighters {
		if id not_in ws.ai.loaded {
			if a, ok := &w.agents[id]; ok {a.combat, a.spectating = {}, 0} // unloaded, it fights and watches no one
			append(&dropped, id)
		}
	}
	for id in dropped {delete_key(&w.active_fighters, id)}
	defer publish_fights(w, ws)
	fighters := make([dynamic]combat.Fighter, 0, len(actors), context.temp_allocator)
	for a in actors {
		if a.id == ws.player || a.dead {continue}
		by, _ := worldstate.take_struck(ws, a.id)
		append(&fighters, combat.Fighter{a.id, agent_of(w, ws, db, a.id).combat, by})
	}
	h := Combat_Host{context, ws, db, make([dynamic]combat.Fighter, context.temp_allocator)}
	wd := worldhost.Data{context, ws, db}
	view := worldhost.world(&wd)
	inp := combat.Input {
		host     = {&view, &h, combat_aggro, combat_set, combat_swing},
		table    = t,
		dt       = dt,
		actors   = plugin.span(actors),
		fighters = plugin.span(fighters[:]),
	}
	t.tick(&inp)
	for s in h.sets {
		a := agent_of(w, ws, db, s.actor)
		if a.combat.state != .None && s.fight.state == .None {interrupt(w, s.actor)}
		a.combat = s.fight
		track_fighter(w, s.actor, a)
	}
}

@(private)
track_fighter :: proc(w: ^World, id: Form_ID, a: ^Agent) {
	if a.combat.state != .None || a.spectating > 0 {
		w.active_fighters[id] = true
	} else {
		delete_key(&w.active_fighters, id)
	}
}

// publish_fights tells scripts and conditions who fights whom (worldstate.AI_Link.fighting).
@(private = "file")
publish_fights :: proc(w: ^World, ws: ^worldstate.World_State) {
	clear(&ws.ai.fighting)
	for id in w.active_fighters {
		if a, ok := &w.agents[id]; ok && a.combat.state == .Combat {ws.ai.fighting[id] = a.combat.target}
	}
}

// (hole spectator-reading :tags (ai combat) :sev polish) unsourced: who counts as watching a fight; here an actor out of combat that detects either side of one.
// watch_fights keeps an actor out of combat a spectator for fAISpectatorRememberThreatTimer after
// it last detected a fight it is not in.
@(private)
watch_fights :: proc(w: ^World, ws: ^worldstate.World_State, db: ^gamedb.DB, a: ^Agent, actor: Form_ID, dt: f32) {
	a.spectating = max(a.spectating - dt, 0)
	if a.combat.state != .None {return}
	for fighter, target in ws.ai.fighting {
		if fighter == actor || target == actor {continue}
		if worldstate.detected(ws, actor, fighter) || worldstate.detected(ws, actor, target) {
			a.spectating = gamedb.setting_float(db, "fAISpectatorRememberThreatTimer", 5)
			track_fighter(w, actor, a)
			return
		}
	}
	track_fighter(w, actor, a)
}

// combat_aggro is the actor's aggro radii, through its AI data template.
@(private = "file")
combat_aggro :: proc "c" (data: rawptr, actor: Form_ID) -> combat.Aggro {
	h := (^Combat_Host)(data)
	context = h.ctx
	base := worldstate.record_of(h.ws, actor)
	if r, ok := gamedb.ref_by_formid(h.db, base); ok {base = r.base}
	a := gamedb.template_part(h.db, base, esm.ACBS_TEMPLATE_AI_DATA, worldstate.actor_pick(h.ws, h.db, actor)).aggro
	return {a.on, a.warn, a.warn_attack, a.attack}
}

@(private = "file")
combat_set :: proc "c" (data: rawptr, actor: Form_ID, f: combat.Fight) {
	h := (^Combat_Host)(data)
	context = h.ctx
	append(&h.sets, combat.Fighter{actor = actor, fight = f})
}

@(private = "file")
combat_swing :: proc "c" (data: rawptr, actor: Form_ID, kind: combat.Attack_Kind) {
	h := (^Combat_Host)(data)
	context = h.ctx
	worldstate.request_swing(h.ws, actor, kind)
}

// combat_goal aims the mover for a combat state: at the target, away from it, or nowhere.
@(private)
combat_goal :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, a: ^Agent, feet: [3]f32) {
	target := worldstate.ref_pos(ws, db, a.combat.target)
	switch a.combat.state {
	case .None:
	case .Warn:
		a.mover.goal = {}
	case .Combat:
		a.mover.goal = {active = true, point = target, radius = gamedb.setting_float(db, "fCombatDistance", 141), gait = .Run}
	case .Flee:
		if a.mover.goal.active && !a.mover.arrived && !a.mover.stuck {return}
		away := linalg.normalize0(feet.xy - target.xy)
		a.mover.goal = {active = true, point = feet + {away.x, away.y, 0} * FLEE_STEP, radius = ARRIVED, gait = .Run}
	}
}
