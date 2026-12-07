# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Object handler of the inspector plugin for [TryllWorkflow], [TryllGraphDescription] and
## [TryllNodeDescription] (design 7.4 object table; spec 04 6.3, 7.10).
##
## Every parse remembers the workflow or graph in the inspector context, so the node and params
## inspectors nested below it can find their graph. A workflow's inspector gets a header row with
## [constant OPEN_GRAPH_TEXT] (opens the Workflow Graph dock on this asset) and
## [constant VALIDATE_TEXT] (runs the workflow validator, logs each issue as
## [code][Tryll] Workflow '<asset>': <message>[/code] or the OK line, and lists the same lines under
## the buttons), and a [constant CHECK_TEXTS_TEXT] button at the bottom (opens the text-check window
## through the [code]text_check[/code] service). A button whose target is not installed is disabled.
## [br][br]
## Contracts: the Workflow Graph is the dock [code]workflow[/code] and receives
## [code]{"workflow": TryllWorkflow}[/code] through [code]on_open_args[/code]; the
## [code]text_check[/code] service has [code]open(workflow: TryllWorkflow)[/code].

const Context := preload("res://addons/tryll/editor/inspector/tryll_inspector_context.gd")
const Validator := preload("res://addons/tryll/editor/graph_logic/tryll_workflow_validator.gd")
const Issue := preload("res://addons/tryll/editor/graph_logic/tryll_validation_issue.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Header button that opens the Workflow Graph.
const OPEN_GRAPH_TEXT := "Open in Workflow Graph"
## Header button that validates the workflow.
const VALIDATE_TEXT := "Validate"
## Footer button that opens the text-check window.
const CHECK_TEXTS_TEXT := "Check texts"
## Dock id of the Workflow Graph.
const WORKFLOW_DOCK_ID := "workflow"
## Service that opens the text-check window.
const TEXT_CHECK_SERVICE := "text_check"


## Context bookkeeping and the workflow header.
func parse_begin(plugin: Object, object: Object) -> void:
	Context.note_edited(object)
	if not object is TryllWorkflow:
		return
	var workflow := object as TryllWorkflow
	var ctx: Object = plugin.get(&"ctx") if plugin != null else null
	var box := VBoxContainer.new()
	box.name = "TryllWorkflowHeader"
	var row := HBoxContainer.new()
	row.name = "TryllWorkflowButtons"
	box.add_child(row)
	var open_button := Button.new()
	open_button.name = "OpenInWorkflowGraph"
	open_button.text = OPEN_GRAPH_TEXT
	open_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	open_button.disabled = not can_open_graph(ctx)
	open_button.pressed.connect(func() -> void: open_graph(ctx, workflow))
	row.add_child(open_button)
	var validate_button := Button.new()
	validate_button.name = "ValidateWorkflow"
	validate_button.text = VALIDATE_TEXT
	validate_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(validate_button)
	var issues := VBoxContainer.new()
	issues.name = "TryllWorkflowIssues"
	issues.visible = false
	box.add_child(issues)
	validate_button.pressed.connect(func() -> void: show_lines(issues, validate_and_report(workflow)))
	plugin.call(&"add_custom_control", box)


## The workflow footer.
func parse_end(plugin: Object, object: Object) -> void:
	if not object is TryllWorkflow:
		return
	var workflow := object as TryllWorkflow
	var ctx: Object = plugin.get(&"ctx") if plugin != null else null
	var button := Button.new()
	button.name = "CheckTexts"
	button.text = CHECK_TEXTS_TEXT
	button.disabled = text_check_service(ctx) == null
	button.pressed.connect(func() -> void: open_text_check(ctx, workflow))
	plugin.call(&"add_custom_control", button)


## Asset name used in validation messages: the file name without extension, else the resource
## name, else the class name.
static func asset_name(workflow: Resource) -> String:
	if workflow == null:
		return ""
	if not workflow.resource_path.is_empty() and not workflow.resource_path.contains("::"):
		return workflow.resource_path.get_file().get_basename()
	if not workflow.resource_name.is_empty():
		return workflow.resource_name
	return "TryllWorkflow"


## Validates [param workflow], logs the result like Unity's "Validate Workflow" and returns the
## lines ([code][{level, text}][/code], see [code]report_lines[/code]).
static func validate_and_report(workflow: TryllWorkflow) -> Array[Dictionary]:
	var issues := Validator.validate_workflow(workflow)
	var asset := asset_name(workflow)
	Validator.report(issues, asset)
	return Validator.report_lines(issues, asset)


## Shows [param lines] in [param box] (one label per line, coloured by level).
static func show_lines(box: Container, lines: Array[Dictionary]) -> void:
	if box == null:
		return
	for child: Node in box.get_children():
		box.remove_child(child)
		child.queue_free()
	for line: Dictionary in lines:
		var label := Label.new()
		label.text = str(line["text"])
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		match int(line["level"]):
			Issue.Level.ERROR:
				TryllTheme.style_label(label, TryllTheme.err())
			Issue.Level.WARNING:
				TryllTheme.style_label(label, TryllTheme.warn())
			_:
				TryllTheme.style_label(label, TryllTheme.ok())
		box.add_child(label)
	box.visible = not lines.is_empty()


## True when the Workflow Graph dock is registered.
static func can_open_graph(ctx: Object) -> bool:
	return ctx != null and is_instance_valid(ctx) and ctx.has_method(&"get_dock") \
			and ctx.call(&"get_dock", WORKFLOW_DOCK_ID) != null


## Opens the Workflow Graph dock on [param workflow]. Returns false when it is not installed.
static func open_graph(ctx: Object, workflow: TryllWorkflow) -> bool:
	if workflow == null or not can_open_graph(ctx):
		return false
	Context.set_workflow(workflow)
	ctx.call(&"open", WORKFLOW_DOCK_ID, {"workflow": workflow})
	return true


## The [code]text_check[/code] service when it can open a workflow, else null.
static func text_check_service(ctx: Object) -> Object:
	if ctx == null or not is_instance_valid(ctx) or not ctx.has_method(&"get_service"):
		return null
	var service: Object = ctx.call(&"get_service", TEXT_CHECK_SERVICE)
	return service if service != null and service.has_method(&"open") else null


## Opens the text-check window for [param workflow]. Returns false when the service is missing.
static func open_text_check(ctx: Object, workflow: TryllWorkflow) -> bool:
	var service := text_check_service(ctx)
	if service == null or workflow == null:
		return false
	service.call(&"open", workflow)
	return true
