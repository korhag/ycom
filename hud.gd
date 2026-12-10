extends CanvasLayer

signal squad_chosen(id: int)
signal hostile_chosen(id: int)
signal turn_ended
signal gear_changed(key: String)
signal action_requested(action: String)
signal equipment_hovered(command: String, hovering: bool)

const INK := Color("#232420")
const INK_LIGHT := Color("#34372f")
const PAPER := Color("#f0e5cc")
const MUTED := Color("#c5c0ad")
const GOLD := Color("#e9b76b")
const LINE := Color("#626052")
const RUST := Color("#ed9b83")
const PANEL_TRIM := Color("#82735a")
const Figure := preload("res://figure.gd")
const CARBINE_ICON := preload("res://art/item_carbine.png")
const GRENADE_ICON := preload("res://art/item_grenade.png")

var root := Control.new()
var round_label := Label.new()
var objective := Label.new()
var status := Label.new()
var end_button: Button
var gear_button: Button
var menu_button: Button
var grenade_button: Button
var carbine_button: Button
var inventory_title: Label
var carbine_quantity: Label
var grenade_quantity: Label
var move_panel: PanelContainer
var move_title: Label
var move_detail: Label
var move_odds: Label
var current_targets: VBoxContainer
var target_rows: Array[Button] = []
var move_actions: HBoxContainer
var move_confirm_button: Button
var move_cancel_button: Button
var move_pinned := false
var aim_panel: PanelContainer
var aim_title: Label
var aim_value: Label
var aim_detail: Label
var confirm_button: Button
var cards: Array[Button] = []
var card_names: Array[Label] = []
var card_ap: Array[Label] = []
var card_health: Array[Label] = []
var card_pips: Array[Label] = []
var card_carbine_counts: Array[Label] = []
var card_grenade_counts: Array[Label] = []
var card_portraits: Array[TextureRect] = []
var portrait_keys: Array[String] = []
var portrait_models: Array[Node3D] = []
var portrait_views: Array[SubViewport] = []
var modal: ColorRect
var modal_type := ""
var modal_box: VBoxContainer
var preview_figure: Node3D
var gear_buttons := {}
var turning_preview := false
var quality_button: Button

func surface(color: Color, border := LINE, radius := 2) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	return style

func panel_surface() -> StyleBoxFlat:
	var frame := surface(INK, PANEL_TRIM)
	frame.border_width_top = 2
	frame.shadow_color = Color(0.07, 0.065, 0.045, 0.5)
	frame.shadow_size = 3
	frame.shadow_offset = Vector2(0, 2)
	return frame

func label_style(label: Label, size: int, color: Color, bold := false) -> Label:
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	if bold:
		var weight := FontVariation.new()
		weight.variation_embolden = 0.55
		label.add_theme_font_override("font", weight)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

func copy_label(parent: Control, words: String, size: int, color: Color, bold := false) -> Label:
	var item := label_style(Label.new(), size, color, bold)
	item.text = words
	parent.add_child(item)
	return item

func button_style(b: Button, highlight := false) -> void:
	b.add_theme_font_size_override("font_size", 14)
	for state in ["normal", "hover", "pressed", "disabled"]:
		var bg: Color = INK_LIGHT if state == "normal" else Color("#4b4d40")
		if highlight:
			bg = GOLD if state == "normal" else Color("#ffcf88")
		if state == "disabled":
			bg = Color("#30312a")
		b.add_theme_stylebox_override(state, surface(bg, GOLD if highlight else LINE))
		b.add_theme_color_override("font_%s_color" % state, INK if highlight else PAPER)
	b.add_theme_color_override("font_color", INK if highlight else PAPER)
	b.add_theme_color_override("font_disabled_color", Color("#88948c"))
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

func add_button(parent: Control, words: String, callback: Callable, highlight := false) -> Button:
	var b := Button.new()
	b.text = words
	button_style(b, highlight)
	parent.add_child(b)
	b.pressed.connect(callback)
	return b

func panel_at(preset: Control.LayoutPreset, left: int, top: int, right: int, bottom: int) -> PanelContainer:
	var panel := PanelContainer.new()
	root.add_child(panel)
	panel.set_anchors_and_offsets_preset(preset)
	panel.offset_left = left
	panel.offset_top = top
	panel.offset_right = right
	panel.offset_bottom = bottom
	panel.add_theme_stylebox_override("panel", panel_surface())
	return panel

func ignore_pointer_tree(control: Control) -> void:
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in control.get_children():
		if child is Control:
			ignore_pointer_tree(child)


func inset_content(button: Button, content: Control, margin: int) -> void:
	button.add_child(content)
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	content.offset_left = margin
	content.offset_top = 3
	content.offset_right = -margin
	content.offset_bottom = -3
	ignore_pointer_tree(content)


func add_item_art(parent: Control, artwork: Texture2D, extent: Vector2) -> void:
	var icon := TextureRect.new()
	icon.texture = artwork
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size = extent
	parent.add_child(icon)


func card_item(parent: HBoxContainer, artwork: Texture2D, width: int) -> Label:
	var group := HBoxContainer.new()
	group.add_theme_constant_override("separation", 2)
	parent.add_child(group)
	add_item_art(group, artwork, Vector2(width, 16))
	return copy_label(group, "", 12, PAPER)


func set_card_count(label: Label, count: int) -> void:
	label.text = "×%d" % count
	(label.get_parent() as Control).modulate = Color.WHITE if count > 0 else Color("#a6afa6")


func add_crew_card(row: HBoxContainer, slot: int) -> void:
	var button := add_button(row, "", squad_chosen.emit.bind(slot))
	button.toggle_mode = true
	button.custom_minimum_size = Vector2(169, 65)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var select_style := surface(Color("#454337"), GOLD)
	select_style.border_width_left = 3
	button.add_theme_stylebox_override("pressed", select_style)
	button.add_theme_stylebox_override("hover_pressed", select_style)
	var content := HBoxContainer.new()
	content.add_theme_constant_override("separation", 8)
	var portrait := TextureRect.new()
	portrait.custom_minimum_size = Vector2(52, 58)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	content.add_child(portrait)
	var stack := VBoxContainer.new()
	stack.alignment = BoxContainer.ALIGNMENT_CENTER
	stack.add_theme_constant_override("separation", 0)
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_child(stack)
	var heading := HBoxContainer.new()
	heading.add_theme_constant_override("separation", 5)
	stack.add_child(heading)
	copy_label(heading, str(slot + 1), 11, GOLD, true)
	var who := copy_label(heading, "", 15, PAPER, true)
	who.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card_names.append(who)
	var health := copy_label(stack, "", 12, MUTED)
	card_health.append(health)
	var action_line := HBoxContainer.new()
	action_line.add_theme_constant_override("separation", 5)
	stack.add_child(action_line)
	card_ap.append(copy_label(action_line, "", 12, PAPER))
	card_pips.append(copy_label(action_line, "", 12, GOLD))
	var divider := ColorRect.new()
	divider.color = LINE
	divider.custom_minimum_size = Vector2(1, 12)
	divider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	action_line.add_child(divider)
	card_carbine_counts.append(card_item(action_line, CARBINE_ICON, 36))
	card_grenade_counts.append(card_item(action_line, GRENADE_ICON, 15))
	inset_content(button, content, 6)
	cards.append(button)
	card_portraits.append(portrait)
	portrait_keys.append("")
	var view := SubViewport.new()
	view.size = Vector2i(144, 162)
	view.world_3d = World3D.new()
	view.msaa_3d = Viewport.MSAA_2X
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	portrait.add_child(view)
	portrait.texture = view.get_texture()
	var studio := preload("res://late_afternoon.gd")
	var backdrop := studio.sky(Color("#3b403c"))
	backdrop.ambient_light_color = Color("#bccbd3")
	backdrop.ambient_light_energy = 0.57
	view.world_3d.environment = backdrop
	var key := studio.sun()
	key.rotation_degrees = Vector3(-26, -128, 0)
	key.light_color = Color("#ffe5c9")
	key.light_energy = 1.38
	view.add_child(key)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.365
	view.add_child(camera)
	camera.position = Vector3(0.46, 1.65, -1.24)
	camera.look_at(Vector3(0.0, 1.584, -0.02))
	var model := Figure.new()
	model.character_id = slot
	view.add_child(model)
	model.set_process(false)
	var head_height: float = model.rest[&"Head"].y
	camera.position.y += head_height - 1.517
	portrait_views.append(view)
	portrait_models.append(model)


func set_outfits(gears: Array) -> void:
	for i in mini(gears.size(), cards.size()):
		var kit: Dictionary = gears[i]
		var key := "%d/%d/%d/%d" % [kit.head, kit.helmet, kit.pack, kit.color]
		if portrait_keys[i] != key:
			portrait_keys[i] = key
			portrait_models[i].configure(kit, false)
			portrait_views[i].render_target_update_mode = SubViewport.UPDATE_ONCE


func equipment_slot(parent: HBoxContainer, title: String, command: String, artwork: Texture2D) -> Button:
	var button := add_button(parent, "", func(): action_requested.emit(command))
	button.mouse_entered.connect(func(): equipment_hovered.emit(command, true))
	button.mouse_exited.connect(func(): equipment_hovered.emit(command, false))
	button.custom_minimum_size = Vector2(123, 43)
	var content := HBoxContainer.new()
	content.add_theme_constant_override("separation", 6)
	add_item_art(content, artwork, Vector2(42, 28))
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 0)
	stack.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_child(stack)
	copy_label(stack, title, 13, PAPER, true)
	var quantity := copy_label(stack, "", 11, MUTED)
	if command == "grenade":
		grenade_quantity = quantity
	else:
		carbine_quantity = quantity
	inset_content(button, content, 7)
	return button


func build_dock() -> void:
	var dock := panel_at(Control.PRESET_BOTTOM_WIDE, 13, -115, -13, -10)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 4)
	dock.add_child(stack)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	stack.add_child(row)
	for i in 3:
		add_crew_card(row, i)
	var equipment := VBoxContainer.new()
	equipment.add_theme_constant_override("separation", 2)
	row.add_child(equipment)
	inventory_title = copy_label(equipment, "", 11, MUTED, true)
	var slots := HBoxContainer.new()
	slots.add_theme_constant_override("separation", 3)
	equipment.add_child(slots)
	carbine_button = equipment_slot(slots, "Carbine", "carbine", CARBINE_ICON)
	grenade_button = equipment_slot(slots, "Grenade", "grenade", GRENADE_ICON)
	var actions := VBoxContainer.new()
	actions.add_theme_constant_override("separation", 3)
	row.add_child(actions)
	gear_button = add_button(actions, "Outfit   F", func(): action_requested.emit("gear"))
	end_button = add_button(actions, "End turn   ↵", func(): turn_ended.emit(), true)
	stack.add_child(label_style(status, 13, PAPER))
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS


func build_move_panel() -> void:
	move_panel = panel_at(Control.PRESET_TOP_RIGHT, -348, 76, -18, 77)
	move_panel.custom_minimum_size.x = 350
	move_panel.offset_left = -368
	move_panel.minimum_size_changed.connect(move_panel.reset_size)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 5)
	move_panel.add_child(stack)
	move_title = copy_label(stack, "", 16, GOLD, true)
	move_detail = copy_label(stack, "", 14, PAPER)
	copy_label(stack, "From this tile", 12, MUTED, true)
	move_odds = copy_label(stack, "", 13, PAPER)
	for line: Label in [move_detail, move_odds]:
		line.custom_minimum_size.x = 312
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	current_targets = VBoxContainer.new()
	current_targets.add_theme_constant_override("separation", 3)
	stack.add_child(current_targets)
	for id in range(3, 6):
		var button := add_button(current_targets, "", hostile_chosen.emit.bind(id))
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.add_theme_font_size_override("font_size", 13)
		target_rows.append(button)
	move_actions = HBoxContainer.new()
	stack.add_child(move_actions)
	move_confirm_button = add_button(move_actions, "", func(): action_requested.emit("confirm_move"), true)
	move_confirm_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	move_cancel_button = add_button(move_actions, "Cancel   Esc", func(): action_requested.emit("cancel_move"))
	ignore_pointer_tree(move_panel)
	for button in target_rows:
		button.mouse_filter = Control.MOUSE_FILTER_STOP
	move_confirm_button.mouse_filter = Control.MOUSE_FILTER_STOP
	move_cancel_button.mouse_filter = Control.MOUSE_FILTER_STOP
	move_panel.hide()


func set_destination_preview(unit_name: String, cost: int, ap_left: int, steps: int, cover: String, shots: Array, pinned: bool, current := false, current_jamb := false) -> void:
	move_pinned = pinned
	move_title.text = "%s  /  %s" % [unit_name, "Doorway" if current else "Destination"]
	var reserve := "%d AP left to fire this turn" % ap_left
	move_detail.text = "%d tiles  ·  %s\n%d AP to move  ·  %s" % [steps, cover, cost, reserve]
	if current:
		move_detail.text = "%s  ·  %s" % [cover, reserve]
	current_targets.visible = current
	for button in target_rows:
		button.hide()
	var rows := PackedStringArray()
	for shot: Dictionary in shots:
		var result := "%d%%" % shot.chance if shot.legal else str(shot.reason)
		var words := "%s · %d tiles · %s · %s" % [shot.name, shot.distance, result, shot.cover_status]
		if shot.via_doorway:
			words += " · Via doorway"
		rows.append(words)
		if current:
			var button := target_rows[int(shot.target) - 3]
			button.text = words
			button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			button.disabled = ap_left == 0 or not shot.legal
			button.show()
	move_odds.text = "\n".join(rows) if not rows.is_empty() else "No visible hostiles"
	move_odds.visible = not current or rows.is_empty()
	move_confirm_button.text = "Move · %d AP" % cost
	move_actions.visible = pinned
	move_panel.mouse_filter = Control.MOUSE_FILTER_STOP if (pinned or current or current_jamb) else Control.MOUSE_FILTER_IGNORE
	move_panel.show()
	move_panel.reset_size.call_deferred()
	if pinned:
		end_button.disabled = true


func clear_destination_preview() -> void:
	move_pinned = false
	move_panel.hide()


func _ready() -> void:
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var title_panel := panel_at(Control.PRESET_TOP_LEFT, 18, 16, 292, 76)
	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 10)
	title_panel.add_child(title_row)
	var emblem := TextureRect.new()
	emblem.texture = preload("res://switchyard.svg")
	emblem.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	emblem.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	emblem.custom_minimum_size = Vector2(40, 40)
	title_row.add_child(emblem)
	var title_stack := VBoxContainer.new()
	title_stack.add_theme_constant_override("separation", 0)
	title_row.add_child(title_stack)
	copy_label(title_stack, "SWITCHYARD", 20, PAPER, true)
	title_stack.add_child(label_style(objective, 12, MUTED))
	var phase := panel_at(Control.PRESET_TOP_RIGHT, -229, 16, -18, 64)
	var phase_row := HBoxContainer.new()
	phase_row.alignment = BoxContainer.ALIGNMENT_CENTER
	phase_row.add_theme_constant_override("separation", 13)
	phase.add_child(phase_row)
	phase_row.add_child(label_style(round_label, 15, GOLD, true))
	menu_button = add_button(phase_row, "Menu", func(): action_requested.emit("menu"))
	build_dock()
	build_move_panel()

	aim_panel = panel_at(Control.PRESET_TOP_RIGHT, -288, 76, -18, 77)
	var target_stack := VBoxContainer.new()
	target_stack.add_theme_constant_override("separation", 5)
	aim_panel.add_child(target_stack)
	aim_title = copy_label(target_stack, "", 15, PAPER, true)
	aim_value = copy_label(target_stack, "", 22, Color.WHITE, true)
	aim_detail = copy_label(target_stack, "", 14, MUTED)
	for line: Label in [aim_title, aim_value, aim_detail]:
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var controls := HBoxContainer.new()
	target_stack.add_child(controls)
	confirm_button = add_button(controls, "Fire", func(): action_requested.emit("commit"), true)
	confirm_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_button(controls, "Cancel   Esc", func(): action_requested.emit("cancel"))
	aim_panel.hide()

func target_panel(title: String, value: String, detail: String, tint: Color, action: String, legal: bool) -> void:
	clear_destination_preview()
	aim_title.text = title
	aim_value.text = value
	aim_value.self_modulate = tint
	aim_detail.text = detail
	confirm_button.text = action
	confirm_button.disabled = not legal
	aim_panel.show()
	end_button.disabled = true

func update_state(battle, display_hp: Array[int], selected: int, busy: bool) -> void:
	var remaining := 0
	for u in battle.units:
		if u.hostile and display_hp[u.id] > 0:
			remaining += 1
	objective.text = "Clear the depot   /   %d hostiles left" % remaining
	round_label.text = "ROUND  %02d" % battle.round_number
	var controllable: bool = battle.side == "player" and not busy
	for i in 3:
		var u: Dictionary = battle.units[i]
		var pips := "◆".repeat(maxi(u.ap, 0)) + "◇".repeat(maxi(2 - u.ap, 0))
		var standing := display_hp[i] > 0
		var b := cards[i]
		card_names[i].text = u.get("full_name", u.name)
		card_health[i].text = "%d/%d HP" % [display_hp[i],u.max_hp] if standing else "Down"
		card_health[i].self_modulate = Color.WHITE if standing else RUST
		card_ap[i].text = "%d/2 AP" % [u.ap if standing else 0]
		card_pips[i].text = pips if standing else "◇◇"
		set_card_count(card_carbine_counts[i], u.carbines)
		set_card_count(card_grenade_counts[i], u.grenades)
		b.tooltip_text = "%s  ·  %d AP\nCarbine ×%d  ·  Grenade ×%d" % [card_names[i].text, u.ap, u.carbines, u.grenades]
		b.disabled = not controllable or not u.alive
		b.modulate = Color.WHITE if standing else Color("#90958b")
		if b.button_pressed != (i == selected):
			b.set_pressed_no_signal(i == selected)
	var selected_unit: Dictionary = battle.units[selected]
	var actionable: bool = controllable and selected_unit.alive and selected_unit.ap > 0
	inventory_title.text = "%s’s equipment" % selected_unit.name
	carbine_button.disabled = not actionable or selected_unit.carbines <= 0
	carbine_quantity.text = "×%d  ·  1 AP" % selected_unit.carbines
	carbine_button.tooltip_text = "Aim carbine  ·  1 AP"
	grenade_button.disabled = not actionable or selected_unit.grenades == 0
	grenade_quantity.text = "×%d  ·  1 AP" % selected_unit.grenades
	grenade_button.tooltip_text = "Aim grenade  ·  %d remaining  ·  1 AP" % selected_unit.grenades
	grenade_button.modulate = Color("#8f968e") if grenade_button.disabled else Color.WHITE
	carbine_button.modulate = Color("#8f968e") if carbine_button.disabled else Color.WHITE
	end_button.disabled = not controllable or aim_panel.visible or move_pinned
	gear_button.disabled = not controllable
	menu_button.disabled = busy

func set_status(words: String, color := PAPER) -> void:
	status.text = words
	status.self_modulate = color

func close_modal() -> void:
	if is_instance_valid(modal):
		modal.hide()
		modal.queue_free()
	modal = null
	preview_figure = null
	gear_buttons.clear()
	modal_type = ""

func open_modal(kind: String, heading: String, min_width := 410) -> void:
	close_modal()
	modal_type = kind
	modal = ColorRect.new()
	modal.color = Color(0.061, 0.061, 0.047, 0.76)
	root.add_child(modal)
	modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	modal.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	var frame := panel_surface()
	frame.content_margin_left = 24
	frame.content_margin_right = 24
	frame.content_margin_top = 20
	frame.content_margin_bottom = 20
	panel.add_theme_stylebox_override("panel", frame)
	panel.custom_minimum_size.x = min_width
	center.add_child(panel)
	modal_box = VBoxContainer.new()
	modal_box.add_theme_constant_override("separation", 12)
	panel.add_child(modal_box)
	copy_label(modal_box, heading, 25, GOLD, true)

func show_menu(quality_label: String, render_pixels: Vector2i) -> void:
	open_modal("menu", "Depot operations")
	copy_label(modal_box, "Click a squadmate or press 1–3 to select.\nHover a destination to see the route and available shots.\nClick inside the solid teal line to move for 1 AP. With 1 AP left, the line is solid amber. Click a dashed amber destination and confirm Move for 2 AP.\nSelect Carbine or click a hostile to inspect hit odds. Fire or Enter confirms. Esc or right-click cancels.\nSelect Grenade or press G with Ivo to choose a landing tile. Click a fuel drum to inspect its blast.\nWASD or drag with middle mouse to pan. Scroll, pinch, or use +/− to zoom.\nTab cycles the squad. Enter ends your turn. F11 toggles fullscreen.", 15, PAPER)
	quality_button = add_button(modal_box, "", func(): action_requested.emit("quality"))
	quality_button.tooltip_text = "Cycles through Native, 720p cap and 540p cap."
	set_quality(quality_label, render_pixels)
	add_button(modal_box, "Resume mission", close_modal, true)
	add_button(modal_box, "Restart encounter…", func(): action_requested.emit("confirm_restart"))
	add_button(modal_box, "Quit to desktop", func(): action_requested.emit("quit"))

func set_quality(quality_label: String, render_pixels: Vector2i) -> void:
	quality_button.text = "Battlefield resolution   ·   %s (%d × %d)" % [quality_label, render_pixels.x, render_pixels.y]

func confirm_restart() -> void:
	open_modal("confirm", "Restart this encounter?")
	copy_label(modal_box, "Your squad will return to its starting positions.", 15, PAPER)
	add_button(modal_box, "Keep playing", close_modal, true)
	add_button(modal_box, "Restart mission", func(): action_requested.emit("restart"))

func show_outcome(victory: bool, rounds: int) -> void:
	open_modal("outcome", "Depot secured" if victory else "Squad down")
	var line := "The tram yard is clear." if victory else "The depot remains in hostile hands."
	copy_label(modal_box, "%s   •   Round %d" % [line, rounds], 16, PAPER)
	add_button(modal_box, "Play again", func(): action_requested.emit("restart"), true)
	add_button(modal_box, "Quit to desktop", func(): action_requested.emit("quit"))

func show_gear(unit_name: String, gear: Dictionary, character_id := 0) -> void:
	open_modal("gear", "%s   /   Outfit" % unit_name, 540)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	modal_box.add_child(row)
	var preview_column := VBoxContainer.new()
	row.add_child(preview_column)
	var preview := TextureRect.new()
	preview.custom_minimum_size = Vector2(225, 240)
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.mouse_default_cursor_shape = Control.CURSOR_DRAG
	preview_column.add_child(preview)
	var caption := copy_label(preview_column, "Drag to rotate", 12, MUTED)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	turning_preview = false
	preview.gui_input.connect(_preview_input)
	var vp := SubViewport.new()
	vp.world_3d = World3D.new()
	vp.size = Vector2i(450, 480)
	vp.msaa_3d = Viewport.MSAA_2X
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	preview.add_child(vp)
	preview.texture = vp.get_texture()
	var afternoon := preload("res://late_afternoon.gd")
	vp.world_3d.environment = afternoon.sky(Color("#464942"))
	vp.add_child(afternoon.sun())
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 2.05
	vp.add_child(cam)
	cam.position = Vector3(1.55, 1.44, -3.6)
	cam.look_at(Vector3(0, 0.88, 0))
	preview_figure = Figure.new()
	preview_figure.character_id = character_id
	vp.add_child(preview_figure)
	var options := VBoxContainer.new()
	options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(options)
	for k in ["head", "helmet", "pack", "color"]:
		gear_buttons[k] = add_button(options, "", gear_changed.emit.bind(k))
	update_gear(gear)
	add_button(modal_box, "Back to mission", close_modal, true)

func update_gear(gear: Dictionary) -> void:
	var names := {"head":["01", "02", "03"], "helmet":["Bare head","Field helmet","Patrol cap"], "pack":["Canvas satchel","Radio pack","Bedroll"], "color":["Work olive","Rust canvas","Slate blue"]}
	var labels := {"head":"Face","helmet":"Headgear","pack":"Pack","color":"Jacket"}
	for k in gear_buttons:
		gear_buttons[k].text = "%s   ·   %s   ›" % [labels[k], names[k][gear[k]]]
	preview_figure.configure(gear, false)

func _preview_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		turning_preview = event.pressed
	if event is InputEventMouseMotion and turning_preview:
		if (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			preview_figure.rotation.y -= event.relative.x * 0.015
		else:
			turning_preview = false
