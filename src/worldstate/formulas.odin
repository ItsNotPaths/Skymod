package worldstate

// Named formulas: engine gameplay math, overridden by inklib `formula` records. GMSTs enter as
// named variables so GMST edits still update default formulas while formula records replace math.

import "core:log"
import "../formula"

Formula_Name :: enum u8 {
	ZoneLevel,           // pc, min, max, level
	SkillXPToNext,       // level, mult, offset, curve
	SkillUseXP,          // xp, mult, offset
	PlayerXPFromSkill,   // level, per_rank
	PlayerXPToNext,      // level, base, mult
	BribeCost,           // player_level, target_level, player_speech, target_speech, morality, morality_mult, npc_level_mult, speech_mult, curve, scale
	IntimidateScore,     // player_level, player_speech, target_speech, curve
	IntimidateThreshold, // target_level, confidence_mult
	TemperHealth,        // skill, cond_factor, min_health, max_health
	TemperWeaponBonus,   // health, min_health, max_health, weapon_max
	TemperArmorBonus,    // health, min_health, max_health, armor_max, is_cuirass
	TemperValue,         // value, health, max_health
	ConstructXP,         // value, count, exp, mult, offset
	TemperXP,            // value, old_health, new_health, exp, mult, offset, health_mult
	AlchemyPower,        // base, skill, init_mult, skill_factor, fortify
	AlchemyEffectCost,   // base_cost, magnitude, duration
	AlchemyXP,           // value
	EnchantPower,        // power, skill, skill_factor, skill_offset, skill_scale
	EnchantChargeCount,  // charge, cost
	DisenchantXP,        // cost, scale
	EnchantXP,           // base
}

Formula_Def :: struct {
	id:      string, // inklib formula record id (snake_case)
	vars:    []string,
	default: string,
}

FORMULAS := [Formula_Name]Formula_Def {
	.ZoneLevel           = {"zone_level", {"pc", "min", "max", "level"}, "level"},
	.SkillXPToNext       = {"skill_xp_to_next", {"level", "mult", "offset", "curve"}, "mult * level ^ curve + offset"},
	.SkillUseXP          = {"skill_use_xp", {"xp", "mult", "offset"}, "xp * mult + offset"},
	.PlayerXPFromSkill   = {"player_xp_from_skill", {"level", "per_rank"}, "level * per_rank"},
	.PlayerXPToNext      = {"player_xp_to_next", {"level", "base", "mult"}, "base + mult * level"},
	.BribeCost           = {
		"bribe_cost",
		{"player_level", "target_level", "player_speech", "target_speech", "morality", "morality_mult", "npc_level_mult", "speech_mult", "curve", "scale"},
		"max(player_level + target_level * npc_level_mult - (player_speech - target_speech - 100) * speech_mult, 0) ^ curve * scale * (morality * morality_mult + 1)",
	},
	.IntimidateScore     = {
		"intimidate_score",
		{"player_level", "player_speech", "target_speech", "curve"},
		"max((player_speech - target_speech) * 0.01 + 1, 0) ^ curve * player_level",
	},
	.IntimidateThreshold = {"intimidate_threshold", {"target_level", "confidence_mult"}, "target_level * confidence_mult"},
	.TemperHealth        = {
		"temper_health",
		{"skill", "cond_factor", "min_health", "max_health"},
		"max((((skill - 14) * cond_factor + 1) * 0.01) * (max_health - min_health) + min_health, 1)",
	},
	.TemperWeaponBonus   = {
		"temper_weapon_bonus",
		{"health", "min_health", "max_health", "weapon_max"},
		"select(health >= min_health, max((health - min_health) / max(max_health - min_health, 0.0001) * (weapon_max - 1) + 1, 0), 0)",
	},
	.TemperArmorBonus    = {
		"temper_armor_bonus",
		{"health", "min_health", "max_health", "armor_max", "is_cuirass"},
		"select(health >= min_health, max((health - min_health) / max(max_health - min_health, 0.0001) * (armor_max - 1) + 1, 0) * select(is_cuirass, 2, 1), 0)",
	},
	.TemperValue         = {
		"temper_value",
		{"value", "health", "max_health"},
		"select(max_health > 1, value * (1 + max(health - 1, 0) / (max_health - 1)), value)",
	},
	.ConstructXP         = {
		"construct_xp",
		{"value", "count", "exp", "mult", "offset"},
		"max(value * count, 1) ^ exp * mult + offset",
	},
	.TemperXP            = {
		"temper_xp",
		{"value", "old_health", "new_health", "exp", "mult", "offset", "health_mult"},
		"(max(value, 1) ^ exp * mult + offset) * max(new_health - old_health, 0) * health_mult",
	},
	.AlchemyPower        = {
		"alchemy_power",
		{"base", "skill", "init_mult", "skill_factor", "fortify"},
		"base * init_mult * (1 + (skill_factor - 1) * skill * 0.01) * (1 + fortify * 0.01)",
	},
	.AlchemyEffectCost   = {
		"alchemy_effect_cost",
		{"base_cost", "magnitude", "duration"},
		"floor(base_cost * max(magnitude, 1) ^ 1.1 * select(duration > 0, (duration / 10) ^ 1.1, 1))",
	},
	.AlchemyXP           = {"alchemy_xp", {"value"}, "max(value, 0)"},
	.EnchantPower        = {
		"enchant_power",
		{"power", "skill", "skill_factor", "skill_offset", "skill_scale"},
		"(skill * 0.01 * (skill_factor - 1) * max((skill - skill_offset) * skill_scale, 0.01) + 1) * power",
	},
	.EnchantChargeCount  = {"enchant_charge_count", {"charge", "cost"}, "select(cost > 0, floor(charge / cost), 0)"},
	.DisenchantXP        = {"disenchant_xp", {"cost", "scale"}, "max(cost, 0) * scale"},
	.EnchantXP           = {"enchant_xp", {"base"}, "base"},
}

formula_by_id :: proc(id: string) -> (Formula_Name, bool) {
	for def, name in FORMULAS {
		if def.id == id {return name, true}
	}
	return {}, false
}

// calc evaluates a named formula; `values` follow its variables.
calc :: proc(ws: ^World_State, name: Formula_Name, values: ..f64) -> f64 {
	return formula.eval(ws.content.formulas[name], values)
}

// set_formula replaces a named formula; on a bad source it warns and keeps the old one.
set_formula :: proc(ws: ^World_State, name: Formula_Name, src: string) -> bool {
	return set_formula_lets(ws, name, src, nil)
}

// set_formula_lets replaces a named formula with optional `let` steps.
set_formula_lets :: proc(ws: ^World_State, name: Formula_Name, src: string, lets: []formula.Binding) -> bool {
	f, err := formula.compile_with_lets(src, FORMULAS[name].vars, lets)
	if err != "" {
		log.warnf("records: formula %v %q: %s (variables %v)", name, src, err, FORMULAS[name].vars)
		return false
	}
	formula.destroy(&ws.content.formulas[name])
	ws.content.formulas[name] = f
	return true
}

@(private)
init_formulas :: proc(c: ^Content_DB) {
	for def, name in FORMULAS {
		f, err := formula.compile(def.default, def.vars)
		assert(err == "", "a default formula does not compile")
		c.formulas[name] = f
	}
}
