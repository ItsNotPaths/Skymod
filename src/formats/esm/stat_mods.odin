package esm

// How an MGEF's archetype changes actor values, as Stat_Mods: the importer writes them into its record,
// and an effect with no record gets them here.

// Stat_Knob is which part of a stat a mod turns.
Stat_Knob :: enum u8 {
	Auto,     // the amount; the capacity when the mod recovers or its effect lasts
	Amount,   // the change stays
	Capacity, // held while the effect runs, gone when it ends
}

// Stat_Mod is one change an effect makes to an actor value: flat + scale * the effect's magnitude.
Stat_Mod :: struct {
	stat:           string, // an actor value's name
	knob:           Stat_Knob,
	flat, scale:    f32,
	taper_weight:   f32, // after its duration an amount goes on for taper_duration seconds, at
	taper_curve:    f32, // weight * (1 - time / taper_duration) ^ curve of its rate
	taper_duration: f32,
	detrimental:    bool, // it takes, not gives
	recover:        bool,
	on_caster:      bool,
}

// effect_stat_mods is what an MGEF does to actor values: mods[:count]. A status archetype holds a fixed
// value: calm and frenzy move Aggression past its range (below 0 is calmed), fear and rally Confidence.
effect_stat_mods :: proc(info: Magic_Effect_Info) -> (mods: [2]Stat_Mod, count: int) {
	m := Stat_Mod {
		stat        = av_name(info.primary_av),
		scale       = 1,
		detrimental = info.flags & MGEF_DETRIMENTAL != 0,
		recover     = info.flags & MGEF_RECOVER != 0,
	}
	if info.taper_duration > 0 && info.taper_weight != 0 {
		m.taper_weight, m.taper_curve, m.taper_duration = info.taper_weight, info.taper_curve, info.taper_duration
	}
	#partial switch info.archetype {
	case .Value_Modifier, .Peak_Value_Modifier, .Enhance_Weapon, .Accumulate_Magnitude:
		if m.stat != "" {return {m, {}}, 1}
	case .Dual_Value_Modifier:
		if m.stat == "" {return}
		second := m
		second.stat, second.scale = av_name(info.second_av), info.second_av_weight
		return {m, second}, 2 if second.stat != "" && second.scale != 0 else 1
	case .Absorb: // it moves only amounts
		if m.stat == "" || m.recover {return}
		m.knob = .Amount
		caster := m
		caster.detrimental, caster.on_caster = !m.detrimental, true
		return {m, caster}, 2
	case .Calm:
		return {status("Aggression", -3), {}}, 1
	case .Frenzy:
		return {status("Aggression", 3), {}}, 1
	case .Demoralize, .Turn_Undead:
		return {status("Confidence", -4), {}}, 1
	case .Rally:
		return {status("Confidence", 4), {}}, 1
	case .Paralysis:
		return {status("Paralysis", 1), {}}, 1
	case .Invisibility:
		return {status("Invisibility", 1), {}}, 1
	}
	return
}

@(private = "file")
status :: proc(stat: string, value: f32) -> Stat_Mod {return {stat = stat, knob = .Capacity, flat = value}}

// av_name is an actor value's name by its index, "" for none.
av_name :: proc(index: i32) -> string {
	return AV_NAMES[index] if index >= 0 && index < ACTOR_VALUE_COUNT else ""
}
