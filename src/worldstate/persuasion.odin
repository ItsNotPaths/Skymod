package worldstate

// Persuasion, intimidation, and bribery math and saved state.

import "../formid"
import "../gamedb"

Persuasion_Kind :: enum u8 {
	Intimidated,
	Bribed,
}

Persuasion_State :: struct {
	kind:      Persuasion_Kind,
	until_day: i64,
}

@(private = "file", rodata)
CONFIDENCE_GMSTS := [5]struct {
	name: string,
	def:  f32,
} {
	{"fIntimidateConfidenceMultCowardly", 0.0},
	{"fIntimidateConfidenceMultCautious", 0.5},
	{"fIntimidateConfidenceMultAverage", 1.0},
	{"fIntimidateConfidenceMultBrave", 1.5},
	{"fIntimidateConfidenceMultFoolhardy", 100.0},
}

// bribe_amount returns the gold needed to bribe `target`, after `Mod_Bribe_Amount` perks.
bribe_amount :: proc(ws: ^World_State, db: ^gamedb.DB, target: Form_ID) -> i32 {
	if target == 0 {return 0}
	raw := calc(ws, .BribeCost,
		f64(actor_level(ws, db, ws.player)),
		f64(actor_level(ws, db, target)),
		f64(av_current(ws, db, ws.player, "Speechcraft")),
		f64(av_current(ws, db, target, "Speechcraft")),
		f64(av_current(ws, db, target, "Morality")),
		f64(gamedb.setting_float(db, "fBribeMoralityMult", 1.0)),
		f64(gamedb.setting_float(db, "fBribeNPCLevelMult", 0.1)),
		f64(gamedb.setting_float(db, "fBribeSpeechcraftMult", 0.03)),
		f64(gamedb.setting_float(db, "fBribeCostCurve", 1.5)),
		f64(gamedb.setting_float(db, "fBribeScale", 1.0)),
	)
	return perk_bribe_amount(ws, db, target, f32(raw))
}

// will_bribe_succeed reports if the player holds enough gold to bribe `target`.
will_bribe_succeed :: proc(ws: ^World_State, db: ^gamedb.DB, target: Form_ID) -> bool {
	if target == 0 {return false}
	return inv_count(ws, db, ws.player, formid.GOLD) >= bribe_amount(ws, db, target)
}

// will_intimidate_succeed reports if the player's intimidation score meets `target`'s threshold.
will_intimidate_succeed :: proc(ws: ^World_State, db: ^gamedb.DB, target: Form_ID) -> bool {
	if target == 0 {return false}
	raw_score := f32(calc(ws, .IntimidateScore,
		f64(actor_level(ws, db, ws.player)),
		f64(av_current(ws, db, ws.player, "Speechcraft")),
		f64(av_current(ws, db, target, "Speechcraft")),
		f64(gamedb.setting_float(db, "fIntimidateSpeechcraftCurve", 1.5)),
	))
	score := perk_player_intimidation(ws, db, target, raw_score)
	tier := clamp(int(av_current(ws, db, target, "Confidence")), 0, len(CONFIDENCE_GMSTS) - 1)
	g := CONFIDENCE_GMSTS[tier]
	conf_mult := gamedb.setting_float(db, g.name, g.def)
	threshold := f32(calc(ws, .IntimidateThreshold, f64(actor_level(ws, db, target)), f64(conf_mult)))
	return score >= threshold
}

set_bribed :: proc(ws: ^World_State, db: ^gamedb.DB, actor: Form_ID, on: bool) {
	set_persuaded(ws, db, actor, .Bribed, "iAINumberDaysToStayBribed", STORY_BRIBE, on)
}

is_bribed :: proc(ws: ^World_State, actor: Form_ID) -> bool {
	return is_persuaded(ws, actor, .Bribed)
}

set_intimidated :: proc(ws: ^World_State, db: ^gamedb.DB, actor: Form_ID, on: bool) {
	set_persuaded(ws, db, actor, .Intimidated, "iAINumberDaysToStayIntimidated", STORY_INTIMIDATE, on)
}

is_intimidated :: proc(ws: ^World_State, actor: Form_ID) -> bool {
	return is_persuaded(ws, actor, .Intimidated)
}

@(private = "file")
set_persuaded :: proc(ws: ^World_State, db: ^gamedb.DB, actor: Form_ID, kind: Persuasion_Kind, gmst: string, event: Story_Type, on: bool) {
	if actor == 0 {return}
	if !on {
		if st, ok := ws.persuaded[actor]; ok && st.kind == kind {delete_key(&ws.persuaded, actor)}
		return
	}
	days := i64(gamedb.setting_float(db, gmst, 1))
	ws.persuaded[actor] = {kind = kind, until_day = current_day(ws) + days}
	queue_story_event(ws, {type = event, ref1 = actor})
}

@(private = "file")
is_persuaded :: proc(ws: ^World_State, actor: Form_ID, kind: Persuasion_Kind) -> bool {
	st, ok := ws.persuaded[actor]
	return ok && st.kind == kind && current_day(ws) <= st.until_day
}
