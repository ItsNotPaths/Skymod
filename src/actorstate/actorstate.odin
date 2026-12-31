package actorstate

// What each actor does with its body: standing, sitting, a swing, drinking a potion, a mod's dodge
// roll. AI, scripts, conditions and the player's controller ask for states by name and read them;
// the host drains `changes` for what follows a change (an outfit now, animation and events later).
// Only plain data crosses, so the model's owner can rebuild everything behind these procs. Not a
// plugin seam (ws.md Workstream H): mods add states through define_state.

import "core:strings"
import "../formid"

Form_ID :: formid.Form_ID

State_ID :: distinct u32 // fixed for the session; saves and mods use the name

// The engine's own states, in ENGINE_STATES order. STAND is a layer with nothing on it.
STAND :: State_ID(0)
SIT :: State_ID(1)
SLEEP :: State_ID(2)
IDLE_MARKER :: State_ID(3) // held at an idle marker
SNEAK :: State_ID(4)
SIT_DOWN :: State_ID(5)
STAND_UP :: State_ID(6)
LIE_DOWN :: State_ID(7)
WAKE_UP :: State_ID(8)

// The steps of GetSitState and GetSleepState; 0 is neither.
GETTING_IN :: 2
SEATED :: 3 // in the furniture
GETTING_OUT :: 4

// Layer is a part of the body's work. An actor holds one state on each.
Layer :: enum u8 {
	Posture,
	Action,
	Overlay,
}

// State_Def is what a state does. The zero value is a plain posture that limits nothing.
// `next`, `enter_via` and `exit_via` must be on the state's own layer.
State_Def :: struct {
	name:            string,
	layer:           Layer,
	speed_mult:      f32, // 0 = 1; blocks_movement stops the actor
	blocks_movement: bool,
	blocks_actions:  bool, // the same as .Action in blocks_layers
	blocks_layers:   bit_set[Layer], // other layers it empties and keeps empty
	can_interrupt:   Maybe(bool), // nil = true; false = only its end, leave or reset stops it
	duration:        f32, // seconds; 0 = until left or replaced
	next:            State_ID, // entered when duration ends
	enter_via:       State_ID, // timed state played on the way in
	exit_via:        State_ID, // timed state played on the way out
	sit_step:        i32,
	sleep_step:      i32,
	behavior_id:     string, // Lua behavior module the host runs, "state/dodge_roll"
}

// Sit and Sleep are entered at once until define_state gives them their enter_via and exit_via.
// The durations are a guess: no clip sets them yet.
@(private = "file", rodata)
ENGINE_STATES := [?]State_Def {
	{name = "Stand"},
	{name = "Sit", blocks_movement = true, sit_step = SEATED},
	{name = "Sleep", blocks_movement = true, blocks_layers = {.Action, .Overlay}, sleep_step = SEATED},
	{name = "IdleMarker"},
	{name = "Sneak", layer = .Overlay, speed_mult = 0.6},
	{name = "SitDown", blocks_movement = true, duration = 0.3, next = SIT, sit_step = GETTING_IN},
	{name = "StandUp", blocks_movement = true, duration = 0.3, sit_step = GETTING_OUT},
	{name = "LieDown", blocks_movement = true, blocks_layers = {.Action, .Overlay}, duration = 0.5, next = SLEEP, sleep_step = GETTING_IN},
	{name = "WakeUp", blocks_movement = true, blocks_layers = {.Action, .Overlay}, can_interrupt = false, duration = 0.5, sleep_step = GETTING_OUT},
}

// Change is an actor leaving one state for another on one layer.
Change :: struct {
	actor:    Form_ID,
	from, to: State_ID,
}

// Saved is one state an actor is in, in a save.
Saved :: struct {
	actor: Form_ID,
	state: string,
}

// Slot is what an actor does on one layer.
Slot :: struct {
	id:      State_ID,
	pending: Maybe(State_ID), // where a transition state leads, instead of its `next`
	elapsed: f32,
}

// THROWAWAY DRAFT: the layers, properties and timed transitions below are a provisional sketch,
// not a final design. Nothing outside this package calls tick or define_state yet; replace the
// whole model freely when animation and actor states are designed together.
//
// (hole actor-states :tags (animation ai unclaimed) :sev blocker) throwaway provisional draft: layers, properties and timed transitions are sketched here, not finalized, and nothing wires tick or animation clips yet. Replace freely when designing actor states and animation together (not a native plugin seam; mods add states through records and Lua behaviors).
// (hole paralysis-read :tags (animation ai unclaimed) :sev gap :needs (actor-states)) the Paralysis AV is written by its effects and read by nothing: a paralyzed actor moves and acts.
Model :: struct {
	ids:     map[string]State_ID,
	defs:    [dynamic]State_Def, // by State_ID; owns its strings
	states:  map[Form_ID][Layer]Slot, // an actor not here stands
	changes: [dynamic]Change, // since the host last drained them
}

init :: proc(m: ^Model) {
	for def in ENGINE_STATES {define_state(m, def)}
}

// state_id is the ID of a state name, made on first use.
state_id :: proc(m: ^Model, name: string) -> State_ID {
	if id, ok := m.ids[name]; ok {return id}
	id := State_ID(len(m.defs))
	owned := strings.clone(name)
	append(&m.defs, State_Def{name = owned})
	m.ids[owned] = id
	return id
}

state_name :: proc(m: ^Model, id: State_ID) -> string {
	return get(m, id).name
}

// define_state sets what the state of that name does. Do it before an actor enters the state.
// Stand has no properties to set.
define_state :: proc(m: ^Model, def: State_Def) -> State_ID {
	id := state_id(m, def.name)
	if id == STAND {return id}
	old := m.defs[id]
	def := def
	def.name = old.name
	def.behavior_id = strings.clone(def.behavior_id)
	m.defs[id] = def
	delete(old.behavior_id)
	return id
}

state_def :: proc(m: ^Model, id: State_ID) -> (def: State_Def, ok: bool) {
	if int(id) >= len(m.defs) {return}
	return m.defs[id], true
}

// current is the one state to show for an actor: its posture, else its overlay, else its action.
current :: proc(m: ^Model, actor: Form_ID) -> State_ID {
	layers := m.states[actor]
	for layer in ([?]Layer{.Posture, .Overlay, .Action}) {
		if layers[layer].id != STAND {return layers[layer].id}
	}
	return STAND
}

layer_state :: proc(m: ^Model, actor: Form_ID, layer: Layer) -> State_ID {
	layers := m.states[actor]
	return layers[layer].id
}

// active is whether the actor is in a state on any layer. It stands when it has no posture.
active :: proc(m: ^Model, actor: Form_ID, id: State_ID) -> bool {
	if id == STAND {return layer_state(m, actor, .Posture) == STAND}
	layers := m.states[actor]
	for slot in layers {
		if slot.id == id {return true}
	}
	return false
}

// request asks for the actor to enter a state. False = refused, and nothing changed.
request :: proc(m: ^Model, actor: Form_ID, id: State_ID) -> bool {
	def := state_def(m, id) or_return
	layers := m.states[actor]
	slot := layers[def.layer]
	if slot.id == id || slot.pending == id {return true}
	if slot.id != STAND && slot.id == def.enter_via {
		redirect(m, actor, def.layer, id)
		return true
	}
	if !interruptible(m, slot.id) {return false}
	for other, layer in layers {
		if layer == def.layer {continue}
		if def.layer in blocked_layers(m, other.id) {return false}
		if layer in blocked_layers(m, id) && !interruptible(m, other.id) {return false}
	}
	head_for(m, actor, def.layer, id)
	return true
}

// leave ends a state the actor is in, or is on its way to.
leave :: proc(m: ^Model, actor: Form_ID, id: State_ID) {
	if id == STAND {return}
	layers := m.states[actor]
	for slot, layer in layers {
		if slot.id == id {
			head_for(m, actor, layer, STAND)
		} else if slot.pending == id {
			redirect(m, actor, layer, STAND)
		}
	}
}

// reset stands the actor up whatever it was doing (death, a disable).
reset :: proc(m: ^Model, actor: Form_ID) {
	for layer in Layer {enter(m, actor, layer, STAND)}
}

// tick runs the timed states. Each moves on by one state at most.
tick :: proc(m: ^Model, dt: f32) {
	Ended :: struct {
		actor: Form_ID,
		layer: Layer,
	}
	ended := make([dynamic]Ended, context.temp_allocator)
	for actor, &layers in m.states {
		for &slot, layer in layers {
			slot.elapsed += dt
			if over(m, slot) {append(&ended, Ended{actor, layer})}
		}
	}
	for e in ended {
		layers := m.states[e.actor]
		slot := layers[e.layer]
		if !over(m, slot) {continue} // a state entered above emptied this layer
		arrive(m, e.actor, e.layer, slot.pending.? or_else get(m, slot.id).next)
	}
}

// drain moves the changes since the last drain into `into` (cleared first).
drain :: proc(m: ^Model, into: ^[dynamic]Change) {
	clear(into)
	append(into, ..m.changes[:])
	clear(&m.changes)
}

// effective_speed_mult is what the actor's states together make of its speed.
effective_speed_mult :: proc(m: ^Model, actor: Form_ID) -> f32 {
	mult := f32(1)
	layers := m.states[actor]
	for slot in layers {
		def := get(m, slot.id)
		if def.blocks_movement {return 0}
		if def.speed_mult != 0 {mult *= def.speed_mult}
	}
	return mult
}

can_move :: proc(m: ^Model, actor: Form_ID) -> bool {
	return effective_speed_mult(m, actor) > 0
}

can_act :: proc(m: ^Model, actor: Form_ID) -> bool {
	layers := m.states[actor]
	for slot in layers {
		if .Action in blocked_layers(m, slot.id) {return false}
	}
	return true
}

// sit_state is GetSitState and GetSitting; sleep_state is GetSleepState and GetSleeping.
sit_state :: proc(m: ^Model, actor: Form_ID) -> i32 {
	return get(m, layer_state(m, actor, .Posture)).sit_step
}

sleep_state :: proc(m: ^Model, actor: Form_ID) -> i32 {
	return get(m, layer_state(m, actor, .Posture)).sleep_step
}

// saved is every state every actor is in, for a save. Temp-allocated.
// Time run and a pending state are not saved: a restored transition starts again and ends in `next`.
saved :: proc(m: ^Model) -> []Saved {
	out := make([dynamic]Saved, 0, len(m.states), context.temp_allocator)
	for actor, layers in m.states {
		for slot in layers {
			if slot.id != STAND {append(&out, Saved{actor, state_name(m, slot.id)})}
		}
	}
	return out[:]
}

// restore puts back a saved state; no change is recorded, since what follows it was saved too.
restore :: proc(m: ^Model, s: Saved) {
	id := state_id(m, s.state)
	if id != STAND {put(m, s.actor, get(m, id).layer, {id = id})}
}

destroy :: proc(m: ^Model) {
	for def in m.defs {
		delete(def.name)
		delete(def.behavior_id)
	}
	delete(m.defs)
	delete(m.ids)
	delete(m.states)
	delete(m.changes)
}

@(private = "file")
get :: proc(m: ^Model, id: State_ID) -> State_Def {
	def, _ := state_def(m, id)
	return def
}

@(private = "file")
interruptible :: proc(m: ^Model, id: State_ID) -> bool {
	return get(m, id).can_interrupt.? or_else true
}

@(private = "file")
blocked_layers :: proc(m: ^Model, id: State_ID) -> bit_set[Layer] {
	def := get(m, id)
	return def.blocks_layers + {.Action} if def.blocks_actions else def.blocks_layers
}

@(private = "file")
over :: proc(m: ^Model, slot: Slot) -> bool {
	duration := get(m, slot.id).duration
	return duration > 0 && slot.elapsed >= duration
}

// head_for leaves the layer's state for `target`, through its exit state if it has one.
@(private = "file")
head_for :: proc(m: ^Model, actor: Form_ID, layer: Layer, target: State_ID) {
	via := get(m, layer_state(m, actor, layer)).exit_via
	if via != STAND && via != target {
		enter(m, actor, layer, via, target)
	} else {
		arrive(m, actor, layer, target)
	}
}

// arrive enters `target`, through its enter state unless the actor comes from there.
@(private = "file")
arrive :: proc(m: ^Model, actor: Form_ID, layer: Layer, target: State_ID) {
	via := get(m, target).enter_via
	if via != STAND && via != layer_state(m, actor, layer) {
		enter(m, actor, layer, via, target)
	} else {
		enter(m, actor, layer, target)
	}
}

// redirect changes where a running transition leads.
@(private = "file")
redirect :: proc(m: ^Model, actor: Form_ID, layer: Layer, target: State_ID) {
	layers := m.states[actor]
	layers[layer].pending = target
	m.states[actor] = layers
}

// enter puts a state on a layer, empties the layers it blocks and records the changes.
@(private = "file")
enter :: proc(m: ^Model, actor: Form_ID, layer: Layer, id: State_ID, pending: Maybe(State_ID) = nil) {
	for blocked in blocked_layers(m, id) - {layer} {enter(m, actor, blocked, STAND)}
	was := layer_state(m, actor, layer)
	if was == STAND && id == STAND {return}
	put(m, actor, layer, {id = id, pending = pending})
	if was != id {append(&m.changes, Change{actor, was, id})}
}

@(private = "file")
put :: proc(m: ^Model, actor: Form_ID, layer: Layer, slot: Slot) {
	layers := m.states[actor]
	layers[layer] = slot
	m.states[actor] = layers
	for l in layers {
		if l.id != STAND {return}
	}
	delete_key(&m.states, actor)
}
