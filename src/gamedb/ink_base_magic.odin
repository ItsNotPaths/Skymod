package gamedb

// Loads what a base form shows and plays (mesh, box, sounds, destruction), and the magic records, of the
// merged inklib records.

import "../formats/esm"
import ink "../inklib/bindings"

@(private = "file", rodata)
LOADERS := [?]Kind_Loader {
	{"weapon", .Unknown, {}, load_base},
	{"armor", .Unknown, {}, load_base},
	{"container", .Unknown, {}, load_base},
	{"consumable", .Unknown, {}, load_consumable},
	{"other_form", .Unknown, {.Name, .Keywords}, load_other_form},
	{"projectile", .Unknown, {.Name}, load_projectile},
	{"hazard", .Unknown, {.Name}, load_hazard},
	{"magic_effect", .MagicEffect, {.Name, .Keywords}, load_magic_effect},
	{"spell", .Spell, {.Name, .Keywords}, load_spell},
	{"enchantment", .Enchantment, {.Name}, load_enchantment},
	{"shout", .Unknown, {}, load_shout},
	{"perk", .Unknown, {}, load_perk},
}

@(private)
fill_base_magic :: proc(l: ^Links) {
	drop_base_magic(l.db)
	load_kinds(l, LOADERS[:])
}

// ── base forms ───────────────────────────────────────────────────────────────

// record_type is the plugin record type that a base form's kind stands for.
@(private = "file")
record_type :: proc(r: ^ink.Record) -> string {
	switch ink.record_kind(r) {
	case "weapon":     return "AMMO" if bool_of(r, "ammo") else "WEAP"
	case "armor":      return "ARMO"
	case "container":  return "CONT"
	case "projectile": return "PROJ"
	case "hazard":     return "HAZD"
	case "consumable":
		switch ink.as_text(ink.get(r, "consumable_type")) {
		case "ingredient": return "INGR"
		case "scroll":     return "SCRL"
		}
		return "ALCH"
	}
	return ink.as_text(ink.get(r, "record_type"))
}

@(private = "file")
load_base :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	db := l.db
	if model := own_text(l, r, "model"); model != "" {put(db, &db.base_models, form, model)}
	if v := ink.get(r, "lod_models"); v != nil {
		models: [esm.LOD_MODELS]string
		read_into(l, v, &models)
		put(db, &db.base_lod, form, models)
	}
	if ink.get(r, "bounds_min") != nil {db.base_box[form] = {vec3_of(r, "bounds_min"), vec3_of(r, "bounds_max")}}
	sounds: Base_Sounds
	read_into(l, ink.get(r, "base_sounds"), &sounds)
	put_base_sounds(db, form, record_type(r), sounds)
	if v := ink.get(r, "destructible"); v != nil {load_as(l, &db.destructibles, v, form)}
}

@(private = "file")
load_other_form :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	db, type := l.db, record_type(r)
	if class, has_class := base_class(type); has_class {db.form_kinds[form] = class}
	if type == "IDLM" {db.idle_markers[form] = int_of(r, "idle_flags", u8)}
	if !is_base_type(type) {return}
	load_base(l, r, form)
	if ink.get(r, "value") != nil { // a value makes it an item (is_item)
		db.base_value[form] = int_of(r, "value", i32)
		db.base_weight[form] = number_of(r, "weight")
	}
	switch type {
	case "DOOR": db.doors[form] = true
	case "TREE": db.trees[form] = true
	case "FURN":
		bt := Bench_Type(int_of(r, "bench_type", u8))
		is_b := bool_of(r, "craft_bench") || bt != .None
		db.furniture[form] = is_b
		if bt != .None {
			skill, has_skill := actor_value_number(ink.as_text(ink.get(r, "bench_skill")))
			db.benches[form] = {type = bt, skill = skill if has_skill else -1}
		}
	case "SLGM":
		soul := int_of(r, "soul", u8)
		cap := int_of(r, "soul_capacity", u8)
		if soul != 0 || cap != 0 {db.soul_gems[form] = {soul = soul, capacity = cap}}
	case "LIGH": if bool_of(r, "carried_light") {load_equip(l, r, form, .Light)}
	case "BOOK":
		if skill, teaches := actor_value_number(ink.as_text(ink.get(r, "book_skill"))); teaches {
			db.books[form] = {skill = skill}
		} else if ink.get(r, "book_spell") != nil {
			db.books[form] = {skill = -1, spell = link_of(l, r, "book_spell", "spell")}
		}
	}
	if produce := link_of(l, r, "produce"); produce != 0 {db.produce[form] = produce}
}

// load_equip is for what goes in a hand or the voice and is not a weapon.
@(private = "file")
load_equip :: proc(l: ^Links, r: ^ink.Record, form: Form_ID, kind: Equip_Kind) {
	l.db.equip_slots[form] = {kind = kind, etyp = link_of(l, r, "equip_type", "equip_type"), gear = {skill = -1}}
}

@(private = "file")
load_projectile :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	load_base(l, r, form)
	if v := ink.get(r, "flight"); v != nil {load_as(l, &l.db.projectiles, v, form)}
}

@(private = "file")
load_hazard :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	load_base(l, r, form)
	if v := ink.get(r, "volume"); v != nil {load_as(l, &l.db.hazards, v, form)}
}

// ── magic ────────────────────────────────────────────────────────────────────

@(private = "file")
actor_value_of :: proc(r: ^ink.Record, name: string) -> i32 {
	index, known := actor_value_number(ink.as_text(ink.get(r, name)))
	return index if known else esm.AV_NONE
}

@(private = "file")
load_magic_effect :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	me := Magic_Effect {
		info = {
			flags            = int_of(r, "flags", u32),
			base_cost        = number_of(r, "base_cost"),
			magic_skill      = actor_value_of(r, "magic_skill"),
			resist_av        = actor_value_of(r, "resist_value"),
			skill_level      = int_of(r, "skill_level", u32),
			area             = int_of(r, "area", u32),
			casting_time     = number_of(r, "casting_time"),
			archetype        = esm.Effect_Archetype(int_of(r, "archetype", u32)),
			primary_av       = actor_value_of(r, "primary_value"),
			second_av        = actor_value_of(r, "second_value"),
			second_av_weight = number_of(r, "second_weight"),
			taper_weight     = number_of(r, "taper_weight"),
			taper_curve      = number_of(r, "taper_curve"),
			taper_duration   = number_of(r, "taper_duration"),
			cast_type        = ink.as_choice(ink.get(r, "cast_type"), &esm.CAST_TYPE_NAMES),
			delivery         = ink.as_choice(ink.get(r, "delivery"), &esm.DELIVERY_NAMES),
		},
		projectile  = link_of(l, r, "projectile", "projectile"),
		explosion   = link_of(l, r, "explosion"),
		related     = link_of(l, r, "related"),
		description = own_text(l, r, "description"),
		conditions  = read_conditions(l, ink.get(r, "conditions")),
	}
	for &art, slot in me.art {art = link_of(l, r, enum_key(slot, context.temp_allocator))}
	read_into(l, ink.get(r, "sounds"), &me.sounds)
	put(l.db, &l.db.magic_effects, form, me)
}

@(private = "file")
effects_of :: proc(l: ^Links, r: ^ink.Record) -> []Magic_Effect_Ref {
	return read_each(l, ink.items(ink.get(r, "effects")), proc(l: ^Links, v: ^ink.Value) -> Magic_Effect_Ref {
		return {
			effect     = link_of(l, v, "effect", "magic_effect"),
			magnitude  = number_of(v, "magnitude"),
			area       = int_of(v, "area", u32),
			duration   = number_of(v, "duration"),
			conditions = read_conditions(l, ink.get(v, "conditions")),
		}
	})
}

// load_spell takes a scroll too: it has the same fields.
@(private = "file")
load_spell :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	scroll := ink.record_kind(r) != "spell"
	put(l.db, &l.db.spells, form, Spell {
		info = {
			cost          = int_of(r, "cost", u32),
			flags         = int_of(r, "flags", u32),
			type          = esm.Spell_Type(int_of(r, "spell_type", u32)),
			charge_time   = number_of(r, "charge_time"),
			cast_type     = ink.as_choice(ink.get(r, "cast_type"), &esm.CAST_TYPE_NAMES),
			delivery      = ink.as_choice(ink.get(r, "delivery"), &esm.DELIVERY_NAMES),
			cast_duration = number_of(r, "cast_duration"),
			range         = number_of(r, "range"),
		},
		half_cost_perk = link_of(l, r, "half_cost_perk", "perk"),
		scroll         = scroll,
		effects        = effects_of(l, r),
	})
	load_equip(l, r, form, .Scroll if scroll else .Spell)
}

@(private = "file")
load_consumable :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	load_base(l, r, form)
	switch record_type(r) {
	case "INGR": put(l.db, &l.db.ingredients, form, effects_of(l, r))
	case "SCRL": load_spell(l, r, form)
	case:        put(l.db, &l.db.potions, form, Potion{effects_of(l, r), ink.as_text(ink.get(r, "consumable_type")) == "poison"})
	}
}

@(private = "file")
load_enchantment :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	put(l.db, &l.db.enchantments, form, Enchantment {
		info = {
			cost          = int_of(r, "cost", u32),
			flags         = int_of(r, "flags", u32),
			cast_type     = ink.as_choice(ink.get(r, "cast_type"), &esm.CAST_TYPE_NAMES),
			charge_amount = int_of(r, "charge_amount", u32),
			delivery      = ink.as_choice(ink.get(r, "delivery"), &esm.DELIVERY_NAMES),
			type          = esm.Enchant_Type(int_of(r, "enchant_type", u32)),
			charge_time   = number_of(r, "charge_time"),
		},
		base_enchantment  = link_of(l, r, "base_enchantment", "enchantment"),
		worn_restrictions = link_of(l, r, "worn_restrictions", "form_list"),
		effects           = effects_of(l, r),
	})
}

@(private = "file")
load_shout :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	shout: [3]esm.Shout_Word
	words, spells, recovery := ink.items(ink.get(r, "words")), ink.items(ink.get(r, "spells")), ink.items(ink.get(r, "recovery"))
	for &w, i in shout {
		if i < len(words) {w.word = link(l, words[i])}
		if i < len(spells) {w.spell = link(l, spells[i], "spell")}
		if i < len(recovery) {w.recovery = ink.as_number(recovery[i])}
	}
	l.db.shouts[form] = shout
	load_equip(l, r, form, .Shout)
}

// ── perks ────────────────────────────────────────────────────────────────────

@(private = "file")
load_perk :: proc(l: ^Links, r: ^ink.Record, form: Form_ID) {
	put(l.db, &l.db.perks, form, Perk {
		name            = own_text(l, r, "name"),
		description     = own_text(l, r, "description"),
		next_rank       = link_of(l, r, "next_perk", "perk"),
		min_level       = int_of(r, "min_level", u8),
		num_ranks       = int_of(r, "num_ranks", u8),
		trait           = bool_of(r, "trait"),
		playable        = bool_of(r, "playable"),
		hidden          = bool_of(r, "hidden"),
		take_conditions = read_conditions(l, ink.get(r, "conditions")),
		entries         = read_each(l, ink.children(r, "perk_entry"), read_perk_entry),
	})
}

@(private = "file")
read_perk_entry :: proc(l: ^Links, r: ^ink.Record) -> (e: Perk_Entry) {
	kinds := [esm.Perk_Entry_Kind]string{.Quest = "quest", .Ability = "ability", .Entry_Point = "entry_point"}
	e = {
		kind     = ink.as_choice(ink.get(r, "entry_kind"), &kinds),
		rank     = int_of(r, "rank", u8),
		priority = int_of(r, "priority", u8),
		stage    = int_of(r, "stage", u8),
		text     = own_text(l, r, "text"),
		values   = {number_of(r, "value"), number_of(r, "value2")},
	}
	for field in ([?]string{"quest", "spell", "leveled_list"}) {
		if v := ink.get(r, field); v != nil {e.form = link(l, v, field)}
	}
	if e.kind != .Entry_Point {return}
	e.point = enum_from_key(Entry_Point, ink.as_text(ink.get(r, "entry_point"))) or_else {}
	e.function = enum_from_key(Perk_Function, ink.as_text(ink.get(r, "func"))) or_else {}
	if stat, has_stat := actor_value_number(ink.as_text(ink.get(r, "stat"))); has_stat {e.values = {f32(stat), e.values[0]}}
	tabs := make([dynamic]Perk_Tab, l.db.allocator)
	for field, tab in PERK_TABS {
		if v := ink.get(r, field); v != nil {append(&tabs, Perk_Tab{u8(tab), read_conditions(l, v)})}
	}
	shrink(&tabs)
	e.tabs = tabs[:]
	return
}
