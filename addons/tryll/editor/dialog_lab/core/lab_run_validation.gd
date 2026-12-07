# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The checks a Dialog Lab run must pass before it starts (spec 06 3.4, run validation), shared by
## the dock and the headless batch so both refuse the same runs with the same messages.
##
## [method resolve_dialogues] turns the dropped source (a [TryllDialogScript] or a [TryllDialogSuite])
## into the scripts it runs. [method try_validate_scripts] validates every dialogue (naming it when there
## are several); [method try_validate_variant] checks one variant against the agent it runs ([RunAgent]):
## a graph, overrides that still apply, a resolvable model, and no seeded history on a stateless agent.
## Every function returns the error text, or [code]""[/code] when the run may start.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const LabNodeFields := preload("res://addons/tryll/editor/dialog_lab/core/lab_node_fields.gd")
const LabScriptValidation := preload("res://addons/tryll/editor/dialog_lab/core/lab_script_validation.gd")


## What a variant runs on, as the pre-run checks see it.
class RunAgent:
	extends RefCounted
	## Agent name (node name, or the headless agent name).
	var name: String = ""
	## The workflow graph, or [code]null[/code].
	var graph: TryllGraphDescription = null
	## The agent's Maintain Dialogue History flag.
	var maintain_dialogue_history: bool = true

	## A run agent from a name, a workflow (may be null) and the history flag.
	static func make(agent_name: String, workflow: TryllWorkflow, maintain: bool) -> RunAgent:
		var agent := RunAgent.new()
		agent.name = agent_name
		agent.graph = workflow.graph if workflow != null else null
		agent.maintain_dialogue_history = maintain
		return agent

	## A run agent from the agent dictionary of [code]RunSnapshot.capture[/code]
	## ([code]{name, workflow, maintain_dialogue_history}[/code]); [code]null[/code] for an empty dictionary or null.
	static func from_spec(spec: Variant) -> RunAgent:
		if not (spec is Dictionary) or (spec as Dictionary).is_empty():
			return null
		var dict: Dictionary = spec
		return make(str(dict.get("name", "")), dict.get("workflow") as TryllWorkflow,
				bool(dict.get("maintain_dialogue_history", true)))


## The scripts [param source] runs: [code]{ok: bool, scripts: Array[TryllDialogScript], error: String}[/code].
## A suite's empty slots are skipped; a suite with no scripts, a null source or any other type is an
## error.
static func resolve_dialogues(source: Variant) -> Dictionary:
	var scripts: Array[TryllDialogScript] = []
	if source == null:
		return {"ok": false, "scripts": scripts, "error": "Assign a Dialog Script or Dialog Suite."}
	if source is TryllDialogScript:
		scripts.append(source)
		return {"ok": true, "scripts": scripts, "error": ""}
	if source is TryllDialogSuite:
		var suite := source as TryllDialogSuite
		scripts = suite.valid_dialogues()
		if scripts.is_empty():
			return {"ok": false, "scripts": scripts,
					"error": "Dialog Suite '%s' has no dialog scripts." % LabData.asset_name(suite)}
		return {"ok": true, "scripts": scripts, "error": ""}
	return {"ok": false, "scripts": scripts,
			"error": "'%s' is a %s; drop a Dialog Script or Dialog Suite." % [object_name(source), type_name_of(source)]}


## Validation messages name the dialogue only when there are several: [code]Dialogue 2 'Name': [/code].
static func dialogue_prefix(index: int, name: String, count: int) -> String:
	return "" if count <= 1 else "Dialogue %d '%s': " % [index + 1, name]


## Validates every dialogue ([code]lab_data.gd[/code] [code]ScriptData[/code]s) on its own. Returns the first error.
static func try_validate_scripts(scripts: Array) -> String:
	for i in scripts.size():
		var script: LabData.ScriptData = scripts[i]
		var error := LabScriptValidation.try_validate(script)
		if not error.is_empty():
			var name := script.name if script != null else ""
			return dialogue_prefix(i, name, scripts.size()) + error
	return ""


## Validates [param variant] (an [code]ExperimentVariant[/code]) against [param agent] (null = no agent) and
## the dialogues [param scripts]. Returns the first error.
static func try_validate_variant(variant: LabData.ExperimentVariant, agent: RunAgent, scripts: Array) -> String:
	if agent == null:
		return "Variant '%s' has no agent: set one on the variant, or assign a default Agent Component." % variant.label
	var graph := agent.graph
	if graph == null or graph.nodes.is_empty():
		return "Variant '%s': agent '%s' has no workflow graph." % [variant.label, agent.name]
	var problems := LabNodeFields.collect_override_problems(graph, variant.overrides)
	if not problems.is_empty():
		return "Variant '%s': %s" % [variant.label, "; ".join(problems)]
	if variant.model_override.is_empty() and graph.default_model_name.is_empty():
		for node: TryllNodeDescription in graph.nodes:
			if node != null and node.params != null and node_needs_model(node.params):
				return ("Variant '%s': no model. The workflow sets no DefaultModelName and at least one node does not pin "
						+ "its own — pick a Model for this variant.") % variant.label
	for i in scripts.size():
		var script: LabData.ScriptData = scripts[i]
		var error := LabScriptValidation.try_validate_for_agent(script, agent.maintain_dialogue_history, agent.name)
		if not error.is_empty():
			var name := script.name if script != null else ""
			return dialogue_prefix(i, name, scripts.size()) + "Variant '%s': %s" % [variant.label, error]
	return ""


## True when [param params] has a [code]model_name[/code] text field and leaves it empty (it then needs the
## agent default model).
static func node_needs_model(params: TryllParamsTable) -> bool:
	if params == null:
		return false
	var row: Variant = params.get_field_meta().get("model_name")
	if not (row is Dictionary) or str((row as Dictionary).get("kind", "")) != "string":
		return false
	return str(params.get("model_name")).is_empty()


## The name the Lab shows for a dropped object: an asset name, a node name, or [code]""[/code].
static func object_name(value: Variant) -> String:
	if value is Resource:
		return LabData.asset_name(value)
	if value is Node:
		return String((value as Node).name)
	return ""


## The type name the Lab shows for a dropped object: its script class name when it has one, else its
## engine class.
static func type_name_of(value: Variant) -> String:
	if value is Object and value != null:
		var script: Variant = (value as Object).get_script()
		if script is Script:
			var global_name := String((script as Script).get_global_name())
			if not global_name.is_empty():
				return global_name
		return (value as Object).get_class()
	return type_string(typeof(value))
