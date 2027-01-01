package crafting

// UI-agnostic crafting controller shared by ImGui (now) and Lua UI (later).
// Covers all four Skyrim crafting stations: Construct (forge/smelter/tanning/cookpot),
// Temper (grindstone/workbench), Alchemy (alchemy lab), and Enchant (arcane enchanter).

import "core:fmt"
import "core:strings"
import "../conditions"
import "../formats/esm"
import "../formid"
import "../gamedb"
import "../script"
import "../worldstate"

Form_ID :: formid.Form_ID

Mode :: enum u8 {
	Construct,
	Temper_Weapon,
	Temper_Armor,
	Alchemy,
	Enchant,
}

Session :: struct {
	bench_ref:       Form_ID,
	bench_base:      Form_ID,
	mode:            Mode,
	skill_index:     i32, // AV index (6..23), or -1 for skill-less benches
	category:        int,
	selected:        int,
	alchemy_picks:   [dynamic]Form_ID,
	enchant_item:    Form_ID,
	enchant_unit:    Form_ID,
	enchant_effects: [dynamic]Form_ID,
	enchant_soul:    Form_ID,
	slider:          f32, // 0..1 weapon enchant power vs charges
	custom_name:     string,
	status:          string,
}

Entry :: struct {
	id:       Form_ID, // recipe, base item, ingredient, enchantment, or soul gem
	unit:     Form_ID, // distinct unit id when applicable (0 = plain)
	label:    string,
	detail:   string,
	enabled:  bool,
	selected: bool,
}

Material_Line :: struct {
	item: Form_ID,
	name: string,
	have: i32,
	need: i32,
}

Effect_Line :: struct {
	name:   string,
	detail: string,
	known:  bool,
}

Preview :: struct {
	present:     bool,
	name:        string,
	subtitle:    string,
	value:       i32,
	next_value:  i32,
	weight:      f32,
	stat_label:  string,
	stat_before: f32,
	stat_after:  f32,
	materials:   []Material_Line,
	effects:     []Effect_Line,
	show_slider: bool,
	slider:      f32,
	charges:     i32,
	show_name:   bool,
	custom_name: string,
	can_craft:   bool,
	craft_label: string,
	reason:      string,
}

View :: struct {
	title:           string,
	mode:            Mode,
	skill_name:      string,
	skill_level:     i32,
	skill_progress:  f32,
	categories:      []string,
	active_category: int,
	entries:         []Entry,
	preview:         Preview,
	status:          string,
}

Action :: union {
	Act_Category,
	Act_Pick,
	Act_Slider,
	Act_Name,
	Act_Craft,
	Act_Clear,
}

Act_Category :: struct {index: int}
Act_Pick     :: struct {index: int}
Act_Slider   :: struct {value: f32}
Act_Name     :: struct {text: string}
Act_Craft    :: struct {}
Act_Clear    :: struct {}

open :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, bench_ref: Form_ID) -> (s: Session, ok: bool) {
	base := worldstate.ref_base(ws, db, bench_ref)
	if base == 0 {base = bench_ref}
	info, is_bench := gamedb.bench_info_of(db, base)
	if !is_bench {return}

	s.bench_ref = bench_ref
	s.bench_base = base
	s.skill_index = info.skill
	s.slider = 0.5
	#partial switch info.type {
	case .Create_Object:
		s.mode = .Construct
	case .Smithing_Weapon:
		s.mode = .Temper_Weapon
		if s.skill_index < 0 {s.skill_index = 10}
	case .Smithing_Armor:
		s.mode = .Temper_Armor
		if s.skill_index < 0 {s.skill_index = 10}
	case .Alchemy, .Alchemy_Exp:
		s.mode = .Alchemy
		if s.skill_index < 0 {s.skill_index = 16}
	case .Enchanting, .Enchanting_Exp:
		s.mode = .Enchant
		if s.skill_index < 0 {s.skill_index = 23}
	case:
		return
	}
	return s, true
}

destroy :: proc(s: ^Session) {
	delete(s.alchemy_picks)
	delete(s.enchant_effects)
	delete(s.custom_name)
	delete(s.status)
	s^ = {}
}

set_status :: proc(s: ^Session, msg: string) {
	delete(s.status)
	s.status = strings.clone(msg)
}

set_custom_name :: proc(s: ^Session, name: string) {
	delete(s.custom_name)
	s.custom_name = strings.clone(name)
}

// build_view produces a UI-ready snapshot (temp-allocated slices/strings).
build_view :: proc(s: ^Session, ws: ^worldstate.World_State, db: ^gamedb.DB) -> View {
	v := View {
		title  = bench_title(ws, db, s),
		mode   = s.mode,
		status = s.status,
	}
	fill_skill_bar(&v, ws, db, s.skill_index)
	switch s.mode {
	case .Construct:                    construct_view(s, ws, db, &v)
	case .Temper_Weapon, .Temper_Armor: temper_view(s, ws, db, &v)
	case .Alchemy:                      alchemy_view(s, ws, db, &v)
	case .Enchant:                      enchant_view(s, ws, db, &v)
	}
	return v
}

// apply returns true when an item was crafted or disenchanted.
apply :: proc(s: ^Session, c: ^script.Call, act: Action) -> bool {
	switch a in act {
	case Act_Category:
		if s.category != a.index {
			s.category = max(a.index, 0)
			s.selected = 0
		}
		return false
	case Act_Slider:
		s.slider = clamp(a.value, 0, 1)
		return false
	case Act_Name:
		set_custom_name(s, a.text)
		return false
	case Act_Clear:
		clear(&s.alchemy_picks)
		s.enchant_item = 0
		s.enchant_unit = 0
		clear(&s.enchant_effects)
		s.enchant_soul = 0
		set_custom_name(s, "")
		return false
	case Act_Pick:
		switch s.mode {
		case .Construct, .Temper_Weapon, .Temper_Armor: s.selected = max(a.index, 0)
		case .Alchemy:                                  alchemy_pick(s, c.ws, c.db, a.index)
		case .Enchant:                                  enchant_pick(s, c.ws, c.db, a.index)
		}
		return false
	case Act_Craft:
		switch s.mode {
		case .Construct:                    return construct_craft(s, c)
		case .Temper_Weapon, .Temper_Armor: return temper_craft(s, c)
		case .Alchemy:                      return alchemy_craft(s, c)
		case .Enchant:                      return enchant_craft(s, c)
		}
	}
	return false
}

// ── shared helpers ───────────────────────────────────────────────────────────

@(private)
bench_title :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, s: ^Session) -> string {
	if n := worldstate.display_name(ws, db, s.bench_base); n != "" {return n}
	switch s.mode {
	case .Construct:     return "Crafting"
	case .Temper_Weapon: return "Grindstone"
	case .Temper_Armor:  return "Workbench"
	case .Alchemy:       return "Alchemy Lab"
	case .Enchant:       return "Arcane Enchanter"
	}
	return "Crafting"
}

// materialize_unit ensures a distinct unit exists for `(base, unit)`, splitting a plain copy if needed.
@(private)
materialize_unit :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, holder, base, unit: Form_ID) -> Form_ID {
	if unit != 0 {
		if u, ok := ws.units[unit]; ok && u.holder == holder {return unit}
		return 0
	}
	if id := worldstate.split_unit(ws, db, holder, base); id != 0 {return id}
	for id in worldstate.held_units(ws, holder, base) {
		if !worldstate.unit_is_distinct(ws.units[id]) {return id}
	}
	return 0
}

@(private)
skill_name_for :: proc(idx: i32) -> string {
	if idx >= 6 && idx < 24 {return esm.AV_NAMES[idx]}
	return ""
}

@(private)
fill_skill_bar :: proc(v: ^View, ws: ^worldstate.World_State, db: ^gamedb.DB, skill_idx: i32) {
	name := skill_name_for(skill_idx)
	if name == "" {return}
	v.skill_name = name
	v.skill_level = i32(worldstate.av_current(ws, db, ws.player, name))
	if adv, ok := gamedb.skill_advance_av(name); ok {
		cur := worldstate.av_current(ws, db, ws.player, adv)
		if cost, open := worldstate.skill_level_cost(ws, db, ws.player, name); open && cost > 0 {
			v.skill_progress = clamp(cur / cost, 0, 1)
		}
	}
}

@(private)
has_materials :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, items: []gamedb.Content_Entry) -> bool {
	for e in items {
		if e.count > 0 && worldstate.inv_count(ws, db, ws.player, e.item) < e.count {return false}
	}
	return true
}

@(private)
build_material_lines :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, items: []gamedb.Content_Entry) -> []Material_Line {
	out := make([]Material_Line, len(items), context.temp_allocator)
	for e, i in items {
		name := worldstate.display_name(ws, db, e.item)
		if name == "" {name = fmt.tprintf("0x%08X", u32(e.item))}
		out[i] = {
			item = e.item,
			name = name,
			have = worldstate.inv_count(ws, db, ws.player, e.item),
			need = e.count,
		}
	}
	return out
}

@(private)
consume_materials :: proc(c: ^script.Call, items: []gamedb.Content_Entry) {
	for e in items {
		if e.count > 0 {script.move_items(c, {base = e.item, from = c.ws.player, count = e.count})}
	}
}

@(private)
queue_craft_event :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, bench_ref, created_form: Form_ID) {
	loc := worldstate.ref_location(ws, db, bench_ref)
	if loc == 0 {loc = worldstate.ref_location(ws, db, ws.player)}
	worldstate.queue_story_event(ws, {
		type      = worldstate.STORY_CRAFT,
		ref1      = bench_ref,
		location1 = loc,
		form      = created_form,
	})
}

@(private)
bench_recipes :: proc(db: ^gamedb.DB, bench_base: Form_ID) -> []Form_ID {
	out := make([dynamic]Form_ID, context.temp_allocator)
	seen := make(map[Form_ID]bool, context.temp_allocator)
	for kw in gamedb.keywords_of(db, bench_base) {
		for rid in gamedb.recipes_for_bench(db, kw) {
			if rid not_in seen {
				seen[rid] = true
				append(&out, rid)
			}
		}
	}
	return out[:]
}

@(private)
craft_cond_ctx :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, item: Form_ID = 0, unit: Form_ID = 0) -> conditions.Context {
	return {db = db, ws = ws, subject = ws.player, target = ws.player, tempering_item = item, tempering_unit = unit}
}

@(private)
item_label :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB, base: Form_ID, unit: Form_ID = 0) -> string {
	n := worldstate.unit_display_name(ws, db, base, unit)
	return n if n != "" else fmt.tprintf("0x%08X", u32(base))
}
