# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends GraphEdit
## The Workflow Graph canvas: marshals a [TryllWorkflow]'s graph to [GraphNode]s, ports and edges and
## turns canvas gestures into undoable edits (Unity [code]TryllWorkflowGraphView[/code]; spec 06 4.3,
## 4.4, 4.6).
##
## [method populate] rebuilds everything from the asset: the synthetic Entry node, one view per
## visible node ([code]tryll_graph_layout.gd visible_nodes[/code]), the auto-layout, then the edges
## ([code]Entry.start[/code] to the start node, each non-empty exit to its target; a target without a
## view draws no edge). Views are named by a stable internal id per node description, so a rename or
## a re-sync keeps them.
## [br][br]
## Gestures and their edits ([code]tryll_graph_edits.gd[/code], one undo step each): an edge from
## Entry sets the start node, an edge from an exit port wires it (the port's old edge goes, single
## capacity), deleting an edge clears the start node or unwires the exit, deleting nodes (never Entry)
## deletes them (all selected nodes in one step), the right-click menu [code]Add Node/<type>[/code] adds one at the cursor and selects
## it, a double click on a title opens the rename popup. Self-loops and edges into Entry are refused.
## Dropping a new edge on empty space opens the same menu and wires the new node.
## [br][br]
## Moving an existing edge (picking it up by its input end, [member GraphEdit.right_disconnects]) is one
## gesture and one undo step: the pick-up only hides the edge, and the edit is decided on release. A
## drop on another node rewires the exit ([code]Wire '<exit>'[/code] / [code]Set Start Node[/code]), a
## drop back on the same node changes nothing, and a drop anywhere else unwires it
## ([code]Unwire '<exit>'[/code] / [code]Clear Start Node[/code]).
## [br][br]
## After an edit is committed the canvas updates in place ([method sync_from_asset]) and keeps the
## user's layout; on undo and redo it repopulates (the layout is recomputed). Any other change to the
## asset (an exit edited in an inspector) is picked up by [method sync_from_asset] too, so edges always
## follow the asset.
## [br][br]
## Test hooks: [code]debug_*[/code] methods drive the same handlers a user gesture reaches.

const Layout := preload("res://addons/tryll/editor/graph/tryll_graph_layout.gd")
const GraphEdits := preload("res://addons/tryll/editor/graph/tryll_graph_edits.gd")
const NodeView := preload("res://addons/tryll/editor/graph/tryll_workflow_node_view.gd")
const Registry := preload("res://addons/tryll/editor/graph_logic/tryll_node_type_registry.gd")
const Queries := preload("res://addons/tryll/editor/graph_logic/tryll_graph_queries.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const TryllLink := preload("res://addons/tryll/editor/ui/tryll_link.gd")

## Internal id of the Entry view.
const ENTRY_ID := &"TryllEntry"
## Name of the right-click submenu.
const ADD_NODE_MENU := "Add Node"
## Node context-menu entry.
const OPEN_DOCS_TEXT := "Open Documentation"
## Tooltip of the toolbar button that re-runs the auto-layout.
const LAYOUT_TOOLTIP := "Arrange the nodes by depth from the start node (auto-layout)."
## Rename popup size (unscaled pixels; Unity 220 x 42).
const RENAME_POPUP_SIZE := Vector2(220, 42)

## The user selected the workflow node [param desc].
signal node_chosen(desc: TryllNodeDescription)
## Entry was selected, nothing is selected any more, or the canvas was rebuilt.
signal workflow_chosen()
## An edit changed the asset (schedule validation).
signal asset_edited()
## The canvas was rebuilt from the asset (run validation now).
signal repopulated()
## Node titles may have changed (a rename).
signal titles_changed()

## The edits object of the loaded workflow.
var edits: GraphEdits = GraphEdits.new()

var _workflow: TryllWorkflow = null
var _graph: TryllGraphDescription = null
var _views: Dictionary = {}            # StringName id -> view
var _order: Array[StringName] = []     # ids of the node views in graph order (Entry excluded)
var _ids_by_desc: Dictionary = {}      # TryllNodeDescription instance id -> StringName
var _next_id: int = 1
var _pending_positions: Dictionary = {}  # description instance id -> position_offset for a new view
var _add_menu: PopupMenu = null
var _menu: PopupMenu = null
var _menu_types: PackedStringArray = PackedStringArray()
var _menu_position: Vector2 = Vector2.ZERO
var _pending_wire: Dictionary = {}
var _node_menu: PopupMenu = null
var _node_menu_url: String = ""
var _rename_popup: PopupPanel = null
var _rename_edit: LineEdit = null
var _rename_desc: TryllNodeDescription = null
var _selection_check_queued: bool = false
var _layout_button: Button = null
var _pending_detach: Dictionary = {}   # {from_node, from_port} of an edge picked up and not dropped yet
var _drag_override: bool = false       # test hook: treat disconnects as edge pick-ups


func _init() -> void:
	name = "WorkflowCanvas"
	right_disconnects = true
	minimap_enabled = true
	show_arrange_button = false
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	edits.set_listener(self)
	connection_request.connect(_on_connection_request)
	disconnection_request.connect(_on_disconnection_request)
	delete_nodes_request.connect(_on_delete_nodes_request)
	node_selected.connect(_on_node_selected)
	node_deselected.connect(_on_node_deselected)
	popup_request.connect(_on_popup_request)
	connection_to_empty.connect(_on_connection_to_empty)


func _ready() -> void:
	if _layout_button == null:
		_layout_button = Button.new()
		_layout_button.name = "AutoLayout"
		_layout_button.flat = true
		_layout_button.tooltip_text = LAYOUT_TOOLTIP
		_layout_button.focus_mode = Control.FOCUS_NONE
		_layout_button.icon = get_theme_icon(&"layout", &"GraphEdit")
		_layout_button.pressed.connect(apply_layout)
		get_menu_hbox().add_child(_layout_button)


## Self-loops and edges into Entry are never offered.
func _is_node_hover_valid(from_node: StringName, _from_port: int, to_node: StringName, _to_port: int) -> bool:
	return from_node != to_node and to_node != ENTRY_ID


# ── Loading ──────────────────────────────────────────────────────────────────

## The workflow shown, or null.
func get_workflow() -> TryllWorkflow:
	return _workflow


## Rebuilds the canvas from [param workflow] (spec 06 4.3 populate) and lays it out.
func populate(workflow: TryllWorkflow) -> void:
	if workflow != _workflow:
		edits = GraphEdits.new(workflow)
		edits.set_listener(self)
	_workflow = workflow
	_graph = workflow.graph if workflow != null else null
	_pending_detach = {}
	_clear()
	if _graph != null:
		var entry := NodeView.new()
		entry.name = ENTRY_ID
		entry.setup_entry()
		_views[ENTRY_ID] = entry
		add_child(entry)
		_sync_views(false)
		apply_layout()
		_sync_edges()
	_pending_positions.clear()
	repopulated.emit()


## Brings the canvas in line with the asset without a rebuild: removes views of nodes that are gone,
## adds views for new nodes (at a pending position, else at their layout position), rebuilds a view
## whose params object changed (same place), refreshes titles and re-syncs every edge. A different
## graph object, or none, repopulates.
func sync_from_asset() -> void:
	var current_graph: TryllGraphDescription = _workflow.graph if _workflow != null else null
	if current_graph != _graph or _graph == null:
		populate(_workflow)
		return
	_sync_views(true)
	_sync_edges()
	_pending_positions.clear()
	titles_changed.emit()


## Re-runs the auto-layout of spec 06 4.4 (Entry at the origin, depth columns of 260, rows of 140).
func apply_layout() -> void:
	var ui_scale := _scale()
	if _views.has(ENTRY_ID):
		(_views[ENTRY_ID] as GraphNode).position_offset = Layout.ENTRY_POSITION * ui_scale
	var positions := Layout.positions(_graph)
	for id: StringName in _order:
		var view: GraphNode = _views[id]
		var node_name: String = view.call(&"node_name")
		if positions.has(node_name):
			view.position_offset = (positions[node_name] as Vector2) * ui_scale


## Listener of [code]tryll_graph_edits.gd[/code]: after a commit the canvas updates in place; after an
## undo or redo it repopulates.
func on_graph_edit_applied(workflow: TryllWorkflow, _label: String, committing: bool) -> void:
	if workflow != _workflow:
		return
	if committing:
		sync_from_asset()
	else:
		populate(_workflow)
	asset_edited.emit()


## The view of [param desc], or null.
func view_of(desc: TryllNodeDescription) -> GraphNode:
	if desc == null:
		return null
	var id: Variant = _ids_by_desc.get(desc.get_instance_id())
	return _views.get(id) if id != null else null


## Selects the view of [param desc] (only it) and reports it.
func select_desc(desc: TryllNodeDescription) -> void:
	var view := view_of(desc)
	if view == null:
		return
	for id: StringName in _views:
		var other: GraphNode = _views[id]
		if other != view and other.selected:
			other.selected = false
	set_selected(view)
	node_chosen.emit(desc)


# ── Views ────────────────────────────────────────────────────────────────────

func _clear() -> void:
	clear_connections()
	for id: StringName in _views.keys():
		_free_view(id)
	_views.clear()
	_order.clear()


func _free_view(id: StringName) -> void:
	var view: GraphNode = _views.get(id)
	_views.erase(id)
	if view == null or not is_instance_valid(view):
		return
	for connection: Dictionary in get_connection_list():
		if connection["from_node"] == id or connection["to_node"] == id:
			disconnect_node(connection["from_node"], connection["from_port"], connection["to_node"], connection["to_port"])
	if view.get_parent() == self:
		remove_child(view)
	view.queue_free()


func _id_for(desc: TryllNodeDescription) -> StringName:
	var key := desc.get_instance_id()
	if not _ids_by_desc.has(key):
		_ids_by_desc[key] = StringName("TryllNode%d" % _next_id)
		_next_id += 1
	return _ids_by_desc[key]


func _sync_views(place_new: bool) -> void:
	var wanted := Layout.visible_nodes(_graph)
	var wanted_ids: Dictionary = {}
	for desc: TryllNodeDescription in wanted:
		wanted_ids[_id_for(desc)] = desc
	var kept_positions: Dictionary = {}
	for id: StringName in _order.duplicate():
		var view: GraphNode = _views.get(id)
		if view == null:
			continue
		var desc: TryllNodeDescription = view.get(&"desc")
		var params_id := desc.params.get_instance_id() if desc != null and desc.params != null else 0
		if not wanted_ids.has(id) or int(view.call(&"params_id")) != params_id:
			kept_positions[id] = view.position_offset
			_free_view(id)
	var layout_positions: Dictionary = {}
	var order: Array[StringName] = []
	for desc: TryllNodeDescription in wanted:
		var id := _id_for(desc)
		order.append(id)
		if _views.has(id):
			(_views[id] as GraphNode).call(&"refresh")
			continue
		var view := NodeView.new()
		view.name = id
		view.setup_node(desc)
		view.rename_requested.connect(_on_rename_requested)
		view.context_requested.connect(_on_node_context_requested)
		_views[id] = view
		add_child(view)
		var key := desc.get_instance_id()
		if _pending_positions.has(key):
			view.position_offset = _pending_positions[key]
		elif kept_positions.has(id) and wanted_ids.has(id):
			view.position_offset = kept_positions[id]
		elif place_new:
			if layout_positions.is_empty():
				layout_positions = Layout.positions(_graph)
			if layout_positions.has(desc.node_name):
				view.position_offset = (layout_positions[desc.node_name] as Vector2) * _scale()
	_order = order


func _sync_edges() -> void:
	var wanted: Dictionary = {}
	for connection: Array in _wanted_connections():
		wanted["%s|%d|%s|%d" % connection] = connection
	for connection: Dictionary in get_connection_list():
		var key := "%s|%d|%s|%d" % [connection["from_node"], connection["from_port"], connection["to_node"], connection["to_port"]]
		if not wanted.has(key):
			disconnect_node(connection["from_node"], connection["from_port"], connection["to_node"], connection["to_port"])
	for key: String in wanted:
		var connection: Array = wanted[key]
		if not is_node_connected(connection[0], connection[1], connection[2], connection[3]):
			connect_node(connection[0], connection[1], connection[2], connection[3])


## [[from_id, from_port, to_id, to_port], ...] the asset asks for.
func _wanted_connections() -> Array:
	var result: Array = []
	if _graph == null:
		return result
	var id_by_name: Dictionary = {}
	for id: StringName in _order:
		id_by_name[(_views[id] as GraphNode).call(&"node_name")] = id
	if _views.has(ENTRY_ID) and id_by_name.has(_graph.start_node) and not _is_detached(ENTRY_ID, 0):
		result.append([ENTRY_ID, 0, id_by_name[_graph.start_node], 0])
	for id: StringName in _order:
		var view: GraphNode = _views[id]
		var desc: TryllNodeDescription = view.get(&"desc")
		if desc == null or desc.params == null:
			continue
		for port in int(view.call(&"exit_count")):
			if _is_detached(id, port):
				continue
			var exit_field: Dictionary = view.call(&"exit_at_port", port)
			var target := Registry.read_exit(desc.params, exit_field["field"])
			if target.is_empty() or not id_by_name.has(target):
				continue
			result.append([id, port, id_by_name[target], 0])
	return result


func _scale() -> float:
	return TryllTheme.editor_scale()


# ── Gestures ─────────────────────────────────────────────────────────────────

func _on_connection_request(from_node: StringName, from_port: int, to_node: StringName, to_port: int) -> void:
	if from_node == to_node or to_node == ENTRY_ID or to_port != 0:
		return
	var source: GraphNode = _views.get(from_node)
	var target: GraphNode = _views.get(to_node)
	if source == null or target == null:
		return
	var target_desc: TryllNodeDescription = target.get(&"desc")
	if target_desc == null:
		return
	# The drop of a picked-up edge: the asset still holds the old target, so the edit below is the
	# whole move (nothing when the edge went back where it was).
	if _is_detached(from_node, from_port):
		_pending_detach = {}
	if bool(source.get(&"is_entry")):
		edits.set_start_node(target_desc.node_name)
	else:
		var exit_field: Dictionary = source.call(&"exit_at_port", from_port)
		if exit_field.is_empty():
			return
		edits.wire(source.get(&"desc"), exit_field["field"], exit_field["exit_name"], target_desc.node_name)
	_sync_edges()


func _on_disconnection_request(from_node: StringName, from_port: int, to_node: StringName, to_port: int) -> void:
	var source: GraphNode = _views.get(from_node)
	if source == null:
		return
	if _is_drag_gesture():
		# The edge is being picked up to move it: hide it now, decide the edit on release.
		if not _pending_detach.is_empty():
			_resolve_pending_detach()
		_pending_detach = {"from_node": from_node, "from_port": from_port}
		if is_node_connected(from_node, from_port, to_node, to_port):
			disconnect_node(from_node, from_port, to_node, to_port)
		return
	_detach(from_node, from_port)


## Unwires the exit at [param from_port] of [param from_node] (or clears the start node for Entry).
func _detach(from_node: StringName, from_port: int) -> void:
	var source: GraphNode = _views.get(from_node)
	if source == null:
		return
	if bool(source.get(&"is_entry")):
		edits.clear_start_node()
	else:
		var exit_field: Dictionary = source.call(&"exit_at_port", from_port)
		if exit_field.is_empty():
			return
		edits.unwire(source.get(&"desc"), exit_field["field"], exit_field["exit_name"])
	_sync_edges()


func _on_delete_nodes_request(nodes: Array[StringName]) -> void:
	var targets: Array[TryllNodeDescription] = []
	for id: StringName in nodes:
		var view: GraphNode = _views.get(id)
		if view == null or bool(view.get(&"is_entry")):
			continue
		var desc: TryllNodeDescription = view.get(&"desc")
		if desc != null:
			targets.append(desc)
	if targets.is_empty():
		return
	edits.delete_nodes(targets)
	workflow_chosen.emit()


func _input(event: InputEvent) -> void:
	if _pending_detach.is_empty():
		return
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT and not button.pressed:
		# GraphEdit emits connection_request / connection_to_empty while it handles this release, after
		# _input; the deferred call runs once it has.
		_resolve_pending_detach.call_deferred()


## True while a press of the left mouse button is in progress (an edge pick-up, not a delete).
func _is_drag_gesture() -> bool:
	return _drag_override or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)


func _is_detached(from_node: StringName, from_port: int) -> bool:
	if _pending_detach.is_empty():
		return false
	return _pending_detach["from_node"] == from_node and int(_pending_detach["from_port"]) == from_port


## Commits the unwire of an edge that was picked up and not dropped on a node, then redraws the edges.
func _resolve_pending_detach() -> void:
	if _pending_detach.is_empty():
		return
	var pending := _pending_detach
	_pending_detach = {}
	if _views.has(pending["from_node"]):
		_detach(pending["from_node"], int(pending["from_port"]))
	_sync_edges()


func _on_node_selected(node: Node) -> void:
	var view := node as GraphNode
	if view == null or not _views.has(view.name):
		return
	if bool(view.get(&"is_entry")):
		workflow_chosen.emit()
	else:
		node_chosen.emit(view.get(&"desc"))


func _on_node_deselected(_node: Node) -> void:
	# Read the selection one frame later: a click on a node deselects the others before it selects.
	if _selection_check_queued:
		return
	_selection_check_queued = true
	_check_selection.call_deferred()


func _check_selection() -> void:
	_selection_check_queued = false
	for id: StringName in _views:
		var view: GraphNode = _views[id]
		if is_instance_valid(view) and view.selected:
			return
	workflow_chosen.emit()


func _on_popup_request(at_position: Vector2) -> void:
	_pending_wire = {}
	_open_add_menu(at_position)


func _on_connection_to_empty(from_node: StringName, from_port: int, release_position: Vector2) -> void:
	if not _views.has(from_node):
		return
	_open_add_menu(release_position)
	_pending_wire = {"from_node": from_node, "from_port": from_port}


func _open_add_menu(at_position: Vector2) -> void:
	if _graph == null:
		return
	_menu_position = (at_position + scroll_offset) / zoom
	_ensure_menus()
	_menu.position = Vector2i(get_screen_position() + at_position)
	_menu.reset_size()
	_menu.popup()


func _ensure_menus() -> void:
	if _menu != null:
		return
	_add_menu = PopupMenu.new()
	_add_menu.name = "AddNodeMenu"
	_add_menu.id_pressed.connect(_on_add_type_pressed)
	_menu = PopupMenu.new()
	_menu.name = "CanvasMenu"
	_menu.add_submenu_node_item(ADD_NODE_MENU, _add_menu)
	add_child(_menu)
	_menu_types = Registry.types_by_display_name()
	for i in _menu_types.size():
		_add_menu.add_item(Registry.display_name(_menu_types[i]), i)


func _on_add_type_pressed(index: int) -> void:
	if index < 0 or index >= _menu_types.size():
		return
	var wire := _pending_wire
	_pending_wire = {}
	add_node_at(_menu_types[index], _menu_position, wire)


## Adds a node of [param type] at canvas position [param at] (graph coordinates, as
## [member GraphElement.position_offset]) and selects it. [param wire] ([code]{from_node, from_port}[/code])
## also connects that port to the new node. Returns the new node, or null.
func add_node_at(type: Variant, at: Vector2, wire: Dictionary = {}) -> TryllNodeDescription:
	var desc := edits.new_node(type)
	if desc == null:
		return null
	_pending_positions[desc.get_instance_id()] = at
	if not edits.add_node(desc):
		_pending_positions.erase(desc.get_instance_id())
		return null
	if not wire.is_empty() and _views.has(wire["from_node"]):
		var target := view_of(desc)
		if target != null:
			_on_connection_request(wire["from_node"], int(wire["from_port"]), target.name, 0)
	select_desc(desc)
	return desc


func _on_node_context_requested(view: GraphNode, screen_position: Vector2) -> void:
	_node_menu_url = str(view.call(&"docs_url"))
	if _node_menu_url.is_empty():
		return
	if _node_menu == null:
		_node_menu = PopupMenu.new()
		_node_menu.name = "NodeMenu"
		_node_menu.add_item(OPEN_DOCS_TEXT, 0)
		_node_menu.id_pressed.connect(func(_id: int) -> void: TryllLink.open_url(_node_menu_url))
		add_child(_node_menu)
	_node_menu.position = Vector2i(screen_position)
	_node_menu.reset_size()
	_node_menu.popup()


# ── Rename popup ─────────────────────────────────────────────────────────────

func _on_rename_requested(view: GraphNode) -> void:
	open_rename_popup(view.get(&"desc"))


## Opens the rename popup over the title of [param desc]'s view: one field prefilled with the name,
## focused; Enter commits, Escape cancels.
func open_rename_popup(desc: TryllNodeDescription) -> void:
	var view := view_of(desc)
	if view == null:
		return
	if _rename_popup == null:
		_rename_popup = PopupPanel.new()
		_rename_popup.name = "RenamePopup"
		_rename_edit = LineEdit.new()
		_rename_edit.name = "RenameField"
		_rename_edit.select_all_on_focus = true
		_rename_edit.text_submitted.connect(_on_rename_submitted)
		_rename_popup.add_child(_rename_edit)
		add_child(_rename_popup)
	_rename_desc = desc
	_rename_edit.text = desc.node_name
	var titlebar := view.get_titlebar_hbox()
	_rename_popup.position = Vector2i(titlebar.get_screen_position())
	_rename_popup.size = Vector2i(RENAME_POPUP_SIZE * _scale())
	_rename_popup.popup()
	if _rename_edit.is_visible_in_tree():
		_rename_edit.grab_focus()
		_rename_edit.select_all()


func _on_rename_submitted(text: String) -> void:
	var desc := _rename_desc
	_rename_desc = null
	if _rename_popup != null:
		_rename_popup.hide()
	if desc != null:
		edits.rename_node(desc, text, true)


# ── Test hooks ───────────────────────────────────────────────────────────────

## Names of the node views in graph order (Entry excluded).
func debug_node_names() -> PackedStringArray:
	var result := PackedStringArray()
	for id: StringName in _order:
		result.append(str((_views[id] as GraphNode).call(&"node_name")))
	return result


## Every edge on the canvas as [code]source.exit->target[/code] ([code]Entry.start->target[/code] first),
## in view order then port order.
func debug_edges() -> PackedStringArray:
	var result := PackedStringArray()
	var connections := get_connection_list()
	var ids: Array[StringName] = []
	if _views.has(ENTRY_ID):
		ids.append(ENTRY_ID)
	ids.append_array(_order)
	for id: StringName in ids:
		var view: GraphNode = _views[id]
		for port in int(view.call(&"exit_count")):
			for connection: Dictionary in connections:
				if connection["from_node"] != id or int(connection["from_port"]) != port:
					continue
				var target: GraphNode = _views.get(connection["to_node"])
				var exit_field: Dictionary = view.call(&"exit_at_port", port)
				result.append("%s.%s->%s" % [view.call(&"node_name"), exit_field["exit_name"],
						target.call(&"node_name") if target != null else "?"])
	return result


## Unscaled canvas position of every view by name ([code]Entry[/code] included).
func debug_positions() -> Dictionary:
	var result := {}
	var ui_scale := _scale()
	for id: StringName in _views:
		var view: GraphNode = _views[id]
		result[str(view.call(&"node_name"))] = view.position_offset / ui_scale
	return result


## The view shown for the node named [param node_name] ([code]Entry[/code] for Entry), or null.
func debug_view(node_name: String) -> GraphNode:
	for id: StringName in _views:
		var view: GraphNode = _views[id]
		if str(view.call(&"node_name")) == node_name:
			return view
	return null


## Draws an edge from [param source]'s exit [param exit_name] ([code]Entry[/code] / [code]start[/code]
## for the Entry edge) to [param target], as a user drag does. False when a port or view is missing.
func debug_connect(source: String, exit_name: String, target: String) -> bool:
	var from := debug_view(source)
	var to := debug_view(target)
	if from == null or to == null:
		return false
	var port := int(from.call(&"port_of_exit", exit_name))
	if port < 0:
		return false
	connection_request.emit(from.name, port, to.name, 0)
	return true


## Deletes the edge leaving [param source]'s exit [param exit_name], as a user does. False when there
## is no such edge.
func debug_disconnect(source: String, exit_name: String) -> bool:
	var from := debug_view(source)
	if from == null:
		return false
	var port := int(from.call(&"port_of_exit", exit_name))
	for connection: Dictionary in get_connection_list():
		if connection["from_node"] == from.name and int(connection["from_port"]) == port:
			disconnection_request.emit(connection["from_node"], connection["from_port"], connection["to_node"], connection["to_port"])
			return true
	return false


## Moves the edge leaving [param source]'s exit [param exit_name] as a user drag does: picks it up by its
## input end, drops it on [param target] ([code]""[/code] = empty space) and releases the mouse. False
## when there is no such edge.
func debug_drag_edge(source: String, exit_name: String, target: String) -> bool:
	var from := debug_view(source)
	if from == null:
		return false
	var port := int(from.call(&"port_of_exit", exit_name))
	var picked: Dictionary = {}
	for connection: Dictionary in get_connection_list():
		if connection["from_node"] == from.name and int(connection["from_port"]) == port:
			picked = connection
			break
	if picked.is_empty():
		return false
	_drag_override = true
	disconnection_request.emit(picked["from_node"], picked["from_port"], picked["to_node"], picked["to_port"])
	_drag_override = false
	var to := debug_view(target) if not target.is_empty() else null
	if to != null:
		connection_request.emit(from.name, port, to.name, 0)
	_resolve_pending_detach()
	return true


## Deletes the views named [param node_names] as the Delete key does.
func debug_delete(node_names: PackedStringArray) -> void:
	var ids: Array[StringName] = []
	for node_name: String in node_names:
		var view := debug_view(node_name)
		if view != null:
			ids.append(view.name)
	delete_nodes_request.emit(ids)


## Renames the node [param node_name] through the rename popup (open, type, Enter).
func debug_rename(node_name: String, text: String) -> void:
	var view := debug_view(node_name)
	if view == null:
		return
	view.rename_requested.emit(view)
	if _rename_edit != null:
		_rename_edit.text = text
		_rename_edit.text_submitted.emit(text)


## Selects the view named [param node_name] as a click does.
func debug_select(node_name: String) -> void:
	var view := debug_view(node_name)
	if view == null:
		return
	if bool(view.get(&"is_entry")):
		set_selected(view)
		workflow_chosen.emit()
	else:
		select_desc(view.get(&"desc"))


## Clears the selection as a click on empty canvas does.
func debug_deselect_all() -> void:
	for id: StringName in _views:
		var view: GraphNode = _views[id]
		if view.selected:
			view.selected = false
			node_deselected.emit(view)


## The type names of the Add Node menu, in menu order.
func debug_add_menu_items() -> PackedStringArray:
	_ensure_menus()
	var result := PackedStringArray()
	for i in _add_menu.item_count:
		result.append(_add_menu.get_item_text(i))
	return result
