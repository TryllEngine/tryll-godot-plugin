# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The Dialog Lab's per-user, per-project layout and experiment (spec 06 3.9 persistence; design 7.2).
##
## Stored as editor project metadata, section [code]tryll_dialog_lab[/code], through
## [code]tryll_editor_prefs.gd[/code] (an in-memory table outside the editor, so the rules are testable headless).
## The keys keep the Unity and Unreal names: [code]Stage[/code], [code]ViewMode[/code], [code]Density[/code],
## [code]CellWidth[/code], [code]InspectorWidth[/code], [code]InspectorVisible[/code], [code]ScriptPath[/code],
## [code]DefaultAgentId[/code], [code]Repeats[/code], [code]BaseSeed[/code]; the variants are one
## [code]Variants[/code] [PackedStringArray] of codec lines ([code]lab_variant_codec.gd[/code]) instead of Unity's
## [code]VariantCount[/code] + [code]Variant.{i}[/code]. [code]ScriptUid[/code] keeps the script's UID next to its path,
## so a moved Dialog Script or Suite still resolves.
## [codeblock]
## const LabConfig := preload("res://addons/tryll/editor/dialog_lab/run/lab_config.gd")
## var config := LabConfig.load_or_create()     # clamped; saves the defaults the first time
## experiment.variants = config.decode_variants(resolver)
## config.capture_experiment(experiment)
## config.save()
## [/codeblock]
## Not persisted: results, selection, pins, statistics toggles and the dialogue filter.

const Prefs := preload("res://addons/tryll/editor/core/tryll_editor_prefs.gd")
const UiContract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabVariantCodec := preload("res://addons/tryll/editor/dialog_lab/core/lab_variant_codec.gd")

## Feature name of the prefs (section [code]tryll_dialog_lab[/code]).
const FEATURE := "DialogLab"
## Stage key: 0 Dialog, 1 Variants.
const KEY_STAGE := "Stage"
## View key: 0 Statistics, 1 Grid.
const KEY_VIEW_MODE := "ViewMode"
## Density key: 0 Compact, 1 Comfortable, 2 Full.
const KEY_DENSITY := "Density"
## Cell width key (212 / 276 / 360).
const KEY_CELL_WIDTH := "CellWidth"
## Turn Inspector width key.
const KEY_INSPECTOR_WIDTH := "InspectorWidth"
## Turn Inspector visibility key.
const KEY_INSPECTOR_VISIBLE := "InspectorVisible"
## Dialog Script or Suite path key ([code]res://[/code]).
const KEY_SCRIPT_PATH := "ScriptPath"
## Dialog Script or Suite UID key ([code]uid://[/code] text; Godot addition).
const KEY_SCRIPT_UID := "ScriptUid"
## Default agent id key ([code]<scene path>::<node path>[/code]).
const KEY_DEFAULT_AGENT_ID := "DefaultAgentId"
## Repeats key.
const KEY_REPEATS := "Repeats"
## Base seed key.
const KEY_BASE_SEED := "BaseSeed"
## Variants key: one codec line per variant.
const KEY_VARIANTS := "Variants"

## Stage: the dialog grid or statistics.
const STAGE_DIALOG := 0
## Stage: the variants editor.
const STAGE_VARIANTS := 1
## View: statistics.
const VIEW_STATISTICS := 0
## View: grid.
const VIEW_GRID := 1

## [constant STAGE_DIALOG] or [constant STAGE_VARIANTS].
var stage: int = STAGE_DIALOG
## [constant VIEW_STATISTICS] or [constant VIEW_GRID] (Grid by default).
var view_mode: int = VIEW_GRID
## Grid density, 0..2 (index into the contract's [code]DENSITY_LINES[/code]).
var density: int = 1
## Grid cell width (unscaled).
var cell_width: float = UiContract.CELL_WIDTH_MEDIUM
## Turn Inspector width (unscaled).
var inspector_width: float = UiContract.INSPECTOR_DEFAULT_WIDTH
## True when the Turn Inspector is shown.
var inspector_visible: bool = true
## [code]res://[/code] path of the Dialog Script or Suite, or [code]""[/code].
var script_path: String = ""
## [code]uid://[/code] text of the Dialog Script or Suite, or [code]""[/code].
var script_uid: String = ""
## Id of the default agent node ([code]<scene path>::<node path>[/code]), or [code]""[/code].
var default_agent_id: String = ""
## Seeds per variant.
var repeats: int = LabData.DEFAULT_REPEATS
## Seed base.
var base_seed: int = LabData.DEFAULT_BASE_SEED
## One codec line per variant.
var variants: PackedStringArray = PackedStringArray()


## True when a config was ever saved for this project (Unity checks the same two keys).
static func exists() -> bool:
	return Prefs.has_project(FEATURE, KEY_INSPECTOR_WIDTH) or Prefs.has_project(FEATURE, KEY_STAGE)


## The stored values as they are (wrongly typed values read as the defaults); see [method load_or_create] for
## the clamped form the dock uses.
static func load_stored() -> RefCounted:
	var config: RefCounted = (load("res://addons/tryll/editor/dialog_lab/run/lab_config.gd") as GDScript).new()
	config.set(&"stage", _int(Prefs.project(FEATURE, KEY_STAGE, STAGE_DIALOG), STAGE_DIALOG))
	config.set(&"view_mode", _int(Prefs.project(FEATURE, KEY_VIEW_MODE, VIEW_GRID), VIEW_GRID))
	config.set(&"density", _int(Prefs.project(FEATURE, KEY_DENSITY, 1), 1))
	config.set(&"cell_width", _float(Prefs.project(FEATURE, KEY_CELL_WIDTH, UiContract.CELL_WIDTH_MEDIUM),
			UiContract.CELL_WIDTH_MEDIUM))
	config.set(&"inspector_width", _float(Prefs.project(FEATURE, KEY_INSPECTOR_WIDTH, UiContract.INSPECTOR_DEFAULT_WIDTH),
			UiContract.INSPECTOR_DEFAULT_WIDTH))
	config.set(&"inspector_visible", _bool(Prefs.project(FEATURE, KEY_INSPECTOR_VISIBLE, true), true))
	config.set(&"script_path", _str(Prefs.project(FEATURE, KEY_SCRIPT_PATH, "")))
	config.set(&"script_uid", _str(Prefs.project(FEATURE, KEY_SCRIPT_UID, "")))
	config.set(&"default_agent_id", _str(Prefs.project(FEATURE, KEY_DEFAULT_AGENT_ID, "")))
	config.set(&"repeats", _int(Prefs.project(FEATURE, KEY_REPEATS, LabData.DEFAULT_REPEATS), LabData.DEFAULT_REPEATS))
	config.set(&"base_seed", _int(Prefs.project(FEATURE, KEY_BASE_SEED, LabData.DEFAULT_BASE_SEED), LabData.DEFAULT_BASE_SEED))
	config.set(&"variants", _strings(Prefs.project(FEATURE, KEY_VARIANTS, PackedStringArray())))
	return config


## The config the dock starts from: when nothing was ever saved, the defaults (one [code]Baseline[/code]
## variant) are saved and returned; otherwise the stored values with every range clamped.
static func load_or_create() -> RefCounted:
	if not exists():
		var fresh: RefCounted = (load("res://addons/tryll/editor/dialog_lab/run/lab_config.gd") as GDScript).new()
		fresh.call(&"ensure_variant")
		fresh.call(&"save")
		return fresh
	var config := load_stored()
	config.call(&"clamp_ranges")
	return config


## Clamps every value to its range (Unity's window load): stage and view 0..1, density 0..2, a cell width
## above 0 (else Medium), the inspector width at least its minimum, repeats and base seed at least 1.
func clamp_ranges() -> void:
	stage = clampi(stage, STAGE_DIALOG, STAGE_VARIANTS)
	view_mode = clampi(view_mode, VIEW_STATISTICS, VIEW_GRID)
	density = clampi(density, 0, UiContract.DENSITY_LINES.size() - 1)
	if cell_width <= 0.0:
		cell_width = UiContract.CELL_WIDTH_MEDIUM
	inspector_width = maxf(inspector_width, UiContract.INSPECTOR_MIN_WIDTH)
	repeats = maxi(1, repeats)
	base_seed = maxi(1, base_seed)


## Makes sure there is at least one variant line (a [code]Baseline[/code] variant).
func ensure_variant() -> void:
	if variants.is_empty():
		variants = PackedStringArray([LabVariantCodec.encode(LabData.ExperimentVariant.labelled(LabData.BASELINE_LABEL))])


## Saves every key (repeats and base seed raised to 1, an empty variant list replaced by [code]Baseline[/code]).
func save() -> void:
	ensure_variant()
	Prefs.set_project(FEATURE, KEY_STAGE, stage)
	Prefs.set_project(FEATURE, KEY_VIEW_MODE, view_mode)
	Prefs.set_project(FEATURE, KEY_DENSITY, density)
	Prefs.set_project(FEATURE, KEY_CELL_WIDTH, cell_width)
	Prefs.set_project(FEATURE, KEY_INSPECTOR_WIDTH, inspector_width)
	Prefs.set_project(FEATURE, KEY_INSPECTOR_VISIBLE, inspector_visible)
	Prefs.set_project(FEATURE, KEY_SCRIPT_PATH, script_path)
	Prefs.set_project(FEATURE, KEY_SCRIPT_UID, script_uid)
	Prefs.set_project(FEATURE, KEY_DEFAULT_AGENT_ID, default_agent_id)
	Prefs.set_project(FEATURE, KEY_REPEATS, maxi(1, repeats))
	Prefs.set_project(FEATURE, KEY_BASE_SEED, maxi(1, base_seed))
	Prefs.set_project(FEATURE, KEY_VARIANTS, variants)


## The experiment variants of the stored lines. [param agent_resolver] turns an agent id into a node (see
## [method LabVariantCodec.decode]); an unresolved id is kept in [code]agent_override_id[/code]. Lines that do not
## decode are dropped; when none is left the result is one [code]Baseline[/code] variant.
func decode_variants(agent_resolver: Callable = Callable()) -> Array:
	var restored: Array = []
	for line: String in variants:
		var variant := LabData.ExperimentVariant.new()
		if LabVariantCodec.decode(line, variant, agent_resolver):
			restored.append(variant)
	if restored.is_empty():
		restored.append(LabData.ExperimentVariant.labelled(LabData.BASELINE_LABEL))
	return restored


## Stores [param experiment_variants] ([code]ExperimentVariant[/code]s) as codec lines.
func set_variants(experiment_variants: Array) -> void:
	var lines := PackedStringArray()
	for v: Variant in experiment_variants:
		if v is LabData.ExperimentVariant:
			lines.append(LabVariantCodec.encode(v))
	variants = lines


## Fills [param experiment] (a [code]lab_data.gd[/code] [code]Experiment[/code]) from this config: repeats, base seed
## (both at least 1) and the decoded variants.
func apply_to_experiment(experiment: LabData.Experiment, agent_resolver: Callable = Callable()) -> void:
	experiment.repeats = maxi(1, repeats)
	experiment.base_seed = maxi(1, base_seed)
	experiment.variants = decode_variants(agent_resolver)


## Copies [param experiment] into this config: repeats, base seed and the variant lines (one [code]Baseline[/code]
## when the experiment has none).
func capture_experiment(experiment: LabData.Experiment) -> void:
	if experiment.variants.is_empty():
		experiment.variants = [LabData.ExperimentVariant.labelled(LabData.BASELINE_LABEL)]
	repeats = maxi(1, experiment.repeats)
	base_seed = maxi(1, experiment.base_seed)
	set_variants(experiment.variants)


## Remembers [param source] (a [TryllDialogScript] or [TryllDialogSuite] saved to a file, or null) by path and UID.
func set_script_source(source: Resource) -> void:
	script_path = ""
	script_uid = ""
	if source == null or source.resource_path.is_empty() or source.resource_path.contains("::"):
		return
	script_path = source.resource_path
	var id := ResourceLoader.get_resource_uid(script_path)
	if id != ResourceUID.INVALID_ID:
		script_uid = ResourceUID.id_to_text(id)


## The stored Dialog Script or Suite: the UID first (it survives a move), then the path. [code]null[/code] when
## neither loads or the resource is of another type.
func resolve_script_source() -> Resource:
	var path := ""
	if not script_uid.is_empty():
		var id := ResourceUID.text_to_id(script_uid)
		if id != ResourceUID.INVALID_ID and ResourceUID.has_id(id):
			path = ResourceUID.get_id_path(id)
	if path.is_empty():
		path = script_path
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	var source := ResourceLoader.load(path)
	return source if is_accepted_source(source) else null


## True for the sources a run accepts: a [TryllDialogScript] or a [TryllDialogSuite].
static func is_accepted_source(source: Variant) -> bool:
	return source is TryllDialogScript or source is TryllDialogSuite


static func _int(value: Variant, fallback: int) -> int:
	if value is int:
		return value
	if value is float:
		return int(value)
	return fallback


static func _float(value: Variant, fallback: float) -> float:
	if value is float or value is int:
		return float(value)
	return fallback


static func _bool(value: Variant, fallback: bool) -> bool:
	return value if value is bool else fallback


static func _str(value: Variant) -> String:
	return str(value) if value is String or value is StringName else ""


static func _strings(value: Variant) -> PackedStringArray:
	var lines := PackedStringArray()
	if value is PackedStringArray:
		return value
	if value is Array:
		for item: Variant in value:
			if item is String or item is StringName:
				lines.append(str(item))
	return lines
