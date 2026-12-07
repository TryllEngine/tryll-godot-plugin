# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends VBoxContainer
## The right pane of the Agent Log: the Turn, Sent or System view of the selected row (spec 06 1.7).
##
## A port of Unity [code]AgentLogInspectorHost[/code], [code]TryllSentInspectorView[/code],
## [code]TryllSystemInspectorView[/code] and [code]TryllAgentLogPayloadView[/code]. [method render] shows exactly one
## of three hosts: no selection and Received rows go to the shared Turn Inspector view (from the
## [code]turn_inspector[/code] service; without it a placeholder line), Sent rows to the Sent payload view and
## System and capture-gap rows to the System event view. The models and every string come from
## [code]agent_log/core/agent_log_inspection.gd[/code].
## [br][br]
## The Sent and System views are a header (bold title, faint hint) over a scrolling column of collapsible
## sections ([code]editor/ui/tryll_section.gd[/code]); the last section is [code]Raw JSON[/code] (closed, with a copy
## button) holding the pretty-printed frame.

const RowProjection := preload("res://addons/tryll/editor/agent_log/core/agent_log_projection.gd")
const Inspection := preload("res://addons/tryll/editor/agent_log/core/agent_log_inspection.gd")
const Registry := preload("res://addons/tryll/editor/agent_log/core/agent_descriptor_registry.gd")
const Util := preload("res://addons/tryll/editor/agent_log/core/observation_util.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Section := preload("res://addons/tryll/editor/ui/tryll_section.gd")
const Style := preload("res://addons/tryll/editor/agent_log/view/agent_log_style.gd")

## Text shown in the Turn host when the [code]turn_inspector[/code] service is missing.
const NO_TURN_INSPECTOR := "The Turn Inspector is not available."

var _factory: Object = null
var _turn_host: VBoxContainer
var _turn_view: Control = null
var _turn_fallback: Label = null
var _sent: _PayloadView
var _system: _PayloadView
var _shown: int = Inspection.ViewKind.TURN
var _last_turn: Object = null


## One Sent or System view: header (title, hint) and a scrolling column of sections.
class _PayloadView:
	extends PanelContainer

	var _title: Label
	var _hint: Label
	var _top: PanelContainer
	var _content: VBoxContainer
	var _sections: Array[Control] = []

	func _init(title: String) -> void:
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		var column := VBoxContainer.new()
		column.name = "Column"
		column.add_theme_constant_override(&"separation", 0)
		add_child(column)
		_top = PanelContainer.new()
		_top.name = "Top"
		column.add_child(_top)
		var top_column := VBoxContainer.new()
		top_column.add_theme_constant_override(&"separation", 0)
		_top.add_child(top_column)
		_title = Label.new()
		_title.name = "Title"
		_title.text = title
		top_column.add_child(_title)
		_hint = Label.new()
		_hint.name = "Hint"
		_hint.text = Inspection.NO_SELECTION_HINT
		_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		top_column.add_child(_hint)
		var scroll := ScrollContainer.new()
		scroll.name = "Scroll"
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		column.add_child(scroll)
		_content = VBoxContainer.new()
		_content.name = "Content"
		_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_content.add_theme_constant_override(&"separation", 0)
		scroll.add_child(_content)
		restyle()

	func clear() -> void:
		for child: Node in _content.get_children():
			_content.remove_child(child)
			child.queue_free()
		_sections.clear()

	func set_hint(text: String) -> void:
		_hint.text = text

	func get_hint() -> String:
		return _hint.text

	func add_placeholder(text: String) -> void:
		_content.add_child(TryllTheme.placeholder(text))

	func add_section(title: String, open: bool, copy: Callable = Callable()) -> VBoxContainer:
		var section: Control = Section.new().setup(title, "", open, copy)
		section.name = "Section_%d" % _sections.size()
		section.set_meta(&"title", title)
		_content.add_child(section)
		_sections.append(section)
		return section.call(&"get_body")

	func section_titles() -> PackedStringArray:
		var titles := PackedStringArray()
		for section: Control in _sections:
			titles.append(str(section.get_meta(&"title", "")))
		return titles

	func section(title: String) -> Control:
		for item: Control in _sections:
			if str(item.get_meta(&"title", "")) == title:
				return item
		return null

	func texts() -> PackedStringArray:
		var result := PackedStringArray()
		_collect_texts(_content, result)
		return result

	func restyle() -> void:
		add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.panel()))
		_top.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(TryllTheme.panel2(), TryllTheme.line(), Vector4(10, 6, 10, 7)))
		TryllTheme.style_label(_title, TryllTheme.txt(), 0.0, true)
		TryllTheme.style_label(_hint, TryllTheme.faint())
		custom_minimum_size.x = TryllTheme.px(Contract.INSPECTOR_MIN_WIDTH)

	static func _collect_texts(node: Node, out: PackedStringArray) -> void:
		for child: Node in node.get_children():
			var label := child as Label
			if label != null and label.visible:
				out.append(label.text)
			_collect_texts(child, out)


func _init() -> void:
	name = "AgentLogInspectors"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override(&"separation", 0)
	_turn_host = VBoxContainer.new()
	_turn_host.name = "TurnHost"
	_turn_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_turn_host)
	_sent = _PayloadView.new(Inspection.SENT_HEADER_TITLE)
	_sent.name = "SentView"
	add_child(_sent)
	_system = _PayloadView.new(Inspection.SYSTEM_HEADER_TITLE)
	_system.name = "SystemView"
	add_child(_system)
	custom_minimum_size.x = TryllTheme.px(Contract.INSPECTOR_MIN_WIDTH)


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


## Uses [param factory] (the [code]turn_inspector[/code] service, may be null) for Received rows and the empty state.
func setup(factory: Object) -> void:
	_factory = factory
	if _turn_view != null:
		_turn_host.remove_child(_turn_view)
		_turn_view.queue_free()
		_turn_view = null
	if _turn_fallback != null:
		_turn_host.remove_child(_turn_fallback)
		_turn_fallback.queue_free()
		_turn_fallback = null
	if _factory != null and _factory.has_method(&"new_view"):
		_turn_view = _factory.call(&"new_view")
	if _turn_view != null:
		_turn_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_turn_host.add_child(_turn_view)
	else:
		_turn_fallback = TryllTheme.muted(NO_TURN_INSPECTOR)
		_turn_fallback.name = "NoTurnInspector"
		_turn_fallback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_turn_host.add_child(_turn_fallback)
	render(null, [], null)


## Shows the view of [param row] (null = nothing selected). [param journal] and [param descriptors] are the
## store's, for the Turn view.
func render(row: RowProjection.Row, journal: Array, descriptors: Registry) -> void:
	_shown = Inspection.view_kind(row)
	if row != null and not (row.kind in [RowProjection.RowKind.SENT, RowProjection.RowKind.RECEIVED,
			RowProjection.RowKind.SYSTEM, RowProjection.RowKind.CAPTURE_GAP]):
		_shown = Inspection.ViewKind.SYSTEM
		_render_system(Inspection.unknown_row(row), row.source)
	else:
		match _shown:
			Inspection.ViewKind.SENT:
				_render_sent(Inspection.build_sent(row), row.source)
			Inspection.ViewKind.SYSTEM:
				_render_system(Inspection.build_system(row), row.source)
			_:
				_render_turn(row, journal, descriptors)
	_turn_host.visible = _shown == Inspection.ViewKind.TURN
	_sent.visible = _shown == Inspection.ViewKind.SENT
	_system.visible = _shown == Inspection.ViewKind.SYSTEM


## The view shown: [code]Inspection.ViewKind[/code] TURN, SENT or SYSTEM.
func get_shown_view() -> int:
	return _shown


## The Turn Inspector model last rendered (null for none or without the service).
func get_turn_inspection() -> Object:
	return _last_turn


## The shared Turn Inspector view control, or null without the service.
func get_turn_view() -> Control:
	return _turn_view


## The hint line of the shown Sent or System view ([code]""[/code] while the Turn view shows).
func debug_hint() -> String:
	match _shown:
		Inspection.ViewKind.SENT:
			return _sent.get_hint()
		Inspection.ViewKind.SYSTEM:
			return _system.get_hint()
	return ""


## The section titles of the shown Sent or System view, in order.
func debug_section_titles() -> PackedStringArray:
	match _shown:
		Inspection.ViewKind.SENT:
			return _sent.section_titles()
		Inspection.ViewKind.SYSTEM:
			return _system.section_titles()
	return PackedStringArray()


## The section [param title] of the shown Sent or System view, or null.
func debug_section(title: String) -> Control:
	match _shown:
		Inspection.ViewKind.SENT:
			return _sent.section(title)
		Inspection.ViewKind.SYSTEM:
			return _system.section(title)
	return null


## Every visible label text of the shown Sent or System view, in order.
func debug_texts() -> PackedStringArray:
	match _shown:
		Inspection.ViewKind.SENT:
			return _sent.texts()
		Inspection.ViewKind.SYSTEM:
			return _system.texts()
	return PackedStringArray()


func _render_turn(row: RowProjection.Row, journal: Array, descriptors: Registry) -> void:
	_last_turn = null
	if _turn_view == null:
		return
	_last_turn = Inspection.build_turn(row, journal, descriptors, _factory)
	_turn_view.call(&"render", _last_turn)


func _render_sent(model: Inspection.SentInspection, env: Dictionary) -> void:
	_sent.clear()
	if model == null:
		_sent.set_hint(Inspection.NO_SELECTION_HINT)
		_sent.add_placeholder(Inspection.SENT_PLACEHOLDER)
		return
	_sent.set_hint(model.title if model.hint.is_empty() else model.hint)
	for pair: Array in model.sections():
		_add_text_section(_sent, str(pair[0]), str(pair[1]))
	_add_raw_section(_sent, env)


func _render_system(model: Inspection.SystemInspection, env: Dictionary) -> void:
	_system.clear()
	if model == null:
		_system.set_hint(Inspection.NO_SELECTION_HINT)
		_system.add_placeholder(Inspection.SYSTEM_PLACEHOLDER)
		return
	_system.set_hint(model.title if model.hint.is_empty() else model.hint)
	var body := _system.add_section(Inspection.SECTION_DETAILS, true)
	for pair: Array in model.fields():
		body.add_child(_field(str(pair[0]), str(pair[1])))
	_add_raw_section(_system, env)


func _add_text_section(view: _PayloadView, title: String, value: String) -> void:
	var body := view.add_section(title, true)
	body.add_child(_body_label(Util.DASH if value.is_empty() else value, TryllTheme.txt()))


func _add_raw_section(view: _PayloadView, env: Dictionary) -> void:
	var raw := Util.payload_json(env, true) if not env.is_empty() else ""
	var body := view.add_section(Inspection.SECTION_RAW_JSON, false, func() -> String: return raw)
	var frame := PanelContainer.new()
	frame.name = "RawFrame"
	frame.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(Color(0, 0, 0, 0), TryllTheme.RADIUS_HEADER, TryllTheme.line(), 1, Vector4(7, 5, 7, 5)))
	var label := _body_label(Util.DASH if raw.is_empty() else raw, TryllTheme.dim())
	label.name = "RawJson"
	var mono := TryllTheme.mono_font()
	if mono != null:
		label.add_theme_font_override(&"font", mono)
	frame.add_child(label)
	body.add_child(frame)


static func _field(label_text: String, value: String) -> Control:
	var block := VBoxContainer.new()
	block.add_theme_constant_override(&"separation", 0)
	var heading := Label.new()
	heading.text = label_text
	TryllTheme.style_label(heading, TryllTheme.dim(), Style.SMALL_FONT_SIZE, true)
	block.add_child(heading)
	block.add_child(_body_label(Util.DASH if value.is_empty() else value, TryllTheme.txt()))
	var margin := MarginContainer.new()
	margin.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(8.0))
	margin.add_child(block)
	return margin


static func _body_label(text: String, fg: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TryllTheme.style_label(label, fg, Style.SUMMARY_FONT_SIZE)
	return label


func _on_host_colors_changed() -> void:
	_sent.restyle()
	_system.restyle()
