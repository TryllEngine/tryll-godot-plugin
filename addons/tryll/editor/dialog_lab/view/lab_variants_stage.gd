# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The Dialog Lab's Variants stage: one card per experiment variant (spec 06 3.9 "Variants stage"; Unity
## [code]TryllDialogLabWindow.BuildVariantsStage[/code] and [code]BuildModelRow[/code]).
##
## A variant is one configuration to compare, run on its own fresh agent. Each card has the positional swatch, the
## label field and a remove button (only while there is more than one variant), the [code]Agent[/code] picker with a
## hint naming the window default when it is empty, the [code]Use live tools[/code] toggle, and, when the effective
## agent has a workflow: the stale-override warning, the [code]Model[/code] dropdown (project manifest language
## models) with its hint or pinned-node warning, the intent-check warnings of every dialogue, and the override editor
## ([code]variant_panel.gd[/code]). The footer button adds a variant.
## [br][br]
## [method build] reads and edits the dock through its public methods ([code]get_experiment()[/code],
## [code]get_default_agent()[/code], [code]effective_agent_node(v)[/code], [code]graph_of(node)[/code],
## [code]source_scripts()[/code], [code]set_variant_agent(v, node)[/code], [code]persist()[/code],
## [code]rebuild()[/code], [code]refresh_run_stat()[/code]) so the two scripts do not preload each other.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabRunValidation := preload("res://addons/tryll/editor/dialog_lab/core/lab_run_validation.gd")
const LabScriptValidation := preload("res://addons/tryll/editor/dialog_lab/core/lab_script_validation.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const VariantPanel := preload("res://addons/tryll/editor/dialog_lab/view/variant_panel.gd")
const NodePicker := preload("res://addons/tryll/editor/dialog_lab/view/lab_node_picker.gd")

## The intro note at the top of the stage.
const INTRO := "A variant is one configuration to compare, run on its own fresh agent. Give it an Agent to compare structural differences (a different model, context size, or workflow); leave that empty to use the window's default agent and compare parameter overrides instead. Structural fields are absent from the override editor by design — ChangeParams rejects them (3006), so a different agent is how you change them."
## Tooltip of the live-tools toggle (Unity's text plus the Godot requirement of spec 06 3.11).
const LIVE_TOOLS_TOOLTIP := "Off (default): a tool call with no canned result CheckFails the cell — the model must not call that tool here — and later steps still run. On: an uncanned call may be answered by the scene agent's registered handler. In Godot this requires the agent's script to be a @tool script exposing its tool handlers (tryll_lab_get_tool_handler)."
## Label of the live-tools toggle.
const LIVE_TOOLS_TEXT := "Use live tools"
## Shown instead of the override editor when the effective agent has no workflow.
const NO_WORKFLOW := "Assign an agent with a workflow — on this variant or as the window default — to edit overrides."
## Hint next to an empty Agent picker with a window default (%s = its name).
const USING_DEFAULT := "→ default: %s"
## Hint next to an empty Agent picker without a window default.
const NO_DEFAULT := "→ no default assigned"
## Stale-override warning (%s = the node names).
const STALE_OVERRIDES := "%s %s — not in this agent's workflow; these overrides will not be applied."
## Dropdown entry meaning "no override: the workflow's own default".
const MODEL_DEFAULT_CHOICE := "(workflow default)"
## Model hint with a workflow default (%s = the model).
const MODEL_FROM_WORKFLOW := "→ %s (from the workflow)"
## Model hint without a workflow default.
const MODEL_NO_DEFAULT := "→ the workflow sets no default; every model-using node must pin its own"
## Warning when nodes pin their own model (%s = icon, "node (model), ...").
const MODEL_PINNED := "%s %s pin their own model and will ignore this override."
## Footer button text.
const ADD_VARIANT := "+ Add variant"
## Label of a variant added from the footer (%d = its 1-based position).
const NEW_VARIANT_LABEL := "Variant %d"
## Width (unscaled px) of the field labels.
const FIELD_LABEL_WIDTH := 118.0
## Indent (unscaled px) of the hints under a field.
const FIELD_INDENT := 122.0


## Builds the stage for [param host] (the dock) into [param parent].
static func build(host: Object, parent: VBoxContainer) -> void:
	var margin := MarginContainer.new()
	margin.name = "VariantsStage"
	margin.add_theme_constant_override(&"margin_left", TryllTheme.pxi(10.0))
	margin.add_theme_constant_override(&"margin_right", TryllTheme.pxi(10.0))
	margin.add_theme_constant_override(&"margin_top", TryllTheme.pxi(8.0))
	margin.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(24.0))
	parent.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", TryllTheme.pxi(8.0))
	margin.add_child(column)

	var note := _small(INTRO, TryllTheme.faint())
	note.name = "Intro"
	column.add_child(note)

	var experiment: LabData.Experiment = host.call(&"get_experiment")
	var variants: Array = experiment.variants.duplicate()
	for i in variants.size():
		column.add_child(_card(host, experiment, variants[i] as LabData.ExperimentVariant, i))

	var add := Button.new()
	add.name = "AddVariant"
	add.text = ADD_VARIANT
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add.pressed.connect(func() -> void:
		var added := LabData.ExperimentVariant.labelled(NEW_VARIANT_LABEL % (experiment.variants.size() + 1))
		added.swatch = TryllTheme.variant_swatch(experiment.variants.size())
		experiment.variants.append(added)
		host.call(&"persist")
		host.call(&"rebuild"))
	column.add_child(add)


## The Model dropdown entries: [constant MODEL_DEFAULT_CHOICE] first, then [param language_models] without
## duplicates or blanks, then [param current_override] when it is not listed (so an unregistered model stays
## selectable instead of silently resetting).
static func build_model_choices(language_models: PackedStringArray, current_override: String) -> PackedStringArray:
	var choices := PackedStringArray([MODEL_DEFAULT_CHOICE])
	for model_name: String in language_models:
		if not model_name.is_empty() and not choices.has(model_name):
			choices.append(model_name)
	if not current_override.is_empty() and not choices.has(current_override):
		choices.append(current_override)
	return choices


## The registered language models of the project manifest ([code]res://tryll_model_manifest.tres[/code]); empty
## when there is none. Never logs (the run's session reports a missing manifest).
static func manifest_language_models() -> PackedStringArray:
	if not ResourceLoader.exists(TryllModelManifest.RESOURCE_PATH):
		return PackedStringArray()
	var manifest := ResourceLoader.load(TryllModelManifest.RESOURCE_PATH) as TryllModelManifest
	return manifest.models_of_type("language") if manifest != null else PackedStringArray()


## [code]"<node> (<model>)"[/code] for every node of [param graph] that pins its own model.
static func pinned_model_nodes(graph: TryllGraphDescription) -> PackedStringArray:
	var pinned := PackedStringArray()
	if graph == null:
		return pinned
	for node: TryllNodeDescription in graph.nodes:
		if node == null or node.params == null:
			continue
		var row: Variant = node.params.get_field_meta().get("model_name")
		if not (row is Dictionary) or str((row as Dictionary).get("kind", "")) != "string":
			continue
		var model := str(node.params.get(&"model_name"))
		if not model.is_empty():
			pinned.append("%s (%s)" % [node.node_name, model])
	return pinned


## Node names of [param overrides] that [param graph] does not have, unique, in override order.
static func stale_override_nodes(graph: TryllGraphDescription, overrides: Array) -> PackedStringArray:
	var known: Dictionary = {}
	for node: TryllNodeDescription in graph.nodes:
		if node != null:
			known[node.node_name] = true
	var stale := PackedStringArray()
	for o: Variant in overrides:
		if o is LabData.ParamOverride and not known.has((o as LabData.ParamOverride).node_name) \
				and not stale.has((o as LabData.ParamOverride).node_name):
			stale.append((o as LabData.ParamOverride).node_name)
	return stale


static func _card(host: Object, experiment: LabData.Experiment, variant: LabData.ExperimentVariant, index: int) -> Control:
	var card := PanelContainer.new()
	card.name = "Variant%d" % index
	card.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.panel(), TryllTheme.RADIUS_CARD,
			TryllTheme.line2(), 1, Vector4(8, 6, 8, 6)))
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))
	card.add_child(column)

	var head := HBoxContainer.new()
	head.name = "Head"
	head.add_child(TryllTheme.swatch(TryllTheme.variant_swatch(index)))
	var label_field := LineEdit.new()
	label_field.name = "Label"
	label_field.text = variant.label
	label_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label_field.text_changed.connect(func(text: String) -> void:
		variant.label = text
		host.call(&"persist"))
	head.add_child(label_field)
	if experiment.variants.size() > 1:
		var remove := Button.new()
		remove.name = "Remove"
		remove.text = "✕"
		remove.pressed.connect(func() -> void:
			experiment.variants.erase(variant)
			host.call(&"persist")
			host.call(&"rebuild"))
		head.add_child(remove)
	column.add_child(head)

	var agent_row := HBoxContainer.new()
	agent_row.name = "AgentRow"
	var agent_caption := Label.new()
	agent_caption.text = "Agent"
	agent_caption.custom_minimum_size = Vector2(TryllTheme.px(46.0), 0)
	TryllTheme.style_label(agent_caption, TryllTheme.dim())
	agent_row.add_child(agent_caption)
	var picker := NodePicker.new()
	picker.name = "AgentPicker"
	var override_node: Node = null
	if is_instance_valid(variant.agent_override) and variant.agent_override is Node:
		override_node = variant.agent_override as Node
	picker.show_node(override_node, variant.agent_override_id)
	picker.node_picked.connect(func(node: Node) -> void: host.call(&"set_variant_agent", variant, node))
	agent_row.add_child(picker)
	var clear := Button.new()
	clear.name = "AgentClear"
	clear.text = "✕"
	clear.tooltip_text = "Use the window's default agent"
	clear.disabled = override_node == null and variant.agent_override_id.is_empty()
	clear.pressed.connect(func() -> void: host.call(&"set_variant_agent", variant, null))
	agent_row.add_child(clear)
	if override_node == null:
		var default_agent: Node = host.call(&"get_default_agent")
		var hint := _small(USING_DEFAULT % default_agent.name if default_agent != null else NO_DEFAULT,
				TryllTheme.faint() if default_agent != null else TryllTheme.warn())
		hint.name = "DefaultHint"
		hint.autowrap_mode = TextServer.AUTOWRAP_OFF
		hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		agent_row.add_child(hint)
	column.add_child(agent_row)

	var live := CheckBox.new()
	live.name = "LiveTools"
	live.text = LIVE_TOOLS_TEXT
	live.tooltip_text = LIVE_TOOLS_TOOLTIP
	live.button_pressed = variant.use_live_tools
	live.toggled.connect(func(on: bool) -> void:
		variant.use_live_tools = on
		host.call(&"persist"))
	column.add_child(live)

	var effective: Node = host.call(&"effective_agent_node", variant)
	var graph: TryllGraphDescription = host.call(&"graph_of", effective)
	if graph == null:
		var missing := _small(NO_WORKFLOW, TryllTheme.faint())
		missing.name = "NoWorkflow"
		column.add_child(missing)
		return card

	var stale := stale_override_nodes(graph, variant.overrides)
	if not stale.is_empty():
		var warn := _small(STALE_OVERRIDES % [Contract.ICON_WARNING, ", ".join(stale)], TryllTheme.warn())
		warn.name = "StaleWarning"
		column.add_child(warn)
	column.add_child(_model_row(host, variant, graph))
	var scripts: Array = host.call(&"source_scripts")
	for di in scripts.size():
		var data := LabData.ScriptData.from_asset(scripts[di] as TryllDialogScript)
		var prefix := LabRunValidation.dialogue_prefix(di, data.name, scripts.size())
		for message: String in LabScriptValidation.collect_intent_check_warnings(data, graph):
			var intent_warn := _small("%s %s%s" % [Contract.ICON_WARNING, prefix, message], TryllTheme.warn())
			intent_warn.name = "IntentWarning"
			column.add_child(intent_warn)
	var panel := VariantPanel.new()
	panel.setup(graph, variant, func() -> void:
		host.call(&"persist")
		host.call(&"refresh_run_stat"))
	column.add_child(panel)
	return card


static func _model_row(host: Object, variant: LabData.ExperimentVariant, graph: TryllGraphDescription) -> Control:
	var box := VBoxContainer.new()
	box.name = "ModelRow"
	var field := PanelContainer.new()
	field.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.panel2(), 2.0, TryllTheme.line2(), 1,
			Vector4(7, 2, 7, 2)))
	var row := HBoxContainer.new()
	field.add_child(row)
	var caption := Label.new()
	caption.text = "Model"
	caption.custom_minimum_size = Vector2(TryllTheme.px(FIELD_LABEL_WIDTH), 0)
	TryllTheme.style_label(caption, TryllTheme.dim())
	row.add_child(caption)
	var option := OptionButton.new()
	option.name = "Model"
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option.clip_text = true
	var choices := build_model_choices(manifest_language_models(), variant.model_override)
	for choice: String in choices:
		option.add_item(choice)
	option.select(maxi(0, choices.find(variant.model_override)) if not variant.model_override.is_empty() else 0)
	option.item_selected.connect(func(item: int) -> void:
		var picked := option.get_item_text(item)
		variant.model_override = "" if picked == MODEL_DEFAULT_CHOICE else picked
		host.call(&"persist")
		# Rebuild so the hint line and the pinned-node warning re-evaluate.
		host.call(&"rebuild"))
	row.add_child(option)
	box.add_child(field)

	var hint: Label = null
	if variant.model_override.is_empty():
		var asset_default := graph.default_model_name
		hint = _small(MODEL_FROM_WORKFLOW % asset_default if not asset_default.is_empty() else MODEL_NO_DEFAULT,
				TryllTheme.faint() if not asset_default.is_empty() else TryllTheme.warn())
		hint.name = "ModelHint"
	else:
		var pinned := pinned_model_nodes(graph)
		if not pinned.is_empty():
			hint = _small(MODEL_PINNED % [Contract.ICON_WARNING, ", ".join(pinned)], TryllTheme.warn())
			hint.name = "ModelPinnedWarning"
	if hint != null:
		var indent := MarginContainer.new()
		indent.add_theme_constant_override(&"margin_left", TryllTheme.pxi(FIELD_INDENT))
		indent.add_child(hint)
		box.add_child(indent)
	return box


static func _small(text: String, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TryllTheme.style_label(label, color, 10.0)
	return label
