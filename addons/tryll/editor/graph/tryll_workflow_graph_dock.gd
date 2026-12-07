# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends VBoxContainer
## Content of the [code]Tryll Workflow[/code] dock: a visual editor over one [TryllWorkflow]
## (Unity [code]TryllWorkflowGraphWindow[/code]; spec 06 4.2, 4.6; design 7.5).
##
## Top to bottom: a toolbar with the [code]Workflow[/code] resource picker (a change loads that
## workflow) and [code]Reload[/code] (repopulate from the asset); the issues box (one panel per
## validation issue, error or warning, message text only; empty without issues); then a split of the
## canvas ([code]tryll_workflow_canvas.gd[/code], min width 200) and the inspector pane (min width 180,
## 320 at first, draggable).
## [br][br]
## The inspector pane has a bold title and a help button ([code]Open documentation[/code], hidden
## without a URL). With a node selected it shows the [code]Name[/code] field (commits on Enter or focus
## loss through the rename rules, one undo step) above an embedded [EditorInspector] on the node's
## params, so every Tryll property editor is reused; that inspector carries the
## [code]tryll_graph_embedded[/code] meta, which hides the [code]Exits[/code] group (the canvas edits
## exits) and starts [code]Advanced[/code] folded. A node without params reads
## [code]<name> (no params)[/code]. With nothing selected, Entry selected or a workflow just loaded
## it shows the workflow fields: [code]Default Model Name[/code], [code]Text Table[/code],
## [code]Variables[/code] and the [code]Check texts[/code] button (the [code]text_check[/code] service).
## No workflow: title [code]No selection[/code].
## [br][br]
## Every edit schedules validation 300 ms later (restarted by each edit); loading validates at once.
## Edits made anywhere else (an inspector, an undo) re-sync the canvas, so edges always follow the
## asset. The loaded workflow is kept for the editor session.

const Canvas := preload("res://addons/tryll/editor/graph/tryll_workflow_canvas.gd")
const Context := preload("res://addons/tryll/editor/inspector/tryll_inspector_context.gd")
const Validator := preload("res://addons/tryll/editor/graph_logic/tryll_workflow_validator.gd")
const Issue := preload("res://addons/tryll/editor/graph_logic/tryll_validation_issue.gd")
const GraphEdits := preload("res://addons/tryll/editor/graph/tryll_graph_edits.gd")
const Split := preload("res://addons/tryll/editor/ui/tryll_inspector_split.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const TryllLink := preload("res://addons/tryll/editor/ui/tryll_link.gd")
const Prefs := preload("res://addons/tryll/editor/core/tryll_editor_prefs.gd")

## Model picker of the inspector feature, reused for the workflow's default model.
const MODEL_PROPERTY_SCRIPT := "res://addons/tryll/editor/inspector/properties/model_property.gd"
## Label of the resource picker.
const WORKFLOW_LABEL := "Workflow"
## Toolbar button that repopulates the canvas.
const RELOAD_TEXT := "Reload"
## Inspector title with nothing loaded.
const NO_SELECTION_TITLE := "No selection"
## Inspector title of the workflow fields.
const WORKFLOW_TITLE := "Workflow"
## Inspector title format of a node without params.
const NO_PARAMS_TITLE := "%s (no params)"
## Tooltip of the inspector's help button.
const HELP_TOOLTIP := "Open documentation"
## Label of the node name field.
const NAME_LABEL := "Name"
## Label of the default model field.
const DEFAULT_MODEL_LABEL := "Default Model Name"
## Label of the text table field.
const TEXT_TABLE_LABEL := "Text Table"
## Button that opens the text-check window.
const CHECK_TEXTS_TEXT := "Check texts"
## Service that opens the text-check window.
const TEXT_CHECK_SERVICE := "text_check"
## Validation delay after an edit (seconds).
const VALIDATION_DELAY_SEC := 0.3
## Canvas minimum width (unscaled px).
const CANVAS_MIN_WIDTH := 200.0
## Inspector minimum width (unscaled px).
const INSPECTOR_MIN_WIDTH := 180.0
## Inspector width at first (unscaled px).
const INSPECTOR_DEFAULT_WIDTH := 320.0
## Editor-session key of the inspector width.
const SESSION_WIDTH_KEY := "Tryll.WorkflowGraph.InspectorWidth"
## Editor-session key of the loaded workflow's path.
const SESSION_ASSET_KEY := "Tryll.WorkflowGraph.Asset"

var ctx: Object = null

var _workflow: TryllWorkflow = null
var _picker: EditorResourcePicker = null
var _reload: Button = null
var _issues: VBoxContainer = null
var _issue_messages: PackedStringArray = PackedStringArray()
var _canvas: Canvas = null
var _split: Control = null
var _pane: PanelContainer = null
var _title: Label = null
var _help: Button = null
var _help_url: String = ""
var _node_pane: VBoxContainer = null
var _name_edit: LineEdit = null
var _name_desc: TryllNodeDescription = null
var _node_inspector: EditorInspector = null
var _workflow_pane: VBoxContainer = null
var _model_editor: Control = null
var _model_row: Control = null
var _text_table_edit: LineEdit = null
var _variables_inspector: EditorInspector = null
var _variables_proxy: VariablesProxy = null
var _variables_snapshot: Array = []
var _check_texts: Button = null
var _selected_desc: TryllNodeDescription = null
var _validation_timer: Timer = null
var _external_sync_queued: bool = false
var _inspect_target: WeakRef = null
var _inspect_queued: bool = false
var _built: bool = false


## Builds the controls. [param p_ctx] is the editor context (null in some tests).
func setup(p_ctx: Object) -> void:
	ctx = p_ctx
	if _built:
		return
	_built = true
	name = "TryllWorkflowGraph"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_build_toolbar()
	_issues = VBoxContainer.new()
	_issues.name = "Issues"
	_issues.visible = false
	add_child(_issues)
	_canvas = Canvas.new()
	_canvas.custom_minimum_size = Vector2(TryllTheme.px(CANVAS_MIN_WIDTH), 0)
	_canvas.node_chosen.connect(select_node)
	_canvas.workflow_chosen.connect(show_workflow_inspector)
	_canvas.asset_edited.connect(_on_asset_edited)
	_canvas.repopulated.connect(_on_repopulated)
	_canvas.titles_changed.connect(_refresh_titles)
	_build_pane()
	var split := Split.new()
	split.name = "Split"
	_split = split.setup(_canvas, _pane, Split.FixedSide.SECOND, CANVAS_MIN_WIDTH, INSPECTOR_MIN_WIDTH,
			INSPECTOR_DEFAULT_WIDTH,
			func() -> float: return float(Prefs.session_get(SESSION_WIDTH_KEY, 0.0)),
			func(width: float) -> void: Prefs.session_set(SESSION_WIDTH_KEY, width),
			func() -> bool: return true)
	add_child(_split)
	_validation_timer = Timer.new()
	_validation_timer.name = "ValidationTimer"
	_validation_timer.one_shot = true
	_validation_timer.wait_time = VALIDATION_DELAY_SEC
	_validation_timer.timeout.connect(run_validation)
	add_child(_validation_timer)
	show_workflow_inspector()
	_restore_session_workflow()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	var manager := _undo_manager()
	if manager != null and not manager.version_changed.is_connected(_on_history_version_changed):
		manager.version_changed.connect(_on_history_version_changed)


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)
	var manager := _undo_manager()
	if manager != null and manager.version_changed.is_connected(_on_history_version_changed):
		manager.version_changed.disconnect(_on_history_version_changed)


## Dock hook: [code]{"workflow": TryllWorkflow}[/code] loads that workflow.
func on_open_args(args: Dictionary) -> void:
	var workflow := args.get("workflow") as TryllWorkflow
	if workflow != null:
		load_workflow(workflow)


## Loads [param workflow] (null clears the canvas) and validates it at once.
func load_workflow(workflow: TryllWorkflow) -> void:
	_workflow = workflow
	if _picker != null and _picker.edited_resource != workflow:
		_picker.edited_resource = workflow
	if workflow != null:
		Context.set_workflow(workflow)
		var path := workflow.resource_path
		if not path.is_empty() and not path.contains("::"):
			Prefs.session_set(SESSION_ASSET_KEY, path)
	if _variables_proxy != null:
		_point_variables_inspector(workflow)
	_canvas.populate(workflow)


## The loaded workflow, or null.
func get_workflow() -> TryllWorkflow:
	return _workflow


## The canvas.
func get_graph_canvas() -> Canvas:
	return _canvas


## Repopulates the canvas from the asset (the [code]Reload[/code] button).
func reload() -> void:
	_canvas.populate(_workflow)


# ── Inspector pane ───────────────────────────────────────────────────────────

## Shows [param desc]'s name and params in the inspector pane; a node that is not in the loaded
## graph shows the workflow fields instead.
func select_node(desc: TryllNodeDescription) -> void:
	var graph := _workflow.graph if _workflow != null else null
	if desc == null or graph == null or not graph.nodes.has(desc):
		show_workflow_inspector()
		return
	_selected_desc = desc
	_workflow_pane.visible = false
	_title.text = desc.node_name
	_set_help(desc.params.get_docs_url() if desc.params != null else "")
	if desc.params == null:
		_title.text = NO_PARAMS_TITLE % desc.node_name
		_node_pane.visible = false
		_release_node_inspector()
		return
	Context.set_workflow(_workflow)
	_name_desc = desc
	_name_edit.text = desc.node_name
	_node_pane.visible = true
	_inspect(desc.params)


## Shows the workflow fields ([code]No selection[/code] without a workflow).
func show_workflow_inspector() -> void:
	_selected_desc = null
	_name_desc = null
	_node_pane.visible = false
	_release_node_inspector()
	if _workflow == null:
		_title.text = NO_SELECTION_TITLE
		_set_help("")
		_workflow_pane.visible = false
		return
	_title.text = WORKFLOW_TITLE
	_set_help(TryllDocs.url(TryllDocs.TRYLL_WORKFLOW))
	_workflow_pane.visible = true
	_refresh_workflow_fields()


## The node shown in the inspector pane, or null.
func get_selected_node() -> TryllNodeDescription:
	return _selected_desc


# ── Validation ───────────────────────────────────────────────────────────────

## Validates after [constant VALIDATION_DELAY_SEC]; every call restarts the wait.
func schedule_validation() -> void:
	if _validation_timer != null and _validation_timer.is_inside_tree():
		_validation_timer.start(VALIDATION_DELAY_SEC)
	else:
		run_validation()


## Validates the loaded workflow against its declared variables now and shows the issues.
func run_validation() -> void:
	if _validation_timer != null and not _validation_timer.is_stopped():
		_validation_timer.stop()
	if _workflow == null or _workflow.graph == null:
		show_issues([])
		return
	show_issues(Validator.validate_workflow(_workflow))


## Shows [param issues] (validation issues) in the issues box: one panel per issue.
func show_issues(issues: Array) -> void:
	for child: Node in _issues.get_children():
		_issues.remove_child(child)
		child.queue_free()
	_issue_messages = PackedStringArray()
	for issue: Variant in issues:
		if issue == null:
			continue
		var is_error := int(issue.level) == Issue.Level.ERROR
		_issue_messages.append(str(issue.message))
		_issues.add_child(_issue_panel(str(issue.message), is_error))
	_issues.visible = not _issue_messages.is_empty()


func _issue_panel(message: String, is_error: bool) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.name = "Issue%d" % _issues.get_child_count()
	panel.set_meta(&"tryll_issue_error", is_error)
	var fill := TryllTheme.err_bg() if is_error else TryllTheme.warn_bg()
	var border := TryllTheme.err_border() if is_error else TryllTheme.warn_border()
	panel.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(fill, TryllTheme.RADIUS_CARD, border, 1, Vector4(6, 4, 6, 4)))
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", TryllTheme.pxi(6.0))
	panel.add_child(row)
	var icon := _editor_icon("StatusError" if is_error else "StatusWarning")
	if icon != null:
		var icon_rect := TextureRect.new()
		icon_rect.texture = icon
		icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		icon_rect.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(icon_rect)
	var label := Label.new()
	label.name = "Message"
	label.text = message
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TryllTheme.style_label(label, TryllTheme.txt())
	row.add_child(label)
	return panel


# ── Building ─────────────────────────────────────────────────────────────────

func _build_toolbar() -> void:
	var toolbar := HBoxContainer.new()
	toolbar.name = "Toolbar"
	add_child(toolbar)
	var label := Label.new()
	label.text = WORKFLOW_LABEL
	toolbar.add_child(label)
	_picker = EditorResourcePicker.new()
	_picker.name = "WorkflowPicker"
	_picker.base_type = "TryllWorkflow"
	_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_picker.resource_changed.connect(func(resource: Resource) -> void: load_workflow(resource as TryllWorkflow))
	toolbar.add_child(_picker)
	_reload = Button.new()
	_reload.name = "Reload"
	_reload.text = RELOAD_TEXT
	_reload.pressed.connect(reload)
	toolbar.add_child(_reload)


func _build_pane() -> void:
	_pane = PanelContainer.new()
	_pane.name = "InspectorPane"
	_pane.custom_minimum_size = Vector2(TryllTheme.px(INSPECTOR_MIN_WIDTH), 0)
	var body := VBoxContainer.new()
	body.name = "Body"
	_pane.add_child(body)

	var header := HBoxContainer.new()
	header.name = "Header"
	body.add_child(header)
	_title = Label.new()
	_title.name = "Title"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	header.add_child(_title)
	_help = Button.new()
	_help.name = "Help"
	_help.flat = true
	_help.tooltip_text = HELP_TOOLTIP
	_help.focus_mode = Control.FOCUS_NONE
	_help.pressed.connect(func() -> void: TryllLink.open_url(_help_url))
	header.add_child(_help)

	_node_pane = VBoxContainer.new()
	_node_pane.name = "NodePane"
	_node_pane.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_node_pane)
	var name_row := HBoxContainer.new()
	name_row.name = "NameRow"
	_node_pane.add_child(name_row)
	var name_label := Label.new()
	name_label.text = NAME_LABEL
	name_row.add_child(name_label)
	_name_edit = LineEdit.new()
	_name_edit.name = "NameField"
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.select_all_on_focus = true
	_name_edit.text_submitted.connect(_on_name_submitted)
	_name_edit.focus_exited.connect(_on_name_focus_exited)
	name_row.add_child(_name_edit)
	_node_inspector = _new_embedded_inspector()
	_node_inspector.name = "NodeInspector"
	_node_inspector.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_node_inspector.property_edited.connect(_on_inspector_property_edited)
	_node_pane.add_child(_node_inspector)

	_workflow_pane = VBoxContainer.new()
	_workflow_pane.name = "WorkflowPane"
	_workflow_pane.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_workflow_pane)
	_build_model_row()
	var table_row := HBoxContainer.new()
	table_row.name = "TextTableRow"
	_workflow_pane.add_child(table_row)
	var table_label := Label.new()
	table_label.text = TEXT_TABLE_LABEL
	table_row.add_child(table_label)
	_text_table_edit = LineEdit.new()
	_text_table_edit.name = "TextTableField"
	_text_table_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text_table_edit.text_submitted.connect(func(_text: String) -> void: _commit_text_table())
	_text_table_edit.focus_exited.connect(_commit_text_table)
	table_row.add_child(_text_table_edit)
	_variables_proxy = VariablesProxy.new()
	_variables_inspector = EditorInspector.new()
	_variables_inspector.name = "VariablesInspector"
	_variables_inspector.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_variables_inspector.property_edited.connect(_on_inspector_property_edited)
	_workflow_pane.add_child(_variables_inspector)
	_check_texts = Button.new()
	_check_texts.name = "CheckTexts"
	_check_texts.text = CHECK_TEXTS_TEXT
	_check_texts.pressed.connect(open_text_check)
	_workflow_pane.add_child(_check_texts)
	_restyle()


func _build_model_row() -> void:
	if ResourceLoader.exists(MODEL_PROPERTY_SCRIPT):
		var script := load(MODEL_PROPERTY_SCRIPT) as Script
		if script != null and script.can_instantiate():
			var editor := script.new() as EditorProperty
			if editor != null:
				editor.name = "DefaultModelField"
				editor.call(&"setup", {"property": "default_model_name", "tags": {"model": "language"}, "arg": "language", "ctx": ctx})
				editor.label = DEFAULT_MODEL_LABEL
				editor.property_changed.connect(_on_model_property_changed)
				_model_editor = editor
				_model_row = editor
				_workflow_pane.add_child(editor)
				return
	var row := HBoxContainer.new()
	row.name = "DefaultModelRow"
	var label := Label.new()
	label.text = DEFAULT_MODEL_LABEL
	row.add_child(label)
	var edit := LineEdit.new()
	edit.name = "DefaultModelField"
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text_submitted.connect(func(text: String) -> void: _commit_default_model(text))
	edit.focus_exited.connect(func() -> void: _commit_default_model(edit.text))
	row.add_child(edit)
	_model_editor = edit
	_model_row = row
	_workflow_pane.add_child(row)


## An [EditorInspector] with the editor's default configuration (section folding on) where the API
## offers it (4.7+), flagged as the graph's embedded inspector.
static func _new_embedded_inspector() -> EditorInspector:
	var inspector: EditorInspector = null
	if ClassDB.class_has_method(&"EditorInspector", &"create_default_inspector"):
		inspector = ClassDB.class_call_static(&"EditorInspector", &"create_default_inspector") as EditorInspector
	if inspector == null:
		inspector = EditorInspector.new()
	inspector.set_meta(Context.EMBEDDED_META, true)
	return inspector


func _restyle() -> void:
	if _title != null:
		TryllTheme.style_label(_title, TryllTheme.txt(), 0.0, true)
	if _pane != null:
		var box := TryllTheme.flat_box(Color(0, 0, 0, 0), 0.0, Color(0, 0, 0, 0), 0, Vector4(6, 6, 6, 0))
		box.border_color = TryllTheme.hairline()
		box.border_width_left = TryllTheme.pxi(1.0)
		_pane.add_theme_stylebox_override(&"panel", box)
	if _help != null:
		_help.icon = _editor_icon("Help")
	if _issues != null and not _issue_messages.is_empty():
		run_validation()


# ── Workflow fields ──────────────────────────────────────────────────────────

func _refresh_workflow_fields() -> void:
	if _workflow == null:
		return
	var graph := _workflow.graph
	_model_row.visible = graph != null
	if graph != null:
		if _model_editor is EditorProperty:
			var editor := _model_editor as EditorProperty
			editor.set_object_and_property(graph, &"default_model_name")
			editor.update_property()
		elif _model_editor is LineEdit and not (_model_editor as LineEdit).has_focus():
			(_model_editor as LineEdit).text = graph.default_model_name
	if not _text_table_edit.has_focus():
		_text_table_edit.text = _workflow.text_table
	if _variables_proxy.workflow != _workflow or _variables_inspector.get_edited_object() != _variables_proxy:
		_point_variables_inspector(_workflow)
	elif _variables_changed():
		# Only a different set of declarations rebuilds the inspector: edits inside a declaration and
		# unrelated edits elsewhere leave it (and the field being typed in) alone.
		_variables_snapshot = _workflow.variables.duplicate()
		_variables_proxy.notify_property_list_changed()
	_check_texts.disabled = _text_check_service() == null


## Points the variables inspector at [param workflow]'s declarations. A proxy is never re-pointed: a
## different workflow gets a new proxy, so the inspector's undo entries recorded against an older proxy
## still write to the workflow that was actually edited.
func _point_variables_inspector(workflow: TryllWorkflow) -> void:
	if _variables_proxy.workflow != workflow:
		_variables_proxy = VariablesProxy.new(workflow)
	_variables_snapshot = workflow.variables.duplicate() if workflow != null else []
	if _variables_inspector.get_edited_object() != _variables_proxy:
		_variables_inspector.edit(_variables_proxy)
	else:
		_variables_proxy.notify_property_list_changed()


## True when the workflow's declaration list differs from the one the inspector was built for (an
## element added, removed or replaced; compared by identity).
func _variables_changed() -> bool:
	var current: Array = _workflow.variables if _workflow != null else []
	if current.size() != _variables_snapshot.size():
		return true
	for i in current.size():
		if not is_same(current[i], _variables_snapshot[i]):
			return true
	return false


func _on_model_property_changed(_property: StringName, value: Variant, _field: StringName, changing: bool) -> void:
	if changing:
		return
	_commit_default_model(str(value) if value != null else "")


func _commit_default_model(value: String) -> void:
	if _workflow == null or _workflow.graph == null:
		return
	_canvas.edits.set_value(_workflow.graph, "default_model_name", value, GraphEdits.UNDO_SET_DEFAULT_MODEL)
	if _model_editor is EditorProperty:
		(_model_editor as EditorProperty).update_property()


func _commit_text_table() -> void:
	if _workflow == null or _text_table_edit.text == _workflow.text_table:
		return
	_canvas.edits.set_value(_workflow, "text_table", _text_table_edit.text, GraphEdits.UNDO_SET_TEXT_TABLE)


## Opens the text-check window for the loaded workflow ([code]text_check[/code] service). False
## when there is no workflow or no service.
func open_text_check() -> bool:
	var service := _text_check_service()
	if service == null or _workflow == null:
		return false
	service.call(&"open", _workflow)
	return true


func _text_check_service() -> Object:
	if ctx == null or not is_instance_valid(ctx) or not ctx.has_method(&"get_service"):
		return null
	var service: Object = ctx.call(&"get_service", TEXT_CHECK_SERVICE)
	return service if service != null and service.has_method(&"open") else null


# ── Name field ───────────────────────────────────────────────────────────────

func _on_name_submitted(text: String) -> void:
	_commit_name(text)


func _on_name_focus_exited() -> void:
	_commit_name(_name_edit.text)


## Commits [param text] as the selected node's new name (rename rules, one undo step). Returns the
## rule result [code]{status, name, message}[/code].
func _commit_name(text: String) -> Dictionary:
	var desc := _name_desc
	if desc == null or text == desc.node_name:
		return {"status": "unchanged", "name": desc.node_name if desc != null else "", "message": ""}
	var result := _canvas.edits.rename_node(desc, text, false)
	if _name_desc == desc:
		_name_edit.text = desc.node_name
	return result


# ── Change tracking ──────────────────────────────────────────────────────────

func _on_repopulated() -> void:
	show_workflow_inspector()
	run_validation()


func _on_asset_edited() -> void:
	_refresh_titles()
	if _selected_desc != null and _canvas.view_of(_selected_desc) == null:
		show_workflow_inspector()
	elif _selected_desc == null and _workflow_pane.visible:
		_refresh_workflow_fields()
	schedule_validation()


func _refresh_titles() -> void:
	if _selected_desc == null:
		return
	_title.text = _selected_desc.node_name if _selected_desc.params != null else NO_PARAMS_TITLE % _selected_desc.node_name
	if _name_desc == _selected_desc and not _name_edit.has_focus():
		_name_edit.text = _selected_desc.node_name


func _on_inspector_property_edited(_property: String) -> void:
	if _workflow == null:
		return
	_canvas.sync_from_asset()
	_refresh_titles()
	schedule_validation()


func _on_history_version_changed() -> void:
	if _workflow == null or _external_sync_queued:
		return
	_external_sync_queued = true
	_sync_external.call_deferred()


## Picks up a change made outside this dock (an inspector, an undo of another tool): canvas re-sync,
## titles, workflow fields, validation.
func _sync_external() -> void:
	_external_sync_queued = false
	if _workflow == null or not is_inside_tree():
		return
	if _canvas.get_workflow() != _workflow:
		return
	_canvas.sync_from_asset()
	_on_asset_edited()


# ── Helpers ──────────────────────────────────────────────────────────────────

func _set_help(url: String) -> void:
	_help_url = url
	_help.visible = not url.is_empty()


func _release_node_inspector() -> void:
	_inspect(null)


## Points the embedded inspector at [param object] one step later. Deferred on purpose: the Tryll
## inspector plugin queues per-section work while it builds an inspector, and switching the edited
## object in the same frame would free that work's controls before it runs.
func _inspect(object: Object) -> void:
	_inspect_target = weakref(object) if object != null else null
	if _inspect_queued:
		return
	_inspect_queued = true
	_apply_inspect.call_deferred()


func _apply_inspect() -> void:
	_inspect_queued = false
	if _node_inspector == null or not is_instance_valid(_node_inspector):
		return
	var target: Object = _inspect_target.get_ref() if _inspect_target != null else null
	if _node_inspector.get_edited_object() != target:
		_node_inspector.edit(target)


func _restore_session_workflow() -> void:
	if _workflow != null:
		return
	var path := str(Prefs.session_get(SESSION_ASSET_KEY, ""))
	if path.is_empty() or not ResourceLoader.exists(path):
		return
	var workflow := load(path) as TryllWorkflow
	if workflow != null:
		load_workflow(workflow)


func _undo_manager() -> EditorUndoRedoManager:
	if not Engine.is_editor_hint():
		return null
	return EditorInterface.get_editor_undo_redo()


static func _editor_icon(icon_name: String) -> Texture2D:
	if not Engine.is_editor_hint():
		return null
	var editor_theme := EditorInterface.get_editor_theme()
	if editor_theme != null and editor_theme.has_icon(icon_name, "EditorIcons"):
		return editor_theme.get_icon(icon_name, "EditorIcons")
	return null


# ── Test hooks ───────────────────────────────────────────────────────────────

## Messages of the issues shown, in order.
func debug_issue_messages() -> PackedStringArray:
	return _issue_messages


## The inspector pane's title.
func debug_inspector_title() -> String:
	return _title.text


## The help button's URL ([code]""[/code] when it is hidden).
func debug_help_url() -> String:
	return _help_url if _help.visible else ""


## True while the workflow fields are shown.
func debug_workflow_pane_visible() -> bool:
	return _workflow_pane.visible


## The embedded params inspector.
func debug_node_inspector() -> EditorInspector:
	return _node_inspector


## The inspector that edits the workflow's variables.
func debug_variables_inspector() -> EditorInspector:
	return _variables_inspector


## The object the variables inspector edits (one per loaded workflow).
func debug_variables_proxy() -> RefCounted:
	return _variables_proxy


## Types [param text] into the Name field and presses Enter. Returns the rename rule result.
func debug_commit_name(text: String) -> Dictionary:
	_name_edit.text = text
	return _commit_name(text)


## Types [param text] into the Text Table field and presses Enter.
func debug_commit_text_table(text: String) -> void:
	_text_table_edit.text = text
	_commit_text_table()


## The Name field's text.
func debug_name_text() -> String:
	return _name_edit.text


## True while a validation run is scheduled.
func debug_validation_pending() -> bool:
	return _validation_timer != null and not _validation_timer.is_stopped()


## Exposes a [TryllWorkflow]'s [member TryllWorkflow.variables] alone to an [EditorInspector], so the
## workflow pane edits the declarations with Godot's array editor and nothing else of the workflow.
class VariablesProxy extends RefCounted:
	## The workflow whose variables are edited (fixed for the proxy's lifetime).
	var workflow: TryllWorkflow = null

	func _init(p_workflow: TryllWorkflow = null) -> void:
		workflow = p_workflow

	func _get_property_list() -> Array[Dictionary]:
		return [{
			"name": "variables",
			"type": TYPE_ARRAY,
			"hint": PROPERTY_HINT_TYPE_STRING,
			"hint_string": "%d/%d:TryllVariableDecl" % [TYPE_OBJECT, PROPERTY_HINT_RESOURCE_TYPE],
			"usage": PROPERTY_USAGE_EDITOR,
		}]

	## Asks the editor inspector not to show this helper's own Script slot.
	func _hide_script_from_inspector() -> bool:
		return true

	func _get(property: StringName) -> Variant:
		if property == &"variables":
			return workflow.variables if workflow != null else []
		return null

	func _set(property: StringName, value: Variant) -> bool:
		if property != &"variables":
			return false
		if workflow == null:
			return true
		var typed: Array[TryllVariableDecl] = []
		if value is Array:
			for item: Variant in value:
				typed.append(item as TryllVariableDecl)
		workflow.variables = typed
		workflow.emit_changed()
		return true
