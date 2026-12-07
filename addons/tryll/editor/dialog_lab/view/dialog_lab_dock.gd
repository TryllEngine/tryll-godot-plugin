# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends MarginContainer
## Content of the [code]Tryll Dialog Lab[/code] dock: run one dialog script (or a suite of them) across N samples and
## see the spread, not one lucky answer (spec 06 3.9 with the Godot mapping of 3.11 and master design 7.10; Unity
## [code]TryllDialogLabWindow[/code]).
##
## Top to bottom: the config block ([code]Tryll Settings[/code] (the project's settings), [code]Agent (default)[/code]
## (a [code]TryllAgent[/code] node of the edited scene), [code]Dialog Script / Suite[/code], the seeded-global-check
## warnings, [code]Repeats / base seed[/code], the Variants hint), the toolbar ([code]▶ Run {n} cells[/code],
## [code]↺ Reset[/code], [code]Dialog | Variants ({n})[/code], [code]Statistics | Grid[/code],
## [code]Compact | Comfortable | Full[/code], [code]S | M | L[/code], status bar, run-stat text, [code]Import…[/code],
## [code]Export…[/code], the inspector toggle), the import banner, the progress row, and the split with the stage
## and the shared Turn Inspector (Lab context: checks, pins, prompt diff).
## [br][br]
## The stage is rebuilt on every state change, keeping the vertical scroll and the shared column offset: a run
## failure banner, then the Variants stage ([code]lab_variants_stage.gd[/code]) or the Dialog stage (placeholder,
## pre-run message, import and notes banners, then the Grid ([code]lab_grid.gd[/code]) or Statistics
## ([code]lab_statistics_view.gd[/code])).
## [br][br]
## [b]Run[/b] validates, captures the immutable snapshot before any await, starts a private editor session and runs
## [code]lab_runner.gd[/code] on the session's client once it is Ready; every finished dialogue but the last is shown
## at once as a partial result. A [code]run_generation[/code] counter drops callbacks of superseded runs. The Lab only
## reads the picked agent nodes' exported configuration ([method TryllAgentConfig.from_node]); it never calls their
## methods. Layout and experiment are saved per user and project ([code]dialog_lab/run/lab_config.gd[/code]).
## [method debug_snapshot] and the [code]debug_*[/code] methods drive the dock in tests.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabRunValidation := preload("res://addons/tryll/editor/dialog_lab/core/lab_run_validation.gd")
const LabScriptValidation := preload("res://addons/tryll/editor/dialog_lab/core/lab_script_validation.gd")
const LabVariantCodec := preload("res://addons/tryll/editor/dialog_lab/core/lab_variant_codec.gd")
const LabDataset := preload("res://addons/tryll/editor/dialog_lab/io/lab_dataset.gd")
const LabImport := preload("res://addons/tryll/editor/dialog_lab/io/lab_import.gd")
const LabExport := preload("res://addons/tryll/editor/dialog_lab/io/lab_export.gd")
const LabConfig := preload("res://addons/tryll/editor/dialog_lab/run/lab_config.gd")
const Runner := preload("res://addons/tryll/editor/dialog_lab/run/lab_runner.gd")
const Session := preload("res://addons/tryll/editor/session/tryll_editor_session.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const Prompts := preload("res://addons/tryll/editor/core/tryll_editor_prompts.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const StatusBar := preload("res://addons/tryll/editor/ui/tryll_status_bar.gd")
const Banner := preload("res://addons/tryll/editor/ui/tryll_banner.gd")
const Segmented := preload("res://addons/tryll/editor/ui/tryll_segmented.gd")
const InspectorSplit := preload("res://addons/tryll/editor/ui/tryll_inspector_split.gd")
const LabGrid := preload("res://addons/tryll/editor/dialog_lab/view/lab_grid.gd")
const LabStatisticsView := preload("res://addons/tryll/editor/dialog_lab/view/lab_statistics_view.gd")
const VariantsStage := preload("res://addons/tryll/editor/dialog_lab/view/lab_variants_stage.gd")
const NodePicker := preload("res://addons/tryll/editor/dialog_lab/view/lab_node_picker.gd")

## Name of the editor client service (design 7.8).
const EDITOR_CLIENT_SERVICE := "editor_client"
## Name of the Turn Inspector service.
const TURN_INSPECTOR_SERVICE := "turn_inspector"
## Name of the prompts service.
const PROMPTS_SERVICE := "prompts"
## Name of the settings service (the Tryll Settings window).
const SETTINGS_SERVICE := "settings"

## Config labels.
const LABEL_SETTINGS := "Tryll Settings"
const LABEL_AGENT := "Agent (default)"
const LABEL_SCRIPT := "Dialog Script / Suite"
const LABEL_REPEATS := "Repeats / base seed"
## Where the project's Tryll settings live (Godot has one set; the Unity field is an asset picker).
const SETTINGS_SOURCE := "Project > Tools > Tryll > Settings"
## Tooltip of the Dialog Script / Suite picker.
const SCRIPT_TOOLTIP := "A Dialog Script, or a Dialog Suite to run several dialogues in one run."
## Tooltip of the Repeats field.
const REPEATS_TOOLTIP := "How many seeds per variant. Values below 1 are raised to 1."
## Tooltip of the base seed field.
const SEED_TOOLTIP := "Must be at least 1. Seed 0 means random on the wire; the Lab raises it to 1."
## The hint under the config fields.
const VARIANTS_HINT := "Variants — edit in the Variants tab."
## Refusal of a dropped object that is no Dialog Script or Suite (%s = its name, its type).
const WRONG_SOURCE := "'%s' is a %s. Drop a Dialog Script or a Dialog Suite."

## Toolbar texts.
const RESET_TEXT := "↺ Reset"
const IMPORT_TEXT := "Import…"
const EXPORT_TEXT := "Export…"
const IMPORT_TOOLTIP := "Open a Dialog Lab JSONL v3 export as read-only results (does not recreate agents or config)"
const EXPORT_TOOLTIP := "Write the completed (or imported) run as JSONL v3 — header plus one line per cell"
const INSPECTOR_SHOWN_TEXT := "Inspector ▸"
const INSPECTOR_HIDDEN_TEXT := "Inspector ◂"
const STAGE_LABELS: PackedStringArray = ["Dialog", "Variants"]
const VIEW_LABELS: PackedStringArray = ["Statistics", "Grid"]
const DENSITY_LABELS: PackedStringArray = ["Compact", "Comfortable", "Full"]
const WIDTH_LABELS: PackedStringArray = ["S", "M", "L"]

## Run-stat texts.
const RUN_STAT_RUNNING := "running…"
const RUN_STAT_NOT_RUN := "not run"
## Stage texts.
const RUNNING_PLACEHOLDER := "Running…"
const IMPORTED_BANNER := "Imported run (read-only results). Authoring fields above are for the next local run."
## Import failure banner prefix.
const IMPORT_FAILED := "Import failed — "
## A run whose snapshot went missing before the session was ready.
const SNAPSHOT_MISSING := "Run snapshot missing."
## Prefix of every log line of the dock (after [code][Tryll] [/code]).
const LOG_PREFIX := "Dialog Lab: "

## Name of the transient script Compare in Lab builds.
const CAPTURE_NAME := "Captured from Chat"
## Its description.
const CAPTURE_DESCRIPTION := "Captured via 'Compare in Lab' from Tryll Chat."

## Width (unscaled px) of the config labels.
const FIELD_LABEL_WIDTH := 118.0
## Indent (unscaled px) of the script warnings.
const FIELD_INDENT := 122.0

## Test seam (Unity [code]DebugSkipPersistForTests[/code]): when true the dock neither reads nor writes the saved
## Dialog Lab config, so a test sees exactly what it set and leaves no keys behind.
static var debug_skip_persist_for_tests: bool = false

## Test seam: when valid, called with no arguments instead of creating an editor session; returns an object with
## the [code]tryll_editor_session.gd[/code] shape ([code]start()[/code], [code]stop()[/code], [code]client[/code],
## [code]owner_phase[/code], [code]owner_detail[/code], [code]holds_lease[/code], the [code]state_changed[/code] and
## [code]session_ready[/code] signals).
var session_factory: Callable = Callable()

var _ctx: Object = null
var _built: bool = false
var _shut_down: bool = false
var _config: RefCounted = null
var _experiment: LabData.Experiment = LabData.Experiment.new()
var _default_agent: Node = null
var _default_agent_id: String = ""
var _dialog_source: Resource = null
var _stats_delta: bool = false
var _stats_intervals: bool = true
var _stats_dialogue: int = -1

var _session: Object = null
var _runner: RefCounted = null
var _run_failure: String = ""
var _run_notes: String = ""
var _generation: int = 0
var _pending_snapshot: LabData.RunSnapshot = null
var _pending_live: Array = []
var _active_run: _RunWait = null
var _completed_run: LabData.RunResult = null
var _partial_run: LabData.RunResult = null
var _results_imported: bool = false
var _ran: bool = false
var _running: bool = false
var _progress_text: String = ""
var _progress_value: float = 0.0

var _selected_key: String = ""
var _pin_a: String = ""
var _pin_b: String = ""
var _collapsed: Dictionary = {}
var _cells: Dictionary = {}
var _dataset: LabDataset.Dataset = null

var _h_offset: float = 0.0
var _v_offset: int = 0
var _jump_turn: int = -1
var _jump_column: int = -1
var _rebuild_count: int = 0
var _scroll_reset: bool = false
var _placeholder_text: String = ""
var _banner_texts: PackedStringArray = PackedStringArray()
var _inspector_factory: Object = null
var _plugin_hooked: Object = null
var _grid: LabGrid = null
var _stats_view: LabStatisticsView = null

var _column: VBoxContainer
var _config_panel: PanelContainer
var _toolbar_panel: PanelContainer
var _progress_panel: PanelContainer
var _field_labels: Array[Label] = []
var _agent_picker: NodePicker
var _agent_clear: Button
var _script_picker: Control
var _script_warnings: VBoxContainer
var _repeats_spin: SpinBox
var _seed_spin: SpinBox
var _variants_hint: Label
var _run_button: Button
var _reset_button: Button
var _seg_stage: Segmented
var _seg_view: Segmented
var _seg_density: Segmented
var _seg_width: Segmented
var _status_bar: StatusBar
var _run_stat: Label
var _import_button: Button
var _export_button: Button
var _inspector_toggle: Button
var _import_banner: Banner
var _import_banner_close: Button
var _progress: ProgressBar
var _progress_label: Label
var _split: InspectorSplit
var _header_host: VBoxContainer
var _content_scroll: ScrollContainer
var _content: VBoxContainer
var _inspector_view: Control


# The end of one runner.run call; Reset awaits it before tearing the session down.
class _RunWait:
	extends RefCounted
	signal done
	var finished: bool = false

	func finish() -> void:
		if finished:
			return
		finished = true
		done.emit()


func _init() -> void:
	name = "DialogLabDock"
	focus_mode = Control.FOCUS_ALL


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors_changed)


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors_changed)


## Builds the dock for [param ctx] (the editor context; may be null in tests): loads the saved config, resolves the
## saved agents in the edited scene and builds the UI. Nothing connects until Run.
func setup(ctx: Object) -> void:
	if _built:
		return
	_ctx = ctx
	_load_config()
	_inspector_factory = _service(TURN_INSPECTOR_SERVICE)
	_build_ui()
	_built = true
	_hook_plugin()
	_resolve_saved_refs()
	_refresh_config_fields()
	rebuild()


## The dock became visible: re-resolve the saved agents and refresh the stage.
func on_dock_opened() -> void:
	if _shut_down or not _built:
		return
	_resolve_saved_refs()
	_refresh_config_fields()
	rebuild()


## The dock was hidden (another tab) or closed: save the config. A running run keeps running while hidden.
func on_dock_closed() -> void:
	if _built:
		persist()


## The dock was closed by the user ([signal EditorDock.closed]): save the config, then stop the run and the
## session (Unity's window close). A run in flight is discarded, as Stop discards it; completed or imported results
## stay until the next run.
func on_dock_closed_for_good() -> void:
	if not _built:
		return
	persist()
	_stop_everything()
	rebuild()


## Plugin teardown: as [method on_dock_closed_for_good], once, and the plugin hooks are removed.
func shutdown() -> void:
	if _shut_down:
		return
	if _built:
		persist()
	_stop_everything()
	_unhook_plugin()
	_shut_down = true


# ── Public API (the toolbar, the pickers and the Compare-in-Lab service call these) ─────────────────────────

## The window-local experiment ([code]lab_data.gd[/code] [code]Experiment[/code]).
func get_experiment() -> LabData.Experiment:
	return _experiment


## The default agent node, or null.
func get_default_agent() -> Node:
	return _default_agent if _default_agent != null and is_instance_valid(_default_agent) else null


## The Dialog Script or Suite assigned, or null.
func get_dialog_source() -> Resource:
	return _dialog_source


## The agent node [param variant] runs on: its own agent, else the window default; null when neither is set.
func effective_agent_node(variant: LabData.ExperimentVariant) -> Node:
	if variant != null and is_instance_valid(variant.agent_override) and variant.agent_override is Node:
		return variant.agent_override as Node
	return get_default_agent()


## The workflow graph of agent node [param node] (its exported [code]workflow[/code]), or null.
func graph_of(node: Node) -> TryllGraphDescription:
	if node == null or not is_instance_valid(node):
		return null
	var workflow: Variant = node.get(&"workflow")
	return (workflow as TryllWorkflow).graph if workflow is TryllWorkflow else null


## The dialogues the next run covers ([TryllDialogScript]s); empty when nothing usable is assigned.
func source_scripts() -> Array:
	var resolved := LabRunValidation.resolve_dialogues(_dialog_source)
	return resolved.scripts if bool(resolved.ok) else []


## Variants x repeats of the next run.
func planned_cells() -> int:
	return _experiment.variants.size() * maxi(1, _experiment.repeats)


## Planned cells x generated steps of every dialogue of the next run.
func planned_turns() -> int:
	var steps := 0
	for script: TryllDialogScript in source_scripts():
		steps += maxi(0, script.steps.size() - script.seed_turn_count)
	return planned_cells() * steps


## The Dialog stage's text before any result: what is missing, or what Run will execute.
func pre_run_message() -> String:
	var missing := PackedStringArray()
	if get_default_agent() == null:
		missing.append("an Agent Component")
	if _dialog_source == null:
		missing.append("a Dialog Script or Suite")
	if not missing.is_empty():
		return "Assign %s to run." % ", ".join(missing)
	var dialogues := source_scripts().size()
	var across := " across %d dialogues" % dialogues if dialogues > 1 else ""
	return "Press Run to execute %d cells (%d generated turns%s)." % [planned_cells(), planned_turns(), across]


## Sets the default agent ([param node] a [code]TryllAgent[/code] node, or null), saves and rebuilds.
func bind_default_agent(node: Node) -> void:
	_default_agent = node if node != null and is_instance_valid(node) else null
	_default_agent_id = LabVariantCodec.agent_id_of(_default_agent) if _default_agent != null else ""
	_refresh_config_fields()
	persist()
	rebuild()


## Sets [param variant]'s own agent ([param node], or null for the window default), saves and rebuilds.
func set_variant_agent(variant: LabData.ExperimentVariant, node: Node) -> void:
	if variant == null:
		return
	variant.agent_override = node if node != null and is_instance_valid(node) else null
	variant.agent_override_id = LabVariantCodec.agent_id_of(node) if variant.agent_override != null else ""
	persist()
	rebuild()


## Assigns the Dialog Script or Suite. Any other object is refused: the old value stays, the run failure banner
## names the object, and false is returned.
func set_dialog_source(source: Resource) -> bool:
	if source != null and not LabConfig.is_accepted_source(source):
		_run_failure = WRONG_SOURCE % [LabRunValidation.object_name(source), LabRunValidation.type_name_of(source)]
		_refresh_config_fields()
		rebuild()
		return false
	_dialog_source = source
	_refresh_config_fields()
	persist()
	rebuild()
	return true


## Sets the repeats (raised to 1) and saves.
func set_repeats(value: int) -> void:
	_experiment.repeats = maxi(1, value)
	if _repeats_spin != null and int(_repeats_spin.value) != _experiment.repeats:
		_repeats_spin.set_value_no_signal(_experiment.repeats)
	persist()
	_refresh_toolbar()


## Sets the base seed (raised to 1) and saves.
func set_base_seed(value: int) -> void:
	_experiment.base_seed = maxi(1, value)
	if _seed_spin != null and int(_seed_spin.value) != _experiment.base_seed:
		_seed_spin.set_value_no_signal(_experiment.base_seed)
	persist()


## Shows the Dialog stage ([code]0[/code]) or the Variants stage ([code]1[/code]).
func set_stage(stage: int) -> void:
	stage = clampi(stage, LabConfig.STAGE_DIALOG, LabConfig.STAGE_VARIANTS)
	if stage == int(_config.get(&"stage")):
		return
	_config.set(&"stage", stage)
	# Each stage scrolls on its own; carrying the other one's offset would land mid-list.
	_v_offset = 0
	_scroll_reset = true
	persist()
	rebuild()


## Shows Statistics ([code]0[/code]) or the Grid ([code]1[/code]).
func set_view_mode(mode: int) -> void:
	_config.set(&"view_mode", clampi(mode, LabConfig.VIEW_STATISTICS, LabConfig.VIEW_GRID))
	persist()
	rebuild()


## Sets the Grid density (0 Compact, 1 Comfortable, 2 Full).
func set_density(density: int) -> void:
	_config.set(&"density", clampi(density, 0, Contract.DENSITY_LINES.size() - 1))
	persist()
	rebuild()


## Sets the Grid cell width by index (0 S, 1 M, 2 L).
func set_cell_width_index(index: int) -> void:
	var widths := [Contract.CELL_WIDTH_SMALL, Contract.CELL_WIDTH_MEDIUM, Contract.CELL_WIDTH_LARGE]
	_config.set(&"cell_width", widths[clampi(index, 0, 2)])
	persist()
	rebuild()


## The cell width index of [param width]: 0 up to Small, 1 up to Medium, else 2.
static func cell_width_index(width: float) -> int:
	if width <= Contract.CELL_WIDTH_SMALL:
		return 0
	return 1 if width <= Contract.CELL_WIDTH_MEDIUM else 2


## Shows or hides the Turn Inspector (the split keeps the dragged width) and saves.
func toggle_inspector() -> void:
	var visible_now := not bool(_config.get(&"inspector_visible"))
	_config.set(&"inspector_visible", visible_now)
	if _split != null:
		if visible_now:
			_split.restore()
		else:
			_split.collapse()
	if _inspector_toggle != null:
		_inspector_toggle.text = INSPECTOR_SHOWN_TEXT if visible_now else INSPECTOR_HIDDEN_TEXT
	persist()


## Run: validates, captures the snapshot before any await, starts a private editor session and runs once it is
## Ready. A refused run shows the failure banner and logs [code][Tryll] Dialog Lab: run not started. {reason}[/code].
func run() -> void:
	if _running:
		return
	_run_failure = ""
	_run_notes = ""
	var resolved := LabRunValidation.resolve_dialogues(_dialog_source)
	if not bool(resolved.ok):
		_refuse(str(resolved.error))
		return
	var scripts: Array = resolved.scripts
	var script_data: Array = []
	for script: TryllDialogScript in scripts:
		script_data.append(LabData.ScriptData.from_asset(script))
	var error := LabRunValidation.try_validate_scripts(script_data)
	if not error.is_empty():
		_refuse(error)
		return
	if _experiment.variants.is_empty():
		_experiment.variants.append(LabData.ExperimentVariant.new())
	# The default agent is needed only by variants without their own agent.
	for v: LabData.ExperimentVariant in _experiment.variants:
		error = LabRunValidation.try_validate_variant(v, _run_agent(v), script_data)
		if not error.is_empty():
			_refuse(error)
			return

	# Capture the immutable plan before any connection or model wait: live edits must not change the run.
	var default_agent := get_default_agent()
	_pending_snapshot = LabData.RunSnapshot.capture(Runner.SETTINGS_ASSET_NAME,
			str(default_agent.name) if default_agent != null else "", scripts, _experiment, _agent_spec)
	_pending_live = []
	for v: LabData.ExperimentVariant in _experiment.variants:
		_pending_live.append(effective_agent_node(v))

	_generation += 1
	var generation := _generation
	_results_imported = false
	_completed_run = null
	_partial_run = null
	_dataset = null
	_cells = {}
	_ran = false
	_running = true
	_collapsed.clear()
	_progress_value = 0.0
	_progress_text = Contract.STATUS_CONNECTING
	rebuild()

	# Dispose a session left from a prior failed start before acquiring again.
	_stop_session()
	var session := _new_session()
	if session == null:
		_run_failure = Session.ERROR_NO_CLIENT
		_running = false
		rebuild()
		return
	_session = session
	session.connect(&"session_ready", _on_session_ready.bind(generation, session))
	session.connect(&"state_changed", _on_session_state.bind(generation, session))
	session.call(&"start")


## Reset: drops the run in flight (its callbacks are ignored), waits for it to end, stops the session and clears
## every result, the selection and the pins. Awaitable.
func reset() -> void:
	_generation += 1
	var generation := _generation
	if _runner != null:
		_runner.call(&"stop")
	var wait := _active_run
	if wait != null and not wait.finished:
		await wait.done
	if generation != _generation:
		return
	_stop_session()
	_pending_snapshot = null
	_pending_live = []
	_runner = null
	_active_run = null
	_running = false
	_ran = false
	_run_failure = ""
	_run_notes = ""
	_completed_run = null
	_partial_run = null
	_results_imported = false
	_dataset = null
	_cells = {}
	_selected_key = ""
	_pin_a = ""
	_pin_b = ""
	rebuild()


## Import: asks for a [code].jsonl[/code] file and shows it as read-only results. Awaitable.
func import_run() -> void:
	if _running:
		return
	var path: String = await _prompts().open_file(LabImport.DIALOG_TITLE, "", LabExport.FILE_EXTENSION)
	if path.is_empty():
		return
	import_from_path(path)


## Loads the run file at [param path] as read-only results. On failure the import banner shows
## [code]Import failed — {error}[/code] and false is returned.
func import_from_path(path: String) -> bool:
	if _running:
		return false
	var loaded := LabImport.load_file(path)
	if not bool(loaded.ok):
		var error := str(loaded.error)
		_import_banner.bind(IMPORT_FAILED + (error if not error.is_empty() else "Unknown error"), Status.Severity.ERROR)
		_refresh_import_banner()
		return false
	_import_banner.dismiss()
	_refresh_import_banner()
	install_run_result(loaded.run, true)
	rebuild()
	return true


## Export: asks for a file and writes the completed (or imported) run as JSONL. Awaitable.
func export_run() -> void:
	if _completed_run == null or _running:
		return
	var path: String = await _prompts().save_file(LabExport.DIALOG_TITLE, "", LabExport.DEFAULT_FILE_NAME,
			LabExport.FILE_EXTENSION)
	if path.is_empty():
		return
	export_to_path(path)


## Writes the completed run to [param path]. Logs [code][Tryll] Dialog Lab: exported {n} samples to {path}[/code].
func export_to_path(path: String) -> Error:
	if _completed_run == null:
		return ERR_UNAVAILABLE
	var error := LabExport.write_file(_completed_run, path)
	if error == OK:
		TryllLog.info(LOG_PREFIX + "exported %d samples to %s" % [_completed_run.samples.size(), path])
	else:
		TryllLog.warning(LOG_PREFIX + "could not write '%s': %s" % [path, error_string(error)])
	return error


## Shows [param run] as the result ([param imported] marks a loaded file): clears the selection, the pins and the
## statistics filter; the run's issues become the notes banner.
func install_run_result(run: LabData.RunResult, imported: bool) -> void:
	_partial_run = null
	_completed_run = run
	_results_imported = imported
	_dataset = LabDataset.from_run_result(run, imported)
	_cells = _dataset.build_cells()
	_ran = true
	_running = false
	_run_failure = ""
	_run_notes = "; ".join(run.issues) if run != null and not run.issues.is_empty() else ""
	_selected_key = ""
	_pin_a = ""
	_pin_b = ""
	_stats_dialogue = -1


## Compare in Lab (service [code]dialog_lab[/code]): [param agent_node] becomes the default agent and a transient
## script built from [param history] ([code]{is_user, text}[/code] items) the dialogue; previous results are cleared.
func open_from_chat(agent_node: Node, history: Array) -> void:
	var node: Node = agent_node if agent_node != null and is_instance_valid(agent_node) else null
	_default_agent = node
	_default_agent_id = LabVariantCodec.agent_id_of(node) if node != null else ""
	_dialog_source = build_capture_script(history)
	persist()
	_ran = false
	_cells = {}
	_dataset = null
	_completed_run = null
	_partial_run = null
	_results_imported = false
	_run_failure = ""
	_run_notes = ""
	_selected_key = ""
	if _built:
		_refresh_config_fields()
		rebuild()


## The transient Compare-in-Lab script (Unity [code]TryllDialogLabCompareFromChat[/code]): consecutive (user,
## assistant) pairs of [param history] become seeded steps, stopping at the first pair out of order, then one blank
## generated step. Named [constant CAPTURE_NAME]; never saved.
static func build_capture_script(history: Array) -> TryllDialogScript:
	var script := TryllDialogScript.new()
	script.resource_name = CAPTURE_NAME
	script.description = CAPTURE_DESCRIPTION
	var steps: Array[TryllDialogStep] = []
	var i := 0
	while i + 1 < history.size():
		if not _is_user_item(history[i]) or _is_user_item(history[i + 1]):
			break
		var step := TryllDialogStep.new()
		step.user = _text_of_item(history[i])
		step.assistant = _text_of_item(history[i + 1])
		steps.append(step)
		i += 2
	script.seed_turn_count = steps.size()
	steps.append(TryllDialogStep.new())
	script.steps = steps
	return script


## Selects cell [param key] (the Turn Inspector shows it). With [param shift] its column is pinned too.
func click_cell(key: String, shift: bool = false) -> void:
	if shift and _cells.has(key):
		_pin(str((_cells[key] as LabDataset.LabCell).sample_id), false)
	select_cell(key)
	if is_inside_tree():
		grab_focus()


## Selects cell [param key] and rebuilds.
func select_cell(key: String) -> void:
	_selected_key = key
	rebuild()


## Pins sample column [param sample_id] for the prompt diff: unpins it when it is A or B, else fills A, then B; when
## both are set A takes the old B and B the new column.
func pin_column(sample_id: String) -> void:
	_pin(sample_id, true)


## The next pin state of [param sample_id] over [param pin_a] / [param pin_b]: [code][a, b][/code].
static func next_pins(pin_a: String, pin_b: String, sample_id: String) -> PackedStringArray:
	if pin_a == sample_id:
		return PackedStringArray(["", pin_b])
	if pin_b == sample_id:
		return PackedStringArray([pin_a, ""])
	if pin_a.is_empty():
		return PackedStringArray([sample_id, pin_b])
	if pin_b.is_empty():
		return PackedStringArray([pin_a, sample_id])
	return PackedStringArray([pin_b, sample_id])


## Moves the selection by [param dx] samples and [param dy] visible turns (arrow keys). False when nothing moved.
func move_selection(dx: int, dy: int) -> bool:
	if not has_results() or _selected_key.is_empty() or not _cells.has(_selected_key):
		return false
	var cell: LabDataset.LabCell = _cells[_selected_key]
	var si := -1
	for i in _dataset.samples.size():
		if (_dataset.samples[i] as LabDataset.LabSample).id == cell.sample_id:
			si = i
			break
	if si < 0:
		return false
	si = clampi(si + dx, 0, _dataset.samples.size() - 1)
	var ti := cell.turn_index
	if dy != 0:
		ti = _next_visible_turn(ti, signi(dy))
	select_cell(LabDataset.cell_key((_dataset.samples[si] as LabDataset.LabSample).id, ti))
	return true


## Folds or unfolds dialogue [param dialogue] in the Grid.
func toggle_dialogue(dialogue: int) -> void:
	if _collapsed.has(dialogue):
		_collapsed.erase(dialogue)
	else:
		_collapsed[dialogue] = true
	rebuild()


## From a "Where turns fail" cell to the Grid: unfolds the dialogue, selects the first failing cell of variant
## [param variant_index] on flat turn [param flat_index] and scrolls it into view.
func jump_to_turn(flat_index: int, variant_index: int) -> void:
	if not has_results() or flat_index < 0 or flat_index >= _dataset.turns.size():
		return
	_config.set(&"view_mode", LabConfig.VIEW_GRID)
	_collapsed.erase((_dataset.turns[flat_index] as LabDataset.LabTurn).dialogue_index)
	persist()
	var variant_id := (_dataset.variants[variant_index] as LabDataset.LabVariant).id \
			if variant_index >= 0 and variant_index < _dataset.variants.size() else ""
	var target: LabDataset.LabCell = null
	var column := -1
	for i in _dataset.samples.size():
		var s: LabDataset.LabSample = _dataset.samples[i]
		if s.variant_id != variant_id:
			continue
		var cell: Variant = _cells.get(LabDataset.cell_key(s.id, flat_index))
		if cell != null and _dataset.status_of(cell) != LabData.CellStatus.OK:
			target = cell
			column = i
			break
	_jump_turn = flat_index
	if target != null:
		_jump_column = column
		select_cell(target.key)
	else:
		rebuild()


## Statistics: the dialogue filter (-1 = all).
func set_stats_dialogue(dialogue: int) -> void:
	_stats_dialogue = dialogue
	rebuild()


## Statistics: absolute values or differences from the first variant.
func set_stats_delta(on: bool) -> void:
	_stats_delta = on
	rebuild()


## Statistics: flips the 95% interval toggle.
func toggle_stats_intervals() -> void:
	_stats_intervals = not _stats_intervals
	rebuild()


## True when there are results safe to read (a dataset and its cells).
func has_results() -> bool:
	return _ran and _dataset != null


## Saves the layout, the experiment, the script and the default agent (skipped under
## [member debug_skip_persist_for_tests]).
func persist() -> void:
	if debug_skip_persist_for_tests or _config == null:
		return
	if _experiment.variants.is_empty():
		_experiment.variants = [LabData.ExperimentVariant.labelled(LabData.BASELINE_LABEL)]
	_config.call(&"capture_experiment", _experiment)
	_config.call(&"set_script_source", _dialog_source)
	var default_agent := get_default_agent()
	var id := LabVariantCodec.agent_id_of(default_agent) if default_agent != null else _default_agent_id
	_config.set(&"default_agent_id", id)
	_config.call(&"save")


## Refreshes the run-stat text and the status bar.
func refresh_run_stat() -> void:
	_refresh_owner_chrome()
	if _run_stat != null:
		_run_stat.text = run_stat_text()
	_refresh_toolbar_buttons()


## The run-stat text: [code]running…[/code] / [code]not run[/code] without results, else
## [code][imported · ]{n}/{n} cells · {ok}/{generated} turns clean[ · {n} check fail][ · {n} error][ · {n} not run][/code]
## over the generated cells.
func run_stat_text() -> String:
	if not has_results():
		return RUN_STAT_RUNNING if _running else RUN_STAT_NOT_RUN
	var counts := [0, 0, 0, 0]
	var total := 0
	for cell: LabDataset.LabCell in _cells.values():
		if cell.seeded:
			continue
		total += 1
		counts[_dataset.status_of(cell)] += 1
	var parts := PackedStringArray()
	if _results_imported:
		parts.append("imported")
	parts.append("%d/%d cells" % [_dataset.samples.size(), _dataset.samples.size()])
	parts.append("%d/%d turns clean" % [counts[LabData.CellStatus.OK], total])
	if counts[LabData.CellStatus.CHECK_FAIL] > 0:
		parts.append("%d check fail" % counts[LabData.CellStatus.CHECK_FAIL])
	if counts[LabData.CellStatus.ERROR] > 0:
		parts.append("%d error" % counts[LabData.CellStatus.ERROR])
	if counts[LabData.CellStatus.SKIPPED] > 0:
		parts.append("%d not run" % counts[LabData.CellStatus.SKIPPED])
	return " · ".join(parts)


## Rebuilds the stage for the current state, keeping the vertical scroll and the shared column offset.
func rebuild() -> void:
	if not _built:
		return
	_rebuild_count += 1
	if _jump_turn < 0 and not _scroll_reset:
		_v_offset = _content_scroll.scroll_vertical
	_scroll_reset = false
	_grid = null
	_stats_view = null
	_placeholder_text = ""
	_banner_texts = PackedStringArray()
	for host: Control in [_header_host, _content]:
		for child: Node in host.get_children():
			host.remove_child(child)
			child.queue_free()

	_refresh_toolbar()
	_refresh_script_warnings()

	# On every stage and over old results alike: Run may be pressed from the Variants tab.
	if not _run_failure.is_empty():
		_add_banner(_run_failure, "RunFailure")

	if int(_config.get(&"stage")) == LabConfig.STAGE_VARIANTS:
		VariantsStage.build(self, _content)
		_render_inspector()
		_restore_scroll(null, -1)
		return
	if _running and not has_results():
		_add_placeholder(RUNNING_PLACEHOLDER)
		_render_inspector()
		return
	if not has_results():
		_add_placeholder(pre_run_message())
		_render_inspector()
		return

	if _results_imported:
		_add_banner(IMPORTED_BANNER, "Imported")
	if not _run_notes.is_empty():
		_add_banner(_run_notes, "Notes")

	var jump_target: Control = null
	if int(_config.get(&"view_mode")) == LabConfig.VIEW_GRID:
		_grid = LabGrid.new()
		_grid.dataset = _dataset
		_grid.cells = _cells
		_grid.selected_key = _selected_key
		_grid.pin_a = _pin_a
		_grid.pin_b = _pin_b
		_grid.collapsed = _collapsed
		_grid.density = int(_config.get(&"density"))
		_grid.cell_width = float(_config.get(&"cell_width"))
		_grid.h_offset = _h_offset
		_grid.on_select = click_cell
		_grid.on_pin = pin_column
		_grid.on_toggle_dialogue = toggle_dialogue
		_grid.on_h_offset = func(offset: float) -> void: _h_offset = offset
		_header_host.add_child(_grid.build_header())
		jump_target = _grid.build_body(_content, _jump_turn)
	else:
		_stats_view = LabStatisticsView.new()
		_stats_view.dataset = _dataset
		_stats_view.run = _completed_run if _completed_run != null else _partial_run
		_stats_view.dialogue_filter = _stats_dialogue
		_stats_view.delta = _stats_delta
		_stats_view.intervals = _stats_intervals
		_stats_view.on_filter = set_stats_dialogue
		_stats_view.on_delta = set_stats_delta
		_stats_view.on_toggle_intervals = toggle_stats_intervals
		_stats_view.on_jump = jump_to_turn
		_stats_view.build(_content)
	_jump_turn = -1
	if _running:
		_add_placeholder("Running dialogue %d of %d…" % [_dataset.dialogues.size() + 1, _dataset.total_dialogues])
	_render_inspector()
	var column := _jump_column
	_jump_column = -1
	_restore_scroll(jump_target, column)


# ── Test seams ─────────────────────────────────────────────────────────────────────────────────────────────

## State for tests: [code]local_state[/code] (Running, Completed, Failed or Idle), [code]status_caption[/code],
## [code]run_failure[/code], [code]run_notes[/code], [code]run_stat[/code], [code]run_text[/code],
## [code]run_enabled[/code], [code]import_enabled[/code], [code]export_enabled[/code], [code]progress_visible[/code],
## [code]progress_text[/code], [code]placeholder[/code], [code]banners[/code], [code]import_banner[/code],
## [code]imported[/code], [code]has_results[/code], [code]stage[/code], [code]view_mode[/code], [code]density[/code],
## [code]cell_width[/code], [code]inspector_visible[/code], [code]selected_key[/code], [code]pin_a[/code],
## [code]pin_b[/code], [code]view_segments_enabled[/code], [code]variants_tab[/code], [code]script_warnings[/code],
## [code]default_agent[/code], [code]dialog_source[/code], [code]rows[/code] (Unity's
## [code]variant#repeat:dialogue:turn:status:answer[/code] per completed turn), [code]lease_held[/code] and
## [code]generation[/code].
func debug_snapshot() -> Dictionary:
	var rows := PackedStringArray()
	if _completed_run != null:
		for sample: LabData.SampleResult in _completed_run.samples:
			for turn: LabData.TurnRecord in sample.turns:
				rows.append("%s#%d:%d:%d:%s:%s" % [sample.variant_label, sample.repeat, turn.dialogue_index,
					turn.turn_index, LabData.cell_status_name(turn.status), turn.answer_text])
	var state := "Idle"
	if _running:
		state = "Running"
	elif _completed_run != null:
		state = "Completed"
	elif not _run_failure.is_empty():
		state = "Failed"
	var warnings := PackedStringArray()
	if _script_warnings != null:
		for child: Node in _script_warnings.get_children():
			if child is Label:
				warnings.append((child as Label).text)
	var default_agent := get_default_agent()
	return {
		"local_state": state,
		"status_caption": _status_bar.debug_caption() if _status_bar != null else "",
		"run_failure": _run_failure,
		"run_notes": _run_notes,
		"run_stat": _run_stat.text if _run_stat != null else "",
		"run_text": _run_button.text if _run_button != null else "",
		"run_enabled": _run_button != null and not _run_button.disabled,
		"import_enabled": _import_button != null and not _import_button.disabled,
		"export_enabled": _export_button != null and not _export_button.disabled,
		"progress_visible": _progress_panel != null and _progress_panel.visible,
		"progress_text": _progress_label.text if _progress_label != null else "",
		"placeholder": _placeholder_text,
		"banners": _banner_texts,
		"import_banner": _import_banner.debug_text() if _import_banner != null else "",
		"imported": _results_imported,
		"has_results": has_results(),
		"stage": int(_config.get(&"stage")),
		"view_mode": int(_config.get(&"view_mode")),
		"density": int(_config.get(&"density")),
		"cell_width": float(_config.get(&"cell_width")),
		"inspector_visible": bool(_config.get(&"inspector_visible")),
		"selected_key": _selected_key,
		"pin_a": _pin_a,
		"pin_b": _pin_b,
		"view_segments_enabled": _seg_view != null and not _segment_disabled(_seg_view),
		"variants_tab": _segment_text(_seg_stage, 1),
		"script_warnings": warnings,
		"default_agent": str(default_agent.name) if default_agent != null else "",
		"dialog_source": LabData.asset_name(_dialog_source),
		"rows": rows,
		"lease_held": _session != null and bool(_session.get(&"holds_lease")),
		"generation": _generation,
	}


## The Grid builder of the last rebuild, or null (Statistics, Variants or no results).
func debug_grid() -> LabGrid:
	return _grid


## The Statistics builder of the last rebuild, or null.
func debug_statistics_view() -> LabStatisticsView:
	return _stats_view


## The Turn Inspector view in the split.
func debug_inspector_view() -> Control:
	return _inspector_view


## The shown dataset, or null.
func debug_dataset() -> LabDataset.Dataset:
	return _dataset


## The shown cells by key.
func debug_cells() -> Dictionary:
	return _cells


## The editor session of the run in flight, or null.
func debug_session() -> Object:
	return _session


## The stage content (banners, placeholder, variants stage or grid body).
func debug_content() -> VBoxContainer:
	return _content


## Sends key [param keycode] as the focused dock would receive it. True when the dock handled it.
func debug_key_for_tests(keycode: Key) -> bool:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	return _handle_key(event)


## Binds the default agent, the dialogue source, the variants and the repeats as the fields would (Unity
## [code]DebugBindForTests[/code]); nothing is saved.
func debug_bind_for_tests(agent: Node, source: Resource, variants: Array = [], repeats: int = LabData.DEFAULT_REPEATS) -> void:
	_default_agent = agent if agent != null and is_instance_valid(agent) else null
	_default_agent_id = LabVariantCodec.agent_id_of(_default_agent) if _default_agent != null else ""
	_dialog_source = source
	if not variants.is_empty():
		_experiment.variants = variants
	_experiment.repeats = maxi(1, repeats)
	_refresh_config_fields()
	rebuild()


# ── Internals ────────────────────────────────────────────────────────────────────────────────────────────────

func _gui_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and _handle_key(key):
		accept_event()


func _handle_key(event: InputEventKey) -> bool:
	if not event.pressed:
		return false
	match event.keycode:
		KEY_RIGHT:
			return move_selection(1, 0)
		KEY_LEFT:
			return move_selection(-1, 0)
		KEY_DOWN:
			return move_selection(0, 1)
		KEY_UP:
			return move_selection(0, -1)
	return false


func _next_visible_turn(from: int, step: int) -> int:
	var ti := from + step
	while ti >= 0 and ti < _dataset.turns.size():
		var grid_mode := int(_config.get(&"view_mode")) == LabConfig.VIEW_GRID
		if not (grid_mode and _collapsed.has((_dataset.turns[ti] as LabDataset.LabTurn).dialogue_index)):
			return ti
		ti += step
	return from


func _pin(sample_id: String, rebuild_now: bool) -> void:
	var pins := next_pins(_pin_a, _pin_b, sample_id)
	_pin_a = pins[0]
	_pin_b = pins[1]
	if rebuild_now:
		rebuild()


func _refuse(reason: String) -> void:
	_run_failure = reason
	TryllLog.warning(LOG_PREFIX + "run not started. " + reason)
	rebuild()


func _run_agent(v: LabData.ExperimentVariant) -> LabRunValidation.RunAgent:
	var node := effective_agent_node(v)
	if node == null:
		return null
	var cfg := TryllAgentConfig.from_node(node, false)
	return LabRunValidation.RunAgent.make(str(node.name), cfg.workflow, cfg.maintain_dialogue_history)


func _agent_spec(v: Variant) -> Variant:
	var node := effective_agent_node(v as LabData.ExperimentVariant)
	if node == null:
		return {}
	var cfg := TryllAgentConfig.from_node(node, true)
	return {
		"name": str(node.name),
		"workflow": cfg.workflow,
		"variables": cfg.variables,
		"voice": cfg.voice,
		"maintain_dialogue_history": cfg.maintain_dialogue_history,
	}


func _new_session() -> Object:
	if session_factory.is_valid():
		return session_factory.call() as Object
	var host := _service(EDITOR_CLIENT_SERVICE)
	if host != null and host.has_method(&"new_session"):
		return host.call(&"new_session", true) as Object
	return Session.new(_ctx as RefCounted, true)


func _on_session_state(state: int, status: String, generation: int, session: Object) -> void:
	if generation != _generation or _session != session:
		return
	if state == Session.State.ERROR:
		# The failed run is superseded: its runner is stopped (it would otherwise keep driving the shared editor
		# client) and its later callbacks, including its final result, are ignored, so the failure stays. Dialogues
		# that already completed stay visible under the failure banner.
		_generation += 1
		if _runner != null:
			_runner.call(&"stop")
		_runner = null
		_active_run = null
		_pending_snapshot = null
		_pending_live = []
		_run_failure = status
		_running = false
		_stop_session()
		rebuild()
	elif not status.is_empty():
		_set_progress(_progress_value, status)
	_refresh_owner_chrome()


func _on_session_ready(generation: int, session: Object) -> void:
	if generation != _generation or _session != session:
		return
	_start_live_run(generation, session)


func _start_live_run(generation: int, session: Object) -> void:
	var snapshot := _pending_snapshot
	if snapshot == null:
		_run_failure = SNAPSHOT_MISSING
		_running = false
		_stop_session()
		rebuild()
		return
	var runner := Runner.new()
	_runner = runner
	runner.progress.connect(func(done: int, total: int) -> void:
		if generation != _generation:
			return
		var pct := 100.0 * float(done) / float(total) if total > 0 else 0.0
		_set_progress(pct, "%d/%d turns · %d%%" % [done, total, int(pct)]))
	# A finished dialogue is complete in every column, so showing it early shows no biased subset. The last one
	# arrives through the normal completion path.
	runner.dialogue_completed.connect(func(partial: RefCounted, completed: int) -> void:
		if generation != _generation:
			return
		var partial_run := partial as LabData.RunResult
		if partial_run == null or completed >= partial_run.snapshot.dialogues.size():
			return
		_install_partial_result(partial_run, completed)
		rebuild())
	var wait := _RunWait.new()
	_active_run = wait
	var result: LabData.RunResult = await runner.run(session.get(&"client") as Object, snapshot, _pending_live)
	wait.finish()
	if _active_run == wait:
		_active_run = null
	if generation != _generation:
		return
	_stop_session()
	_pending_snapshot = null
	_pending_live = []
	_running = false
	# Reset or Stop: discard; partial results are never published as a finished run.
	if result == null or result.status == LabData.RunStatus.STOPPED:
		_partial_run = null
		_dataset = null
		_cells = {}
		_ran = false
		rebuild()
		return
	install_run_result(result, false)
	rebuild()


func _install_partial_result(run: LabData.RunResult, completed_dialogues: int) -> void:
	_partial_run = run
	_dataset = LabDataset.from_run_result(run, false, completed_dialogues)
	_cells = _dataset.build_cells()
	_ran = true


func _stop_session() -> void:
	var session := _session
	_session = null
	if session != null and is_instance_valid(session):
		session.call(&"stop")
	_refresh_owner_chrome()


func _stop_everything() -> void:
	_generation += 1
	if _runner != null:
		_runner.call(&"stop")
	_runner = null
	if _running:
		# A run in flight ends as Stopped, whose result is discarded (back to pre-run), as in _start_live_run; the
		# generation bump keeps that path from running, so its partial result is dropped here. A completed or
		# imported run is never present while a run is in flight.
		_partial_run = null
		_dataset = null
		_cells = {}
		_ran = false
		_selected_key = ""
	_running = false
	_stop_session()
	_pending_snapshot = null
	_pending_live = []
	_active_run = null


func _load_config() -> void:
	if debug_skip_persist_for_tests:
		_config = LabConfig.new()
		_config.call(&"ensure_variant")
	else:
		_config = LabConfig.load_or_create()
	_config.call(&"apply_to_experiment", _experiment, _resolve_agent_id)
	_dialog_source = _config.call(&"resolve_script_source") as Resource
	_default_agent_id = str(_config.get(&"default_agent_id"))
	_default_agent = _resolve_agent_id(_default_agent_id) as Node


func _resolve_agent_id(id: String) -> Object:
	if id.is_empty():
		return null
	var node := LabVariantCodec.resolve_agent_id(id, NodePicker.edited_scene_root())
	return node if NodePicker.is_agent_node(node) else null


func _resolve_saved_refs() -> void:
	if _default_agent != null and not is_instance_valid(_default_agent):
		_default_agent = null
	if _default_agent == null and not _default_agent_id.is_empty():
		_default_agent = _resolve_agent_id(_default_agent_id) as Node
	for v: LabData.ExperimentVariant in _experiment.variants:
		if v.agent_override != null and not is_instance_valid(v.agent_override):
			v.agent_override = null
		if v.agent_override == null and not v.agent_override_id.is_empty():
			v.agent_override = _resolve_agent_id(v.agent_override_id)


func _hook_plugin() -> void:
	var plugin: Variant = _ctx.get(&"plugin") if _ctx != null else null
	if plugin is EditorPlugin and is_instance_valid(plugin):
		var editor_plugin := plugin as EditorPlugin
		if not editor_plugin.scene_changed.is_connected(_on_scene_changed):
			editor_plugin.scene_changed.connect(_on_scene_changed)
		_plugin_hooked = editor_plugin


func _unhook_plugin() -> void:
	if _plugin_hooked != null and is_instance_valid(_plugin_hooked):
		var editor_plugin := _plugin_hooked as EditorPlugin
		if editor_plugin.scene_changed.is_connected(_on_scene_changed):
			editor_plugin.scene_changed.disconnect(_on_scene_changed)
	_plugin_hooked = null


func _on_scene_changed(_scene_root: Node) -> void:
	if _shut_down or not _built:
		return
	_resolve_saved_refs()
	_refresh_config_fields()
	rebuild()


func _service(service_name: String) -> Object:
	if _ctx == null:
		return null
	return _ctx.call(&"get_service", service_name) as Object


func _prompts() -> Prompts:
	var prompts := _service(PROMPTS_SERVICE) as Prompts
	return prompts if prompts != null else Prompts.new()


func _render_inspector() -> void:
	if _inspector_view == null or not _inspector_view.has_method(&"render"):
		return
	if _inspector_factory == null or not _inspector_factory.has_method(&"from_lab"):
		return
	var on_clear := func(which: String) -> void:
		if which == "A":
			_pin_a = ""
		else:
			_pin_b = ""
		rebuild()
	var inspection: Object = _inspector_factory.call(&"from_lab", _dataset if has_results() else null,
			_cells if has_results() else null, _selected_key, _pin_a, _pin_b, on_clear)
	_inspector_view.call(&"render", inspection)


func _restore_scroll(jump_target: Control, column: int) -> void:
	if not is_inside_tree():
		return
	var count := _rebuild_count
	var grid := _grid
	var wanted := _v_offset
	var offset := _h_offset
	# Offsets apply once the new content is laid out (two frames: sort, then wrapped label heights).
	for i in 2:
		await get_tree().process_frame
		if count != _rebuild_count or not is_inside_tree():
			return
		if jump_target != null and is_instance_valid(jump_target):
			_content_scroll.scroll_vertical = int(maxf(0.0, jump_target.position.y))
		else:
			_content_scroll.scroll_vertical = wanted
		if grid != null:
			grid.set_h_offset(offset)
			if column >= 0:
				grid.reveal_column(column)


func _set_progress(value: float, text: String) -> void:
	_progress_value = value
	_progress_text = text
	if _progress != null:
		_progress.value = value
		_progress_label.text = text


func _refresh_owner_chrome() -> void:
	if _status_bar == null:
		return
	var phase := Status.OwnerPhase.IDLE
	var detail := ""
	if _session != null and is_instance_valid(_session):
		phase = int(_session.get(&"owner_phase")) as Status.OwnerPhase
		detail = str(_session.get(&"owner_detail"))
	_status_bar.bind(Status.compose(phase, detail, Status.PanelOperation.NONE, Status.EditorPanel.DIALOG_LAB))


func _refresh_toolbar() -> void:
	if _run_button == null:
		return
	_run_button.text = "%s Run %d cells" % [Contract.ICON_EXPAND, planned_cells()]
	_progress_panel.visible = _running
	_progress.value = _progress_value
	_progress_label.text = _progress_text
	var stage := int(_config.get(&"stage"))
	_seg_stage.set_selected(stage)
	_set_segment_text(_seg_stage, 1, "%s (%d)" % [STAGE_LABELS[1], _experiment.variants.size()])
	_seg_view.set_selected(int(_config.get(&"view_mode")))
	_seg_density.set_selected(int(_config.get(&"density")))
	_seg_width.set_selected(cell_width_index(float(_config.get(&"cell_width"))))
	# Density and width only mean something for the results views.
	for seg: Segmented in [_seg_view, _seg_density, _seg_width]:
		_set_segment_disabled(seg, stage != LabConfig.STAGE_DIALOG)
	refresh_run_stat()


func _refresh_toolbar_buttons() -> void:
	if _run_button == null:
		return
	_run_button.disabled = _running
	_import_button.disabled = _running
	_export_button.disabled = _running or _completed_run == null
	_inspector_toggle.text = INSPECTOR_SHOWN_TEXT if bool(_config.get(&"inspector_visible")) else INSPECTOR_HIDDEN_TEXT


func _refresh_script_warnings() -> void:
	if _script_warnings == null:
		return
	for child: Node in _script_warnings.get_children():
		_script_warnings.remove_child(child)
		child.queue_free()
	var scripts := source_scripts()
	for di in scripts.size():
		var data := LabData.ScriptData.from_asset(scripts[di] as TryllDialogScript)
		var prefix := LabRunValidation.dialogue_prefix(di, data.name, scripts.size())
		for message: String in LabScriptValidation.collect_seeded_global_check_warnings(data):
			var warn := Label.new()
			warn.text = "%s %s%s" % [Contract.ICON_WARNING, prefix, message]
			warn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			TryllTheme.style_label(warn, TryllTheme.warn(), 10.0)
			_script_warnings.add_child(warn)
	_script_warnings.visible = _script_warnings.get_child_count() > 0


func _refresh_config_fields() -> void:
	if _agent_picker == null:
		return
	_agent_picker.show_node(get_default_agent(), _default_agent_id)
	_agent_clear.disabled = get_default_agent() == null and _default_agent_id.is_empty()
	if _script_picker != null:
		_script_picker.set(&"edited_resource", _dialog_source)
	_repeats_spin.set_value_no_signal(_experiment.repeats)
	_seed_spin.set_value_no_signal(_experiment.base_seed)
	_refresh_script_warnings()


func _refresh_import_banner() -> void:
	if _import_banner_close != null:
		_import_banner_close.visible = _import_banner.visible


func _add_banner(text: String, banner_name: String) -> void:
	var margin := MarginContainer.new()
	margin.name = banner_name + "Banner"
	margin.add_theme_constant_override(&"margin_left", TryllTheme.pxi(10.0))
	margin.add_theme_constant_override(&"margin_right", TryllTheme.pxi(10.0))
	margin.add_theme_constant_override(&"margin_top", TryllTheme.pxi(8.0))
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.warn_bg(), 4.0, TryllTheme.warn_border(), 1,
			Vector4(8, 6, 8, 6)))
	var label := Label.new()
	label.name = "Text"
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	TryllTheme.style_label(label, TryllTheme.warn())
	panel.add_child(label)
	margin.add_child(panel)
	_content.add_child(margin)
	_banner_texts.append(text)


func _add_placeholder(text: String) -> void:
	var box := TryllTheme.placeholder(text)
	box.name = "Placeholder"
	_content.add_child(box)
	_placeholder_text = text


func _on_host_colors_changed() -> void:
	if not _built:
		return
	_restyle()
	rebuild()


func _restyle() -> void:
	_config_panel.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(TryllTheme.panel(), TryllTheme.line(),
			Vector4(10, 7, 10, 5)))
	_toolbar_panel.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(TryllTheme.panel2(), TryllTheme.line(),
			Vector4(10, 5, 10, 5)))
	_progress_panel.add_theme_stylebox_override(&"panel", TryllTheme.bottom_line_box(TryllTheme.panel(), TryllTheme.line(),
			Vector4(10, 5, 10, 5)))
	for label: Label in _field_labels:
		TryllTheme.style_label(label, TryllTheme.dim())
	TryllTheme.style_label(_variants_hint, TryllTheme.faint(), 10.0)
	TryllTheme.style_label(_run_stat, TryllTheme.dim())
	_refresh_script_warnings()


static func _is_user_item(item: Variant) -> bool:
	if item is Dictionary:
		return bool((item as Dictionary).get("is_user", false))
	if item is Object and item != null:
		return bool((item as Object).get(&"is_user"))
	return false


static func _text_of_item(item: Variant) -> String:
	var value: Variant = null
	if item is Dictionary:
		value = (item as Dictionary).get("text", "")
	elif item is Object and item != null:
		value = (item as Object).get(&"text")
	return "" if value == null else str(value)


static func _segment_button(seg: Segmented, index: int) -> Button:
	return seg.get_node_or_null("Row/Segment%d" % index) as Button if seg != null else null


static func _set_segment_text(seg: Segmented, index: int, text: String) -> void:
	var button := _segment_button(seg, index)
	if button != null:
		button.text = text


static func _segment_text(seg: Segmented, index: int) -> String:
	var button := _segment_button(seg, index)
	return button.text if button != null else ""


static func _set_segment_disabled(seg: Segmented, disabled: bool) -> void:
	for i in seg.get_segment_count():
		var button := _segment_button(seg, i)
		if button != null:
			button.disabled = disabled


static func _segment_disabled(seg: Segmented) -> bool:
	var button := _segment_button(seg, 0)
	return button != null and button.disabled


# ── UI construction ──────────────────────────────────────────────────────────────────────────────────────────

func _build_ui() -> void:
	_column = VBoxContainer.new()
	_column.name = "Column"
	_column.add_theme_constant_override(&"separation", 0)
	add_child(_column)
	_column.add_child(_build_config())
	_column.add_child(_build_toolbar())
	var banner_row := HBoxContainer.new()
	banner_row.name = "ImportBannerRow"
	_import_banner = Banner.new()
	_import_banner.name = "ImportBanner"
	banner_row.add_child(_import_banner)
	_import_banner_close = Button.new()
	_import_banner_close.name = "ImportBannerClose"
	_import_banner_close.text = "✕"
	_import_banner_close.flat = true
	_import_banner_close.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_import_banner_close.visible = false
	_import_banner_close.pressed.connect(func() -> void:
		_import_banner.dismiss()
		_refresh_import_banner())
	banner_row.add_child(_import_banner_close)
	_column.add_child(banner_row)
	_column.add_child(_build_progress())
	_column.add_child(_build_body())
	_restyle()


func _field_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = Vector2(TryllTheme.px(FIELD_LABEL_WIDTH), 0)
	TryllTheme.style_label(label, TryllTheme.dim())
	_field_labels.append(label)
	return label


func _build_config() -> Control:
	_config_panel = PanelContainer.new()
	_config_panel.name = "Config"
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", TryllTheme.pxi(2.0))
	_config_panel.add_child(box)

	var settings_row := HBoxContainer.new()
	settings_row.name = "SettingsRow"
	settings_row.add_child(_field_label(LABEL_SETTINGS))
	var settings_link := LinkButton.new()
	settings_link.name = "SettingsSource"
	settings_link.text = SETTINGS_SOURCE
	settings_link.underline = LinkButton.UNDERLINE_MODE_ON_HOVER
	settings_link.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	settings_link.pressed.connect(func() -> void:
		var settings := _service(SETTINGS_SERVICE)
		if settings != null and settings.has_method(&"open_settings"):
			settings.call(&"open_settings"))
	settings_row.add_child(settings_link)
	box.add_child(settings_row)

	var agent_row := HBoxContainer.new()
	agent_row.name = "AgentRow"
	agent_row.add_child(_field_label(LABEL_AGENT))
	_agent_picker = NodePicker.new()
	_agent_picker.name = "AgentPicker"
	# Rebuild the whole stage: the default agent changes the graph every non-overriding variant is built against.
	_agent_picker.node_picked.connect(bind_default_agent)
	agent_row.add_child(_agent_picker)
	_agent_clear = Button.new()
	_agent_clear.name = "AgentClear"
	_agent_clear.text = "✕"
	_agent_clear.pressed.connect(bind_default_agent.bind(null))
	agent_row.add_child(_agent_clear)
	box.add_child(agent_row)

	var script_row := HBoxContainer.new()
	script_row.name = "ScriptRow"
	script_row.tooltip_text = SCRIPT_TOOLTIP
	var script_label := _field_label(LABEL_SCRIPT)
	script_label.tooltip_text = SCRIPT_TOOLTIP
	script_label.mouse_filter = Control.MOUSE_FILTER_PASS
	script_row.add_child(script_label)
	if ClassDB.can_instantiate(&"EditorResourcePicker"):
		_script_picker = ClassDB.instantiate(&"EditorResourcePicker") as Control
		_script_picker.name = "ScriptPicker"
		_script_picker.set(&"base_type", "TryllDialogScript,TryllDialogSuite")
		_script_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_script_picker.tooltip_text = SCRIPT_TOOLTIP
		_script_picker.connect(&"resource_changed", func(resource: Resource) -> void: set_dialog_source(resource))
		script_row.add_child(_script_picker)
	box.add_child(script_row)

	var warnings_margin := MarginContainer.new()
	warnings_margin.add_theme_constant_override(&"margin_left", TryllTheme.pxi(FIELD_INDENT))
	_script_warnings = VBoxContainer.new()
	_script_warnings.name = "ScriptWarnings"
	warnings_margin.add_child(_script_warnings)
	box.add_child(warnings_margin)

	var repeats_row := HBoxContainer.new()
	repeats_row.name = "RepeatsRow"
	repeats_row.add_child(_field_label(LABEL_REPEATS))
	_repeats_spin = _int_spin("Repeats", REPEATS_TOOLTIP)
	_repeats_spin.value_changed.connect(func(value: float) -> void: set_repeats(int(value)))
	repeats_row.add_child(_repeats_spin)
	_seed_spin = _int_spin("BaseSeed", SEED_TOOLTIP)
	_seed_spin.value_changed.connect(func(value: float) -> void: set_base_seed(int(value)))
	repeats_row.add_child(_seed_spin)
	box.add_child(repeats_row)

	_variants_hint = Label.new()
	_variants_hint.name = "VariantsHint"
	_variants_hint.text = VARIANTS_HINT
	box.add_child(_variants_hint)
	return _config_panel


func _int_spin(spin_name: String, tooltip: String) -> SpinBox:
	var spin := SpinBox.new()
	spin.name = spin_name
	spin.min_value = 1.0
	spin.max_value = 2147483647.0
	spin.step = 1.0
	spin.rounded = true
	spin.allow_greater = true
	spin.custom_minimum_size = Vector2(TryllTheme.px(80.0), 0)
	spin.tooltip_text = tooltip
	return spin


func _build_toolbar() -> Control:
	_toolbar_panel = PanelContainer.new()
	_toolbar_panel.name = "Toolbar"
	var bar := HFlowContainer.new()
	bar.add_theme_constant_override(&"h_separation", TryllTheme.pxi(6.0))
	bar.add_theme_constant_override(&"v_separation", TryllTheme.pxi(4.0))
	_toolbar_panel.add_child(bar)

	_run_button = Button.new()
	_run_button.name = "Run"
	_run_button.pressed.connect(run)
	bar.add_child(_run_button)
	_reset_button = Button.new()
	_reset_button.name = "Reset"
	_reset_button.text = RESET_TEXT
	_reset_button.pressed.connect(reset)
	bar.add_child(_reset_button)

	_seg_stage = _segmented("Stage", STAGE_LABELS, set_stage)
	bar.add_child(_seg_stage)
	_seg_view = _segmented("View", VIEW_LABELS, set_view_mode)
	bar.add_child(_seg_view)
	_seg_density = _segmented("Density", DENSITY_LABELS, set_density)
	bar.add_child(_seg_density)
	_seg_width = _segmented("Width", WIDTH_LABELS, set_cell_width_index)
	bar.add_child(_seg_width)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)
	_status_bar = StatusBar.new()
	_status_bar.name = "StatusBar"
	_status_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(_status_bar)
	_run_stat = Label.new()
	_run_stat.name = "RunStat"
	_run_stat.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_child(_run_stat)
	_import_button = Button.new()
	_import_button.name = "Import"
	_import_button.text = IMPORT_TEXT
	_import_button.tooltip_text = IMPORT_TOOLTIP
	_import_button.pressed.connect(import_run)
	bar.add_child(_import_button)
	_export_button = Button.new()
	_export_button.name = "Export"
	_export_button.text = EXPORT_TEXT
	_export_button.tooltip_text = EXPORT_TOOLTIP
	_export_button.pressed.connect(export_run)
	bar.add_child(_export_button)
	_inspector_toggle = Button.new()
	_inspector_toggle.name = "InspectorToggle"
	_inspector_toggle.pressed.connect(toggle_inspector)
	bar.add_child(_inspector_toggle)
	return _toolbar_panel


func _segmented(seg_name: String, labels: PackedStringArray, on_pick: Callable) -> Segmented:
	var seg: Segmented = Segmented.new()
	seg.name = seg_name
	seg.setup(labels, 0)
	seg.selection_changed.connect(on_pick)
	return seg


func _build_progress() -> Control:
	_progress_panel = PanelContainer.new()
	_progress_panel.name = "ProgressRow"
	_progress_panel.visible = false
	_progress = ProgressBar.new()
	_progress.name = "Progress"
	_progress.min_value = 0.0
	_progress.max_value = 100.0
	_progress.show_percentage = false
	_progress.custom_minimum_size = Vector2(0, TryllTheme.px(18.0))
	_progress_label = Label.new()
	_progress_label.name = "Title"
	_progress_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_progress_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_progress_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_progress.add_child(_progress_label)
	_progress_panel.add_child(_progress)
	return _progress_panel


func _build_body() -> Control:
	var stage := VBoxContainer.new()
	stage.name = "Stage"
	stage.add_theme_constant_override(&"separation", 0)
	_header_host = VBoxContainer.new()
	_header_host.name = "HeaderHost"
	stage.add_child(_header_host)
	_content_scroll = ScrollContainer.new()
	_content_scroll.name = "ContentScroll"
	_content_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_content_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override(&"separation", 0)
	_content_scroll.add_child(_content)
	stage.add_child(_content_scroll)

	if _inspector_factory != null and _inspector_factory.has_method(&"new_view"):
		_inspector_view = _inspector_factory.call(&"new_view") as Control
	if _inspector_view == null:
		var empty := PanelContainer.new()
		empty.name = "TurnInspector"
		empty.add_child(TryllTheme.placeholder(Contract.INSPECTOR_EMPTY_LAB))
		_inspector_view = empty

	_split = InspectorSplit.new()
	_split.name = "BodySplit"
	_split.setup(stage, _inspector_view, InspectorSplit.FixedSide.SECOND, Contract.STAGE_MIN_WIDTH,
		Contract.INSPECTOR_MIN_WIDTH, maxf(Contract.INSPECTOR_MIN_WIDTH, float(_config.get(&"inspector_width"))),
		func() -> float: return float(_config.get(&"inspector_width")),
		func(width: float) -> void: _config.set(&"inspector_width", width),
		func() -> bool: return bool(_config.get(&"inspector_visible")))
	return _split
