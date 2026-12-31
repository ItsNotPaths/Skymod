package gamedb

// Loads the actors and items of the merged inklib records, in place of what the plugins' walk indexed.

import "base:runtime"
import "core:slice"
import "core:strings"
import "../formats/esm"
import ink "../inklib/bindings"

@(private = "file")
Shared :: enum {
	Name,
	Keywords,
	Worth, // gold value and weight
}

@(private = "file")
ITEM :: bit_set[Shared]{.Name, .Keywords, .Worth}

@(private = "file")
Kind_Loader :: struct {
	kind:   string,
	class:  Form_Kind, // .Unknown when it has none, or `load` sets it
	shared: bit_set[Shared],
	load:   proc(l: ^Links, r: ^ink.Record, form: Form_ID),
}

@(private = "file", rodata)
LOADERS := [?]Kind_Loader {
	{"keyword", .Keyword, {}, load_keyword},
	{"global", .Global, {}, load_global},
	{"equip_type", .Unknown, {}, load_equip_type},
	{"movement_type", .Unknown, {}, load_movement_type},
	{"voice_type", .Unknown, {}, load_voice_type},
	{"race", .Unknown, {.Name, .Keywords}, load_race},
	{"class", .Unknown, {.Name}, load_class},
	{"faction", .Faction, {.Name}, load_faction},
	{"actor_base", .ActorBase, {.Name, .Keywords}, load_actor_base},
	{"weapon", .Unknown, ITEM, load_weapon},
	{"armor", .Armor, ITEM, load_armor},
	{"consumable", .Unknown, ITEM, load_consumable},
	{"container", .Unknown, {.Name}, load_container},
	{"leveled_list", .Unknown, {}, load_leveled_list},
	{"form_list", .FormList, {}, load_form_list},
	{"outfit", .Unknown, {}, load_outfit},
	{"recipe", .Unknown, {}, load_recipe},
}

// load_actors_items fills the DB from `state`. `forms` names the plugin form ("File.esm:012FCD") behind each
// imported id. A DB with no allocator is made here.
load_actors_items :: proc(db: ^DB, state: ^ink.State, forms: map[string]string) {
	if db.allocator.procedure == nil {db^ = init_empty(context.allocator)}
	if state == nil {return}
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	l := make_links(db, state, forms)
	drop_actors_items(db)
	for loader in LOADERS {
		for r in ink.present(state, loader.kind) {
			form := record_link(&l, r)
			if loader.class != .Unknown {db.form_kinds[form] = loader.class}
			load_shared(&l, r, form, loader.shared)
			loader.load(&l, r, form)
		}
	}
}

@(private = "file")
load_shared :: proc(l: ^Links, r: ^ink.Record, form: Form_ID, shared: bit_set[Shared]) {
	db := l.db
	if .Name in shared {
		if name := own_text(l, r, "name"); name != "" {put(db, &db.names, form, name)} else {drop(db, &db.names, form)}
	}
	if .Keywords in shared {
		if keywords := link_list(l, ink.get(r, "keywords"), "keyword"); keywords != nil {
			put(db, &db.keywords, form, keywords)
		} else {
			drop(db, &db.keywords, form)
		}
	}
	if .Worth in shared {
		db.base_value[form] = int_of(r, "value", i32)
		db.base_weight[form] = ink.as_number(ink.get(r, "weight"))
	}
}

// ── fields ───────────────────────────────────────────────────────────────────

@(private = "file")
int_of :: proc(r: ^ink.Record, name: string, $T: typeid, unset: i64 = 0) -> T {return T(ink.as_int(ink.get(r, name), unset))}

@(private = "file")
number_of :: proc(r: ^ink.Record, name: string, unset: f32 = 0) -> f32 {return ink.as_number(ink.get(r, name), unset)}

@(private = "file")
bool_of :: proc(r: ^ink.Record, name: string) -> bool {return ink.as_bool(ink.get(r, name))}

@(private = "file")
link_of :: proc(l: ^Links, r: ^ink.Record, name: string, kind := "") -> Form_ID {return link(l, ink.get(r, name), kind)}

// own_text is a text field that the DB owns, "" when it is unset.
@(private = "file")
own_text :: proc(l: ^Links, r: ^ink.Record, name: string) -> string {
	text := ink.as_text(ink.get(r, name))
	return strings.clone(text, l.db.allocator) if text != "" else ""
}

@(private = "file")
bytes_of :: proc(r: ^ink.Record, name: string, out: []u8) {
	for v, i in ink.items(ink.get(r, name)) {
		if i < len(out) {out[i] = u8(ink.as_int(v))}
	}
}

@(private = "file")
vec3_of :: proc(r: ^ink.Record, name: string) -> [3]f32 {
	v := ink.get(r, name)
	return {ink.as_number(ink.get(v, "x")), ink.as_number(ink.get(v, "y")), ink.as_number(ink.get(v, "z"))}
}

// contents_from reads a list of item_count.
@(private = "file")
contents_from :: proc(l: ^Links, list: ^ink.Value) -> []Content_Entry {
	items := ink.items(list)
	out := make([]Content_Entry, len(items), l.db.allocator)
	for v, i in items {out[i] = {link(l, ink.get(v, "item")), i32(ink.as_int(ink.get(v, "count"), 1))}}
	return out
}

// child_links is the form that `field` names in each child, in order.
@(private = "file")
child_links :: proc(l: ^Links, r: ^ink.Record, kind, field: string) -> []Form_ID {
	children := ink.children(r, kind)
	out := make([]Form_ID, len(children), l.db.allocator)
	for c, i in children {out[i] = link_of(l, c, field)}
	return out
}

// ── small kinds ──────────────────────────────────────────────────────────────

@(private = "file")
load_keyword :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	edid := own_text(l, r, "editor_id")
	if edid == "" {return}
	put(l.db, &l.db.keyword_edid, form, edid)
	put_edid(l.db, &l.db.keyword_by_edid, form, edid)
}

@(private = "file")
load_global :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	if v, ok := ink.number(ink.get(r, "value")); ok {l.db.global_values[form] = v}
	put_edid(l.db, &l.db.global_by_edid, form, ink.as_text(ink.get(r, "editor_id")))
}

@(private = "file")
load_equip_type :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	put(l.db, &l.db.equip_types, form, Equip_Type{link_list(l, ink.get(r, "parents"), "equip_type"), bool_of(r, "use_all")})
}

@(private = "file")
load_movement_type :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	if ink.get(r, "walk_speed") == nil && ink.get(r, "run_speed") == nil {return}
	l.db.movement[form] = {number_of(r, "walk_speed"), number_of(r, "run_speed")}
}

@(private = "file")
load_voice_type :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	l.db.voice_types[form] = int_of(r, "flags", u8)
	edid := ink.as_text(ink.get(r, "editor_id"))
	if edid != "" {put(l.db, &l.db.voice_edids, form, strings.to_lower(edid, l.db.allocator))}
}

// ── actors ───────────────────────────────────────────────────────────────────

@(private = "file")
load_race :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	race := Race {
		description = own_text(l, r, "description"),
		spells      = link_list(l, ink.get(r, "spells"), "spell"),
		skeletons   = {own_text(l, r, "skeleton_male"), own_text(l, r, "skeleton_female")},
		walk        = link_of(l, r, "walk_move", "movement_type"),
		run         = link_of(l, r, "run_move", "movement_type"),
		voices      = {link_of(l, r, "voice_male", "voice_type"), link_of(l, r, "voice_female", "voice_type")},
		info        = {
			flags          = int_of(r, "flags", u32),
			height_male    = number_of(r, "height_male", 1),
			height_female  = number_of(r, "height_female", 1),
			weight_male    = number_of(r, "weight_male"),
			weight_female  = number_of(r, "weight_female"),
			health         = number_of(r, "health"),
			magicka        = number_of(r, "magicka"),
			stamina        = number_of(r, "stamina"),
			carry_weight   = number_of(r, "carry_weight"),
			mass           = number_of(r, "mass"),
			health_rate    = number_of(r, "health_rate"),
			magicka_rate   = number_of(r, "magicka_rate"),
			stamina_rate   = number_of(r, "stamina_rate"),
			unarmed_damage = number_of(r, "unarmed_damage"),
		},
	}
	info := &race.info
	for &b in info.bonuses {b.skill = esm.RACE_SKILL_NONE}
	points := ink.items(ink.get(r, "bonus_points"))
	for v, i in ink.items(ink.get(r, "bonus_skills")) {
		skill, ok := actor_value_number(ink.as_text(v))
		if !ok || i >= len(points) || info.bonus_count == len(info.bonuses) {continue}
		info.bonuses[info.bonus_count] = {u8(skill), u8(ink.as_int(points[i]))}
		info.bonus_count += 1
	}
	put(l.db, &l.db.races, form, race)
}

@(private = "file")
NO_SKILL :: 0xFF // Class_Info.training_skill of a class that trains none

@(private = "file")
load_class :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	skill, trains := actor_value_number(ink.as_text(ink.get(r, "training_skill")))
	c := Class {
		description = own_text(l, r, "description"),
		info = {
			training_skill   = u8(skill) if trains else NO_SKILL,
			training_level   = int_of(r, "training_max", u8),
			bleedout_default = number_of(r, "bleedout"),
			voice_points     = int_of(r, "voice_points", u32),
			health_weight    = int_of(r, "health_weight", u8),
			magicka_weight   = int_of(r, "magicka_weight", u8),
			stamina_weight   = int_of(r, "stamina_weight", u8),
			flags            = int_of(r, "flags", u8),
		},
	}
	bytes_of(r, "skill_weights", c.info.skill_weights[:])
	put(l.db, &l.db.classes, form, c)
}

@(private = "file")
load_faction :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	f := Faction {
		flags         = int_of(r, "flags", u32),
		has_crime     = bool_of(r, "has_crime"),
		crime         = {
			arrest           = bool_of(r, "arrest"),
			attack_on_detect = bool_of(r, "attack_on_detect"),
			murder           = int_of(r, "murder_bounty", u16),
			assault          = int_of(r, "assault_bounty", u16),
			trespass         = int_of(r, "trespass_bounty", u16),
			pickpocket       = int_of(r, "pickpocket_bounty", u16),
			escape           = int_of(r, "escape_bounty", u16),
			werewolf         = int_of(r, "werewolf_bounty", u16),
			steal_multiplier = number_of(r, "steal_multiplier"),
		},
		vendor        = {
			start      = int_of(r, "vendor_start", u16),
			end        = int_of(r, "vendor_end", u16),
			conditions = read_conditions(l, ink.get(r, "vendor_conditions")),
		},
		jail          = link_of(l, r, "jail"),
		follower_wait = link_of(l, r, "follower_wait"),
		stolen_chest  = link_of(l, r, "stolen_chest"),
		player_chest  = link_of(l, r, "player_chest"),
		crime_group   = link_of(l, r, "crime_group", "form_list"),
		jail_outfit   = link_of(l, r, "jail_outfit", "outfit"),
	}
	if chest := link_of(l, r, "vendor_chest"); chest != 0 {l.db.vendor_chests[chest] = true}

	reactions := [esm.Combat_Reaction]string{.Neutral = "neutral", .Enemy = "enemy", .Ally = "ally", .Friend = "friend"}
	relations := ink.children(r, "faction_relation")
	f.relations = make([]Faction_Relation, len(relations), l.db.allocator)
	for c, i in relations {
		f.relations[i] = {link_of(l, c, "target", "faction"), int_of(c, "modifier", i32), ink.as_choice(ink.get(c, "combat"), &reactions)}
	}
	ranks := ink.children(r, "faction_rank")
	f.ranks = make([]Faction_Rank, len(ranks), l.db.allocator)
	for c, i in ranks {f.ranks[i] = {int_of(c, "rank_index", u32), own_text(l, c, "male_title"), own_text(l, c, "female_title")}}
	slice.sort_by(f.ranks, proc(a, b: Faction_Rank) -> bool {return a.index < b.index}) // a mod's rank comes last in the records
	put(l.db, &l.db.factions, form, f)
}

@(private = "file")
load_actor_base :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	a := Actor_Base {
		flags            = int_of(r, "flags", u32),
		template_flags   = int_of(r, "template_flags", u16),
		level            = int_of(r, "level", u16, 1),
		calc_min         = int_of(r, "level_min", u16),
		calc_max         = int_of(r, "level_max", u16),
		speed_mult       = int_of(r, "speed_mult", u16, 100),
		health_off       = int_of(r, "health_offset", i16),
		magicka_off      = int_of(r, "magicka_offset", i16),
		stamina_off      = int_of(r, "stamina_offset", i16),
		base_health      = int_of(r, "health", u16),
		base_magicka     = int_of(r, "magicka", u16),
		base_stamina     = int_of(r, "stamina", u16),
		race             = link_of(l, r, "race", "race"),
		class            = link_of(l, r, "class", "class"),
		voice            = link_of(l, r, "voice", "voice_type"),
		outfit           = link_of(l, r, "outfit", "outfit"),
		sleep_outfit     = link_of(l, r, "sleep_outfit", "outfit"),
		gift_filter      = link_of(l, r, "gift_filter", "form_list"),
		template         = link_of(l, r, "template"),
		crime_faction    = link_of(l, r, "crime_faction", "faction"),
		default_packages = link_of(l, r, "default_packages", "form_list"),
		overrides        = {
			combat     = link_of(l, r, "combat_override", "form_list"),
			spectator  = link_of(l, r, "spectator_override", "form_list"),
			corpse     = link_of(l, r, "corpse_override", "form_list"),
			guard_warn = link_of(l, r, "guard_warn_override", "form_list"),
		},
		bounds           = {vec3_of(r, "bounds_min"), vec3_of(r, "bounds_max")},
		aggro            = {
			on          = bool_of(r, "aggro_radius_behavior"),
			warn        = number_of(r, "aggro_warn"),
			warn_attack = number_of(r, "aggro_warn_attack"),
			attack      = number_of(r, "aggro_attack"),
		},
		spells           = link_list(l, ink.get(r, "spells"), "spell"),
		perks            = link_list(l, ink.get(r, "perks"), "perk"),
		packages         = link_list(l, ink.get(r, "packages"), "ai_package"),
		inventory        = contents_from(l, ink.get(r, "items")),
	}
	bytes_of(r, "skills", a.skills[:])
	bytes_of(r, "skill_offsets", a.skill_offsets[:])
	for field, i in ([?]string{"aggression", "confidence", "energy", "morality", "mood", "assistance"}) {a.ai[i] = int_of(r, field, u8)}
	factions := ink.items(ink.get(r, "factions"))
	a.factions = make([]Faction_Membership, len(factions), l.db.allocator)
	for v, i in factions {a.factions[i] = {link(l, ink.get(v, "faction"), "faction"), i8(ink.as_int(ink.get(v, "rank")))}}
	put(l.db, &l.db.actors, form, a)
}

// ── items ────────────────────────────────────────────────────────────────────

@(private = "file")
load_weapon :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	ammo := bool_of(r, "ammo")
	skill, has_skill := actor_value_number(ink.as_text(ink.get(r, "skill")))
	l.db.equip_slots[form] = {
		kind        = .Ammo if ammo else .Weapon,
		etyp        = link_of(l, r, "equip_type", "equip_type"),
		weapon_type = int_of(r, "weapon_type", u8),
		enchantment = link_of(l, r, "enchantment", "enchantment"),
		damage      = number_of(r, "damage"),
		projectile  = link_of(l, r, "projectile"),
		gear        = {
			speed       = number_of(r, "speed", 0 if ammo else 1),
			reach       = number_of(r, "reach", 0 if ammo else 1),
			skill       = skill if has_skill else -1,
			crit_damage = int_of(r, "crit_damage", u16),
			crit_mult   = number_of(r, "crit_mult"),
			crit_spell  = link_of(l, r, "crit_spell", "spell"),
		},
	}
	if !ammo {l.db.form_kinds[form] = .Weapon} // Papyrus has natives for no Ammo
}

@(private = "file")
load_armor :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	types := [esm.Armor_Type]string{.Light = "light", .Heavy = "heavy", .Clothing = "clothing"}
	type, typed := ink.as_choice(ink.get(r, "armor_type"), &types)
	l.db.equip_slots[form] = {
		kind        = .Armor,
		biped       = int_of(r, "body_slots", u32),
		etyp        = link_of(l, r, "equip_type", "equip_type"),
		enchantment = link_of(l, r, "enchantment", "enchantment"),
		gear        = {skill = -1, armor_rating = number_of(r, "armor_rating"), armor_type = type if typed else .Clothing},
	}
}

@(private = "file")
load_consumable :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	kind := Form_Kind.Potion
	switch ink.as_text(ink.get(r, "consumable_type")) {
	case "ingredient": kind = .Ingredient
	case "scroll":     kind = .Scroll
	}
	l.db.form_kinds[form] = kind
}

@(private = "file")
load_container :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	children := ink.children(r, "container_entry")
	entries := make([]Content_Entry, len(children), l.db.allocator)
	for c, i in children {entries[i] = {link_of(l, c, "item"), int_of(c, "count", i32, 1)}}
	put(l.db, &l.db.containers, form, entries)
	if bool_of(r, "respawns") {l.db.respawning_containers[form] = true}
}

@(private = "file")
load_leveled_list :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	kind := Form_Kind.LeveledItem
	switch ink.as_text(ink.get(r, "list_type")) {
	case "actor": kind = .LeveledActor
	case "spell": kind = .LeveledSpell
	}
	l.db.form_kinds[form] = kind
	children := ink.children(r, "leveled_entry")
	entries := make([]Leveled_Entry, len(children), l.db.allocator)
	for c, i in children {entries[i] = {int_of(c, "level", u16, 1), link_of(l, c, "item"), int_of(c, "count", u16, 1)}}
	put(l.db, &l.db.leveled_lists, form, Leveled_List {
		chance_none   = int_of(r, "chance_none", u8),
		chance_global = link_of(l, r, "chance_global", "global"),
		flags         = int_of(r, "flags", u8),
		entries       = entries,
	})
}

@(private = "file")
load_form_list :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	put(l.db, &l.db.form_lists, form, child_links(l, r, "form_list_entry", "member"))
}

@(private = "file")
load_outfit :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	put(l.db, &l.db.outfits, form, child_links(l, r, "outfit_entry", "item"))
}

@(private = "file")
load_recipe :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	bench := link_of(l, r, "bench", "keyword")
	if bench == 0 {return} // no menu can show it
	put_recipe(l.db, form, {
		ingredients = contents_from(l, ink.get(r, "ingredients")),
		result      = link_of(l, r, "result"),
		bench       = bench,
		quantity    = int_of(r, "quantity", u16, 1),
		conditions  = read_conditions(l, ink.get(r, "conditions")),
	})
}
