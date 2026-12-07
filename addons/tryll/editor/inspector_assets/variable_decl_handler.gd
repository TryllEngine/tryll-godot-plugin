# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Object handler for [TryllVariableDecl] and [TryllVariableOverride] (design 7.4 object table; spec 04
## 7.13 and the stale-override drawer of 7.14).
##
## [b]Declaration.[/b] Rows [code]Name[/code], [code]Type[/code] (
## [code]variable_type_property.gd[/code]), [code]Allow Output Substitution[/code] (hidden and forced off
## for StringSet) and [code]Value[/code], which is only the value field of the current type. When the
## declaration is the value of an override, it is the override's copy: the name is hidden (it follows
## the override) and the type is a plain read-only [code]Type[/code] row (it follows the workflow's
## declaration). The StringSet substitution fix and the override type sync are committed as undo steps,
## so the resource is marked edited and saved.
## [br][br]
## [b]Override[/b] (shown when an override resource is opened directly). The type of its value is synced
## from the declaration of the same name on the owning agent node's workflow, the name row reads
## [code]Name (stale)[/code] at half opacity while the override is ticked, named and not declared, and a
## read-only [code]Type (declared)[/code] row comes before the value. Edits inside it are pushed to the
## owning node with [code]apply_variable_overrides_to_live_agent()[/code] (and to an editor-hosted live
## agent) because a sub-resource edit does not run the node's setter.

const Overrides := preload("res://addons/tryll/editor/inspector_assets/variable_override_list.gd")
const TypeProperty := preload("res://addons/tryll/editor/inspector_assets/variable_type_property.gd")
const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Label of the name row.
const NAME_LABEL := "Name"
## Label of the name row of a stale override.
const STALE_NAME_LABEL := "Name (stale)"
## Label of the value row.
const VALUE_LABEL := "Value"
## Label of the read-only declared type row of an override.
const DECLARED_TYPE_LABEL := "Type (declared)"
## Label of the read-only type row of an override's own declaration.
const TYPE_LABEL := "Type"
## Opacity of a stale override's name row.
const STALE_ALPHA := 0.5
## How many recently inspected overrides are remembered (to recognise their value declarations).
const MAX_RECENT := 16

var _stack: Array[Dictionary] = []
var _recent_overrides: Array[WeakRef] = []


## Starts one parse: syncs and remembers an override; forces substitution off for a StringSet.
func parse_begin(plugin: Object, object: Object) -> void:
	var state := {"object": object, "placed": false}
	_stack.push_back(state)
	if object is TryllVariableOverride:
		_begin_override(plugin, object as TryllVariableOverride, state)
	elif object is TryllVariableDecl:
		var decl := object as TryllVariableDecl
		state["owned"] = owner_override_of(decl) != null
		if decl.type == TryllVariableDecl.TYPE_STRING_SET and decl.allow_output_substitution:
			# Committed (one undo step) so the resource is marked edited and the fix is saved.
			Util.commit(Overrides.UNDO_STRING_SET_SUBSTITUTION,
					[Util.change(decl, "allow_output_substitution", false)], decl)


## Ends one parse.
func parse_end(_plugin: Object, _object: Object) -> void:
	if not _stack.is_empty():
		_stack.pop_back()


## Places the declaration and override rows.
func parse_property(plugin: Object, object: Object, _type: int, name: String, _hint_type: int,
		_hint_string: String, _usage_flags: int, _wide: bool) -> bool:
	if Util.is_instantiating():
		return true
	if _stack.is_empty():
		return false
	var state: Dictionary = _stack.back()
	if object is TryllVariableOverride:
		return _override_property(plugin, object as TryllVariableOverride, name, state)
	if object is TryllVariableDecl:
		return _decl_property(plugin, object as TryllVariableDecl, name, state)
	return false


## The override (inspected recently) whose value is [param decl], or null.
func owner_override_of(decl: TryllVariableDecl) -> TryllVariableOverride:
	if decl == null:
		return null
	for ref: WeakRef in _recent_overrides:
		var entry := ref.get_ref() as TryllVariableOverride
		if entry != null and entry.value == decl:
			return entry
	return null


## The agent node that holds [param entry] in its [code]variable_overrides[/code]: the node the editor
## inspector edits, else one the agent handler inspected recently. Null when unknown.
static func owner_agent_of(entry: TryllVariableOverride) -> Node:
	if entry == null:
		return null
	var candidates: Array[Object] = []
	if Engine.is_editor_hint():
		var inspector := EditorInterface.get_inspector()
		if inspector != null:
			candidates.append(inspector.get_edited_object())
	candidates.append_array(Util.recent_agents())
	for candidate: Object in candidates:
		if candidate == null or not is_instance_valid(candidate) or not candidate is Node:
			continue
		var list: Variant = candidate.get(&"variable_overrides")
		if list is Array and (list as Array).has(entry):
			return candidate as Node
	return null


# ── Declarations ────────────────────────────────────────────────────────────

func _decl_property(plugin: Object, decl: TryllVariableDecl, name: String, state: Dictionary) -> bool:
	var owned := bool(state.get("owned", false))
	match name:
		"var_name":
			if not owned:
				Util.add_editor(plugin, "var_name", Util.stock_editor(decl, "var_name"), NAME_LABEL)
			return true
		"type":
			if owned:
				# A plain row, not a stock editor: EditorInspector resets read_only on every editor a
				# plugin adds, so a stock Type editor would stay editable.
				plugin.call(&"add_custom_control", type_row(TYPE_LABEL, decl.type, "TryllOwnedType"))
			else:
				plugin.call(&"add_property_editor", name, TypeProperty.new(), false, "")
			return true
	if name != "allow_output_substitution" and not Overrides.VALUE_FIELDS.has(name):
		return false
	# The first of these properties places substitution and the type's value field; the rest are hidden.
	# Both editors are created before either is added (see Util.stock_editor).
	if not bool(state["placed"]):
		state["placed"] = true
		var substitution: EditorProperty = null
		if not owned and decl.type != TryllVariableDecl.TYPE_STRING_SET:
			substitution = Util.stock_editor(decl, "allow_output_substitution")
		var field := Overrides.value_field_of(decl.type)
		var value: EditorProperty = Util.stock_editor(decl, field) if not field.is_empty() else null
		Util.add_editor(plugin, "allow_output_substitution", substitution)
		Util.add_editor(plugin, field, value, VALUE_LABEL)
	return true


# ── Overrides ───────────────────────────────────────────────────────────────

func _begin_override(plugin: Object, entry: TryllVariableOverride, state: Dictionary) -> void:
	_remember(entry)
	var agent := owner_agent_of(entry)
	var declared: Array = Overrides.resolve_declared(agent)
	state["agent"] = agent
	state["declared"] = declared
	var declared_type := Overrides.declared_type_of(declared, entry.var_name)
	if declared_type >= 0 and entry.value != null and entry.value.type != declared_type:
		# Committed (one undo step) so the resource is marked edited and the sync is saved.
		Util.commit(Overrides.UNDO_SYNC_TYPE, [Util.change(entry.value, "type", declared_type)], entry.value)
	var ctx := Util.ctx_of(plugin)
	var agent_ref: WeakRef = weakref(agent) if agent != null else null
	var watcher := Util.watch(
			func() -> Array: return override_signature(entry),
			func() -> void: push_override_to_agent(ctx, agent_ref, entry))
	plugin.call(&"add_custom_control", watcher)


func _override_property(plugin: Object, entry: TryllVariableOverride, name: String, state: Dictionary) -> bool:
	var declared: Array = state.get("declared", [])
	match name:
		"var_name":
			var stale := Overrides.is_stale(entry, declared)
			var editor := Util.stock_editor(entry, "var_name")
			if editor != null and stale:
				editor.modulate.a = STALE_ALPHA
			Util.add_editor(plugin, "var_name", editor, STALE_NAME_LABEL if stale else NAME_LABEL)
			return true
		"value":
			plugin.call(&"add_custom_control", declared_type_row(entry, declared))
			return false
	return false


## The read-only [code]Type (declared)[/code] row of [param entry]: the declared type of its name, else
## its value's type.
static func declared_type_row(entry: TryllVariableOverride, declared: Array) -> HBoxContainer:
	var type := Overrides.declared_type_of(declared, entry.var_name)
	if type < 0 and entry.value != null:
		type = entry.value.type
	return type_row(DECLARED_TYPE_LABEL, type, "TryllDeclaredType")


## A read-only type row named [param row_name]: a dim [param label_text] and a label [code]Type[/code]
## with the display name of [param type] ([code]—[/code] when negative). It has no editable control.
static func type_row(label_text: String, type: int, row_name: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = row_name
	var label := Label.new()
	label.text = label_text
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TryllTheme.style_label(label, TryllTheme.dim())
	row.add_child(label)
	var value := Label.new()
	value.name = "Type"
	value.text = TryllVariableDecl.type_display_name(type) if type >= 0 else "—"
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(value)
	return row


## What an override edit can change: enabled, name and the value fields.
static func override_signature(entry: TryllVariableOverride) -> Array:
	if entry == null:
		return []
	var signature: Array = [entry.enabled, entry.var_name]
	if entry.value != null:
		signature.append_array([entry.value.type, entry.value.int_value, entry.value.float_value,
				entry.value.string_value, entry.value.bool_value, PackedStringArray(entry.value.string_set_value)])
	return signature


## Pushes an edit inside [param entry] to its agent node ([code]apply_variable_overrides_to_live_agent[/code])
## and, when the editor hosts a live agent for it, onto that agent's variables.
static func push_override_to_agent(ctx: Object, agent_ref: WeakRef, entry: TryllVariableOverride) -> void:
	var agent: Object = agent_ref.get_ref() if agent_ref != null else null
	if agent == null or not is_instance_valid(agent) or entry == null:
		return
	if agent.has_method(&"apply_variable_overrides_to_live_agent"):
		agent.call(&"apply_variable_overrides_to_live_agent")
	var live := Util.live_agent_of(ctx, agent)
	if live == null:
		return
	var declared := Overrides.resolve_declared(agent)
	for decl: Variant in declared:
		if decl is TryllVariableDecl and (decl as TryllVariableDecl).var_name == entry.var_name:
			Overrides.apply_effective_value(live.get(&"variables"), decl, entry.value, entry.enabled)
			return


func _remember(entry: TryllVariableOverride) -> void:
	var kept: Array[WeakRef] = [weakref(entry)]
	for ref: WeakRef in _recent_overrides:
		var held: Variant = ref.get_ref()
		if held != null and held != entry and kept.size() < MAX_RECENT:
			kept.append(ref)
	_recent_overrides = kept
