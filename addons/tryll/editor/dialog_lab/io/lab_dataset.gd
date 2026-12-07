# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The Dialog Lab grid's view model (spec 06 3.2 "Dataset"): a finished, running or imported run reshaped
## into the flat per-cell form the Grid, the Summary and the Turn Inspector iterate.
##
## [method from_run_result] builds a [Dataset] from a [code]lab_data.gd[/code] [code]RunResult[/code]: one [LabVariant]
## per variant (id [code]A[/code], [code]B[/code], ...; a diff label such as [code]model qwen, stateless, gen.Sampling.Seed[/code]
## or [code]baseline[/code]), one [LabSample] per sample, one [LabTurn] per step of every shown dialogue back
## to back (with its authored check rows), one [LabDialogue] per shown dialogue, and on demand
## ([method Dataset.build_cells]) one [LabCell] per sample and shown turn, keyed
## [code]<sample_id>:<flat turn index>[/code].
## [br][br]
## The Turn Inspector reads datasets and cells duck-typed, so the member names here are the contract:
## dataset [code]variants, samples, turns, dialogues, total_dialogues, repeats, agent_name, imported[/code];
## cell [code]key, sample_id, turn_index, dialogue_index, step_index, seeded, text, words, status, route, ms,
## ttft, failed, outcomes, raw_debug_info[/code]. Cell statuses are [code]lab_data.gd[/code] [code]CellStatus[/code] values.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabChecks := preload("res://addons/tryll/editor/dialog_lab/core/lab_checks.gd")
const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")

## Diff label of a variant that changes nothing.
const BASELINE_DIFF_LABEL := "baseline"
## Cell text of an Error cell with no message.
const ERROR_TEXT := "Error"


## One variant column group.
class LabVariant:
	extends RefCounted
	## [code]A[/code], [code]B[/code], ...
	var id: String = ""
	## Variant label.
	var label: String = ""
	## Positional swatch.
	var color: Color = Color.WHITE
	## What the variant changes, or [code]baseline[/code].
	var diff_label: String = ""
	## Agent the variant runs.
	var agent_name: String = ""
	## Whether the window may edit the variant.
	var mutable: bool = true


## One sample column (one variant x one seed).
class LabSample:
	extends RefCounted
	## Sample id ([code]A1[/code]).
	var id: String = ""
	## Id of its variant ([code]A[/code]).
	var variant_id: String = ""
	@warning_ignore("shadowed_global_identifier")
	## The sample's seed.
	var seed: int = 0
	## Its variant's swatch.
	var color: Color = Color.WHITE
	## True for the variant's first repeat.
	var first_of_variant: bool = false


## One step row of the flat turn list.
class LabTurn:
	extends RefCounted
	## The user line.
	var user: String = ""
	## True for a seeded step.
	var seeded: bool = false
	## Authored check rows ([code]lab_data.gd[/code] [code]LabCheck[/code]s), in evaluation order.
	var checks: Array = []
	## Dialogue the step belongs to.
	var dialogue_index: int = 0
	## Step index within its dialogue (what the UI numbers from).
	var step_index: int = 0


## One dialogue's contiguous slice of the flat turn list.
class LabDialogue:
	extends RefCounted
	## Dialogue (script) name.
	var name: String = ""
	## Index of its first turn in the flat list.
	var first_turn: int = 0
	## Number of steps.
	var turn_count: int = 0
	## Number of seeded steps.
	var seeded_turns: int = 0


## One executed node of a turn's route.
class LabRouteNode:
	extends RefCounted
	## Node name.
	var name: String = ""
	## Node [code]_type[/code].
	var type: String = ""
	## Exit route taken.
	var exit: String = ""
	## Duration in whole milliseconds (truncated).
	var ms: int = 0


## One grid cell (one sample x one flat turn).
class LabCell:
	extends RefCounted
	## [code]<sample_id>:<turn_index>[/code].
	var key: String = ""
	## Sample id.
	var sample_id: String = ""
	## Index into the dataset's flat turn list.
	var turn_index: int = 0
	## Dialogue index.
	var dialogue_index: int = 0
	## Step index within the dialogue.
	var step_index: int = 0
	## True for a seeded turn.
	var seeded: bool = false
	## The error message (or [code]Error[/code]) for an Error cell, else the answer.
	var text: String = ""
	## Word count of the answer.
	var words: int = 0
	## [code]lab_data.gd[/code] [code]CellStatus[/code].
	var status: int = LabData.CellStatus.OK
	## Executed nodes ([LabRouteNode]s).
	var route: Array = []
	## Turn duration in milliseconds.
	var ms: int = 0
	## Time to first token in milliseconds.
	var ttft: int = 0
	## Failed outcomes ([code]CheckOutcome[/code]s).
	var failed: Array = []
	## Every evaluated outcome, passes included.
	var outcomes: Array = []
	## The parsed diagnostics, or [code]null[/code].
	var raw_debug_info: Variant = null


## The grid's data source.
class Dataset:
	extends RefCounted
	## Variant groups ([LabVariant]).
	var variants: Array = []
	## Sample columns ([LabSample]).
	var samples: Array = []
	## Every shown dialogue's steps back to back ([LabTurn]).
	var turns: Array = []
	## Shown dialogues ([LabDialogue]).
	var dialogues: Array = []
	## Dialogues in the run; more than [member dialogues] while a run still publishes dialogue by dialogue.
	var total_dialogues: int = 0
	## Seeds per variant.
	var repeats: int = 1
	## The run's default agent name.
	var agent_name: String = ""
	## True for a run loaded from a file.
	var imported: bool = false
	var _run: LabData.RunResult = null

	## Every cell of the shown turns, keyed by [code]<sample_id>:<turn_index>[/code] ([LabCell] values), in
	## sample then turn order. Built fresh on each call.
	func build_cells() -> Dictionary:
		var cells: Dictionary = {}
		if _run == null:
			return cells
		var shown_turns := turns.size()
		for sample_item: Variant in _run.samples:
			if not (sample_item is LabData.SampleResult):
				continue
			var sample: LabData.SampleResult = sample_item
			# A sample's records are flat in dialogue order, like the turns.
			for g in mini(sample.turns.size(), shown_turns):
				var record := sample.turns[g] as LabData.TurnRecord
				if record == null:
					continue
				var cell := LabCell.new()
				cell.key = "%s:%d" % [sample.sample_id, g]
				cell.sample_id = sample.sample_id
				cell.turn_index = g
				cell.dialogue_index = record.dialogue_index
				cell.step_index = record.turn_index
				cell.seeded = record.seeded
				if record.status == LabData.CellStatus.ERROR:
					cell.text = record.error_message if not record.error_message.is_empty() else ERROR_TEXT
				else:
					cell.text = record.answer_text
				cell.words = record.words
				cell.status = record.status
				cell.route = Routes.extract(record.debug_info)
				cell.ms = record.duration_ms
				cell.ttft = record.ttft_ms
				cell.failed = record.failed_checks()
				cell.outcomes = record.check_outcomes.duplicate()
				cell.raw_debug_info = record.debug_info
				cells[cell.key] = cell
		return cells

	## The status a cell shows: Error and Skipped as recorded, else CheckFail when any check failed, else Ok.
	func status_of(cell: LabCell) -> int:
		if cell.status == LabData.CellStatus.ERROR or cell.status == LabData.CellStatus.SKIPPED:
			return cell.status
		return LabData.CellStatus.CHECK_FAIL if not cell.failed.is_empty() else LabData.CellStatus.OK

	## The run this dataset shows.
	func get_run() -> LabData.RunResult:
		return _run


## Route extraction (inner classes cannot call this script's static functions directly).
class Routes:
	extends RefCounted

	## One [LabRouteNode] per [code]debug_info.nodes[][/code] entry: name, [code]_type[/code], [code]exit_route[/code] and
	## [code]int(duration_s * 1000)[/code] (truncated). Empty for null diagnostics.
	static func extract(debug_info: Variant) -> Array:
		var route: Array = []
		if Json.is_null(debug_info):
			return route
		for n: Variant in Json.jarr(Json.jget(debug_info, "nodes")):
			var node := LabRouteNode.new()
			node.name = Json.jstr(Json.jget(n, "name"), "")
			node.type = Json.jstr(Json.jget(n, "_type"), "")
			node.exit = Json.jstr(Json.jget(n, "exit_route"), "")
			node.ms = int(Json.jnum(Json.jget(n, "duration_s"), 0.0) * 1000.0)
			route.append(node)
		return route


## Builds the dataset of [param run]. [param imported] marks a loaded file. [param visible_dialogues]
## shows only the first N dialogues (a run still in progress); a negative value shows all of them.
static func from_run_result(run: LabData.RunResult, imported: bool = false, visible_dialogues: int = -1) -> Dataset:
	var dataset := Dataset.new()
	dataset._run = run
	dataset.imported = imported
	if run == null or run.snapshot == null:
		return dataset
	var snapshot := run.snapshot
	var shown := snapshot.dialogues.size() if visible_dialogues < 0 else clampi(visible_dialogues, 0, snapshot.dialogues.size())
	for i in snapshot.variants.size():
		var v: LabData.VariantSnapshot = snapshot.variants[i]
		var variant := LabVariant.new()
		variant.id = variant_id(i)
		variant.label = v.label
		variant.color = v.swatch
		variant.diff_label = diff_label(v)
		variant.agent_name = v.agent_name
		variant.mutable = true
		dataset.variants.append(variant)

	for d in shown:
		var script: LabData.ScriptData = snapshot.dialogues[d]
		var dialogue := LabDialogue.new()
		dialogue.name = script.name
		dialogue.first_turn = dataset.turns.size()
		dialogue.turn_count = script.steps.size()
		dialogue.seeded_turns = script.seed_turn_count
		dataset.dialogues.append(dialogue)
		for i in script.steps.size():
			var step: LabData.StepData = script.steps[i]
			var turn := LabTurn.new()
			turn.user = step.user
			turn.seeded = i < script.seed_turn_count
			turn.checks = LabChecks.authored_checks(script, step, turn.seeded)
			turn.dialogue_index = d
			turn.step_index = i
			dataset.turns.append(turn)

	for sample_item: Variant in run.samples:
		if not (sample_item is LabData.SampleResult):
			continue
		var r: LabData.SampleResult = sample_item
		var sample := LabSample.new()
		sample.id = r.sample_id
		sample.variant_id = variant_id(r.variant_index)
		sample.seed = r.seed
		sample.color = (dataset.variants[r.variant_index] as LabVariant).color \
				if r.variant_index >= 0 and r.variant_index < dataset.variants.size() else Color.WHITE
		sample.first_of_variant = r.repeat == 0
		dataset.samples.append(sample)

	dataset.total_dialogues = snapshot.dialogues.size()
	dataset.repeats = snapshot.repeats
	dataset.agent_name = snapshot.default_agent_name
	return dataset


## What a variant changes, comma-separated: [code]agent <name>[/code] (own agent), [code]model <name>[/code],
## [code]stateless[/code], [code]live tools[/code], then [code]<node>.<field>[/code] per override; [code]baseline[/code] when nothing.
static func diff_label(v: LabData.VariantSnapshot) -> String:
	var parts := PackedStringArray()
	if v.agent_is_override:
		parts.append("agent " + v.agent_name)
	if not v.model_override.is_empty():
		parts.append("model " + v.model_override)
	if not v.maintain_dialogue_history:
		parts.append("stateless")
	if v.use_live_tools:
		parts.append("live tools")
	for item: Variant in v.overrides:
		if item is LabData.ParamOverride:
			var o: LabData.ParamOverride = item
			parts.append("%s.%s" % [o.node_name, o.field_path])
	return ", ".join(parts) if not parts.is_empty() else BASELINE_DIFF_LABEL


## Variant id of position [param index]: [code]A[/code] + index.
static func variant_id(index: int) -> String:
	return char(0x41 + index)


## Cell key of a sample and a flat turn index: [code]<sample_id>:<turn_index>[/code].
static func cell_key(sample_id: String, turn_index: int) -> String:
	return "%s:%d" % [sample_id, turn_index]


## Route of a turn's diagnostics (see [method Routes.extract]).
static func extract_route(debug_info: Variant) -> Array:
	return Routes.extract(debug_info)
