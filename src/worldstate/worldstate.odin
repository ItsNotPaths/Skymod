package worldstate

// World-state overlay, Save_State (ROADMAP Phase 3c — the keystone; design in mydocs/saves.md §4.1). The
// MUTABLE, authoritative in-RAM world-delta layer that sits BETWEEN the immutable `gamedb`
// baseline and the transient `world.Scene`. `gamedb` says where the ESM placed every ref; the
// overlay stores only DIVERGENCE from that baseline (sparse — a fresh game has zero deltas and a
// full world). The streamer builds each cell as "baseline ⊕ overlay": `world.apply_overlay`
// patches instances from here on load, `world.capture_settles` writes deltas back when physics
// settles a moved object. Save/load (Phase 3d) is just (de)serialising this struct.
//
// As of Phase 4b the overlay carries every §4.1 category: the per-ref deltas (moved/scaled/
// disabled/open/locked/dead/deleted), created refs, and the coarse stores (globals, quests,
// inventories, actor values, factions, relationships, player). Inventory divergence lives in
// its own `inventories` store rather than a Ref_Field — see Save_State below.
//
// Files: refs (per-ref deltas, created refs), quests, actors (inventory, AVs, factions,
// relationships, perks), scripts (script-runtime state), save ((de)serialises Save_State),
// content_db (what mods define: the *_defs files, formulas, leveling, tags).

import "core:fmt"
import "../actorstate"
import "../formid"
import "../gamedb"

// Form_ID is the global form handle (= gamedb.Form_ID): (slot<<32)|local.
Form_ID :: formid.Form_ID

// World_State joins the three stores. `content` is not `using`, so each read of a definition says so.
World_State :: struct {
	content:    Content_DB,  // what the mods define (content_db.odin)
	using save: Save_State,  // what diverges from a fresh game
	using sim:  Sim_Session, // queues and caches of live play
}

// Save_State is what a .skysave holds (§4.1), and the indexes rebuilt from it: a sparse
// FormID→delta map + per-cell index (patches to EXISTING ESM refs), the created-ref space, the
// coarse stores and the player. A new game is all zero; a load replaces it whole.
// Each field is a section of the file, under its name (save.odin); a new one is saved with no more code.
// Tags: `save:"-"` keeps a field out. `save:"zero_missing"` makes a form 0 when its mod or record is gone;
// without it, the entry that holds the form drops. Renaming a field drops it from old saves.
Save_State :: struct {
	player:          Form_ID `save:"zero_missing"`, // the actor the player controls: what formid.PLAYER (0x14) means
	ref_deltas:      map[Form_ID]Ref_Delta,       // FormID -> delta (the ChangeForm-equivalent table)
	by_cell:         map[Form_ID][dynamic]Form_ID `save:"-"`, // CellFormID -> FormIDs with deltas (patch index)
	created:         map[Form_ID]Created_Ref,      // FormID (0xFF space) -> runtime-spawned ref
	created_by_cell: map[Form_ID][dynamic]Form_ID `save:"-"`, // CellFormID -> created FormIDs to spawn (stream index)
	next_created:    Form_ID,                      // next FormID to hand out (>= formid.CREATED_FORM_BASE)
	globals:         map[Form_ID]f32,              // GLOB FormID -> value (script globals; NOT quest stages)
	quests:          map[Form_ID]Quest_State,      // QUST FormID -> its runtime state (stages/objectives/run-state)
	inventories:     Deltas,                       // owner FormID -> (item FormID -> count delta from baseline)
	spells:          Deltas,                       // actor -> (spell or shout -> GIVEN / REMOVED against its records' list)
	rolled:          map[Form_ID][dynamic]gamedb.Content_Entry, // owner -> its starting contents with leveled entries rolled
	zone_levels:     map[Form_ID]i32,              // ECZN -> the level it took on the first ask
	actor_picks:     map[Form_ID]Form_ID,          // leveled actor ref -> the NPC_ its LVLN rolled (0 = none)
	outfits:         map[Form_ID]Form_ID,          // actor or NPC_ -> the OTFT a script set (SetOutfit), over its records'
	sleep_outfits:   map[Form_ID]Form_ID,          // actor or NPC_ -> the sleep OTFT a script set
	units:           map[Form_ID]Unit,             // item unit -> its data (items.odin)
	units_of:        map[Form_ID][dynamic]Form_ID `save:"-"`, // holder -> the units it has (not saved; rebuilt)
	equipment:       map[Form_ID]Equipment,        // actor -> what it wears and holds; absent = not read yet
	zone_ranges:     map[Form_ID][2]i32,           // ECZN -> the min and max level a script set
	levels:          map[Form_ID]Level_State,      // actor -> its leveling: level, XP, perk points
	level_listeners: map[Form_ID]bool,             // forms registered for OnLevelUp
	zone_listeners:  map[Form_ID]bool,             // forms registered for OnZoneLevelSet
	actor_values:    map[Form_ID]map[string]Actor_Value, // actor -> AV name (owned) -> its parts
	pending_avs:     [dynamic]Pending_AV `save:"-"`, // loaded values of names no mod has created yet (not saved)
	factions:        map[Form_ID]map[Form_ID]i32,  // actor FormID -> (faction FormID -> rank); presence = membership
	relationships:   map[Form_ID]map[Form_ID]i32,  // actor FormID -> (other actor FormID -> relationship rank)
	perks:           Deltas,                       // actor -> (perk -> GIVEN / REMOVED against its records' PRKR)
	updates:         map[Form_ID]Update_Timers,    // form -> its OnUpdate registrations (the scheduler's timers)
	game_updates:    map[Form_ID]Update_Timers,    // form -> its OnUpdateGameTime registrations, in game hours
	item_filters:    map[Form_ID][dynamic]Form_ID, // container -> AddInventoryEventFilter forms; absent = every item passes
	aliases:         map[Form_ID]Form_ID,          // alias handle -> the form filling it; absent = empty
	alias_holders:   map[Form_ID][dynamic]Form_ID `save:"-"`, // form -> the aliases it fills (the reverse of aliases; not saved)
	script_state:    map[Form_ID][dynamic]Script_Var, // form -> its scripts' changed members; presence = their OnInit ran
	list_adds:       map[Form_ID][dynamic]Form_ID, // FLST -> forms FormList.AddForm put after its authored members
	keyword_data:    map[Keyword_Key]f32,          // Location.SetKeywordData values; absent reads 0
	pending_moves:   map[Form_ID]Pending_Move,     // MoveToWhenUnloaded: ref -> the move that waits for both locations to unload
	anim_regs:       map[Form_ID][dynamic]Anim_Reg, // sender -> RegisterForAnimationEvent registrations on it
	los_regs:        [dynamic]Los_Reg,             // RegisterForLOS and the single gain/lost registrations
	projectiles:     [dynamic]Flight,              // projectiles that can still hit (projectiles.odin)
	zones:           map[Form_ID]Zone,             // zone ref -> a volume made at runtime (zones.odin)
	effects:         map[Form_ID]Active_Effect,    // effect handle -> a scripted magic effect on a target
	effect_states:   map[Form_ID][dynamic]FX_Field, // effect handle -> its behaviors' fx.state, as last saved
	next_effect:     u32,                          // the last effect handle's counter
	visuals:         map[u32]Visual,               // visual handle -> an effect the graphics seam draws (visuals.odin)
	effects_on:      map[Form_ID][dynamic]Form_ID `save:"-"`, // target -> its effect handles (the reverse of effects; not saved)
	clock:           Game_Clock,               // game time (clock.odin)
	difficulty:      Difficulty,               // the game difficulty, saved with the game
	weather:         Weather_State,            // the weather in force (weather.odin)
	cells:           map[Form_ID]Cell_State,       // cell -> its reset clock (reset.odin); absent = no reset pending
	cleared:         Form_Set,                     // locations cleared (Location.SetCleared)
	books_read:      Form_Set,                     // skill books the player has read (each teaches once)
	words:           Deltas,                       // actor -> word of power -> WORD_TAUGHT | WORD_UNLOCKED
	beast_form:      bool,                         // Game.SetBeastForm: the player is a werewolf or vampire lord now
	camera:          Camera,                       // the player's point of view (camera.odin)
	vampires:        Form_Set,                     // SendVampirismStateChanged(true)
	werewolves:      Form_Set,                     // SendLycanthropyStateChanged(true)
	restocks:        map[Form_ID]f64,              // vendor chest -> the game hour it last restocked
	quest_events:    map[Form_ID]Story_Event,      // running quest -> the story event that started it
	story_starts:    map[Form_ID]f64,              // quest -> the game hour the story manager last started it
	story_ran:       map[[2]Form_ID]bool,          // {quest node, quest} started this round (do all before repeating)
	alias_rounds:    map[[2]Form_ID]bool,          // {alias handle, ref or location} a searching fill took this round
	infos_said:      map[Speaker_Info]f64,         // {speaker, info} -> the game hour it was last said (dialogue.odin)
	random_said:     map[Speaker_Info]bool,        // Random infos said this round of their topic
	exclusive:       map[Form_ID]Form_ID,          // speaker -> the Exclusive branch it is in
	talked_to_pc:    Form_Set,                     // actors that have spoken to the player
	teammates:       Form_Set,                     // Actor.SetPlayerTeammate: followers
	no_pc_dialogue:  Form_Set,                     // Actor.AllowPCDialogue(false): will not talk to the player
	states:          actorstate.Model,             // what each actor does with its body
	plugin_blobs:    map[string][]u8,              // native plugins' saved data by plugin ID, orphans too
	grounded:        Form_Set,                     // Actor.SetAllowFlying(false): may not fly
	destruction:     map[Form_ID]f32,              // destructible ref -> the damage it has taken (destruction.odin)
	deferred_kills:  Form_Set,                     // StartDeferredKill: it does not die at 0 Health until EndDeferredKill
	causes:          map[Form_ID]Form_ID,          // SetActorCause: ref -> the actor its hits count as
	commanded:       map[Form_ID]Commanded,        // summoned or raised actor -> its commander (commanded.odin)
	dont_move:       Form_Set,                     // Actor.SetDontMove: stands (ai_link.odin)
	restrained:      Form_Set,                     // Actor.SetRestrained: stands
	actor_flags:     map[Form_ID]Flag_Override,    // actor or NPC_ -> ACBS bits a script set: ghost, essential, protected, invulnerable
	owners:          map[Form_ID]Form_ID,          // ref or cell -> the owner a script set; 0 = none (ownership.odin)
	crime_factions:  map[Form_ID]Form_ID,          // actor -> the crime faction a script set; 0 = none (crime.odin)
	faction_relations: map[[2]Form_ID]gamedb.Faction_Relation, // {faction, other} -> a script's relation (factions.odin)
	script_factions: map[Form_ID]Script_Faction,  // the factions scripts made (factions.odin)
	crime_victims:   map[[2]Form_ID]bool,          // {victim, offender}: a crime it has not paid for (IsActorAVictim; crime.odin)
	friend_hits:     map[[2]Form_ID]i32,           // {victim, attacker}: hits a friend let go (friend_hit)
	days_jailed:     map[Form_ID]i32,              // actor -> days it has served in all (GetDaysInJail; crime.odin)
	wanted:          map[[2]Form_ID]Wanted,        // {offender, crime faction} -> the faction-wide bounty (crime.odin)
	known_bounties:  map[[2]Form_ID]Known_Bounty,  // {knower, offender} -> a bounty only the knower holds (crime.odin)
	victim_waits:    [dynamic]Victim_Wait,         // victims about to turn witness (crime.odin)
	jailed:          map[Form_ID]Jailed,           // actors serving a sentence (crime.odin)
	unreported:      Form_Set,                     // offenders whose crimes nobody reports (SetPlayerReportCrime)
	killers:         map[Form_ID]Form_ID,          // dead actor -> Actor.Kill's akKiller
	display_names:   map[Form_ID]string,           // ref -> the name an alias gave it (owned)
	courier_waits:   [dynamic]Courier_Remove,      // Courier.RemoveRef calls waiting for the courier to stop talking
	missing_mods:    [dynamic]Missing_Mod `save:"-"`, // the mods the loaded save used and this install lacks (not saved)
	scenes:          map[Form_ID]Scene_Run,        // scenes playing or waiting for their actors (scenes.odin)
	packages_done:   map[[2]Form_ID]f64,           // {actor, OncePerDay package} -> the game hour it finished (ai_link.odin)
	awareness:       map[[2]Form_ID]Awareness,     // {viewer, target} -> what the viewer knows of it (awareness.odin)
	persuaded:       map[Form_ID]Persuasion_State, // actor -> bribed/intimidated state + expiry day (persuasion.odin)
	known_enchantments:       Form_Set,            // base ENCH forms learned by disenchanting (crafting_state.odin)
	known_ingredient_effects: map[Form_ID]u8,      // INGR -> 4-bit mask of known effects (crafting_state.odin)
	crafted_potions:          map[Form_ID]Crafted_Potion,      // dynamic ALCH forms brewed by player
	crafted_enchantments:     map[Form_ID]Crafted_Enchantment, // dynamic ENCH forms crafted by player
}

// Sim_Session is live play: queues the tick drains, caches and the attached cells. Never saved.
Sim_Session :: struct {
	next_visual:     u32, // the last visual handle; a load does not reset it, so a handle is never reused
	// Deferred scene-apply queue (mydocs/script-runtime-decisions.md §3): writers that DON'T touch the
	// live scene themselves (script natives) append the form they changed here; the app drains it at
	// one fixed frame point and re-applies each to the resident scene. The world's own *_ref verbs
	// apply live at call time and DON'T enqueue. Ordered; a form may repeat (drain is idempotent).
	scene_dirty:     [dynamic]Form_ID,
	// Activations a script requested (ObjectReference.Activate). The app runs them at the next tick,
	// through the same path as the player's Activate key, and clears the list.
	activations:     [dynamic]Activation,
	fires:           [dynamic]Fire, // Weapon.Fire calls for the app to launch
	swings:          [dynamic]Swing, // weapon swings for the app to land
	launches:        [dynamic]Spell_Launch, // spells cast at a target, for the app to give bodies
	critical:        map[Form_ID]Critical, // SetCriticalStage and AttachAshPile (not saved: a death in progress)
	destruction_changes: [dynamic]Destruction_Change, // stages refs entered since the last tick, for their event
	// Items scripts moved since the last tick; the tick sends their inventory events.
	item_moves:      [dynamic]Item_Move,
	// Refs created and deleted since the VM last looked. It gives the new ones their scripts
	// (OnInit inside the native that made them) and drops the scripts of the gone ones.
	new_refs:        [dynamic]Form_ID,
	gone_refs:       [dynamic]Form_ID,
	// Refs whose attached cell may have changed since the last tick: moved, or taken by an alias.
	refiles:         [dynamic]Refile,
	// Refs a reset put back to baseline: the VM restarts their scripts and sends OnReset.
	// Quests likewise: the VM restarts their and their aliases' scripts, OnInit included.
	reset_quests:    [dynamic]Form_ID,
	reset_refs:      [dynamic]Form_ID,
	// Cells a reset changed: the app rebuilds their resident chunks from baseline and overlay.
	rebuild_cells:   [dynamic]Form_ID,
	// Effects started and ended since the VM last looked: it sends OnEffectStart / OnEffectFinish.
	new_effects:     [dynamic]Form_ID,
	ended_effects:   [dynamic]Form_ID,
	zone_level_sets: [dynamic]Form_ID, // zones that took their level since the VM last looked: OnZoneLevelSet
	equip_changes:   [dynamic]Equip_Change, // items on or off since the VM last looked: OnObject(Un)Equipped
	level_ups:       [dynamic]Level_Up,     // level-ups since the VM last looked: OnLevelUp
	deaths:          [dynamic]Death,        // deaths since the VM last looked: OnDying, OnDeath
	hits:            [dynamic]Hit,          // hits since the VM last looked: OnHit
	casts:           [dynamic]Spell_Cast,   // casts since the VM last looked: OnSpellCast
	struck:          map[Form_ID]Form_ID,   // victim -> who last hit it, until its combat looks (projectiles.odin); not saved
	pushes:          map[Form_ID][2]f32,    // actor -> the push velocity it still carries (push.odin); not saved
	alarmed:         map[Form_ID]Form_ID,   // actor -> whom it fights or confronts, as the AI set it (GetAlarmed); not saved
	trespass_warnings: map[[2]Form_ID]Trespass_Warning, // {warner, trespasser} -> its warnings so far (crime.odin); not saved
	arresting:       map[Form_ID]Form_ID,   // guard -> the actor it arrests, as the AI set it (GetArrestingActor); not saved
	warn_tick:       u64,                   // counts crime ticks, to end warnings nobody runs (crime.odin)
	story_events:    [dynamic]Story_Event,  // engine events since the VM last looked: the story manager
	story_quests:    [dynamic]Form_ID,      // quests an event started since the VM last looked: their OnStory handler
	quest_steps:     [dynamic]Quest_Step,   // stages set and quests stopped since the VM last looked: their fragments run
	info_runs:       [dynamic]Info_Run,     // topic info fragments the dialogue asked for since the last tick
	talking:         Form_ID,               // the actor in dialogue with the player; 0 when none
	force_greet:     Force_Greet,           // an NPC asking to talk to the player; 0 speaker when none
	barks:           [dynamic]Bark,         // lines said outside conversations and scenes
	notes:           [dynamic]Note,         // notifications, oldest first (hud.odin); not saved
	foe:             Foe,                   // the actor the player last hit (hud.odin); not saved
	noises:          [dynamic]Noise,        // sounds since detection last listened (awareness.odin); not saved
	ai:              AI_Link,               // script asks of the AI, and what it publishes
	regen:           Regen_Turns,           // whose turn it is to regenerate outside the loaded cells (av_regen)
	hooks:           Hooks,                    // landing and cost hooks; the VM sets them
	// The cells attached to the player's scene (the active scene's full-detail cells; the warm
	// exterior kept behind an interior does not count), each with its scripted refs. The tick's
	// transition step keeps it; Is3DLoaded reads it.
	attached:        map[Form_ID][dynamic]Form_ID,

	// True only of the loaded game: a load clears these (clear_sim_caches).
	asks:            [dynamic]Ask,          // message boxes asked for, oldest first (asks.odin)
	answers:         map[Form_ID]i32,       // message -> the button picked on its last box
	in_triggers:     map[[2]Form_ID]bool,   // {trigger volume, actor inside it} (script tick_triggers)
	zone_waits:      map[[2]Form_ID]f32,    // {zone, actor inside it} -> seconds until the zone casts on it again
	weathers_offered: [dynamic]Form_ID,        // what the player's place offers, regions first (FindWeather)
	drops:           u32,                          // items dropped so far, which spreads them round the dropper
	jail_orders:     [dynamic]Jail_Order,          // moves into and out of jail for the app
	crime_members:   map[Form_ID][dynamic]Form_ID, // crime faction -> the actors in it; a cache (crime_census)
	spread_in:       f32,                          // seconds to the next bounty spread
	crime_members_built: int,                      // len(created) + 1 when crime_members was built; 0 = stale
}

// sim_depth counts the sim contexts this thread is inside: the sim thread's life, a park, setup.
// Code outside all of them must not touch worldstate.
@(thread_local)
sim_depth: int

sim_enter :: proc() {sim_depth += 1}
sim_leave :: proc() {sim_depth -= 1}

// assert_owner checks that the calling thread owns worldstate.
assert_owner :: #force_inline proc(ws: ^World_State, loc := #caller_location) {
	when ODIN_DEBUG {
		assert(sim_depth > 0, "worldstate: touched outside the sim", loc)
	}
}

Keyword_Key :: struct {
	location, keyword: Form_ID,
}

// Difficulty is the game difficulty; Adept is the zero value, so a save without one reads Adept.
Difficulty :: enum i8 {
	Novice     = -2,
	Apprentice = -1,
	Adept      = 0,
	Expert     = 1,
	Master     = 2,
	Legendary  = 3,
}

// (hole difficulty-setting :tags (ui player) :sev gap) nothing calls set_difficulty: no menu picks the game difficulty, so every game plays at Adept.
set_difficulty :: proc(ws: ^World_State, d: Difficulty) {
	ws.difficulty = d
}

init :: proc(ws: ^World_State) {
	init_content(&ws.content)
	init_save(&ws.save)
	init_sim(&ws.sim)
}

init_sim :: proc(s: ^Sim_Session) {
	s.scene_dirty = make([dynamic]Form_ID)
	s.activations = make([dynamic]Activation)
	s.fires = make([dynamic]Fire)
	s.swings = make([dynamic]Swing)
	s.launches = make([dynamic]Spell_Launch)
	s.critical = make(map[Form_ID]Critical)
	s.destruction_changes = make([dynamic]Destruction_Change)
	s.item_moves = make([dynamic]Item_Move)
	s.new_refs = make([dynamic]Form_ID)
	s.gone_refs = make([dynamic]Form_ID)
	s.refiles = make([dynamic]Refile)
	s.reset_refs = make([dynamic]Form_ID)
	s.reset_quests = make([dynamic]Form_ID)
	s.rebuild_cells = make([dynamic]Form_ID)
	s.new_effects = make([dynamic]Form_ID)
	s.ended_effects = make([dynamic]Form_ID)
	s.attached = make(map[Form_ID][dynamic]Form_ID)
	s.zone_level_sets = make([dynamic]Form_ID)
	s.equip_changes = make([dynamic]Equip_Change)
	s.level_ups = make([dynamic]Level_Up)
	s.deaths = make([dynamic]Death)
	s.hits = make([dynamic]Hit)
	s.casts = make([dynamic]Spell_Cast)
	s.struck = make(map[Form_ID]Form_ID)
	s.pushes = make(map[Form_ID][2]f32)
	s.alarmed = make(map[Form_ID]Form_ID)
	s.trespass_warnings = make(map[[2]Form_ID]Trespass_Warning)
	s.arresting = make(map[Form_ID]Form_ID)
	s.story_events = make([dynamic]Story_Event)
	s.barks = make([dynamic]Bark)
	s.noises = make([dynamic]Noise)
	s.story_quests = make([dynamic]Form_ID)
	s.quest_steps = make([dynamic]Quest_Step)
	s.info_runs = make([dynamic]Info_Run)
}

destroy :: proc(ws: ^World_State) {
	destroy_content(&ws.content, &ws.hooks)
	destroy_save(&ws.save)
	destroy_sim(&ws.sim)
}

destroy_sim :: proc(s: ^Sim_Session) {
	clear_sim_caches(s)
	delete(s.asks)
	delete(s.answers)
	delete(s.in_triggers)
	delete(s.zone_waits)
	delete(s.weathers_offered)
	delete(s.jail_orders)
	delete(s.crime_members)
	delete(s.scene_dirty)
	delete(s.activations)
	delete(s.fires)
	delete(s.swings)
	delete(s.launches)
	delete(s.critical)
	delete(s.destruction_changes)
	delete(s.item_moves)
	delete(s.new_refs)
	delete(s.gone_refs)
	delete(s.refiles)
	delete(s.reset_refs)
	delete(s.reset_quests)
	delete(s.rebuild_cells)
	delete(s.new_effects)
	delete(s.ended_effects)
	delete(s.zone_level_sets)
	delete(s.equip_changes)
	for l in s.level_ups {delete(l.choice)}
	delete(s.level_ups)
	delete(s.deaths)
	delete(s.hits)
	delete(s.casts)
	delete(s.struck)
	delete(s.pushes)
	delete(s.alarmed)
	delete(s.trespass_warnings)
	delete(s.arresting)
	delete(s.story_events)
	delete(s.barks)
	destroy_notes(s)
	delete(s.noises)
	destroy_ai_link(&s.ai)
	delete(s.story_quests)
	delete(s.quest_steps)
	delete(s.info_runs)
	for _, &refs in s.attached {
		delete(refs)
	}
	delete(s.attached)
	s^ = {}
}

// clear_sim_caches drops what was true only of the game a load replaces. The VM's hooks stay, and
// next_visual, so no visual handle repeats.
clear_sim_caches :: proc(s: ^Sim_Session) {
	clear(&s.asks)
	clear(&s.answers)
	clear(&s.in_triggers)
	clear(&s.zone_waits)
	clear(&s.weathers_offered)
	clear(&s.jail_orders)
	clear_crime_members(s)
	s.spread_in = 0
	s.drops = 0
}

// resolve turns PlayerRef (0x14) into the actor the player controls; every other form stays.
resolve :: proc(ws: ^World_State, form: Form_ID) -> Form_ID {
	return ws.player if form == formid.PLAYER else form
}

init_save :: proc(s: ^Save_State) {
	s.ref_deltas = make(map[Form_ID]Ref_Delta)
	s.by_cell = make(map[Form_ID][dynamic]Form_ID)
	s.created = make(map[Form_ID]Created_Ref)
	s.created_by_cell = make(map[Form_ID][dynamic]Form_ID)
	s.next_created = formid.CREATED_FORM_BASE
	s.player = formid.START_CHARACTER
	s.globals = make(map[Form_ID]f32)
	s.quests = make(map[Form_ID]Quest_State)
	s.inventories = make(Deltas)
	s.spells = make(Deltas)
	s.rolled = make(map[Form_ID][dynamic]gamedb.Content_Entry)
	s.zone_levels = make(map[Form_ID]i32)
	s.actor_picks = make(map[Form_ID]Form_ID)
	s.outfits = make(map[Form_ID]Form_ID)
	s.sleep_outfits = make(map[Form_ID]Form_ID)
	s.units = make(map[Form_ID]Unit)
	s.units_of = make(map[Form_ID][dynamic]Form_ID)
	s.levels = make(map[Form_ID]Level_State)
	s.level_listeners = make(map[Form_ID]bool)
	s.equipment = make(map[Form_ID]Equipment)
	s.zone_ranges = make(map[Form_ID][2]i32)
	s.zone_listeners = make(map[Form_ID]bool)
	s.actor_values = make(map[Form_ID]map[string]Actor_Value)
	s.pending_avs = make([dynamic]Pending_AV)
	s.factions = make(map[Form_ID]map[Form_ID]i32)
	s.relationships = make(map[Form_ID]map[Form_ID]i32)
	s.perks = make(Deltas)
	s.updates = make(map[Form_ID]Update_Timers)
	s.game_updates = make(map[Form_ID]Update_Timers)
	s.cells = make(map[Form_ID]Cell_State)
	s.cleared = make(Form_Set)
	s.books_read = make(Form_Set)
	s.words = make(Deltas)
	s.vampires = make(Form_Set)
	s.werewolves = make(Form_Set)
	s.restocks = make(map[Form_ID]f64)
	s.quest_events = make(map[Form_ID]Story_Event)
	s.story_starts = make(map[Form_ID]f64)
	s.story_ran = make(map[[2]Form_ID]bool)
	s.alias_rounds = make(map[[2]Form_ID]bool)
	s.infos_said = make(map[Speaker_Info]f64)
	s.random_said = make(map[Speaker_Info]bool)
	s.exclusive = make(map[Form_ID]Form_ID)
	s.talked_to_pc = make(Form_Set)
	s.teammates = make(Form_Set)
	s.no_pc_dialogue = make(Form_Set)
	actorstate.init(&s.states)
	s.plugin_blobs = make(map[string][]u8)
	s.unreported = make(Form_Set)
	s.grounded = make(Form_Set)
	s.destruction = make(map[Form_ID]f32)
	s.deferred_kills = make(Form_Set)
	s.causes = make(map[Form_ID]Form_ID)
	s.commanded = make(map[Form_ID]Commanded)
	s.dont_move = make(Form_Set)
	s.restrained = make(Form_Set)
	s.actor_flags = make(map[Form_ID]Flag_Override)
	s.owners = make(map[Form_ID]Form_ID)
	s.crime_factions = make(map[Form_ID]Form_ID)
	s.wanted = make(map[[2]Form_ID]Wanted)
	s.jailed = make(map[Form_ID]Jailed)
	s.faction_relations = make(map[[2]Form_ID]gamedb.Faction_Relation)
	s.script_factions = make(map[Form_ID]Script_Faction)
	s.crime_victims = make(map[[2]Form_ID]bool)
	s.friend_hits = make(map[[2]Form_ID]i32)
	s.days_jailed = make(map[Form_ID]i32)
	s.known_bounties = make(map[[2]Form_ID]Known_Bounty)
	s.killers = make(map[Form_ID]Form_ID)
	s.display_names = make(map[Form_ID]string)
	s.scenes = make(map[Form_ID]Scene_Run)
	s.packages_done = make(map[[2]Form_ID]f64)
	s.awareness = make(map[[2]Form_ID]Awareness)
	s.persuaded = make(map[Form_ID]Persuasion_State)
	s.known_enchantments = make(Form_Set)
	s.known_ingredient_effects = make(map[Form_ID]u8)
	s.crafted_potions = make(map[Form_ID]Crafted_Potion)
	s.crafted_enchantments = make(map[Form_ID]Crafted_Enchantment)
	s.item_filters = make(map[Form_ID][dynamic]Form_ID)
	s.aliases = make(map[Form_ID]Form_ID)
	s.alias_holders = make(map[Form_ID][dynamic]Form_ID)
	s.script_state = make(map[Form_ID][dynamic]Script_Var)
	s.list_adds = make(map[Form_ID][dynamic]Form_ID)
	s.keyword_data = make(map[Keyword_Key]f32)
	s.pending_moves = make(map[Form_ID]Pending_Move)
	s.anim_regs = make(map[Form_ID][dynamic]Anim_Reg)
	s.los_regs = make([dynamic]Los_Reg)
	s.projectiles = make([dynamic]Flight)
	s.zones = make(map[Form_ID]Zone)
	s.effects = make(map[Form_ID]Active_Effect)
	s.effect_states = make(map[Form_ID][dynamic]FX_Field)
	s.effects_on = make(map[Form_ID][dynamic]Form_ID)
}

// destroy_save frees every store with what it owns; init_save after it gives a fresh game.
destroy_save :: proc(s: ^Save_State) {
	for _, &list in s.by_cell {delete(list)}
	for _, &list in s.created_by_cell {delete(list)}
	for _, &q in s.quests {quest_free(&q)}
	for _, &list in s.rolled {delete(list)}
	for _, vals in s.actor_values {free_actor_values(vals)}
	for a in s.pending_avs {delete(a.name)}
	for _, &inner in s.factions {delete(inner)}
	for _, &inner in s.relationships {delete(inner)}
	for _, &list in s.item_filters {delete(list)}
	for _, &list in s.alias_holders {delete(list)}
	for _, vars in s.script_state {free_script_vars(vars)}
	for _, &list in s.list_adds {delete(list)}
	for _, &list in s.anim_regs {
		for r in list {delete(r.event)}
		delete(list)
	}
	delete(s.ref_deltas)
	delete(s.by_cell)
	delete(s.created)
	delete(s.created_by_cell)
	delete(s.globals)
	delete(s.quests)
	free_deltas(&s.inventories)
	free_deltas(&s.spells)
	delete(s.rolled)
	delete(s.zone_levels)
	delete(s.actor_picks)
	delete(s.outfits)
	delete(s.sleep_outfits)
	for _, u in s.units {delete(u.name)}
	delete(s.units)
	for _, l in s.units_of {delete(l)}
	delete(s.units_of)
	delete(s.levels)
	delete(s.level_listeners)
	for _, eq in s.equipment {delete(eq.worn)}
	delete(s.equipment)
	delete(s.zone_ranges)
	delete(s.zone_listeners)
	delete(s.actor_values)
	delete(s.pending_avs)
	delete(s.factions)
	delete(s.relationships)
	free_deltas(&s.perks)
	delete(s.updates)
	delete(s.game_updates)
	delete(s.cells)
	delete(s.cleared)
	delete(s.books_read)
	free_deltas(&s.words)
	for _, v in s.visuals {delete(v.node)}
	delete(s.visuals)
	delete(s.vampires)
	delete(s.werewolves)
	delete(s.restocks)
	delete(s.quest_events)
	delete(s.story_starts)
	delete(s.story_ran)
	delete(s.alias_rounds)
	delete(s.infos_said)
	delete(s.random_said)
	delete(s.exclusive)
	delete(s.talked_to_pc)
	delete(s.teammates)
	delete(s.no_pc_dialogue)
	actorstate.destroy(&s.states)
	for id, data in s.plugin_blobs {delete(id);delete(data)}
	delete(s.plugin_blobs)
	delete(s.unreported)
	delete(s.grounded)
	delete(s.destruction)
	delete(s.deferred_kills)
	delete(s.causes)
	delete(s.commanded)
	delete(s.dont_move)
	delete(s.restrained)
	delete(s.actor_flags)
	delete(s.owners)
	delete(s.crime_factions)
	delete(s.wanted)
	delete(s.faction_relations)
	for _, f in s.script_factions {delete(f.name);free_ranks(f.data.ranks)}
	delete(s.script_factions)
	delete(s.crime_victims)
	delete(s.friend_hits)
	delete(s.days_jailed)
	delete(s.known_bounties)
	delete(s.killers)
	for _, n in s.display_names {delete(n)}
	delete(s.display_names)
	delete(s.courier_waits)
	for m in s.missing_mods {delete(m.name);delete(m.uuid)}
	delete(s.missing_mods)
	delete(s.victim_waits)
	delete(s.jailed)
	free_scene_runs(&s.scenes)
	delete(s.scenes)
	delete(s.packages_done)
	delete(s.awareness)
	delete(s.persuaded)
	delete(s.known_enchantments)
	delete(s.known_ingredient_effects)
	for _, p in s.crafted_potions {delete(p.name); delete(p.effects)}
	delete(s.crafted_potions)
	for _, e in s.crafted_enchantments {delete(e.name); delete(e.effects)}
	delete(s.crafted_enchantments)
	delete(s.item_filters)
	delete(s.aliases)
	delete(s.alias_holders)
	delete(s.script_state)
	delete(s.list_adds)
	delete(s.keyword_data)
	delete(s.pending_moves)
	delete(s.anim_regs)
	delete(s.los_regs)
	delete(s.projectiles)
	delete(s.zones)
	delete(s.effects)
	for _, fields in s.effect_states {free_fx_fields(fields)}
	delete(s.effect_states)
	for _, &list in s.effects_on {delete(list)}
	delete(s.effects_on)
	s^ = {}
}

// mark_scene_dirty enqueues `form_id` for deferred live-apply. Called by writers that only touch the
// overlay (script natives) so the app's per-frame drain re-applies the change to the resident scene.
mark_scene_dirty :: proc(ws: ^World_State, form_id: Form_ID) {
	append(&ws.scene_dirty, form_id)
}

// pending_scene returns the queued dirty forms (drain-and-apply, then clear_scene_dirty).
pending_scene :: proc(ws: ^World_State) -> []Form_ID {
	return ws.scene_dirty[:]
}

// clear_scene_dirty empties the deferred-apply queue (after the app has applied it this frame).
clear_scene_dirty :: proc(ws: ^World_State) {
	clear(&ws.scene_dirty)
}

// set_global / get_global: the coarse world-fact store (GLOB FormIDs, quest stages, script vars,
// timers). A plain id→value map — the simplest overlay category, but the one scripting leans on most.
set_global :: proc(ws: ^World_State, id: Form_ID, value: f32) {
	ws.globals[id] = value
}

get_global :: proc(ws: ^World_State, id: Form_ID) -> (f32, bool) {
	v, ok := ws.globals[id]
	return v, ok
}

// global_value is a global's value: a write, else its authored FLTV, else 0.
global_value :: proc(ws: ^World_State, db: ^gamedb.DB, id: Form_ID) -> f32 {
	if v, ok := ws.globals[id]; ok {return v}
	v, _ := gamedb.global_value(db, id)
	return v
}

@(private)
add_to_index :: proc(index: ^map[Form_ID][dynamic]Form_ID, key, form: Form_ID) {
	if key not_in index {index[key] = make([dynamic]Form_ID)}
	append(&index[key], form)
}

// add_to_list is FormList.AddForm: a form already added stays once.
// list_has is FormList.HasForm: an authored member or one a script added.
list_has :: proc(ws: ^World_State, db: ^gamedb.DB, list, form: Form_ID) -> bool {
	authored, _ := gamedb.form_list_of(db, list)
	for f in authored {if f == form {return true}}
	for f in list_added(ws, list) {if f == form {return true}}
	return false
}

add_to_list :: proc(ws: ^World_State, list, form: Form_ID) {
	if list not_in ws.list_adds {ws.list_adds[list] = make([dynamic]Form_ID)}
	adds := &ws.list_adds[list]
	for f in adds {if f == form {return}}
	append(adds, form)
}

// remove_from_list is FormList.RemoveAddedForm: only added forms leave.
remove_from_list :: proc(ws: ^World_State, list, form: Form_ID) {
	adds, ok := &ws.list_adds[list]
	if !ok {return}
	for f, i in adds {
		if f == form {ordered_remove(adds, i);break}
	}
}

// revert_list is FormList.Revert: drops every added form.
revert_list :: proc(ws: ^World_State, list: Form_ID) {
	if adds, ok := ws.list_adds[list]; ok {delete(adds)}
	delete_key(&ws.list_adds, list)
}

list_added :: proc(ws: ^World_State, list: Form_ID) -> []Form_ID {
	if adds, ok := ws.list_adds[list]; ok {return adds[:]}
	return nil
}

// ── quest store (mydocs/scripting-natives.md §B — the highest-leverage new store) ────────────────
// The natives (script/lua/world_quest.odin) route every quest mutation through these typed procs so
// worldstate owns the store's invariants (nested-map init, objective bit flips), mirroring the ref
// verbs. Reads that need the whole struct take the non-creating pointer via quest_get.
