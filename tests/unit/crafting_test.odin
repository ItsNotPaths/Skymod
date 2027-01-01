package unit_tests

// Requirement tests for crafting (Construct, Temper, Alchemy, Enchant), item-tempering combat
// bonuses, EPTemperingItemIsEnchanted (CTDA 659), PlayerKnows, STORY_CRAFT (CRFT), and v4 saves.

import "core:math"
import "core:os"
import "core:path/filepath"
import "core:testing"
import "../../src/combat"
import "../../src/conditions"
import "../../src/crafting"
import "../../src/formats/esm"
import "../../src/formid"
import "../../src/gamedb"
import "../../src/records"
import "../../src/script"
import "../../src/worldstate"

@(private = "file")
setup_craft_world :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB) {
	worldstate.init(ws)
	worldstate.sim_enter()
	db.allocator = context.temp_allocator
	db.names = make(map[gamedb.Form_ID]string, context.temp_allocator)
	db.base_value = make(map[gamedb.Form_ID]i32, context.temp_allocator)
	db.base_weight = make(map[gamedb.Form_ID]f32, context.temp_allocator)
	db.keywords = make(map[gamedb.Form_ID][]gamedb.Form_ID, context.temp_allocator)
	db.keyword_edid = make(map[gamedb.Form_ID]string, context.temp_allocator)
	db.form_by_edid = make(map[string]gamedb.Form_ID, context.temp_allocator)
	db.equip_slots = make(map[gamedb.Form_ID]gamedb.Equip_Slot, context.temp_allocator)
	db.form_kinds = make(map[gamedb.Form_ID]gamedb.Form_Kind, context.temp_allocator)
	db.furniture = make(map[gamedb.Form_ID]bool, context.temp_allocator)
	db.benches = make(map[gamedb.Form_ID]gamedb.Bench_Info, context.temp_allocator)
	db.soul_gems = make(map[gamedb.Form_ID]gamedb.Soul_Gem, context.temp_allocator)
	db.recipes = make(map[gamedb.Form_ID]gamedb.Recipe, context.temp_allocator)
	db.recipes_by_bench = make(map[gamedb.Form_ID][dynamic]gamedb.Form_ID, context.temp_allocator)
	db.ingredients = make(map[gamedb.Form_ID][]gamedb.Magic_Effect_Ref, context.temp_allocator)
	db.enchantments = make(map[gamedb.Form_ID]gamedb.Enchantment, context.temp_allocator)
	db.magic_effects = make(map[gamedb.Form_ID]gamedb.Magic_Effect, context.temp_allocator)
	db.actor_value_info = make(map[gamedb.Form_ID]gamedb.Actor_Value_Info, context.temp_allocator)
	db.actor_value_by_index = make(map[i32]gamedb.Form_ID, context.temp_allocator)
	db.actors = make(map[gamedb.Form_ID]gamedb.Actor_Base, context.temp_allocator)
	db.ref_by_id = make(map[gamedb.Form_ID]gamedb.Ref, context.temp_allocator)
	db.settings = make(map[string]gamedb.Game_Setting, context.temp_allocator)

	// Register skill XP rates for Smithing (10), Alchemy (16), Enchanting (23).
	for idx in ([3]i32{10, 16, 23}) {
		av_form := gamedb.Form_ID(0x5000 + u32(idx))
		db.actor_value_by_index[idx] = av_form
		db.actor_value_info[av_form] = {index = idx, has_index = true, skill = {use_mult = 1, improve_mult = 1, improve_offset = 10}, has_skill = true}
	}
	db.actors[formid.PLAYER_BASE] = {}
	db.ref_by_id[ws.player] = {form_id = ws.player, base = formid.PLAYER_BASE}
}

@(private = "file")
teardown_craft_world :: proc(ws: ^worldstate.World_State, db: ^gamedb.DB) {
	worldstate.sim_leave()
	worldstate.destroy(ws)
}

@(test)
test_crafting_construct_forge_xp_and_story_event :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	db: gamedb.DB
	setup_craft_world(&ws, &db)
	defer teardown_craft_world(&ws, &db)

	KW_FORGE   :: gamedb.Form_ID(0x1001)
	BENCH_BASE :: gamedb.Form_ID(0x1002)
	BENCH_REF  :: gamedb.Form_ID(0x1003)
	INGOT      :: gamedb.Form_ID(0x1004)
	DAGGER     :: gamedb.Form_ID(0x1005)
	RECIPE     :: gamedb.Form_ID(0x1006)

	db.furniture[BENCH_BASE] = true
	db.benches[BENCH_BASE] = {type = .Create_Object, skill = 10}
	db.keywords[BENCH_BASE] = []gamedb.Form_ID{KW_FORGE}
	db.ref_by_id[BENCH_REF] = {form_id = BENCH_REF, base = BENCH_BASE}
	db.names[BENCH_BASE] = "Blacksmith Forge"
	db.names[INGOT] = "Iron Ingot"
	db.names[DAGGER] = "Iron Dagger"
	db.base_value[DAGGER] = 10
	db.form_kinds[DAGGER] = .Weapon
	db.equip_slots[DAGGER] = {kind = .Weapon, damage = 4}

	db.recipes[RECIPE] = {
		bench       = KW_FORGE,
		result      = DAGGER,
		quantity    = 1,
		ingredients = []gamedb.Content_Entry{{item = INGOT, count = 2}},
	}
	rlist := make([dynamic]gamedb.Form_ID, context.temp_allocator)
	append(&rlist, RECIPE)
	db.recipes_by_bench[KW_FORGE] = rlist

	// Override ConstructXP via inklib formula record to verify data-driven math.
	worldstate.av_set_base(&ws, ws.player, "Smithing", 15)
	loaded, lok := records.open_memory_editable({{"xp", `{"masters":[],"records":[{"verb":"define","kind":"formula","id":"construct_xp","expr":"value * count + 300"}]}`}})
	testing.expect(t, lok, "open formula mod")
	defer records.close_records(&loaded)
	worldstate.set_records(&ws.content, loaded.state)
	worldstate.load_magic(&ws, &db)

	s, ok := crafting.open(&ws, &db, BENCH_REF)
	testing.expect(t, ok, "open forge session")
	defer crafting.destroy(&s)

	// Without ingots, craft is disabled.
	v0 := crafting.build_view(&s, &ws, &db)
	testing.expect_value(t, len(v0.entries), 1)
	testing.expect(t, !v0.preview.can_craft, "cannot craft without ingots")

	// Give 2 ingots and craft.
	c := script.Call{ws = &ws, db = &db}
	script.move_items(&c, {base = INGOT, to = ws.player, count = 2})
	v1 := crafting.build_view(&s, &ws, &db)
	testing.expect(t, v1.preview.can_craft, "can craft with 2 ingots")
	testing.expect(t, crafting.apply(&s, &c, crafting.Act_Craft{}), "craft succeeds")

	testing.expect_value(t, worldstate.inv_count(&ws, &db, ws.player, INGOT), 0)
	testing.expect_value(t, worldstate.inv_count(&ws, &db, ws.player, DAGGER), 1)
	testing.expect(t, worldstate.av_base(&ws, &db, ws.player, "Smithing") > 15, "Smithing leveled from ConstructXP formula")

	// CRFT story event queued.
	saw_crft := false
	for e in ws.story_events {
		if e.type == worldstate.STORY_CRAFT && e.ref1 == BENCH_REF && e.form == DAGGER {saw_crft = true}
	}
	testing.expect(t, saw_crft, "STORY_CRAFT queued")

	// Clear borrowed slices/maps owned by test stack before teardown.
	db.keywords[BENCH_BASE] = nil
	db.recipes[RECIPE] = {}
}

@(test)
test_crafting_temper_ctda659_combat_and_save :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	db: gamedb.DB
	setup_craft_world(&ws, &db)
	defer teardown_craft_world(&ws, &db)

	KW_GRIND   :: gamedb.Form_ID(0x2001)
	KW_CUIRASS :: gamedb.Form_ID(0x2002)
	BENCH_BASE :: gamedb.Form_ID(0x2003)
	BENCH_REF  :: gamedb.Form_ID(0x2004)
	INGOT      :: gamedb.Form_ID(0x2005)
	SWORD      :: gamedb.Form_ID(0x2006)
	ENCH_SWORD :: gamedb.Form_ID(0x2007)
	ENCH_FORM  :: gamedb.Form_ID(0x2008)
	REC_SWORD  :: gamedb.Form_ID(0x2009)
	REC_ENCH   :: gamedb.Form_ID(0x200A)
	CUIRASS    :: gamedb.Form_ID(0x200B)
	BOOTS      :: gamedb.Form_ID(0x200C)

	db.furniture[BENCH_BASE] = true
	db.benches[BENCH_BASE] = {type = .Smithing_Weapon, skill = 10}
	db.keywords[BENCH_BASE] = []gamedb.Form_ID{KW_GRIND}
	db.ref_by_id[BENCH_REF] = {form_id = BENCH_REF, base = BENCH_BASE}
	db.names[SWORD] = "Iron Sword"
	db.names[ENCH_SWORD] = "Flaming Sword"
	db.base_value[SWORD] = 25
	db.equip_slots[SWORD] = {kind = .Weapon, damage = 7, weapon_type = 1, gear = {skill = 6}}
	db.equip_slots[ENCH_SWORD] = {kind = .Weapon, damage = 7, enchantment = ENCH_FORM}
	db.equip_slots[CUIRASS] = {kind = .Armor, gear = {armor_rating = 25, armor_type = .Heavy}}
	db.equip_slots[BOOTS] = {kind = .Armor, gear = {armor_rating = 10, armor_type = .Heavy}}
	db.keyword_edid[KW_CUIRASS] = "ArmorCuirass"
	db.form_by_edid["armorcuirass"] = KW_CUIRASS
	db.keywords[CUIRASS] = []gamedb.Form_ID{KW_CUIRASS}

	// CTDA 659: EPTemperingItemIsEnchanted == 0 gates normal tempering.
	not_ench := []gamedb.Condition{{function = 659, op = .Equal, value = 0}}
	db.recipes[REC_SWORD] = {bench = KW_GRIND, result = SWORD, quantity = 1, ingredients = []gamedb.Content_Entry{{INGOT, 1}}, conditions = not_ench}
	db.recipes[REC_ENCH]  = {bench = KW_GRIND, result = ENCH_SWORD, quantity = 1, ingredients = []gamedb.Content_Entry{{INGOT, 1}}, conditions = not_ench}
	rlist := make([dynamic]gamedb.Form_ID, context.temp_allocator)
	append(&rlist, REC_SWORD, REC_ENCH)
	db.recipes_by_bench[KW_GRIND] = rlist

	worldstate.av_set_base(&ws, ws.player, "Smithing", 100)
	c := script.Call{ws = &ws, db = &db}
	script.move_items(&c, {base = SWORD, to = ws.player, count = 1})
	script.move_items(&c, {base = ENCH_SWORD, to = ws.player, count = 1})
	script.move_items(&c, {base = INGOT, to = ws.player, count = 2})

	s, ok := crafting.open(&ws, &db, BENCH_REF)
	testing.expect(t, ok, "open grindstone")
	defer crafting.destroy(&s)

	v := crafting.build_view(&s, &ws, &db)
	// CTDA 659 filters out ENCH_SWORD while offering SWORD!
	testing.expect_value(t, len(v.entries), 1)
	testing.expect_value(t, v.entries[0].id, SWORD)
	testing.expect(t, v.preview.can_craft && v.preview.stat_after > v.preview.stat_before, "temper improves weapon damage")

	testing.expect(t, crafting.apply(&s, &c, crafting.Act_Craft{}), "temper succeeds")
	units := worldstate.held_units(&ws, ws.player, SWORD)
	testing.expect_value(t, len(units), 1)
	h := worldstate.unit_health(&ws, units[0])
	testing.expect(t, h > 1.1, "tempered unit health > 1.1")

	// Re-tempering at the same Smithing skill is blocked.
	v_after := crafting.build_view(&s, &ws, &db)
	testing.expect_value(t, len(v_after.entries), 1)
	testing.expect(t, !v_after.preview.can_craft, "cannot re-temper at same skill")
	testing.expect(t, !crafting.apply(&s, &c, crafting.Act_Craft{}), "re-temper apply returns false")

	// Cuirass gets 2x armor tempering bonus compared to boots.
	cuirass_bonus := worldstate.temper_armor_bonus(&ws, &db, CUIRASS, h)
	boots_bonus := worldstate.temper_armor_bonus(&ws, &db, BOOTS, h)
	testing.expect(t, math.abs(cuirass_bonus - 2 * boots_bonus) < 0.01 && boots_bonus > 0, "cuirass doubles armor temper bonus")

	// Round-trip tempered unit through v4 save/load.
	tmp, _ := os.temp_dir(context.temp_allocator)
	save_path, _ := filepath.join({tmp, "skymod_temper_test.skysave"}, context.temp_allocator)
	defer os.remove(save_path)
	testing.expect(t, worldstate.save_to_file(&ws, save_path, {}), "save tempered unit")

	ws2: worldstate.World_State
	worldstate.init(&ws2)
	defer worldstate.destroy(&ws2)
	_, loaded := worldstate.load_from_file(&ws2, save_path)
	testing.expect(t, loaded, "load tempered unit")
	testing.expect(t, math.abs(worldstate.unit_health(&ws2, units[0]) - h) < 1e-4, "tempered health survives save/load")

	db.keywords[BENCH_BASE] = nil
	db.keywords[CUIRASS] = nil
	db.recipes[REC_SWORD] = {}
	db.recipes[REC_ENCH] = {}
}

@(test)
test_crafting_alchemy_discovery_brew_and_eat :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	db: gamedb.DB
	setup_craft_world(&ws, &db)
	defer teardown_craft_world(&ws, &db)

	BENCH_BASE :: gamedb.Form_ID(0x3001)
	BENCH_REF  :: gamedb.Form_ID(0x3002)
	MGEF_HEAL  :: gamedb.Form_ID(0x3003)
	MGEF_STAM  :: gamedb.Form_ID(0x3004)
	INGR_A     :: gamedb.Form_ID(0x3005)
	INGR_B     :: gamedb.Form_ID(0x3006)
	INGR_C     :: gamedb.Form_ID(0x3007)

	db.furniture[BENCH_BASE] = true
	db.benches[BENCH_BASE] = {type = .Alchemy, skill = 16}
	db.ref_by_id[BENCH_REF] = {form_id = BENCH_REF, base = BENCH_BASE}
	db.names[MGEF_HEAL] = "Restore Health"
	db.names[MGEF_STAM] = "Restore Stamina"
	db.names[INGR_A] = "Wheat"
	db.names[INGR_B] = "Blue Mountain Flower"
	db.names[INGR_C] = "Salt Pile"
	db.magic_effects[MGEF_HEAL] = {info = {base_cost = 1.0}}
	db.magic_effects[MGEF_STAM] = {info = {base_cost = 1.0}}
	db.ingredients[INGR_A] = []gamedb.Magic_Effect_Ref{{effect = MGEF_HEAL, magnitude = 5}, {effect = MGEF_STAM, magnitude = 5}}
	db.ingredients[INGR_B] = []gamedb.Magic_Effect_Ref{{effect = MGEF_HEAL, magnitude = 5}}
	db.ingredients[INGR_C] = []gamedb.Magic_Effect_Ref{{effect = MGEF_STAM, magnitude = 5}}

	c := script.Call{ws = &ws, db = &db}
	script.move_items(&c, {base = INGR_A, to = ws.player, count = 2})
	script.move_items(&c, {base = INGR_B, to = ws.player, count = 2})
	script.move_items(&c, {base = INGR_C, to = ws.player, count = 1})

	// Eating an ingredient learns effect slot 0.
	testing.expect(t, !worldstate.ingredient_effect_known(&ws, INGR_C, 0), "slot 0 unknown before eat")
	testing.expect(t, script.use_item(&c, ws.player, INGR_C), "eat ingredient")
	testing.expect(t, worldstate.ingredient_effect_known(&ws, INGR_C, 0), "eating teaches slot 0")
	testing.expect(t, worldstate.player_knows(&ws, &db, INGR_C), "PlayerKnows true for known ingredient")

	// Brew Wheat + Blue Mountain Flower.
	s, ok := crafting.open(&ws, &db, BENCH_REF)
	testing.expect(t, ok, "open alchemy lab")
	defer crafting.destroy(&s)

	v0 := crafting.build_view(&s, &ws, &db)
	testing.expect_value(t, len(v0.entries), 2)
	crafting.apply(&s, &c, crafting.Act_Pick{0})
	crafting.apply(&s, &c, crafting.Act_Pick{1})
	testing.expect(t, crafting.apply(&s, &c, crafting.Act_Craft{}), "brew succeeds")

	testing.expect(t, worldstate.ingredient_effect_known(&ws, INGR_A, 0), "Wheat Restore Health discovered")
	testing.expect(t, worldstate.ingredient_effect_known(&ws, INGR_B, 0), "Blue Mountain Flower Restore Health discovered")
	testing.expect_value(t, len(ws.crafted_potions), 1)
	for pid, p in ws.crafted_potions {
		testing.expect_value(t, p.name, "Potion of Restore Health")
		testing.expect_value(t, worldstate.inv_count(&ws, &db, ws.player, pid), 1)
		testing.expect(t, !p.poison, "beneficial potion")
	}

	// Failed brew (no shared effects) consumes both ingredients and creates no new potion.
	script.move_items(&c, {base = INGR_C, to = ws.player, count = 1}) // Salt Pile (Stamina) + Blue Mountain Flower (Health)
	crafting.apply(&s, &c, crafting.Act_Clear{})
	v_fail := crafting.build_view(&s, &ws, &db)
	// Entries sorted alphabetically: Blue Mountain Flower (0), Salt Pile (1), Wheat (2).
	testing.expect_value(t, len(v_fail.entries), 3)
	crafting.apply(&s, &c, crafting.Act_Pick{0})
	crafting.apply(&s, &c, crafting.Act_Pick{1})
	testing.expect(t, !crafting.apply(&s, &c, crafting.Act_Craft{}), "mismatched brew fails")
	testing.expect_value(t, worldstate.inv_count(&ws, &db, ws.player, INGR_C), 0)
	testing.expect_value(t, len(ws.crafted_potions), 1)

	db.ingredients[INGR_A] = nil
	db.ingredients[INGR_B] = nil
	db.ingredients[INGR_C] = nil
}

@(test)
test_crafting_enchant_disenchant_and_enchant_item :: proc(t: ^testing.T) {
	ws: worldstate.World_State
	db: gamedb.DB
	setup_craft_world(&ws, &db)
	defer teardown_craft_world(&ws, &db)

	BENCH_BASE :: gamedb.Form_ID(0x4001)
	BENCH_REF  :: gamedb.Form_ID(0x4002)
	MGEF_FIRE  :: gamedb.Form_ID(0x4003)
	ENCH_BASE  :: gamedb.Form_ID(0x4004)
	ENCH_CHILD :: gamedb.Form_ID(0x4005)
	FIRE_AXE   :: gamedb.Form_ID(0x4006)
	IRON_SWORD :: gamedb.Form_ID(0x4007)
	SOUL_GEM   :: gamedb.Form_ID(0x4008)

	db.furniture[BENCH_BASE] = true
	db.benches[BENCH_BASE] = {type = .Enchanting, skill = 23}
	db.ref_by_id[BENCH_REF] = {form_id = BENCH_REF, base = BENCH_BASE}
	db.names[MGEF_FIRE] = "Fire Damage"
	db.names[ENCH_BASE] = "Fire Damage"
	db.names[FIRE_AXE] = "Iron War Axe of Burning"
	db.names[IRON_SWORD] = "Iron Sword"
	db.names[SOUL_GEM] = "Grand Soul Gem (Grand)"
	db.magic_effects[MGEF_FIRE] = {info = {base_cost = 1.5, flags = esm.MGEF_HOSTILE}}
	fx := []gamedb.Magic_Effect_Ref{{effect = MGEF_FIRE, magnitude = 10, duration = 0}}
	db.enchantments[ENCH_BASE] = {info = {cast_type = .Fire_And_Forget, delivery = .Contact, cost = 20}, effects = fx}
	db.enchantments[ENCH_CHILD] = {info = {cast_type = .Fire_And_Forget, delivery = .Contact, cost = 20}, base_enchantment = ENCH_BASE, effects = fx}
	db.equip_slots[FIRE_AXE] = {kind = .Weapon, damage = 8, enchantment = ENCH_CHILD}
	db.equip_slots[IRON_SWORD] = {kind = .Weapon, damage = 7}
	db.soul_gems[SOUL_GEM] = {soul = 5, capacity = 5}

	c := script.Call{ws = &ws, db = &db}
	script.move_items(&c, {base = FIRE_AXE, to = ws.player, count = 1})
	script.move_items(&c, {base = IRON_SWORD, to = ws.player, count = 1})
	script.move_items(&c, {base = SOUL_GEM, to = ws.player, count = 1})

	s, ok := crafting.open(&ws, &db, BENCH_REF)
	testing.expect(t, ok, "open arcane enchanter")
	defer crafting.destroy(&s)

	// 1. Disenchant FIRE_AXE -> learns ENCH_BASE.
	v0 := crafting.build_view(&s, &ws, &db)
	testing.expect_value(t, v0.active_category, int(crafting.Enchant_Tab.Disenchant))
	testing.expect_value(t, len(v0.entries), 1)
	testing.expect(t, crafting.apply(&s, &c, crafting.Act_Craft{}), "disenchant succeeds")
	testing.expect_value(t, worldstate.inv_count(&ws, &db, ws.player, FIRE_AXE), 0)
	testing.expect(t, worldstate.player_knows(&ws, &db, ENCH_BASE), "PlayerKnows base enchantment")

	// 2. Enchant IRON_SWORD with learned ENCH_BASE + Grand Soul Gem + custom name.
	crafting.apply(&s, &c, crafting.Act_Category{int(crafting.Enchant_Tab.Item)})
	crafting.apply(&s, &c, crafting.Act_Pick{0})
	crafting.apply(&s, &c, crafting.Act_Category{int(crafting.Enchant_Tab.Enchantment)})
	crafting.apply(&s, &c, crafting.Act_Pick{0})
	crafting.apply(&s, &c, crafting.Act_Category{int(crafting.Enchant_Tab.Soul_Gem)})
	crafting.apply(&s, &c, crafting.Act_Pick{0})
	crafting.apply(&s, &c, crafting.Act_Slider{0.75})
	crafting.apply(&s, &c, crafting.Act_Name{"Flamebrand"})

	v1 := crafting.build_view(&s, &ws, &db)
	testing.expect(t, v1.preview.can_craft && v1.preview.show_slider && v1.preview.charges > 0, "weapon enchant preview ready")
	testing.expect(t, crafting.apply(&s, &c, crafting.Act_Craft{}), "enchant succeeds")

	testing.expect_value(t, worldstate.inv_count(&ws, &db, ws.player, SOUL_GEM), 0)
	units := worldstate.held_units(&ws, ws.player, IRON_SWORD)
	testing.expect_value(t, len(units), 1)
	testing.expect_value(t, worldstate.unit_display_name(&ws, &db, IRON_SWORD, units[0]), "Flamebrand")
	testing.expect(t, worldstate.item_is_enchanted(&ws, &db, IRON_SWORD, units[0]), "unit carries custom enchantment")

	// Confirm EPTemperingItemIsEnchanted (CTDA 659) detects the player-made enchantment.
	ctx := conditions.Context{db = &db, ws = &ws, subject = ws.player, tempering_item = IRON_SWORD, tempering_unit = units[0]}
	is_ench := []gamedb.Condition{{function = 659, op = .Equal, value = 1}}
	testing.expect(t, conditions.all(&ctx, is_ench), "CTDA 659 detects player-made enchantment")

	// Equipping the custom-enchanted + tempered unit applies both bonus damage and custom enchantment on hit.
	TARGET :: gamedb.Form_ID(0x4009)
	db.actors[TARGET] = {}
	db.ref_by_id[TARGET] = {form_id = TARGET, base = TARGET}
	worldstate.av_set_base(&ws, TARGET, "Health", 100)
	worldstate.set_unit_health(&ws, units[0], 1.6)
	testing.expect(t, worldstate.equip_unit(&ws, &db, ws.player, IRON_SWORD, units[0]), "equip custom unit")
	script.weapon_hit(&c, ws.player, TARGET, IRON_SWORD, {}, 7)
	// Base 7 + Legendary temper bonus 10 = 17+ damage (so target health <= 83) and fire effect landed.
	testing.expect(t, worldstate.av_current(&ws, &db, TARGET, "Health") <= 83.5, "tempered weapon bonus applied on hit")
	testing.expect(t, len(worldstate.effects_on(&ws, TARGET)) > 0, "custom enchantment landed on hit")

	db.enchantments[ENCH_BASE] = {}
	db.enchantments[ENCH_CHILD] = {}
}
