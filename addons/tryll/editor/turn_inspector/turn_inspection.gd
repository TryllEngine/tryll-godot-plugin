# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The Turn Inspector's model and its factories (spec 06 2.2).
##
## Port of Unity's [code]TryllTurnInspection[/code], [code]TryllTurnLabContext[/code] and
## [code]TryllTurnInspectionFactory[/code]. An [Inspection] is the neutral per-turn input of the shared view
## ([code]turn_inspector.gd[/code]): Chat and the Agent Log build it with [method from_chat_turn], the Dialog Lab with
## [method from_lab], and every host shows [method empty] while nothing is selected. Lab pins, authored checks and
## the A/B diff peer travel only in the optional [LabContext].
## [br][br]
## The schema gate: only [code]schema_version 2[/code] diagnostics are rendered ([method classify_schema]). Any other
## payload keeps its raw text for the Raw JSON section but is marked [code]UNSUPPORTED_SCHEMA[/code]. The absence
## reasons are [code]lab_data.gd[/code]'s [code]Absence[/code] enum (aliased here as [constant AbsenceReason]), in
## spec order: NONE, SEEDED, SKIPPED, UNAVAILABLE, UNSUPPORTED_SCHEMA, EMPTY, CREATED_BEFORE_DIAGNOSTICS_CAPTURE.
## [br][br]
## [method from_lab] reads the Dialog Lab dataset and cells duck-typed (objects or dictionaries with the field names of
## spec 06 3.2: [code]dataset.samples[].{id, variant_id, seed}[/code], [code]dataset.variants[].{id, label}[/code],
## [code]dataset.dialogues[].name[/code], [code]dataset.turns[].checks[/code]; [code]cell.{key, sample_id, turn_index,
## dialogue_index, step_index, seeded, text, status, route, ms, ttft, failed, raw_debug_info}[/code]), so this file
## does not depend on the Lab's view-model scripts.
## [br][br]
## The editor feature publishes an instance of this script as the [code]turn_inspector[/code] service. Its static
## functions can be called on the instance ([code]factory.call(&"empty", hint)[/code]), and [method new_view] creates
## the shared view control.

const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")

## How a turn ended (Unity [code]TryllTurnTerminalStatus[/code]).
enum TerminalStatus { SUCCESS, CANCELLED, ERROR, SKIPPED }

## Why a turn has no usable diagnostics: the Dialog Lab's [code]LabData.Absence[/code] enum.
const AbsenceReason = LabData.Absence
## The one diagnostics schema version the inspector renders.
const SUPPORTED_SCHEMA_VERSION := 2
## Unity name of each [enum TerminalStatus] (the Errors section trailing text).
const TERMINAL_STATUS_NAMES: PackedStringArray = ["Success", "Cancelled", "Error", "Skipped"]
## Hint of an inspection without a run.
const HINT_NO_RUN := "no run yet"
## Hint of a Lab inspection without a selected cell.
const HINT_CLICK_CELL := "click a cell"
## Path of the shared view script.
const VIEW_SCRIPT_PATH := "res://addons/tryll/editor/turn_inspector/turn_inspector.gd"


## The Lab-only overlay of an inspection; [code]null[/code] outside the Dialog Lab.
class LabContext:
	extends RefCounted
	## Sample id pinned as A, or [code]""[/code].
	var pin_a: String = ""
	## Sample id pinned as B, or [code]""[/code].
	var pin_b: String = ""
	## Called with [code]"A"[/code] or [code]"B"[/code] when the user clears a pin.
	var on_clear_pin: Callable = Callable()
	## The turn's authored check rows ([code]LabData.LabCheck[/code] or objects with [code]label, kind, arg, scope,
	## index[/code]).
	var authored_checks: Array = []
	## The turn's failed outcomes ([code]LabData.CheckOutcome[/code] or objects with [code]scope, index, label[/code]).
	var failed: Array = []
	## The pinned peer turn for the A/B prompt diff (an [Inspection]), or [code]null[/code].
	var diff_peer: RefCounted = null
	## Show the Lab empty-state text while nothing is selected.
	var show_lab_empty_placeholder: bool = true


## The neutral per-turn input of the Turn Inspector view.
class Inspection:
	extends RefCounted
	## Stable local key (Lab cell key, chat turn id, [code]turn:e:a:r[/code]); empty shows the placeholder.
	var turn_key: String = ""
	## Text beside the title.
	var hint: String = ""
	## Route section trailing text while no node is scoped (Lab: the variant label).
	var route_trailing: String = ""
	## The answer text.
	var answer_text: String = ""
	## [enum TerminalStatus].
	var status: int = TerminalStatus.SUCCESS
	## Error text (Error and Skipped turns).
	var error_text: String = ""
	## The route: [code][{name, type, exit, ms}][/code].
	var route: Array = []
	## Turn duration in milliseconds.
	var duration_ms: int = 0
	## Time to first token in milliseconds.
	var ttft_ms: int = 0
	## The parsed diagnostics, or [code]null[/code] when absent.
	var debug_info: Variant = null
	## The exact wire text of the diagnostics (may be malformed), or [code]""[/code].
	var raw_diagnostics_text: String = ""
	## Why there are no usable diagnostics ([constant AbsenceReason]); NONE when there are.
	var absence_reason: int = LabData.Absence.UNAVAILABLE
	## The Lab overlay ([LabContext]), or [code]null[/code].
	var lab: RefCounted = null


## A placeholder inspection: no turn key, absence UNAVAILABLE, [param hint] beside the title.
static func empty(hint: String = HINT_NO_RUN) -> Inspection:
	var turn := Inspection.new()
	turn.hint = hint
	turn.absence_reason = LabData.Absence.UNAVAILABLE
	return turn


## UNSUPPORTED_SCHEMA unless [param debug_info] is an object whose [code]schema_version[/code] is a finite number equal
## to [constant SUPPORTED_SCHEMA_VERSION]; NONE when it is.
static func classify_schema(debug_info: Variant) -> int:
	if Json.kind(debug_info) != Json.Kind.OBJECT:
		return LabData.Absence.UNSUPPORTED_SCHEMA
	var version: Variant = Json.jget(debug_info, "schema_version")
	if Json.kind(version) != Json.Kind.NUMBER:
		return LabData.Absence.UNSUPPORTED_SCHEMA
	var number := float(version)
	if is_nan(number) or is_inf(number) or number != float(SUPPORTED_SCHEMA_VERSION):
		return LabData.Absence.UNSUPPORTED_SCHEMA
	return LabData.Absence.NONE


## Sets [param turn]'s absence: [param fallback] when it has no diagnostics, else the [method classify_schema] result.
## The raw payload is kept either way.
static func apply_schema_gate(turn: Inspection, fallback: int) -> void:
	if turn == null:
		return
	if Json.is_null(turn.debug_info):
		turn.absence_reason = fallback
		return
	turn.absence_reason = classify_schema(turn.debug_info)


## True when [param turn] carries diagnostics the inspector renders (absence NONE and a payload).
static func has_usable_diagnostics(turn: Object) -> bool:
	if turn == null or not is_instance_valid(turn):
		return false
	return int(turn.get(&"absence_reason")) == LabData.Absence.NONE and not Json.is_null(turn.get(&"debug_info"))


## Chat and Agent Log inspection. When [param raw_text] is empty or does not parse, there are no diagnostics and the
## absence is EMPTY; otherwise the diagnostics are the parsed [param raw_text] (the [param debug_info] argument is
## ignored) and the absence is the [method classify_schema] result. [param route] items are dictionaries or objects
## with [code]name, type, exit, ms[/code].
static func from_chat_turn(turn_key: String, hint: String, answer: String, status: int, error_text: String,
		route: Array, duration_ms: int, ttft_ms: int, debug_info: Variant, raw_text: String) -> Inspection:
	var turn := Inspection.new()
	turn.turn_key = turn_key
	turn.hint = hint
	turn.answer_text = answer
	turn.status = status
	turn.error_text = error_text
	turn.route = normalize_route(route)
	turn.duration_ms = duration_ms
	turn.ttft_ms = ttft_ms
	turn.debug_info = debug_info
	turn.raw_diagnostics_text = raw_text
	# Chat requests diagnostics for every create, so empty and malformed wire text are payload absence, while any
	# valid JSON document (JSON null and non-object roots included) goes through the strict schema gate.
	var parsed := Json.parse(raw_text) if not raw_text.is_empty() else {"ok": false, "value": null}
	if not bool(parsed["ok"]):
		turn.debug_info = null
		turn.absence_reason = LabData.Absence.EMPTY
		return turn
	turn.debug_info = parsed["value"]
	turn.absence_reason = classify_schema(turn.debug_info)
	return turn


## The route of [param debug_info]: one [code]{name, type, exit, ms}[/code] per [code]nodes[][/code] entry, with
## [code]ms = int(duration_s * 1000)[/code].
static func extract_route(debug_info: Variant) -> Array:
	var route: Array = []
	for node: Variant in Json.jarr(Json.jget(debug_info, "nodes")):
		route.append({
			"name": Json.jstr(Json.jget(node, "name")),
			"type": Json.jstr(Json.jget(node, "_type")),
			"exit": Json.jstr(Json.jget(node, "exit_route")),
			"ms": int(Json.jnum(Json.jget(node, "duration_s")) * 1000.0),
		})
	return route


## [param route] as [code][{name, type, exit, ms}][/code] dictionaries; items may be dictionaries or objects with those
## fields. Null items are dropped.
static func normalize_route(route: Variant) -> Array:
	var result: Array = []
	if not (route is Array):
		return result
	for node: Variant in route:
		if node == null:
			continue
		result.append({
			"name": str(_field(node, "name", "")),
			"type": str(_field(node, "type", "")),
			"exit": str(_field(node, "exit", "")),
			"ms": _to_int(_field(node, "ms", 0)),
		})
	return result


## The cell key of the Dialog Lab grid: [code]{sample_id}:{turn_index}[/code].
static func cell_key(sample_id: String, turn_index: int) -> String:
	return "%s:%d" % [sample_id, turn_index]


## The Unity name of a [enum TerminalStatus] ([code]Error[/code], [code]Skipped[/code], ...).
static func terminal_status_name(status: int) -> String:
	return TERMINAL_STATUS_NAMES[status] if status >= 0 and status < TERMINAL_STATUS_NAMES.size() else str(status)


## The absence of a Dialog Lab cell: UNAVAILABLE for none, SEEDED for a seeded turn, SKIPPED for a skipped cell,
## UNAVAILABLE without diagnostics, else the [method classify_schema] result.
static func absence_from_lab_cell(cell: Variant) -> int:
	if cell == null:
		return LabData.Absence.UNAVAILABLE
	if bool(_field(cell, "seeded", false)):
		return LabData.Absence.SEEDED
	if _cell_status(cell) == LabData.CellStatus.SKIPPED:
		return LabData.Absence.SKIPPED
	var debug: Variant = _cell_debug(cell)["debug"]
	if Json.is_null(debug):
		return LabData.Absence.UNAVAILABLE
	return classify_schema(debug)


## The Dialog Lab inspection of the cell [param selected_key] of [param cells] (a dictionary key -> cell, or an array of
## cells). With no dataset or cells the hint is [constant HINT_NO_RUN], with no or an unknown selection
## [constant HINT_CLICK_CELL]; both carry a Lab context that shows the Lab placeholder. Otherwise the inspection holds
## the cell's turn, the hint [code]{sample} · {dialogue · }turn {n} · seed {seed}[/code], the variant label as route
## trailing text, the turn's authored checks and failed outcomes, and, when both pins are set, the other pinned
## column's cell of the same turn as the diff peer.
static func from_lab(dataset: Variant, cells: Variant, selected_key: String, pin_a: String, pin_b: String,
		on_clear_pin: Callable) -> Inspection:
	var context := LabContext.new()
	context.pin_a = pin_a
	context.pin_b = pin_b
	context.on_clear_pin = on_clear_pin
	context.show_lab_empty_placeholder = true
	var cell_map := _cell_map(cells)
	if dataset == null or cells == null:
		var none := empty(HINT_NO_RUN)
		none.lab = context
		return none
	if selected_key.is_empty() or not cell_map.has(selected_key):
		var unselected := empty(HINT_CLICK_CELL)
		unselected.lab = context
		return unselected

	var cell: Variant = cell_map[selected_key]
	var sample_id := str(_field(cell, "sample_id", ""))
	var sample: Variant = _find_by_id(_array_field(dataset, "samples"), sample_id)
	var variant: Variant = null
	if sample != null:
		variant = _find_by_id(_array_field(dataset, "variants"), str(_field(sample, "variant_id", "")))

	var turn := _from_cell_core(cell)
	turn.turn_key = str(_field(cell, "key", selected_key))
	var dialogues := _array_field(dataset, "dialogues")
	var dialogue_index := _to_int(_field(cell, "dialogue_index", 0))
	var dialogue := ""
	if dialogues.size() > 1 and dialogue_index >= 0 and dialogue_index < dialogues.size():
		dialogue = str(_field(dialogues[dialogue_index], "name", "")) + " · "
	var step := _to_int(_field(cell, "step_index", 0)) + 1
	if sample != null:
		turn.hint = "%s · %sturn %d · seed %d" % [sample_id, dialogue, step, _to_int(_field(sample, "seed", 0))]
	else:
		turn.hint = "%s · %sturn %d" % [sample_id, dialogue, step]
	turn.route_trailing = str(_field(variant, "label", "")) if variant != null else ""

	var turn_index := _to_int(_field(cell, "turn_index", 0))
	if not pin_a.is_empty() and not pin_b.is_empty():
		var other := pin_b if sample_id == pin_a else pin_a
		var other_key := cell_key(other, turn_index)
		if cell_map.has(other_key):
			context.diff_peer = _from_cell_core(cell_map[other_key])

	var turns := _array_field(dataset, "turns")
	if turn_index >= 0 and turn_index < turns.size():
		context.authored_checks = _array_field(turns[turn_index], "checks")
	context.failed = _array_field(cell, "failed")
	context.show_lab_empty_placeholder = false
	turn.lab = context
	return turn


## A new shared view control ([code]turn_inspector.gd[/code]), ready for [code]render(inspection)[/code].
func new_view() -> Control:
	var script := load(VIEW_SCRIPT_PATH) as Script
	return script.new() as Control if script != null else null


static func _from_cell_core(cell: Variant) -> Inspection:
	var turn := Inspection.new()
	var status := _cell_status(cell)
	var text := str(_field(cell, "text", ""))
	turn.answer_text = text
	match status:
		LabData.CellStatus.ERROR:
			turn.status = TerminalStatus.ERROR
		LabData.CellStatus.SKIPPED:
			turn.status = TerminalStatus.SKIPPED
		_:
			turn.status = TerminalStatus.SUCCESS
	turn.error_text = text if status == LabData.CellStatus.ERROR or status == LabData.CellStatus.SKIPPED else ""
	var debug := _cell_debug(cell)
	var route: Variant = _field(cell, "route", null)
	turn.route = normalize_route(route) if route is Array else extract_route(debug["debug"])
	turn.duration_ms = _to_int(_field(cell, "ms", _field(cell, "duration_ms", 0)))
	turn.ttft_ms = _to_int(_field(cell, "ttft", _field(cell, "ttft_ms", 0)))
	turn.debug_info = debug["debug"]
	turn.raw_diagnostics_text = str(debug["raw"])

	var absence := absence_from_lab_cell(cell)
	if absence == LabData.Absence.NONE or absence == LabData.Absence.UNSUPPORTED_SCHEMA \
			or absence == LabData.Absence.EMPTY:
		apply_schema_gate(turn, LabData.Absence.EMPTY if absence == LabData.Absence.NONE else absence)
	else:
		turn.absence_reason = absence
	return turn


# The cell's diagnostics: {debug: parsed value or null, raw: wire text or ""}. raw_debug_info is the parsed JSON; a
# String is read as the wire text and parsed (malformed text keeps the text and no diagnostics).
static func _cell_debug(cell: Variant) -> Dictionary:
	var value: Variant = _field(cell, "raw_debug_info", null)
	if value is String:
		var text := String(value)
		if text.is_empty():
			return {"debug": null, "raw": ""}
		var parsed := Json.parse(text)
		return {"debug": parsed["value"] if bool(parsed["ok"]) else null, "raw": text}
	return {"debug": value if not Json.is_null(value) else null, "raw": ""}


static func _cell_status(cell: Variant) -> int:
	var status: Variant = _field(cell, "status", LabData.CellStatus.OK)
	if status is String or status is StringName:
		return LabData.parse_cell_status(str(status))
	return _to_int(status)


static func _cell_map(cells: Variant) -> Dictionary:
	if cells is Dictionary:
		return cells
	var map: Dictionary = {}
	if cells is Array:
		for cell: Variant in cells:
			if cell != null:
				map[str(_field(cell, "key", ""))] = cell
	return map


static func _find_by_id(items: Array, id: String) -> Variant:
	for item: Variant in items:
		if item != null and str(_field(item, "id", "")) == id:
			return item
	return null


static func _array_field(source: Variant, key: String) -> Array:
	var value: Variant = _field(source, key, null)
	if value is Array:
		return value
	if Json.kind(value) == Json.Kind.ARRAY:
		return Array(value)
	return []


# A field of a dictionary or an object, or [param fallback] when it is missing or null.
static func _field(source: Variant, key: String, fallback: Variant) -> Variant:
	var value: Variant = null
	if source is Dictionary:
		value = (source as Dictionary).get(key)
	elif source is Object and is_instance_valid(source):
		value = (source as Object).get(StringName(key))
	return fallback if value == null else value


static func _to_int(value: Variant) -> int:
	match typeof(value):
		TYPE_INT:
			return int(value)
		TYPE_FLOAT:
			var number := float(value)
			return 0 if is_nan(number) or is_inf(number) else int(number)
		TYPE_BOOL:
			return 1 if bool(value) else 0
		TYPE_STRING, TYPE_STRING_NAME:
			return str(value).to_int()
	return 0
