package main

// Thin Dear ImGui renderer over src/crafting (View + Action).
// All crafting rules live in src/crafting so a future Lua UI screen only binds View and Action.

import "core:fmt"
import "core:strings"
import imgui "../../vendor/odin-imgui"
import "../crafting"
import "../script"

open_crafting :: proc(g: ^Game, bench: Form_ID) {
	crafting.destroy(&g.menus.craft)
	if s, ok := crafting.open(&g.sim.ws, &g.db, bench); ok {
		g.menus.craft = s
		g.menus.menu = .Crafting
	}
}

close_crafting :: proc(g: ^Game) {
	crafting.destroy(&g.menus.craft)
}

crafting_menu :: proc(g: ^Game) {
	s := &g.menus.craft
	c := script.Call{ws = &g.sim.ws, db = &g.db, audio = &g.audio, vfs = &g.v}
	view := crafting.build_view(s, &g.sim.ws, &g.db)

	imgui.TextUnformatted(fmt.ctprintf("%s", view.title))
	if view.skill_name != "" {
		imgui.SameLine()
		imgui.TextDisabled(fmt.ctprintf("— %s %d", view.skill_name, view.skill_level))
		imgui.ProgressBar(view.skill_progress, {-1, 14})
	}
	if view.status != "" {imgui.TextUnformatted(fmt.ctprintf("%s", view.status))}
	imgui.Separator()

	if len(view.categories) > 1 {
		for cat, i in view.categories {
			if i > 0 {imgui.SameLine()}
			active := i == view.active_category
			if active {imgui.PushStyleColorImVec4(.Button, {0.32, 0.48, 0.68, 1})}
			if imgui.Button(fmt.ctprintf("%s##cat%d", cat, i)) {
				crafting.apply(s, &c, crafting.Act_Category{i})
			}
			if active {imgui.PopStyleColor()}
		}
		imgui.Separator()
	}

	imgui.BeginChild("##craft_list", {260, 0}, {.Borders})
	for e, i in view.entries {
		if !e.enabled {imgui.BeginDisabled(true)}
		lbl := fmt.ctprintf("%s  %s##row%d", e.label, e.detail, i) if e.detail != "" else fmt.ctprintf("%s##row%d", e.label, i)
		if imgui.Selectable(lbl, e.selected) {crafting.apply(s, &c, crafting.Act_Pick{i})}
		if !e.enabled {imgui.EndDisabled()}
	}
	if len(view.entries) == 0 {imgui.TextDisabled("(nothing available)")}
	imgui.EndChild()

	imgui.SameLine()
	imgui.BeginChild("##craft_card", {0, 0}, {.Borders})
	draw_craft_preview(s, &c, view)
	imgui.EndChild()
}

@(private = "file")
draw_craft_preview :: proc(s: ^crafting.Session, c: ^script.Call, view: crafting.View) {
	p := view.preview
	if !p.present {
		imgui.TextDisabled("Select an item on the left.")
		return
	}
	imgui.SeparatorText(fmt.ctprintf("%s", p.name))
	if p.subtitle != "" {imgui.TextDisabled(fmt.ctprintf("%s", p.subtitle))}
	if p.stat_label != "" {
		if p.stat_after > p.stat_before + 0.01 {
			imgui.TextUnformatted(fmt.ctprintf("%s  %.0f -> %.0f", p.stat_label, p.stat_before, p.stat_after))
		} else {
			imgui.TextUnformatted(fmt.ctprintf("%s  %.0f", p.stat_label, p.stat_before))
		}
	}
	if p.value > 0 || p.next_value > 0 {
		if p.next_value > p.value {
			imgui.TextUnformatted(fmt.ctprintf("Value  %d -> %d", p.value, p.next_value))
		} else {
			imgui.TextUnformatted(fmt.ctprintf("Value  %d", p.value))
		}
	}
	if p.weight > 0 {imgui.TextUnformatted(fmt.ctprintf("Weight %.1f", p.weight))}

	if len(p.materials) > 0 {
		imgui.Spacing()
		imgui.TextDisabled("Requires")
		for m in p.materials {
			if m.have < m.need {
				imgui.TextColored({0.95, 0.35, 0.35, 1}, fmt.ctprintf("  %s  %d / %d", m.name, m.have, m.need))
			} else {
				imgui.TextUnformatted(fmt.ctprintf("  %s  %d / %d", m.name, m.have, m.need))
			}
		}
	}

	if len(p.effects) > 0 {
		imgui.Spacing()
		imgui.TextDisabled("Effects")
		for fx in p.effects {
			if fx.detail != "" {
				imgui.TextUnformatted(fmt.ctprintf("  %s (%s)", fx.name, fx.detail))
			} else {
				imgui.TextUnformatted(fmt.ctprintf("  %s", fx.name))
			}
		}
	}

	if p.show_slider {
		imgui.Spacing()
		val := p.slider
		if imgui.SliderFloat("Power / Charges", &val, 0, 1) {crafting.apply(s, c, crafting.Act_Slider{val})}
		imgui.TextUnformatted(fmt.ctprintf("Charges  %d", p.charges))
	}

	if p.show_name {
		imgui.Spacing()
		buf: [128]u8
		n := min(len(p.custom_name), len(buf) - 1)
		copy(buf[:n], p.custom_name[:n])
		if imgui.InputText("Name", cstring(&buf[0]), len(buf)) {
			crafting.apply(s, c, crafting.Act_Name{strings.string_from_null_terminated_ptr(&buf[0], len(buf))})
		}
	}

	imgui.Spacing()
	if !p.can_craft {imgui.BeginDisabled(true)}
	btn := p.craft_label if p.craft_label != "" else "Craft"
	if imgui.Button(fmt.ctprintf("%s", btn)) {crafting.apply(s, c, crafting.Act_Craft{})}
	if !p.can_craft {imgui.EndDisabled()}
	if view.mode == .Alchemy || view.mode == .Enchant {
		imgui.SameLine()
		if imgui.Button("Clear") {crafting.apply(s, c, crafting.Act_Clear{})}
	}
	if !p.can_craft && p.reason != "" {imgui.TextDisabled(fmt.ctprintf("%s", p.reason))}
}
