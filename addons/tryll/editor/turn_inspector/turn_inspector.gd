# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends PanelContainer
## The shared Turn Inspector view: one turn's diagnostics, hosted by Chat, the Agent Log and the Dialog Lab
## (spec 06 2.4 and 2.5).
##
## Port of Unity's [code]TryllTurnInspectorView[/code]. [method render] draws one inspection
## ([code]turn_inspection.gd[/code] [code]Inspection[/code], or [code]null[/code] for "nothing selected"); every render
## rebuilds the scroll content. The top strip holds the title, the hint and, for the Dialog Lab only, the pin row
## (PIN A / PIN B with a clear button). Below it, in order: Route (its chips narrow every block below to one node
## execution), Timing, Parameters, Checks (Lab only), Prompt &amp; output (with the A/B diff when two columns are pinned
## and the peer has diagnostics), Retrieval, Intent, Tool calls, Errors and Raw JSON. A payload with another schema
## version shows only the Diagnostics note and Raw JSON.
## [br][br]
## Payload text never goes through BBCode: labels show it verbatim and the diff body uses a [RichTextLabel] with
## [code]bbcode_enabled = false[/code] and push_color / push_bgcolor per line. The node scope resets whenever the turn key
## changes. Nothing here is persisted. Colours come from [code]editor/ui/tryll_theme.gd[/code]; sizes are unscaled pixels
## multiplied by the editor scale.

const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Section := preload("res://addons/tryll/editor/ui/tryll_section.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Model := preload("res://addons/tryll/editor/turn_inspector/turn_inspection.gd")
const Render := preload("res://addons/tryll/editor/turn_inspector/lab_json_render.gd")
const Retrieval := preload("res://addons/tryll/editor/turn_inspector/lab_retrieval.gd")
const Intent := preload("res://addons/tryll/editor/dialog_lab/core/lab_intent.gd")
const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")
const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")

## Panel title.
const TITLE := "Turn diagnostics"
## Section shown for an unsupported schema.
const SECTION_DIAGNOSTICS := "Diagnostics"
## Route section.
const SECTION_ROUTE := "Route"
## Timing section.
const SECTION_TIMING := "Timing"
## Parameters section (closed by default).
const SECTION_PARAMETERS := "Parameters"
## Checks section (Dialog Lab only).
const SECTION_CHECKS := "Checks"
## Prompt and output section.
const SECTION_PROMPT := "Prompt & output"
## Retrieval section.
const SECTION_RETRIEVAL := "Retrieval"
## Intent section.
const SECTION_INTENT := "Intent"
## Tool calls section.
const SECTION_TOOL_CALLS := "Tool calls"
## Errors section.
const SECTION_ERRORS := "Errors"
## Raw JSON section (closed by default).
const SECTION_RAW_JSON := "Raw JSON"

## Diagnostics section trailing text of an unsupported payload.
const UNSUPPORTED_TRAILING := "unsupported schema"
## Route body of a turn without nodes.
const ROUTE_NOT_EXECUTED := "Turn was not executed."
## Route help while the whole turn is shown.
const ROUTE_HELP_ALL := "Click a node to narrow the blocks below to it."
## Route help while one node is shown.
const ROUTE_HELP_SCOPED := "Showing this node only. Click it again for the whole turn."
## Route chip tooltip (after the node type) while not scoped.
const ROUTE_TIP_NARROW := " — click to narrow the panel to this node"
## Route chip tooltip (after the node type) while scoped.
const ROUTE_TIP_WIDEN := " — click to show the whole turn again"
## Parameters section trailing text.
const PARAMETERS_TRAILING := "diagnostics.parameters"
## Parameters body of a scoped node without parameters.
const PARAMETERS_NONE_SCOPED := "This node reports no parameters."
## Prompt section trailing text while diffing.
const PROMPT_DIFF_TRAILING := "diff vs peer"
## Badge of a diff segment found only in the selected turn.
const ONLY_IN_SELECTED := "only in selected"
## Badge of a diff segment found only in the peer.
const ONLY_IN_PEER := "only in peer"
## Footer of the diff.
const DIFF_FOOTER := "+ green = only in selected   ·   − red = only in peer"
## Raw JSON trailing text when the payload did not parse.
const RAW_MALFORMED := "malformed payload"
## Raw JSON note.
const RAW_NOTE := "Escape hatch. Everything above is a purpose-built view over this."
## Tool calls: parse fallback chip.
const TOOL_PARSE_FALLBACK_CHIP := "parse fallback"
## Tool calls: parse fallback explanation.
const TOOL_PARSE_FALLBACK_NOTE := "The output could not be parsed as a tool call, so no call was recorded. The raw output is kept as text, and is sent as the answer under call_or_answer."
## Tool calls: several ToolCall nodes ran ([code]%d[/code] = count).
const TOOL_MANY_NODES := "This turn ran %d ToolCall nodes. Results come from the turn's interaction components, which carry no node linkage, so they are listed for the whole turn."
## Tool calls: nothing parsed.
const TOOL_NONE := "No tool call parsed this turn."
## Tool calls: no interaction records.
const TOOL_NO_RECORDS := "Results unavailable — interaction diagnostics are off (include_interaction_in_diagnostics in server-config.json), so calls cannot be paired with their results."
## Tool calls: a call without a result.
const TOOL_NO_RESULT := "no result recorded for this call"
## Intent: accepted embedding without a runner-up.
const INTENT_NO_RUNNER_UP := "every hit shared the winning label"
## Maximum height of a transcript body before it scrolls (unscaled pixels).
const BODY_MAX_HEIGHT := 240.0
## Height of the timing bar (unscaled pixels).
const TIMING_BAR_HEIGHT := 6.0

## Emitted after every render.
signal rendered

var _turn: Model.Inspection = null
var _node_scope: int = -1
var _scope_key: String = ""
var _top: PanelContainer
var _title: Label
var _hint: Label
var _pin_row: HBoxContainer
var _scroll: ScrollContainer
var _content: VBoxContainer
var _section_titles: PackedStringArray = PackedStringArray()
var _sections: Dictionary = {}
var _rebuild_queued: bool = false


func _init() -> void:
	name = "TurnInspector"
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
	var title_row := HBoxContainer.new()
	title_row.name = "TitleRow"
	top_column.add_child(title_row)
	_title = Label.new()
	_title.name = "Title"
	_title.text = TITLE
	title_row.add_child(_title)
	_hint = Label.new()
	_hint.name = "Hint"
	_hint.text = Model.HINT_CLICK_CELL
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_row.add_child(_hint)
	_pin_row = HBoxContainer.new()
	_pin_row.name = "PinRow"
	_pin_row.visible = false
	top_column.add_child(_pin_row)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	# Everything in the panel wraps; one over-wide block must never add a horizontal scrollbar.
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_scroll)
	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override(&"separation", 0)
	_scroll.add_child(_content)
	_restyle_chrome()
	_rebuild()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)
	_restyle_chrome()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


## Draws one turn ([code]turn_inspection.gd[/code] [code]Inspection[/code]); [code]null[/code] shows the placeholder.
## The node scope resets when the turn key differs from the last render.
func render(inspection: Object) -> void:
	_turn = inspection as Model.Inspection
	var key := _turn.turn_key if _turn != null else ""
	if key != _scope_key:
		_node_scope = -1
		_scope_key = key
	_rebuild()


## The inspection shown, or [code]null[/code].
func get_inspection() -> Object:
	return _turn


## Index into the turn's [code]nodes[][/code] the blocks are narrowed to, or -1 for the whole turn.
func get_node_scope() -> int:
	return _node_scope


## Titles of the sections shown, in order (as written in the spec, not upper-cased).
func debug_section_titles() -> PackedStringArray:
	return _section_titles.duplicate()


## The section control titled [param title], or [code]null[/code].
func debug_section(title: String) -> Control:
	return _sections.get(title) as Control


## The hint text beside the title.
func debug_hint() -> String:
	return _hint.text


## True while the pin row is shown.
func debug_pins_visible() -> bool:
	return _pin_row.visible


## Every text shown in the pin row and the scroll content, in tree order (labels, buttons, rich text).
func debug_texts() -> PackedStringArray:
	var texts := PackedStringArray()
	_collect_texts(_pin_row, texts)
	_collect_texts(_content, texts)
	return texts


## Clicks route chip [param index] as the user would (toggles the node scope and renders again at once).
func debug_click_route_chip(index: int) -> void:
	_node_scope = -1 if _node_scope == index else index
	_rebuild()


## Presses the clear button of pin [param key] ([code]"A"[/code] or [code]"B"[/code]).
func debug_clear_pin(key: String) -> void:
	_on_clear_pin(key)


# ── Build ───────────────────────────────────────────────────────────────────

func _rebuild() -> void:
	_rebuild_queued = false
	_section_titles.clear()
	_sections.clear()
	_clear(_content)
	_clear(_pin_row)

	var lab := _lab_of(_turn)
	_pin_row.visible = lab != null
	if lab != null:
		_pin_row.add_child(_pin_slot("A", lab.pin_a, TryllTheme.accent()))
		_pin_row.add_child(_pin_slot("B", lab.pin_b, TryllTheme.warn()))

	if _turn == null or _turn.turn_key.is_empty():
		_hint.text = _turn.hint if _turn != null else Model.HINT_NO_RUN
		var empty_text := Contract.INSPECTOR_EMPTY_LAB if lab != null and lab.show_lab_empty_placeholder \
				else Contract.INSPECTOR_EMPTY_CHAT
		_content.add_child(TryllTheme.placeholder(empty_text))
		rendered.emit()
		return

	_hint.text = _turn.hint if not _turn.hint.is_empty() else _turn.turn_key

	if _turn.absence_reason == LabData.Absence.UNSUPPORTED_SCHEMA:
		var diagnostics := _add_section(SECTION_DIAGNOSTICS, UNSUPPORTED_TRAILING, true)
		diagnostics.add_child(TryllTheme.muted(Render.no_diagnostics_note(_turn.absence_reason)))
		if _has_raw_payload(_turn):
			_build_raw_json()
		rendered.emit()
		return

	_build_route()
	_build_timing()
	var has_diag := Model.has_usable_diagnostics(_turn)
	if has_diag:
		_build_parameters()
	if lab != null and not lab.authored_checks.is_empty():
		_build_checks(lab)
	_build_prompt(lab, has_diag)
	if has_diag:
		_build_retrieval()
		_build_intent()
		_build_tool_calls()
	if _turn.status == Model.TerminalStatus.ERROR or _turn.status == Model.TerminalStatus.SKIPPED:
		_build_errors()
	if _has_raw_payload(_turn):
		_build_raw_json()
	rendered.emit()


func _build_route() -> void:
	var scoped := _scoped_route_node()
	var trailing := str(scoped["name"]) + " only" if not scoped.is_empty() else _turn.route_trailing
	var body := _add_section(SECTION_ROUTE, trailing, true)
	if _turn.route.is_empty():
		body.add_child(TryllTheme.muted(ROUTE_NOT_EXECUTED))
		return
	var flow := HFlowContainer.new()
	flow.name = "RouteChips"
	flow.add_theme_constant_override(&"h_separation", TryllTheme.pxi(3.0))
	flow.add_theme_constant_override(&"v_separation", TryllTheme.pxi(3.0))
	for i in _turn.route.size():
		if i > 0:
			var arrow := Label.new()
			arrow.text = "→"
			TryllTheme.style_label(arrow, TryllTheme.faint())
			flow.add_child(arrow)
		flow.add_child(_route_chip(i, _turn.route[i]))
	body.add_child(flow)
	body.add_child(TryllTheme.muted(ROUTE_HELP_SCOPED if _node_scope >= 0 else ROUTE_HELP_ALL))


func _route_chip(index: int, node: Dictionary) -> Control:
	var scoped := _node_scope == index
	var chip := PanelContainer.new()
	chip.name = "RouteChip%d" % index
	chip.mouse_filter = Control.MOUSE_FILTER_STOP
	chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	chip.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(
			TryllTheme.panel() if scoped else TryllTheme.panel2(), TryllTheme.RADIUS_HEADER,
			TryllTheme.accent() if scoped else TryllTheme.line2(), 1, Vector4(6, 0, 6, 0)))
	var node_type := str(node.get("type", ""))
	chip.tooltip_text = node_type + (ROUTE_TIP_WIDEN if scoped else ROUTE_TIP_NARROW)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override(&"separation", TryllTheme.pxi(4.0))
	chip.add_child(row)
	var name_label := Label.new()
	name_label.text = str(node.get("name", ""))
	TryllTheme.style_label(name_label, TryllTheme.accent() if scoped else TryllTheme.txt(), 0.0, scoped)
	row.add_child(name_label)
	var exit_route := str(node.get("exit", ""))
	var exit_label := Label.new()
	exit_label.text = "[%s]" % exit_route
	TryllTheme.style_label(exit_label, TryllTheme.warn() if exit_route == "not_found" else TryllTheme.ok(), 10.0)
	row.add_child(exit_label)
	chip.gui_input.connect(_on_route_chip_input.bind(index, chip))
	return chip


func _on_route_chip_input(event: InputEvent, index: int, chip: Control) -> void:
	var mouse := event as InputEventMouseButton
	if mouse == null or not mouse.pressed or mouse.button_index != MOUSE_BUTTON_LEFT:
		return
	chip.accept_event()
	_node_scope = -1 if _node_scope == index else index
	# The chip that received the click is freed by the rebuild, so rebuild after the event.
	if not _rebuild_queued:
		_rebuild_queued = true
		_rebuild.call_deferred()


func _build_timing() -> void:
	var body := _add_section(SECTION_TIMING, TextFormat.fixed(float(_turn.duration_ms) / 1000.0, 3) + "s", true)
	if _turn.route.is_empty():
		body.add_child(TryllTheme.muted("—"))
		return
	body.add_child(TryllTheme.timing_bar(_turn.route, TIMING_BAR_HEIGHT))
	var legend := HFlowContainer.new()
	legend.name = "TimingLegend"
	legend.add_theme_constant_override(&"h_separation", TryllTheme.pxi(10.0))
	var spacer := Control.new()
	spacer.custom_minimum_size.y = TryllTheme.px(6.0)
	body.add_child(spacer)
	for node: Dictionary in _turn.route:
		var item := HBoxContainer.new()
		item.add_theme_constant_override(&"separation", TryllTheme.pxi(4.0))
		item.add_child(TryllTheme.swatch(TryllTheme.node_color(str(node.get("type", "")))))
		var label := Label.new()
		label.text = "%s %dms" % [str(node.get("name", "")), int(node.get("ms", 0))]
		TryllTheme.style_label(label, TryllTheme.dim())
		item.add_child(label)
		legend.add_child(item)
	if _turn.ttft_ms > 0:
		var ttft := Label.new()
		ttft.text = "TTFT %dms" % _turn.ttft_ms
		TryllTheme.style_label(ttft, TryllTheme.dim())
		legend.add_child(ttft)
	body.add_child(legend)


func _build_parameters() -> void:
	var body := _add_section(SECTION_PARAMETERS, PARAMETERS_TRAILING, false)
	var any := false
	for pair: Array in _scoped_nodes():
		var node: Variant = pair[1]
		var parameters: Variant = Json.jget(Json.jget(node, "diagnostics"), "parameters")
		if Json.kind(parameters) != Json.Kind.OBJECT or Json.jobj(parameters).is_empty():
			continue
		any = true
		var name_label := Label.new()
		name_label.text = _node_label(int(pair[0]), node)
		name_label.tooltip_text = Json.jstr(Json.jget(node, "_type"))
		name_label.mouse_filter = Control.MOUSE_FILTER_PASS
		TryllTheme.style_label(name_label, TryllTheme.txt(), 0.0, true)
		body.add_child(_spaced(name_label, 4.0))
		var dict := Json.jobj(parameters)
		for key: Variant in dict:
			var row := HBoxContainer.new()
			var key_label := Label.new()
			key_label.text = str(key)
			key_label.custom_minimum_size.x = TryllTheme.px(140.0)
			key_label.clip_text = true
			TryllTheme.style_label(key_label, TryllTheme.dim())
			row.add_child(key_label)
			var value: Variant = dict[key]
			var value_text := ""
			if Json.kind(value) == Json.Kind.ARRAY:
				var items := PackedStringArray()
				for item: Variant in Json.jarr(value):
					items.append(Render.json_scalar_to_string(item))
				value_text = "\n".join(items)
			else:
				value_text = Render.json_scalar_to_string(value)
			row.add_child(_wrap_label(value_text, TryllTheme.faint(), 11.0))
			body.add_child(row)
	if not any:
		body.add_child(TryllTheme.muted(PARAMETERS_NONE_SCOPED if _node_scope >= 0 else Contract.INSPECTOR_NO_PARAMETERS))


func _build_checks(lab: Model.LabContext) -> void:
	var fail_count := lab.failed.size()
	var body := _add_section(SECTION_CHECKS, "%d failed" % fail_count if fail_count > 0 else "all passed", true)
	for check: Variant in lab.authored_checks:
		var failure: Variant = null
		for outcome: Variant in lab.failed:
			if _check_matches(outcome, check):
				failure = outcome
				break
		var bad := failure != null
		var failure_label := str(_field(failure, "label", "")) if bad else ""
		var label := failure_label if not failure_label.is_empty() else str(_field(check, "label", ""))
		var row := HBoxContainer.new()
		row.add_child(_wrap_label(label, TryllTheme.warn() if bad else TryllTheme.dim(), 0.0))
		if bad:
			row.add_child(TryllTheme.chip("✗", TryllTheme.warn(), TryllTheme.warn_bg(), TryllTheme.warn_border()))
		else:
			row.add_child(TryllTheme.chip("✓", TryllTheme.ok(), TryllTheme.ok_bg(), TryllTheme.ok_border()))
		body.add_child(row)


func _build_prompt(lab: Model.LabContext, has_diag: bool) -> void:
	var peer: Model.Inspection = lab.diff_peer as Model.Inspection if lab != null else null
	var my_segments: Array = _scoped_segments(Render.prompt_segments(_turn.debug_info)) if has_diag else []
	var mine := Render.render_segments(my_segments) if has_diag else Render.no_diagnostics_note(_turn.absence_reason)
	var other_has_diag := peer != null and Model.has_usable_diagnostics(peer)
	var scoped := _scoped_route_node()
	var scoped_name := str(scoped["name"]) if not scoped.is_empty() else ""
	var trailing := ""
	if other_has_diag:
		trailing = PROMPT_DIFF_TRAILING
	elif not scoped.is_empty():
		trailing = scoped_name
	else:
		trailing = "%d chars" % mine.length()
	# Copy only when there is a transcript worth pasting; it copies the selected turn, not the diff.
	var copy := (func() -> String: return mine) if has_diag else Callable()
	var body := _add_section(SECTION_PROMPT, trailing, true, copy)

	if peer != null and not other_has_diag:
		body.add_child(TryllTheme.muted(Contract.INSPECTOR_NO_DIFF_PEER + " " + Render.no_diagnostics_note(peer.absence_reason)))

	if other_has_diag:
		var their_segments := _matching_segments(Render.prompt_segments(peer.debug_info), my_segments)
		for diff: Render.SegmentDiff in Render.diff_segments(my_segments, their_segments):
			var badge := ""
			if diff.pairing == Render.SegmentPairing.ONLY_MINE:
				badge = ONLY_IN_SELECTED
			elif diff.pairing == Render.SegmentPairing.ONLY_THEIRS:
				badge = ONLY_IN_PEER
			body.add_child(_segment_heading(diff.either(), badge))
			body.add_child(_diff_body(diff.lines))
		body.add_child(TryllTheme.muted(DIFF_FOOTER))
	elif my_segments.is_empty():
		if not scoped.is_empty():
			body.add_child(TryllTheme.muted("%s runs no inference, so it has no prompt or output." % scoped_name))
		else:
			body.add_child(_text_body(mine))
	else:
		var label := my_segments.size() > 1
		for seg: Render.PromptSegment in my_segments:
			if label:
				body.add_child(_segment_heading(seg, ""))
			body.add_child(_text_body(Render.render_segment_body(seg)))


func _build_retrieval() -> void:
	var parsed: Array = []
	var total_hits := 0
	for pair: Array in _scoped_nodes():
		var node: Variant = pair[1]
		if Json.jstr(Json.jget(node, "_type")) != "RetrieveNode":
			continue
		var diag: Variant = Json.jget(node, "diagnostics")
		var parameters: Variant = Json.jget(diag, "parameters")
		var hits := Retrieval.parse_hits(Json.jget(Json.jget(diag, "output"), "results"))
		total_hits += hits.size()
		parsed.append({
			"index": int(pair[0]),
			"node": node,
			"diag": diag,
			"mode": Json.jstr(Json.jget(parameters, "retrieval_mode"), Retrieval.DEFAULT_MODE),
			"threshold": Json.jnum(Json.jget(parameters, "threshold")),
			"rrf_k": Json.jint(Json.jget(parameters, "rrf_k"), Retrieval.DEFAULT_RRF_K),
			"hits": hits,
		})
	if parsed.is_empty():
		return
	var trailing := ""
	if parsed.size() == 1:
		var only: Dictionary = parsed[0]
		trailing = Retrieval.format_header((only["hits"] as Array).size(), only["mode"], only["threshold"], only["rrf_k"])
	else:
		trailing = "%d nodes · %d hits" % [parsed.size(), total_hits]
	var body := _add_section(SECTION_RETRIEVAL, trailing, true)
	var label := parsed.size() > 1
	for p: Dictionary in parsed:
		var hits: Array = p["hits"]
		if label:
			body.add_child(_node_heading(_node_label(int(p["index"]), p["node"]),
					Retrieval.format_header(hits.size(), p["mode"], p["threshold"], p["rrf_k"])))
		var query := Json.jstr(Json.jget(Json.jget(p["diag"], "input"), "query"))
		if not query.is_empty():
			body.add_child(TryllTheme.muted("query: " + query))
		if hits.is_empty():
			body.add_child(TryllTheme.muted(Retrieval.format_empty_message(p["mode"])))
			continue
		for hit: Retrieval.HitRow in hits:
			var row := HBoxContainer.new()
			row.add_child(_fixed_label(hit.format_distance(), TryllTheme.txt(), 60.0))
			row.add_child(_fixed_label(hit.id, TryllTheme.dim(), 88.0))
			var meta := Retrieval.format_hit_meta(hit)
			row.add_child(_wrap_label(hit.text if meta.is_empty() else meta + "\n" + hit.text, TryllTheme.dim(), 11.0))
			body.add_child(_ruled_row(row))


func _build_intent() -> void:
	var executions := Intent.parse_executions(_scoped_nodes())
	if executions.is_empty():
		return
	var body := _add_section(SECTION_INTENT, Intent.format_header(executions), true)
	for e: Intent.IntentExecution in executions:
		body.add_child(_intent_execution(e))
	var attached := Intent.attached_intents(_turn.debug_info)
	if not attached.is_empty():
		body.add_child(TryllTheme.muted("attached to dialog: " + ", ".join(attached)))


func _intent_execution(e: Intent.IntentExecution) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", TryllTheme.pxi(2.0))
	var head := HBoxContainer.new()
	head.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))
	var name_label := Label.new()
	name_label.text = "#%d %s" % [e.node_index, e.node_name]
	TryllTheme.style_label(name_label, TryllTheme.txt(), 11.0, true)
	head.add_child(name_label)
	var unsure := e.exit_route == "unsure" or e.status == "unsure"
	if e.accepted:
		head.add_child(TryllTheme.chip("found", TryllTheme.ok(), TryllTheme.ok_bg(), TryllTheme.ok_border()))
	else:
		head.add_child(TryllTheme.chip("unsure" if unsure else "not_found", TryllTheme.warn(), TryllTheme.warn_bg(), TryllTheme.warn_border()))
	box.add_child(_spaced(head, 6.0))
	var sub_header := Intent.format_embed_sub_header(e) if e.kind == Intent.IntentKind.EMBEDDING else Intent.format_llm_sub_header(e)
	box.add_child(TryllTheme.muted(sub_header))
	if e.kind == Intent.IntentKind.EMBEDDING:
		_embed_intent_body(box, e)
	else:
		_llm_intent_body(box, e)
	var gap := Control.new()
	gap.custom_minimum_size.y = TryllTheme.px(4.0)
	box.add_child(gap)
	return box


func _embed_intent_body(box: VBoxContainer, e: Intent.IntentExecution) -> void:
	if e.accepted:
		box.add_child(_wrap_label("—" if e.intent.is_empty() else e.intent, TryllTheme.txt(), 13.0, true))
		var meta := "distance " + Intent.format_distance(e.distance)
		if not e.record_id.is_empty():
			meta += " · id " + e.record_id
		if e.record_index != null:
			meta += " · index %d" % int(e.record_index)
		var lead := Intent.format_probability_lead(e)
		if not lead.is_empty():
			meta += " · " + lead
		box.add_child(_wrap_label(meta, TryllTheme.dim(), 11.0))
		if not e.record_text.is_empty():
			box.add_child(_wrap_label(e.record_text, TryllTheme.dim(), 11.0))
		if not e.runner_up_intent.is_empty():
			var runner_text := "runner-up %s @ %s (margin %s)" % [e.runner_up_intent,
					Intent.format_distance(e.runner_up_distance), Intent.format_distance(e.margin)]
			if e.runner_up_probability != null:
				runner_text += " · p " + Intent.format_prob(e.runner_up_probability)
			box.add_child(TryllTheme.muted(runner_text))
		else:
			box.add_child(TryllTheme.muted(INTENT_NO_RUNNER_UP))
	else:
		var reason := "not_found" if e.not_found_reason.is_empty() else e.not_found_reason
		box.add_child(_chip_row(reason))
		var rejected := Intent.resolve_label(e)
		if not rejected.is_empty():
			var text := "rejected %s @ %s" % [rejected, Intent.format_distance(e.distance)]
			if e.threshold != null:
				text += " (threshold %s)" % TextFormat.fixed(float(e.threshold), 2)
			box.add_child(TryllTheme.muted(text))
			var lead := Intent.format_probability_lead(e)
			if not lead.is_empty():
				box.add_child(TryllTheme.muted(lead))

	if e.topk.is_empty():
		box.add_child(TryllTheme.muted(Intent.format_empty_message(e)))
		return
	for hit: Intent.Candidate in e.topk:
		var beyond := e.threshold != null and hit.distance != null and float(hit.distance) > float(e.threshold)
		var row := HBoxContainer.new()
		row.add_child(_fixed_label("#%d" % hit.rank, TryllTheme.faint() if beyond else TryllTheme.dim(), 28.0))
		row.add_child(_fixed_label(Intent.format_distance(hit.distance), TryllTheme.faint() if beyond else TryllTheme.txt(), 60.0))
		if hit.probability != null:
			row.add_child(_fixed_label("p " + Intent.format_prob(hit.probability),
					TryllTheme.faint() if beyond else TryllTheme.txt(), 56.0))
		row.add_child(_wrap_label(hit.intent, TryllTheme.faint() if beyond else TryllTheme.dim(), 0.0))
		box.add_child(_ruled_row(row))


func _llm_intent_body(box: VBoxContainer, e: Intent.IntentExecution) -> void:
	var shown := e.intent if e.accepted else Intent.resolve_label(e)
	if not shown.is_empty():
		box.add_child(_wrap_label(shown, TryllTheme.txt(), 13.0, true))
	var strip := "letter %s · top %s · second %s · margin %s" % [
		"—" if e.predicted_letter.is_empty() else e.predicted_letter, Intent.format_prob(e.top_prob),
		Intent.format_prob(e.second_prob), Intent.format_prob(e.margin_result)]
	box.add_child(_wrap_label(strip, TryllTheme.dim(), 11.0))
	if e.probs_length_mismatch:
		box.add_child(_chip_row(Intent.format_mismatch_warning(e)))
	if e.probs.is_empty():
		if not e.not_found_reason.is_empty():
			box.add_child(_chip_row(e.not_found_reason))
		return
	var max_prob := 0.0
	for p: Intent.LabelProb in e.probs:
		max_prob = maxf(max_prob, p.prob)
	if max_prob <= 0.0:
		max_prob = 1.0
	for i in e.probs.size():
		var p: Intent.LabelProb = e.probs[i]
		box.add_child(_prob_bar(p.label, p.prob, max_prob, e.threshold))
		if i == 0 and e.margin_result != null:
			box.add_child(TryllTheme.muted("margin " + Intent.format_prob(e.margin_result)))


func _prob_bar(label: String, prob: float, max_prob: float, threshold: Variant) -> Control:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_fixed_label("—" if label.is_empty() else label, TryllTheme.dim(), 88.0))
	var marker := -1.0
	if threshold != null and max_prob > 0.0:
		marker = clampf(float(threshold) / max_prob, 0.0, 1.0)
		row.tooltip_text = "threshold " + TextFormat.fixed(float(threshold), 2)
	var track := _ProbTrack.new(prob / max_prob if max_prob > 0.0 else 0.0, marker)
	row.add_child(track)
	var number := _fixed_label(Intent.format_prob(prob), TryllTheme.txt(), 42.0)
	number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(number)
	return row


func _build_tool_calls() -> void:
	var tool_nodes: Array = []
	for pair: Array in _scoped_nodes():
		if Json.jstr(Json.jget(pair[1], "_type")) == "ToolCallNode":
			tool_nodes.append(pair)
	if tool_nodes.is_empty():
		return
	var node_calls: Array = []
	var parse_fallback := false
	var exits := PackedStringArray()
	for pair: Array in tool_nodes:
		var output: Variant = Json.jget(Json.jget(pair[1], "diagnostics"), "output")
		node_calls.append_array(Json.jarr(Json.jget(output, "tool_calls")))
		if Json.jbool(Json.jget(output, "parse_fallback")):
			parse_fallback = true
		var exit_route := Json.jstr(Json.jget(pair[1], "exit_route"))
		if not exit_route.is_empty():
			exits.append(exit_route)
	var records: Array = []
	var results: Array = []
	for component: Variant in Json.jarr(Json.jget(Json.jget(_turn.debug_info, "interaction"), "components")):
		match Json.jstr(Json.jget(component, "_type")):
			"ToolCallRecord":
				records.append(component)
			"ToolResultComponent":
				results.append(component)
	var call_count := records.size() if not records.is_empty() else node_calls.size()
	var exit_text := ", ".join(exits)
	var turn_tool_nodes := 0
	for node: Dictionary in _turn.route:
		if str(node.get("type", "")) == "ToolCallNode":
			turn_tool_nodes += 1

	var body := _add_section(SECTION_TOOL_CALLS, "%d · %s" % [call_count, exit_text] if call_count > 0 else exit_text, true)
	if parse_fallback:
		body.add_child(_chip_row(TOOL_PARSE_FALLBACK_CHIP))
		body.add_child(TryllTheme.muted(TOOL_PARSE_FALLBACK_NOTE))
		for pair: Array in tool_nodes:
			var output: Variant = Json.jget(Json.jget(pair[1], "diagnostics"), "output")
			if not Json.jbool(Json.jget(output, "parse_fallback")):
				continue
			var failure := Json.jstr(Json.jget(output, "parse_failure"))
			var error := Json.jstr(Json.jget(output, "parse_error"))
			if not failure.is_empty():
				body.add_child(TryllTheme.muted("%s: %s" % [failure, error] if not error.is_empty() else failure))
	if turn_tool_nodes > 1:
		body.add_child(TryllTheme.muted(TOOL_MANY_NODES % turn_tool_nodes))
	if call_count == 0:
		body.add_child(TryllTheme.muted(TOOL_NONE))
		return
	if records.is_empty():
		body.add_child(TryllTheme.muted(TOOL_NO_RECORDS))
		for tool_call: Variant in node_calls:
			body.add_child(_tool_call_card(Json.jstr(Json.jget(tool_call, "name")),
					Json.jstr(Json.jget(tool_call, "arguments_json")), ""))
		return
	for record: Variant in records:
		var call_id := Json.jstr(Json.jget(record, "call_id"))
		var tool_name := Json.jstr(Json.jget(record, "tool_name"))
		var args := _raw_args_for_tool(node_calls, tool_name)
		if args.is_empty():
			args = _flattened_args_of(record)
		var result_text := ""
		for result: Variant in results:
			if Json.jstr(Json.jget(result, "call_id")) == call_id:
				result_text = Json.jstr(Json.jget(result, "text"))
				break
		body.add_child(_tool_call_card(tool_name, args, result_text))


func _tool_call_card(tool_name: String, args_json: String, result_text: String) -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.code_bg(), TryllTheme.RADIUS_HEADER,
			TryllTheme.line(), 1, Vector4(8, 4, 6, 5)))
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", TryllTheme.pxi(2.0))
	card.add_child(column)
	var name_label := Label.new()
	name_label.text = tool_name
	TryllTheme.style_label(name_label, TryllTheme.txt(), 0.0, true)
	column.add_child(name_label)
	column.add_child(_wrap_label(Render.pretty_json_or_raw(args_json), TryllTheme.dim(), 11.0))
	if result_text.is_empty():
		# Normal for RouteOnly / Notify / bare Pause: those write no result component at all.
		column.add_child(TryllTheme.muted(TOOL_NO_RESULT))
	else:
		column.add_child(_wrap_label("→ " + result_text, TryllTheme.ok(), 11.0))
	return _spaced(card, 4.0)


func _build_errors() -> void:
	var body := _add_section(SECTION_ERRORS, Model.terminal_status_name(_turn.status), true)
	body.add_child(_wrap_label(_turn.error_text,
			TryllTheme.err() if _turn.status == Model.TerminalStatus.ERROR else TryllTheme.faint(), 0.0))


func _build_raw_json() -> void:
	var debug: Variant = _turn.debug_info
	var has_debug := not Json.is_null(debug)
	var key_count := Json.jobj(debug).size() if Json.kind(debug) == Json.Kind.OBJECT else 0
	var malformed := not has_debug and not _turn.raw_diagnostics_text.is_empty()
	var raw := Render.pretty_print_json(debug, 0) if has_debug else _turn.raw_diagnostics_text
	var trailing := RAW_MALFORMED if malformed else "%d top-level keys" % key_count
	var body := _add_section(SECTION_RAW_JSON, trailing, false, func() -> String: return raw)
	body.add_child(TryllTheme.muted(RAW_NOTE))
	var host := PanelContainer.new()
	host.name = "RawHost"
	host.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.code_bg(), TryllTheme.RADIUS_HEADER,
			TryllTheme.line(), 1, Vector4(7, 5, 7, 5)))
	# A plain Label: a malformed payload stays inert text and is never read as markup.
	host.add_child(_wrap_label(raw, TryllTheme.dim(), 11.0))
	body.add_child(host)


# ── Pieces ──────────────────────────────────────────────────────────────────

func _add_section(title: String, trailing: String, open: bool, copy: Callable = Callable()) -> VBoxContainer:
	var section: Control = Section.new()
	section.name = "Section" + title.replace(" ", "").replace("&", "And")
	section.call(&"setup", title, trailing, open, copy)
	_content.add_child(section)
	_section_titles.append(title)
	_sections[title] = section
	return section.call(&"get_body") as VBoxContainer


func _pin_slot(key: String, value: String, accent: Color) -> Control:
	var filled := not value.is_empty()
	var slot := PanelContainer.new()
	slot.name = "Pin" + key
	slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slot.size_flags_stretch_ratio = 1.0
	slot.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(Color(0, 0, 0, 0), TryllTheme.RADIUS_HEADER,
			accent if filled else TryllTheme.line2(), 1, Vector4(6, 2, 4, 3)))
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 0)
	slot.add_child(column)
	var head := HBoxContainer.new()
	column.add_child(head)
	var key_label := Label.new()
	key_label.text = "PIN " + key
	key_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TryllTheme.style_label(key_label, TryllTheme.txt() if filled else TryllTheme.faint(), 10.0, true)
	head.add_child(key_label)
	if filled:
		var clear := Button.new()
		clear.name = "Clear"
		clear.text = "✕"
		clear.flat = true
		clear.focus_mode = Control.FOCUS_NONE
		clear.add_theme_font_size_override(&"font_size", TryllTheme.pxi(10.0))
		clear.pressed.connect(_on_clear_pin.bind(key))
		head.add_child(clear)
	var value_label := Label.new()
	value_label.text = "column " + value if filled else "—"
	value_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	TryllTheme.style_label(value_label, TryllTheme.txt() if filled else TryllTheme.faint())
	column.add_child(value_label)
	return slot


func _on_clear_pin(key: String) -> void:
	var lab := _lab_of(_turn)
	if lab != null and lab.on_clear_pin.is_valid():
		lab.on_clear_pin.call(key)


func _segment_heading(seg: Render.PromptSegment, badge: String) -> Control:
	var head := _node_heading("#%d %s" % [seg.node_index, seg.node_name],
			"" if seg.exit_route.is_empty() else "[%s]" % seg.exit_route)
	head.tooltip_text = seg.node_type
	if not badge.is_empty():
		var row := head.get_child(0) as HBoxContainer
		row.add_child(TryllTheme.chip(badge, TryllTheme.warn(), TryllTheme.warn_bg(), TryllTheme.warn_border()))
	return head


func _node_heading(label: String, trailing: String) -> Control:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_theme_constant_override(&"separation", TryllTheme.pxi(5.0))
	var title := Label.new()
	title.text = label
	TryllTheme.style_label(title, TryllTheme.txt(), 11.0, true)
	row.add_child(title)
	if not trailing.is_empty():
		var faint := Label.new()
		faint.text = trailing
		TryllTheme.style_label(faint, TryllTheme.faint(), 10.0)
		row.add_child(faint)
	var box := MarginContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	box.add_theme_constant_override(&"margin_top", TryllTheme.pxi(6.0))
	box.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(2.0))
	box.add_child(row)
	return box


func _text_body(text: String) -> Control:
	return _capped_host(_wrap_label(text, TryllTheme.txt(), 11.0))


func _diff_body(lines: Array) -> Control:
	var rich := RichTextLabel.new()
	rich.name = "Diff"
	# Payload text is never parsed as BBCode.
	rich.bbcode_enabled = false
	rich.fit_content = true
	rich.scroll_active = false
	rich.selection_enabled = true
	rich.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rich.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rich.add_theme_font_size_override(&"normal_font_size", TryllTheme.pxi(11.0))
	for i in lines.size():
		var entry: Dictionary = lines[i]
		var op := int(entry["op"])
		var line := str(entry["line"])
		var prefix := "  "
		var fg := TryllTheme.txt()
		var bg := Color(0, 0, 0, 0)
		if op == Render.DiffOp.ADDED:
			prefix = "+ "
			fg = TryllTheme.diff_added()
			bg = TryllTheme.ok_bg()
		elif op == Render.DiffOp.REMOVED:
			prefix = "− "
			fg = TryllTheme.diff_removed()
			bg = TryllTheme.err_bg()
		rich.push_color(fg)
		if bg.a > 0.0:
			rich.push_bgcolor(bg)
		rich.add_text(prefix + (" " if line.is_empty() else line))
		if bg.a > 0.0:
			rich.pop()
		rich.pop()
		if i < lines.size() - 1:
			rich.newline()
	return _capped_host(rich)


# The bordered, height-capped box every transcript body sits in.
func _capped_host(content: Control) -> Control:
	var frame := PanelContainer.new()
	frame.name = "BodyHost"
	frame.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.code_bg(), TryllTheme.RADIUS_HEADER,
			TryllTheme.line(), 1, Vector4(7, 5, 7, 5)))
	frame.add_child(_CappedScroll.new(content, TryllTheme.px(BODY_MAX_HEIGHT)))
	return frame


func _wrap_label(text: String, fg: Color, font_size: float, bold: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.custom_minimum_size.x = 1.0
	TryllTheme.style_label(label, fg, font_size, bold)
	return label


func _fixed_label(text: String, fg: Color, width: float) -> Label:
	var label := Label.new()
	label.text = text
	label.clip_text = true
	label.custom_minimum_size.x = TryllTheme.px(width)
	label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	TryllTheme.style_label(label, fg)
	return label


func _chip_row(text: String) -> Control:
	var row := HBoxContainer.new()
	row.add_child(TryllTheme.chip(text, TryllTheme.warn(), TryllTheme.warn_bg(), TryllTheme.warn_border()))
	return row


func _ruled_row(row: Control) -> Control:
	var box := PanelContainer.new()
	box.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(Color(0, 0, 0, 0), TryllTheme.line(), Vector4(0, 0, 0, 2)))
	box.add_child(row)
	return _spaced(box, 0.0, 2.0)


func _spaced(control: Control, top: float, bottom: float = 0.0) -> Control:
	var box := MarginContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	box.add_theme_constant_override(&"margin_top", TryllTheme.pxi(top))
	box.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(bottom))
	box.add_child(control)
	return box


# ── Scope and data helpers ──────────────────────────────────────────────────

# The route entry the panel is narrowed to, or {} for the whole turn. Bounds-checked.
func _scoped_route_node() -> Dictionary:
	if _turn != null and _node_scope >= 0 and _node_scope < _turn.route.size():
		return _turn.route[_node_scope]
	return {}


# The turn's node records in scope, each as [index in nodes[], node].
func _scoped_nodes() -> Array:
	var result: Array = []
	var nodes := Json.jarr(Json.jget(_turn.debug_info, "nodes"))
	for i in nodes.size():
		if _node_scope < 0 or _node_scope == i:
			result.append([i, nodes[i]])
	return result


func _scoped_segments(all: Array) -> Array:
	if _node_scope < 0:
		return all
	var result: Array = []
	for seg: Render.PromptSegment in all:
		if seg.node_index == _node_scope:
			result.append(seg)
	return result


# The peer's segments to compare against: all of them, or (scoped) those sharing a pair key with mine.
func _matching_segments(theirs: Array, mine: Array) -> Array:
	if _node_scope < 0:
		return theirs
	var keys: Dictionary = {}
	for seg: Render.PromptSegment in mine:
		keys[seg.pair_key()] = true
	var result: Array = []
	for seg: Render.PromptSegment in theirs:
		if keys.has(seg.pair_key()):
			result.append(seg)
	return result


static func _node_label(index: int, node: Variant) -> String:
	return "#%d %s" % [index, Json.jstr(Json.jget(node, "name"))]


static func _has_raw_payload(turn: Model.Inspection) -> bool:
	return turn != null and (not turn.raw_diagnostics_text.is_empty() or not Json.is_null(turn.debug_info))


static func _lab_of(turn: Model.Inspection) -> Model.LabContext:
	return turn.lab as Model.LabContext if turn != null else null


# The un-flattened arguments_json the model emitted for [param tool_name], or "".
static func _raw_args_for_tool(node_calls: Array, tool_name: String) -> String:
	for tool_call: Variant in node_calls:
		if Json.jstr(Json.jget(tool_call, "name")) == tool_name:
			var raw := Json.jstr(Json.jget(tool_call, "arguments_json"))
			if not raw.is_empty():
				return raw
	return ""


# A ToolCallRecord's flattened arg.<name> keys regrouped as a JSON-looking object.
static func _flattened_args_of(record: Variant) -> String:
	var parts := PackedStringArray()
	var dict := Json.jobj(record)
	for key: Variant in dict:
		var key_text := str(key)
		if key_text.begins_with("arg."):
			parts.append("\"%s\": \"%s\"" % [key_text.substr(4), Json.jstr(dict[key])])
	return "{}" if parts.is_empty() else "{ " + ", ".join(parts) + " }"


# Same scope and index (LabChecks.matches), read duck-typed.
static func _check_matches(outcome: Variant, check: Variant) -> bool:
	if outcome == null or check == null:
		return false
	return int(_field(outcome, "scope", -1)) == int(_field(check, "scope", -2)) \
			and int(_field(outcome, "index", -1)) == int(_field(check, "index", -2))


static func _field(source: Variant, key: String, fallback: Variant) -> Variant:
	var value: Variant = null
	if source is Dictionary:
		value = (source as Dictionary).get(key)
	elif source is Object and is_instance_valid(source):
		value = (source as Object).get(StringName(key))
	return fallback if value == null else value


static func _clear(container: Node) -> void:
	for child: Node in container.get_children():
		container.remove_child(child)
		child.queue_free()


static func _collect_texts(node: Node, texts: PackedStringArray) -> void:
	if node is Label:
		texts.append((node as Label).text)
	elif node is RichTextLabel:
		texts.append((node as RichTextLabel).get_parsed_text())
	elif node is Button:
		texts.append((node as Button).text)
	for child: Node in node.get_children():
		_collect_texts(child, texts)


func _restyle_chrome() -> void:
	var root_box := TryllTheme.flat_box(TryllTheme.bg())
	root_box.border_color = TryllTheme.line()
	root_box.border_width_left = TryllTheme.pxi(1.0)
	add_theme_stylebox_override(&"panel", root_box)
	custom_minimum_size.x = TryllTheme.px(Contract.INSPECTOR_MIN_WIDTH)
	_top.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(TryllTheme.bg(), TryllTheme.line(), Vector4(10, 6, 10, 7)))
	TryllTheme.style_label(_title, TryllTheme.txt(), 0.0, true)
	TryllTheme.style_label(_hint, TryllTheme.faint())
	(_title.get_parent() as HBoxContainer).add_theme_constant_override(&"separation", TryllTheme.pxi(8.0))
	_pin_row.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))


func _on_host_colors_changed() -> void:
	_restyle_chrome()
	if not _rebuild_queued:
		_rebuild_queued = true
		_rebuild.call_deferred()


## A vertical scroll that grows with its content up to a cap, then scrolls.
class _CappedScroll:
	extends ScrollContainer

	var _cap: float = 240.0
	var _content: Control = null

	func _init(content: Control, cap: float) -> void:
		_cap = cap
		_content = content
		horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(content)
		content.minimum_size_changed.connect(_queue_fit)
		content.resized.connect(_queue_fit)
		_fit()

	func _queue_fit() -> void:
		_fit.call_deferred()

	func _fit() -> void:
		if not is_instance_valid(_content):
			return
		var wanted := minf(_content.get_combined_minimum_size().y, _cap)
		if not is_equal_approx(custom_minimum_size.y, wanted):
			custom_minimum_size.y = wanted


## The track of one LLM probability bar: accent fill for the share, a warning marker at the threshold.
class _ProbTrack:
	extends Control

	const TryllThemeRef := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

	var _fraction: float = 0.0
	var _marker: float = -1.0

	func _init(fraction: float, marker: float) -> void:
		_fraction = clampf(fraction, 0.0, 1.0)
		_marker = marker
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_PASS
		custom_minimum_size = Vector2(TryllThemeRef.px(40.0), TryllThemeRef.px(8.0))

	func _draw() -> void:
		var rect := Rect2(Vector2.ZERO, size)
		var track := StyleBoxFlat.new()
		track.bg_color = TryllThemeRef.track_bg()
		track.set_corner_radius_all(TryllThemeRef.pxi(TryllThemeRef.RADIUS_BAR))
		draw_style_box(track, rect)
		if _fraction > 0.0:
			draw_rect(Rect2(0.0, 0.0, size.x * _fraction, size.y), TryllThemeRef.accent())
		if _marker >= 0.0:
			var x := clampf(size.x * _marker - 1.0, 0.0, maxf(0.0, size.x - 2.0))
			draw_rect(Rect2(x, 0.0, 2.0, size.y), TryllThemeRef.warn())
