package unit_tests

// Requirement tests for the base forms, magic, visuals, sounds, settings and script fragments of the inklib
// records: the game's database is the same from the records as from the plugin.

import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "../../src/formats/esm"
import "../../src/gamedb"
import conv "../../src/installer/converters"

@(private = "file")
Form :: enum u32 {
	Hand = 0x801, // EQUP
	Torch,
	Lamp,
	Lever,
	Gate,
	Wall,
	Bench,
	Rest,
	Tome,
	Primer,
	Flower,
	Pine,
	Herb,
	Chest,
	Sword,
	Drink,
	Scroll,
	Arrow,
	Fire,
	Burn,
	Bolt,
	Fear,
	Word,
	Armsman,
	Armsman2,
	One_Handed,
	Loot,
	Shader,
	Art,
	Imod,
	Impact,
	Impacts,
	Visual,
	Sound,
	Marker,
	Category,
	Output,
	Space,
	Music,
	Track,
	Setting_F,
	Setting_I,
	Setting_B,
	Setting_S,
	Tip,
	Defaults,
	Anna,
	Bert,
	Friends,
	Family,
	Quest,
	Topic,
	Line,
	Dust, // SPGD
	Texture,
	Stone, // MATT
}

@(private = "file")
id_of :: proc(f: Form) -> gamedb.Form_ID {return gamedb.Form_ID(f)}

@(private = "file")
link :: proc(tag: string, f: Form) -> []u8 {return sub(tag, raw(f))}

@(private = "file")
text :: proc(tag, value: string) -> []u8 {return sub(tag, zstr(value))}

@(private = "file")
record :: proc(type: string, f: Form, name: string, fields: ..[]u8) -> []u8 {return rec(type, u32(f), edid(name), cat(..fields))}

// ramp is `n` floats that all differ, for a block whose every field must come through.
@(private = "file")
ramp :: proc(n: int) -> []u8 {
	out := make([dynamic]u8, context.temp_allocator)
	for i in 0 ..< n {append(&out, ..raw(f32(i) + 0.1))}
	return out[:]
}

@(private = "file")
wide :: proc(s: string) -> []u8 {return cat(raw(u16(len(s))), transmute([]u8)s)}

@(private = "file")
vmad :: proc(script: string, fragments: ..[]u8) -> []u8 {
	return sub("VMAD", raw([3]i16{5, 2, 1}), wide(script), {0}, raw(u16(0)), cat(..fragments))
}

@(private = "file")
mnam :: proc(paths: ..string) -> []u8 {
	out := make([]u8, esm.LOD_MODELS * 260, context.temp_allocator)
	for p, i in paths {copy(out[i * 260:], p)}
	return sub("MNAM", out)
}

@(private = "file")
effect :: proc(magnitude: f32) -> []u8 {return cat(link("EFID", .Burn), sub("EFIT", raw(magnitude), raw([2]u32{3, 7})))}

@(private = "file")
spit :: proc(cost: u32, half_cost: Form) -> []u8 {
	return sub("SPIT", raw([3]u32{cost, 1, 0}), raw(f32(0.5)), raw([2]u32{1, 2}), raw([2]f32{4, 5}), raw(half_cost))
}

@(private = "file")
destruction :: proc() -> []u8 {
	return cat(sub("DEST", raw(i32(90)), {2, 0, 0, 0}),
		sub("DSTD", {50, 0, 1, 2}, raw(i32(6)), raw([2]Form{.Fire, .Dust}), raw(i32(3))), text("DMDL", "broken\\half.nif"), sub("DSTF"),
		sub("DSTD", {0, 1, 2, 4}, raw(i32(0)), raw([2]u32{}), raw(i32(0))), sub("DSTF"))
}

@(private = "file")
base_plugin :: proc() -> []u8 {
	box := sub("OBND", raw([6]i16{-10, -20, -30, 10, 20, 40}))
	light := proc(carried: bool) -> []u8 {return sub("DATA", raw([3]u32{60, 512, 0}), raw(u32(esm.LIGH_CAN_BE_CARRIED if carried else 0)), ramp(4), raw(u32(5)), raw(f32(1)))}
	person := sub("ACBS", raw(u32(0)), raw([2]i16{0, 0}), raw(i16(3)), raw([2]u16{1, 1}), make([]u8, 10, context.temp_allocator))
	return plugin_file({}, cat(
		record("EQUP", .Hand, "Hand"),
		record("LIGH", .Torch, "Torch", text("MODL", "torch.nif"), light(true), link("SNAM", .Sound), link("ETYP", .Hand)),
		record("LIGH", .Lamp, "Lamp", light(false)),
		record("ACTI", .Lever, "Lever", box, text("MODL", "lever.nif"), destruction(), link("SNAM", .Sound), link("VNAM", .Marker)),
		record("DOOR", .Gate, "Gate", text("MODL", "gate.nif"), link("SNAM", .Sound), link("ANAM", .Marker)),
		record("STAT", .Wall, "Wall", box, text("MODL", "wall.nif"), mnam("wall_lod_0.nif", "wall_lod_1.nif")),
		record("FURN", .Bench, "Bench", text("MODL", "bench.nif"), sub("WBDT", {2, 0xFF})),
		record("FURN", .Rest, "Rest", text("MODL", "rest.nif"), sub("WBDT", {0, 0xFF})),
		record("BOOK", .Tome, "Tome", sub("DATA", {4, 0, 0, 0}, raw(Form.Bolt), raw(i32(50)), raw(f32(1)))),
		record("BOOK", .Primer, "Primer", sub("DATA", {1, 0, 0, 0}, raw(u32(6)), raw(i32(25)), raw(f32(2)))),
		record("FLOR", .Flower, "Flower", text("MODL", "flower.nif"), link("PFIG", .Herb), link("SNAM", .Sound)),
		record("TREE", .Pine, "Pine", text("MODL", "pine.nif"), link("PFIG", .Herb))),
		cat(record("INGR", .Herb, "Herb", text("MODL", "herb.nif"), link("YNAM", .Sound), sub("DATA", raw(i32(3)), raw(f32(0.1))), effect(2)),
		record("CONT", .Chest, "Chest", text("MODL", "chest.nif"), destruction(), link("SNAM", .Sound), link("QNAM", .Marker), sub("CNTO", raw(Form.Herb), raw(i32(2))), sub("DATA", {0, 0, 0, 0, 0})),
		record("WEAP", .Sword, "Sword", box, text("MODL", "sword.nif"), link("YNAM", .Sound), link("NAM9", .Sound), link("NAM8", .Marker), sub("DATA", raw(i32(25)), raw(f32(9)), raw(u16(7)))),
		record("ALCH", .Drink, "Drink", text("MODL", "drink.nif"), sub("DATA", raw(f32(0.5))), sub("ENIT", raw(i32(20)), raw(u32(0)), raw([2]u32{}), raw(Form.Sound)), effect(9)),
		record("SCRL", .Scroll, "Scroll", text("MODL", "scroll.nif"), link("ETYP", .Hand), sub("DATA", raw(i32(30)), raw(f32(0.5))), spit(12, .Armsman), effect(4))),
		cat(record("PROJ", .Arrow, "Arrow", text("MODL", "arrow.nif"), sub("DATA", raw([2]u16{3, 1}), ramp(8), raw(Form.Fire), ramp(12))),
		record("HAZD", .Fire, "Fire", text("MODL", "fire.nif"), sub("DATA", raw(u32(2)), ramp(4), raw(u32(1)), raw(Form.Bolt))),
		record("MGEF", .Burn, "Burn", text("DNAM", "It burns."), sub("SNDD", raw(u32(3)), raw(Form.Sound), raw(u32(5)), raw(Form.Marker)),
			sub("DATA", raw(u32(0x8001)), raw(f32(1.5)), raw([3]i32{0, 20, 41}), make([]u8, 72, context.temp_allocator), raw(u32(1)), make([]u8, 56, context.temp_allocator))),
		record("SPEL", .Bolt, "Bolt", link("ETYP", .Hand), spit(40, .Armsman), effect(10), global_ctda(.Equal, {}, transmute(u32)f32(1), 0, .Subject)),
		record("SHOU", .Fear, "Fear", link("ETYP", .Hand), sub("SNAM", raw([2]Form{.Word, .Bolt}), raw(f32(20))), sub("SNAM", raw(u32(0)), raw(Form.Bolt), raw(f32(5)))),
		rec("WOOP", u32(Form.Word), edid("Word")),
		record("PERK", .Armsman, "Armsman", vmad("ArmsmanPerk", {2}, wide("ArmsmanFragments"), raw(u16(1)), raw(u16(0)), raw(u16(0)), {0}, wide("ArmsmanFragments"), wide("Fragment_0")),
			text("FULL", "Armsman"), text("DESC", "Hits harder."), sub("DATA", {0, 20, 1, 1, 0}), link("NNAM", .Armsman2),
			sub("PRKE", {2, 1, 9}), sub("DATA", {u8(gamedb.Entry_Point.Mod_Attack_Damage), u8(gamedb.Perk_Function.Multiply_Value), 1}), sub("EPFT", {1}), sub("EPFD", raw(f32(1.2))), sub("PRKF"),
			sub("PRKE", {1, 0, 0}), link("DATA", .Bolt), sub("PRKF")),
		record("PERK", .Armsman2, "Armsman2", sub("DATA", {0, 40, 1, 1, 0})),
		record("AVIF", .One_Handed, "AVOneHanded", text("DESC", "Blades."), sub("AVSK", ramp(4)),
			sub("PNAM", raw(u32(0))), sub("FNAM", raw(u32(1))), sub("XNAM", raw(u32(0))), sub("YNAM", raw(u32(0))), sub("HNAM", raw(f32(0))), sub("VNAM", raw(f32(0))), sub("CNAM", raw(u32(4))), sub("INAM", raw(u32(0))),
			link("PNAM", .Armsman), sub("FNAM", raw(u32(1))), sub("XNAM", raw(u32(2))), sub("YNAM", raw(u32(1))), sub("HNAM", raw(f32(0.25))), sub("VNAM", raw(f32(-0.5))), sub("INAM", raw(u32(4))))),
		cat(record("EFSH", .Shader, "Shader", text("ICON", "fill.dds"), text("NAM8", "palette.dds"), sub("DATA", ramp(61), raw(Form.Texture), ramp(15), raw(Form.Sound), ramp(22))),
		record("ARTO", .Art, "Art", text("MODL", "art.nif"), sub("DNAM", raw(u32(1)))),
		record("IMAD", .Imod, "Imod", sub("DNAM", raw(u32(1)), raw(f32(2.5)), make([]u8, 192, context.temp_allocator), raw(u32(1)), ramp(2), make([]u8, 12, context.temp_allocator), {1, 2, 0, 0}),
			sub("\x02IAD", ramp(4)), sub("@IAD", ramp(2)), sub("TNAM", ramp(10)), sub("NAM3", ramp(5))),
		record("IPCT", .Impact, "Impact", text("MODL", "impact.nif"), sub("DATA", raw(f32(3)), raw(u32(1)), ramp(2), raw(u32(2)), {1, 1, 0, 0}),
			sub("DODT", ramp(7), {4, 3, 0, 0}, {10, 20, 30, 0}), link("DNAM", .Texture), link("SNAM", .Sound), link("NAM2", .Fire)),
		record("IPDS", .Impacts, "Impacts", sub("PNAM", raw([2]Form{.Stone, .Impact}))),
		record("RFCT", .Visual, "Visual", sub("DATA", raw([2]Form{.Art, .Shader}), raw(u32(gamedb.RFCT_ATTACH_TO_CAMERA)))),
		record("SPGD", .Dust, "Dust"), record("TXST", .Texture, "Texture"), record("MATT", .Stone, "Stone")),
		cat(record("SNDR", .Sound, "Sound", link("GNAM", .Category), link("ONAM", .Output), text("ANAM", "FX\\a.wav"), text("ANAM", "Sound\\FX\\B.wav"),
			sub("LNAM", {0, 0x10, 0, 0}), sub("BNAM", {10, 5, 128, 3}, raw(u16(250))), global_ctda(.Equal, {}, transmute(u32)f32(1), 0, .Subject)),
		record("SOUN", .Marker, "Marker", link("SDSC", .Sound)),
		record("SNCT", .Category, "Category", sub("VNAM", raw(u16(0)))),
		record("SOPM", .Output, "Output", sub("NAM1", {1, 0, 0, 0}), sub("MNAM", raw(u32(0))), sub("ANAM", raw(u32(0)), raw([2]f32{100, 2000}), {100, 70, 40, 10, 0, 0, 0, 0})),
		record("ASPC", .Space, "Space", link("SNAM", .Sound)),
		record("MUSC", .Music, "Music", sub("FNAM", raw(u32(3))), sub("PNAM", raw([2]u16{60, 0})), sub("WNAM", raw(f32(2))), link("TNAM", .Track)),
		record("MUST", .Track, "Track", sub("CNAM", raw(u32(0x23F678C3))), sub("FLTV", raw(f32(31))), sub("SNAM", raw([2]Form{.Track, .Track})), text("ANAM", "explore\\a.xwm"))),
		cat(record("GMST", .Setting_F, "fJumpHeight", sub("DATA", raw(f32(76)))), record("GMST", .Setting_I, "iZero", sub("DATA", raw(i32(0)))),
		record("GMST", .Setting_B, "bFlag", sub("DATA", raw(u32(1)))), record("GMST", .Setting_S, "sOk", text("DATA", "Okay")),
		record("LSCR", .Tip, "Tip", text("DESC", "Sleep well.")),
		record("DOBJ", .Defaults, "Defaults", sub("DNAM", transmute([]u8)string("PUSG"), raw(Form.Sound), transmute([]u8)string("DMWL"), raw(Form.Bolt), raw(u64(0)))),
		record("NPC_", .Anna, "Anna", person), record("NPC_", .Bert, "Bert", person),
		record("ASTP", .Family, "Family", sub("DATA", raw(u32(1)))),
		record("RELA", .Friends, "Friends", sub("DATA", raw([2]Form{.Bert, .Anna}), raw(u16(1)), {0, 0}, raw(Form.Family)))),
		record("QUST", .Quest, "Quest", vmad("QuestScript", {2}, raw(u16(1)), wide("QF_Quest"), raw([2]u16{10, 0}), raw(u32(2)), {1}, wide("QF_Quest"), wide("Fragment_7"),
			raw(u16(1)), raw([2]i16{0, 0}), raw(Form.Quest), raw([3]i16{5, 2, 1}), wide("AliasScript"), {0}, raw(u16(0))),
			sub("ALST", raw(u32(0))), text("ALID", "Hero"), sub("ALED")),
		record("DIAL", .Topic, "Topic", link("QNAM", .Quest)),
		grup(esm.GRUP_TOPIC_CHILDREN, u32(Form.Topic), info(u32(Form.Line), 0,
			vmad("LineScript", {2, 2}, wide("TIF_Line"), {0}, wide("TIF_Line"), wide("Fragment_0")))))
}

@(private = "file")
load_records_db :: proc(t: ^testing.T, fx: Import_Fixture, loc := #caller_location) -> (db: gamedb.DB) {
	records := open_import(t, fx, "base.esm", loc = loc)
	defer conv.close_records(&records) // the DB keeps no view of them
	gamedb.load_all_records(&db, records.state, records.forms, records.blobs_roots)
	return
}

@(test)
test_records_give_the_database_of_the_plugin :: proc(t: ^testing.T) {
	fx := start_import(t, "whole_db")
	defer finish_import(&fx)
	plugin := base_plugin()
	put_file(t, fx, "Base.esm", plugin)
	testing.expect_value(t, run_import(t, fx, "Base.esm").skipped, 0)

	want := gamedb.build_plugins(gamedb.resolve_load_order({{name = "Base.esm", data = plugin}}, context.temp_allocator))
	defer gamedb.destroy(&want)
	got := load_records_db(t, fx)
	defer gamedb.destroy(&got)
	// The records name more forms than the walk does.
	for text in db_differences(&want, &got, "form_by_edid", "known_forms") {testing.expect(t, false, text)}
	for form in want.known_forms {testing.expectf(t, gamedb.form_exists(&got, form), "the records do not know %v", Form(form))}
}

// What the comparison cannot see: that the plugin's values are there at all.
@(test)
test_records_base_forms_magic_and_scripts :: proc(t: ^testing.T) {
	fx := start_import(t, "base_forms")
	defer finish_import(&fx)
	put_file(t, fx, "Base.esm", base_plugin())
	run_import(t, fx, "Base.esm")
	db := load_records_db(t, fx)
	defer gamedb.destroy(&db)

	testing.expect_value(t, db.base_models[id_of(.Sword)], "sword.nif")
	testing.expect_value(t, db.base_lod[id_of(.Wall)][1], "wall_lod_1.nif")
	testing.expect_value(t, db.base_box[id_of(.Wall)], [2][3]f32{{-10, -20, -30}, {10, 20, 40}})
	testing.expect(t, db.doors[id_of(.Gate)] && db.trees[id_of(.Pine)] && len(db.doors) == 1, "doors and trees")
	testing.expect(t, db.furniture[id_of(.Bench)] && id_of(.Rest) in db.furniture && !db.furniture[id_of(.Rest)], "a bench and a seat")
	testing.expect_value(t, db.books[id_of(.Tome)], gamedb.Book{skill = -1, spell = id_of(.Bolt)})
	testing.expect_value(t, db.books[id_of(.Primer)].skill, 6)
	testing.expect_value(t, db.produce[id_of(.Flower)], id_of(.Herb))
	testing.expect_value(t, db.equip_slots[id_of(.Torch)].kind, gamedb.Equip_Kind.Light)
	testing.expect(t, db.equip_slots[id_of(.Torch)].etyp == id_of(.Hand) && id_of(.Lamp) not_in db.equip_slots, "only a carried light is equipped")
	broken := db.destructibles[id_of(.Chest)]
	testing.expect(t, broken.health == 90 && len(broken.stages) == 2 && broken.stages[0].model == "broken\\half.nif" && broken.stages[0].explosion == id_of(.Fire), "destruction")
	testing.expect_value(t, gamedb.base_sound(&db, id_of(.Gate), done = true), id_of(.Marker))

	testing.expect(t, db.spells[id_of(.Bolt)].info.cost == 40 && len(db.spells[id_of(.Bolt)].effects) == 1 && db.spells[id_of(.Scroll)].scroll, "spells")
	testing.expect_value(t, db.magic_effects[id_of(.Burn)].description, "It burns.")
	testing.expect_value(t, db.magic_effects[id_of(.Burn)].sounds[gamedb.Effect_Sound(3)], id_of(.Sound))
	testing.expect(t, db.potions[id_of(.Drink)].effects[0].magnitude == 9 && len(db.ingredients[id_of(.Herb)]) == 1, "potions and ingredients")
	testing.expect_value(t, db.shouts[id_of(.Fear)][0], esm.Shout_Word{id_of(.Word), id_of(.Bolt), 20})
	perk := db.perks[id_of(.Armsman)]
	testing.expect(t, perk.min_level == 20 && perk.next_rank == id_of(.Armsman2) && len(perk.entries) == 2 && perk.entries[1].form == id_of(.Bolt), "a perk")
	testing.expect_value(t, len(db.perk_trees[id_of(.One_Handed)]), 2)

	quest := db.form_scripts[id_of(.Quest)]
	testing.expect(t, len(quest.scripts) == 1 && len(quest.aliases) == 1 && quest.aliases[0].scripts[0].name == "AliasScript", "quest and alias scripts")
	testing.expect(t, quest.frag_file == "QF_Quest" && len(quest.fragments) == 1, "quest fragments")
	if len(quest.fragments) == 1 {testing.expect_value(t, quest.fragments[0], esm.Script_Fragment{index = 10, item = 2, script = "QF_Quest", function = "Fragment_7"})}
	for f in ([]Form{.Line, .Armsman}) {testing.expect_value(t, len(db.form_scripts[id_of(f)].fragments), 1)}
}

@(test)
test_records_visuals_sounds_and_settings :: proc(t: ^testing.T) {
	fx := start_import(t, "assets")
	defer finish_import(&fx)
	put_file(t, fx, "Base.esm", base_plugin())
	run_import(t, fx, "Base.esm")
	put_authored(t, fx, "tweak", `{"masters": ["base"], "records": [
		{"verb": "patch", "kind": "game_setting", "id": "base/fjumpheight", "val_float": 200},
		{"verb": "patch", "kind": "sound_category", "id": "base/category", "volume": 0.5}]}`)
	db := load_records_db(t, fx)
	defer gamedb.destroy(&db)

	testing.expect_value(t, db.effect_shaders[id_of(.Shader)].membrane_palette, "palette.dds")
	testing.expect(t, db.effect_shaders[id_of(.Shader)].data.fill.ramp.fade_in != 0, "shader data")
	testing.expect_value(t, db.art_objects[id_of(.Art)], gamedb.Art_Object{"art.nif", .Magic_Hit})
	testing.expect_value(t, len(db.imods[id_of(.Imod)].curves[.Bloom_Threshold_Mult]), 2)
	testing.expect(t, db.impacts[id_of(.Impact)].has_decal && db.impacts[id_of(.Impact)].hazard == id_of(.Fire), "an impact")
	testing.expect_value(t, db.impact_sets[id_of(.Impacts)][0], gamedb.Impact_Entry{id_of(.Stone), id_of(.Impact)})
	testing.expect_value(t, db.projectiles[id_of(.Arrow)].explosion, id_of(.Fire))
	testing.expect_value(t, db.hazards[id_of(.Fire)].spell, id_of(.Bolt))

	sound := db.sounds[db.sound_by_edid["sound"]]
	testing.expect(t, len(sound.files) == 2 && sound.files[0] == "sound\\fx\\a.wav" && sound.loop == .Envelope_Fast && len(sound.conditions) == 1, "a sound")
	testing.expect_value(t, db.sound_markers[id_of(.Marker)], id_of(.Sound))
	testing.expect_value(t, db.sound_categories[id_of(.Category)].volume, 0.5) // the authored mod's
	testing.expect_value(t, db.acoustic_loops[id_of(.Space)], id_of(.Sound))
	testing.expect_value(t, db.music_types[id_of(.Music)].tracks[0], id_of(.Track))
	testing.expect_value(t, db.music_tracks[id_of(.Track)].kind, gamedb.Music_Track{kind = .Palette}.kind)

	testing.expect_value(t, db.settings["fjumpheight"].(f32), 200) // the authored mod's
	testing.expect_value(t, db.settings["izero"].(i32), 0)
	testing.expect_value(t, db.settings["bflag"].(bool), true)
	testing.expect_value(t, db.settings["sok"].(string), "Okay")
	testing.expect(t, len(db.load_tips) == 1 && db.load_tips[0] == "Sleep well.", "a tip")
	testing.expect_value(t, gamedb.default_object(&db, "PUSG"), id_of(.Sound))
	tie, tied := gamedb.relationship(&db, id_of(.Anna), id_of(.Bert))
	testing.expect(t, tied && tie.rank == 3 && gamedb.association_is_family(&db, tie.association), "a relationship")
}

// A plugin's default objects change only the keys that they name.
@(test)
test_records_default_objects_add_up :: proc(t: ^testing.T) {
	fx := start_import(t, "defaults")
	defer finish_import(&fx)
	objects :: proc(key: string, form: Form) -> []u8 {return record("DOBJ", .Defaults, "Defaults", sub("DNAM", transmute([]u8)key, raw(form)))}
	put_file(t, fx, "Base.esm", base_plugin())
	put_file(t, fx, "One.esp", plugin_file({"Base.esm"}, objects("PUSG", .Marker)))
	put_file(t, fx, "Two.esp", plugin_file({"Base.esm"}, objects("NEWK", .Sound)))
	run_import(t, fx, "Base.esm", "One.esp", "Two.esp")
	records := open_import(t, fx, "base.esm", "one.esp", "two.esp")
	defer conv.close_records(&records)
	db: gamedb.DB
	defer gamedb.destroy(&db)
	gamedb.load_all_records(&db, records.state, records.forms, records.blobs_roots)
	for want in ([]struct {key: string, form: Form} {{"DMWL", .Bolt}, {"PUSG", .Marker}, {"NEWK", .Sound}}) {
		testing.expect_value(t, gamedb.default_object(&db, want.key), id_of(want.form))
	}
}

// A mod is one file, and the game needs no plugin to load it: each records folder brings its own mods.
@(test)
test_records_boot_from_folders_without_plugins :: proc(t: ^testing.T) {
	fx := start_import(t, "boot")
	defer finish_import(&fx)
	put_file(t, fx, "Base.esm", base_plugin())
	run_import(t, fx, "Base.esm")
	os.remove_all(fx.data)
	infos, _ := os.read_all_directory_by_path(fx.out, context.temp_allocator)
	mods := 0
	for fi in infos {if strings.has_suffix(fi.name, ".json") {mods += 1}}
	testing.expect_value(t, mods, 1)
	boot, _ := filepath.join({fx.out, "boot"}, context.temp_allocator)
	testing.expect(t, !os.exists(boot), "no second copy of the records")

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	defer mem.tracking_allocator_destroy(&track)
	{
		context.allocator = mem.tracking_allocator(&track)
		db := gamedb.open_plugins({{name = "Base.esm", self_slot = 7}})
		defer gamedb.destroy(&db)
		records, opened := conv.open_records({fx.out}, gamedb.plugin_order(&db))
		testing.expect(t, opened, "open the records")
		defer conv.close_records(&records)
		steps := 0
		for _ in 0 ..< 2 {gamedb.load_all_records(&db, records.state, records.forms, records.blobs_roots, &steps)}
		testing.expect_value(t, steps, 2 * len(gamedb.RECORD_FILLS))
		sword := gamedb.Form_ID(7) << 32 | id_of(.Sword)
		testing.expect_value(t, db.base_models[sword], "sword.nif") // in the slot that saves know
		testing.expect_value(t, len(db.load_tips), 1)
		testing.expect_value(t, len(db.settings), 4)
	}
	for _, leak in track.allocation_map {testing.expectf(t, false, "%v leaks %d bytes", leak.location, leak.size)}
	testing.expect_value(t, len(track.bad_free_array), 0)
}

// Disabled plugins stay out of `forms`, long hex ids do not dangle, and a DB keeps its own allocator.
@(test)
test_records_open_edge_cases_and_db_allocator :: proc(t: ^testing.T) {
	fx := start_import(t, "open_edges")
	defer finish_import(&fx)
	put_file(t, fx, "Base.esm", base_plugin())
	run_import(t, fx, "Base.esm")

	// Write a disabled plugin's .ids/.json and a long-hex .ids for an active plugin.
	off_json, _ := filepath.join({fx.out, "off.json"}, context.temp_allocator)
	off_ids, _ := filepath.join({fx.out, "off.ids"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(off_json, transmute([]u8)string(`{"masters": [], "records": []}`)) == nil, "write off json")
	testing.expect(t, os.write_entire_file(off_ids, transmute([]u8)string("Off.esp\n00000801\tweapon\toff/sword\n")) == nil, "write off ids")

	long_json, _ := filepath.join({fx.out, "long.json"}, context.temp_allocator)
	long_ids, _ := filepath.join({fx.out, "long.ids"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(long_json, transmute([]u8)string(`{"masters": [], "records": [{"verb": "define", "kind": "keyword", "id": "long/a", "editor_id": "LongA"}, {"verb": "define", "kind": "keyword", "id": "long/b", "editor_id": "LongB"}]}`)) == nil, "write long json")
	testing.expect(t, os.write_entire_file(long_ids, transmute([]u8)string("Long.esp\n00000801\tkeyword\tlong/a\n00000802\tkeyword\tlong/b\n\n")) == nil, "write long ids")

	db_track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&db_track, context.allocator)
	defer mem.tracking_allocator_destroy(&db_track)
	{
		// Build DB in db_track, then call load_all_records under the outer allocator.
		db := gamedb.open_plugins({{name = "Base.esm", self_slot = 0}, {name = "Long.esp", self_slot = 2}}, mem.tracking_allocator(&db_track))
		defer gamedb.destroy(&db)
		records, opened := conv.open_records({fx.out}, gamedb.plugin_order(&db))
		testing.expect(t, opened, "open records")
		defer conv.close_records(&records)
		testing.expect(t, "off/sword" not_in records.forms, "disabled plugin stays out of forms")
		testing.expect_value(t, records.forms["long/a"], "Long.esp:00000801")
		testing.expect_value(t, records.forms["long/b"], "Long.esp:00000802")

		gamedb.load_all_records(&db, records.state, records.forms, records.blobs_roots)
		testing.expect(t, "off.esp" not_in db.plugin_slots, "disabled plugin is not interned")
		testing.expect_value(t, db.keyword_by_edid["longa"], gamedb.Form_ID(2 << 32 | 0x801))
		testing.expect_value(t, db.keyword_by_edid["longb"], gamedb.Form_ID(2 << 32 | 0x802))
	}
	for _, leak in db_track.allocation_map {testing.expectf(t, false, "%v leaks %d bytes", leak.location, leak.size)}
	testing.expect_value(t, len(db_track.bad_free_array), 0)
}
