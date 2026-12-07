# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllTextResolver
extends RefCounted
## Fills ticked localizable prompt fields with text from a text provider.
##
## A localizable string field [code]<field>[/code] of a generated params class has two siblings:
## [code]<field>_localized[/code] (the tick) and [code]<field>_text_id[/code] (the Text ID). The resolver walks
## [method TryllParamsTable.get_field_meta] recursively (sub-tables and table arrays included), so it works in
## exported games. Field paths use the Unity spelling, shared with Unity and Unreal:
## [code]SystemPrompt[/code], [code]Intents[0].Prompt[/code].
## [br][br]
## [method resolve] changes the graph in place: pass a [method TryllGraphDescription.clone_deep] copy, never
## the authored asset. It is all or nothing: the first field that fails stops the walk and returns an
## [code]InvalidParamValue[/code] error with the message
## [code]Localized text: asset '<asset>', node '<node>', field '<field>', table '<table>', id '<id>': <problem>[/code],
## where the problem is [code]Text ID is empty[/code], [code]no text provider is set[/code],
## [code]the text provider failed: <message>[/code] or [code]not found[/code].
## [br][br]
## The provider is a [TryllTextProvider] or any object with [code]get_text(table, id)[/code]. Its
## [code]get_text[/code] may await; an empty or non-String result means "not found", and a returned
## [TryllError] that is not ok means the provider failed.
## [codeblock]
## var graph := workflow.graph.clone_deep()
## var result := await TryllTextResolver.resolve(graph, TryllSettings.text_provider(), workflow.resource_path.get_file(), false)
## if not result.error.is_ok():
##     push_warning(result.error.message)
## [/codeblock]

const _MAX_DEPTH := 16


## The outcome of [method TryllTextResolver.resolve].
class Result:
	extends RefCounted
	## Ok, or the first field failure ([code]InvalidParamValue[/code]).
	var error: TryllError = TryllError.ok()
	## True when at least one ticked field was met (also when it was skipped or failed).
	var any_ticked: bool = false
	## Nodes where a ticked, non-structural field got different text, as
	## [code][{node_name: String, params: TryllNodeParams}][/code]. A node whose text did not change is not
	## listed, so a refresh sends nothing for it.
	var live_nodes: Array[Dictionary] = []


## Every ticked Text ID of [param graph], including empty ones, in node and editor-field order, as
## [code][{node_name: String, field_path: String, id: String}][/code]. For the Check texts window.
static func collect_text_ids(graph: TryllGraphDescription) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	if graph == null:
		return found
	for node: TryllNodeDescription in graph.nodes:
		if node == null or node.params == null:
			continue
		_collect(node.params, "", node.node_name, found, 0)
	return found


## True when [param params] (a node params or sub-table object) has a ticked localizable field.
static func has_ticked_fields(params: TryllParamsTable) -> bool:
	return params != null and _has_ticked(params, 0)


## True when any node of [param graph] has a ticked localizable field.
static func graph_has_ticked_fields(graph: TryllGraphDescription) -> bool:
	if graph == null:
		return false
	for node: TryllNodeDescription in graph.nodes:
		if node != null and node.params != null and _has_ticked(node.params, 0):
			return true
	return false


## An inline value was written to [param field_path] on purpose (for example a Dialog Lab override), so it
## must win over the Text ID: untick that field. [param root] is the params object; the path uses the
## Unity spelling ([code]SystemPrompt[/code], [code]Intents[0].Prompt[/code]); snake_case segments
## ([code]intents[0].prompt[/code]) are accepted too. Returns [code]true[/code] when a ticked field was
## unticked.
static func untick_at(root: TryllParamsTable, field_path: String) -> bool:
	if root == null or field_path.is_empty():
		return false
	var segments := field_path.split(".")
	var current: TryllParamsTable = root
	for index in range(segments.size() - 1):
		current = _step(current, segments[index])
		if current == null:
			return false
	var leaf := segments[segments.size() - 1]
	if leaf.contains("["):
		return false
	var field := _property_for(current, leaf)
	if field.is_empty():
		return false
	var row: Dictionary = current.get_field_meta()[field]
	if str(row.get("kind", "")) != "string" or not bool(row.get("localizable", false)):
		return false
	var flag := field + "_localized"
	if not _has_bool(current, flag) or not bool(current.get(flag)):
		return false
	current.set(flag, false)
	return true


## Resolves the ticked fields of [param graph] in place with [param provider] (see the class description).
## [param asset_name] names the workflow in messages ([code]"workflow"[/code] when empty). With
## [param live_only], fields inside a structural container ([code]structural[/code] on the field or an
## ancestor) are skipped: their values were fixed when the agent was created. Awaitable.
static func resolve(graph: TryllGraphDescription, provider: Object, asset_name: String, live_only: bool) -> Result:
	var result := Result.new()
	if graph == null:
		return result
	var context := {
		"asset": asset_name if not asset_name.is_empty() else "workflow",
		"table": graph.text_table,
		"provider": provider,
		"live_only": live_only,
		"any": false,
		"wrote": false,
	}
	for node: TryllNodeDescription in graph.nodes:
		if node == null or node.params == null:
			continue
		context["node"] = node.node_name
		context["wrote"] = false
		var error: TryllError = await _walk(node.params, false, "", context, 0)
		if not error.is_ok():
			result.error = error
			result.any_ticked = bool(context["any"])
			return result
		if bool(context["wrote"]):
			result.live_nodes.append({"node_name": node.node_name, "params": node.params})
	result.any_ticked = bool(context["any"])
	return result


static func _collect(table: TryllParamsTable, path: String, node_name: String, found: Array[Dictionary], depth: int) -> void:
	if table == null or depth > _MAX_DEPTH:
		return
	var meta := table.get_field_meta()
	for field: String in meta:
		var row: Dictionary = meta[field]
		var child := _child_path(path, row, field)
		match str(row.get("kind", "")):
			"string":
				if bool(row.get("localizable", false)) and _is_ticked(table, field):
					var id_property := field + "_text_id"
					var id: Variant = table.get(id_property) if id_property in table else ""
					found.append({"node_name": node_name, "field_path": child, "id": str(id) if id != null else ""})
			"table":
				var sub: Variant = table.get(field)
				if sub is TryllParamsTable:
					_collect(sub, child, node_name, found, depth + 1)
			"table_array":
				var items: Variant = table.get(field)
				if items is Array:
					for index in range((items as Array).size()):
						var item: Variant = items[index]
						if item is TryllParamsTable:
							_collect(item, "%s[%d]" % [child, index], node_name, found, depth + 1)


static func _has_ticked(table: TryllParamsTable, depth: int) -> bool:
	if table == null or depth > _MAX_DEPTH:
		return false
	var meta := table.get_field_meta()
	for field: String in meta:
		var row: Dictionary = meta[field]
		match str(row.get("kind", "")):
			"string":
				if bool(row.get("localizable", false)) and _is_ticked(table, field):
					return true
			"table":
				var sub: Variant = table.get(field)
				if sub is TryllParamsTable and _has_ticked(sub, depth + 1):
					return true
			"table_array":
				var items: Variant = table.get(field)
				if items is Array:
					for item: Variant in items:
						if item is TryllParamsTable and _has_ticked(item, depth + 1):
							return true
	return false


# Returns the first failure, or TryllError.ok().
static func _walk(table: TryllParamsTable, structural: bool, path: String, context: Dictionary, depth: int) -> TryllError:
	if table == null or depth > _MAX_DEPTH:
		return TryllError.ok()
	var meta := table.get_field_meta()
	for field: String in meta:
		var row: Dictionary = meta[field]
		var next_structural := structural or bool(row.get("structural", false))
		var child := _child_path(path, row, field)
		match str(row.get("kind", "")):
			"string":
				if bool(row.get("localizable", false)):
					var error: TryllError = await _resolve_field(table, field, next_structural, child, context)
					if not error.is_ok():
						return error
			"table":
				var sub: Variant = table.get(field)
				if sub is TryllParamsTable:
					var nested: TryllError = await _walk(sub, next_structural, child, context, depth + 1)
					if not nested.is_ok():
						return nested
			"table_array":
				var items: Variant = table.get(field)
				if items is Array:
					for index in range((items as Array).size()):
						var item: Variant = items[index]
						if item is TryllParamsTable:
							var element: TryllError = await _walk(item, next_structural, "%s[%d]" % [child, index], context, depth + 1)
							if not element.is_ok():
								return element
	return TryllError.ok()


static func _resolve_field(table: TryllParamsTable, field: String, structural: bool, field_path: String,
		context: Dictionary) -> TryllError:
	var flag := field + "_localized"
	var id_property := field + "_text_id"
	if not _has_bool(table, flag) or not (id_property in table):
		return TryllError.ok()
	if not bool(table.get(flag)):
		return TryllError.ok()

	context["any"] = true
	if bool(context["live_only"]) and structural:
		return TryllError.ok()

	var id_value: Variant = table.get(id_property)
	var id := str(id_value) if id_value != null else ""
	if id.is_empty():
		return _fail(context, field_path, id, "Text ID is empty")
	var provider: Variant = context["provider"]
	if provider == null or not is_instance_valid(provider):
		return _fail(context, field_path, id, "no text provider is set")
	if not (provider as Object).has_method("get_text"):
		return _fail(context, field_path, id, "the text provider failed: %s has no get_text(table, id) method"
				% TryllTextProvider.type_name_of(provider))

	var raw: Variant = await provider.get_text(str(context["table"]), id)
	if raw is TryllError and not (raw as TryllError).is_ok():
		return _fail(context, field_path, id, "the text provider failed: %s" % (raw as TryllError).message)
	var text := str(raw) if (raw is String or raw is StringName) else ""
	if text.is_empty():
		return _fail(context, field_path, id, "not found")

	var previous: Variant = table.get(field)
	table.set(field, text)
	if not structural and str(previous) != text:
		context["wrote"] = true
	return TryllError.ok()


static func _fail(context: Dictionary, field_path: String, id: String, problem: String) -> TryllError:
	return TryllError.make(TryllErrorCode.INVALID_PARAM_VALUE,
			"Localized text: asset '%s', node '%s', field '%s', table '%s', id '%s': %s"
			% [context["asset"], context.get("node", ""), field_path, context["table"], id, problem])


static func _child_path(path: String, row: Dictionary, field: String) -> String:
	var unity_name := str(row.get("unity_name", ""))
	if unity_name.is_empty():
		unity_name = TryllNaming.pascal(field)
	return unity_name if path.is_empty() else "%s.%s" % [path, unity_name]


static func _is_ticked(table: TryllParamsTable, field: String) -> bool:
	var flag := field + "_localized"
	return _has_bool(table, flag) and bool(table.get(flag))


static func _has_bool(table: TryllParamsTable, property: String) -> bool:
	return property in table and typeof(table.get(property)) == TYPE_BOOL


# One path segment ("Intents[0]" or "Context") from table to the sub-table it names, or null.
static func _step(table: TryllParamsTable, segment: String) -> TryllParamsTable:
	var name := segment
	var index := -1
	var open := segment.find("[")
	if open >= 0:
		var close := segment.find("]", open)
		if close < 0:
			return null
		var digits := segment.substr(open + 1, close - open - 1)
		if not digits.is_valid_int():
			return null
		index = digits.to_int()
		if index < 0:
			return null
		name = segment.substr(0, open)
	var field := _property_for(table, name)
	if field.is_empty():
		return null
	var value: Variant = table.get(field)
	if index < 0:
		return value as TryllParamsTable if value is TryllParamsTable else null
	if value is Array and index < (value as Array).size():
		var item: Variant = value[index]
		return item as TryllParamsTable if item is TryllParamsTable else null
	return null


# The property name of the field called name (Unity spelling or property name) on table, or "".
static func _property_for(table: TryllParamsTable, name: String) -> String:
	if name.is_empty():
		return ""
	var meta := table.get_field_meta()
	if meta.has(name):
		return name
	for field: String in meta:
		if str(meta[field].get("unity_name", "")) == name:
			return field
	return ""
