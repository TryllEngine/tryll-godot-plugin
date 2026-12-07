# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Rules of variable declarations and of an agent node's variable overrides, without UI (Unity
## [code]TryllVariableOverrideListUtil[/code] and [code]TryllVariableDeclGui[/code]; spec 04 7.13, 7.14).
##
## Material-Instance pattern: the workflow owns each declaration (name, type, initial value); an agent
## node's [code]variable_overrides[/code] may only replace the initial value. An override entry is
## sparse: it is created (seeded from the declaration) the first time its row is ticked, re-seeded when
## the declaration's type changed, and otherwise only its value's name is kept in sync. Entries with
## no name, a name that is not declared, or a name seen before are "stale / legacy": they are ignored
## at agent creation and listed separately so they can be removed.
## [br][br]
## [method apply_effective_value] pushes a row onto a live agent's variables: the override value when
## the row is ticked, else the declaration's initial value (not a reset, which would restore the
## merged values the agent was created with).

const VoiceValidator := preload("res://addons/tryll/editor/graph_logic/tryll_voice_profile_validator.gd")

## Value property of each [code]TryllVariableDecl.TYPE_*[/code], indexed by type.
const VALUE_FIELDS: Array[String] = ["int_value", "float_value", "string_value", "bool_value", "string_set_value"]
## Undo action name of a declaration type change.
const UNDO_SET_TYPE := "Set Tryll Variable Type"
## Undo action name of an override edit.
const UNDO_EDIT_OVERRIDE := "Edit Tryll Variable Override"
## Undo action name of removing stale overrides.
const UNDO_REMOVE_STALE := "Remove Tryll Stale Overrides"
## Undo action name of keeping an override in step with its declaration (name, type drift).
const UNDO_SYNC_OVERRIDE := "Sync Tryll Variable Override"
## Undo action name of syncing an override value's type from the declaration.
const UNDO_SYNC_TYPE := "Sync Tryll Override Type"
## Undo action name of turning substitution off for a StringSet declaration.
const UNDO_STRING_SET_SUBSTITUTION := "Disable Tryll Substitution For StringSet"

## Message when no live agent can take a write.
const AGENT_NOT_READY := "Agent not ready"
## Message when the declaration is missing.
const MISSING_DECLARATION := "Missing declaration"
## Message when the value to write is missing.
const MISSING_VALUE := "Missing value"


## The value property of [param type] ([code]int_value[/code], ...), or [code]""[/code] for an unknown type.
static func value_field_of(type: int) -> String:
	return VALUE_FIELDS[type] if type >= 0 and type < VALUE_FIELDS.size() else ""


## The declarations behind [param node]'s override rows: its workflow's [code]variables[/code], or an
## empty array without a workflow.
static func resolve_declared(node: Object) -> Array:
	if node == null:
		return []
	var workflow := node.get("workflow") as TryllWorkflow
	if workflow == null:
		return []
	return Array(workflow.variables)


## Index of the first override in [param overrides] named [param var_name], or -1.
static func find_first_override_index(overrides: Array, var_name: String) -> int:
	if var_name.is_empty():
		return -1
	for i in overrides.size():
		var entry := overrides[i] as TryllVariableOverride
		if entry != null and entry.var_name == var_name:
			return i
	return -1


## A new, unticked override for [param decl], seeded from it.
static func seeded_override(decl: TryllVariableDecl) -> TryllVariableOverride:
	var entry := TryllVariableOverride.new()
	entry.var_name = decl.var_name
	entry.enabled = false
	entry.value = decl.clone()
	entry.value.resource_name = ""
	return entry


## Keeps [param entry] in step with [param decl]: its name, and a fresh value seeded from the
## declaration when the value is missing or its type differs (type drift); otherwise only the value's
## name is synced. Applies [method sync_changes] directly (no undo step). Returns true when anything
## changed.
static func sync_entry(entry: TryllVariableOverride, decl: TryllVariableDecl) -> bool:
	var changes := sync_changes(entry, decl)
	for change: Dictionary in changes:
		(change["object"] as Object).set(change["property"], change["new_value"])
	return not changes.is_empty()


## The change list ([code]{object, property, old_value, new_value}[/code]) that [method sync_entry]
## applies, without applying it, so an inspector can commit it as one undo step (which also marks the
## resource edited, so it is saved). Empty when [param entry] is already in step.
static func sync_changes(entry: TryllVariableOverride, decl: TryllVariableDecl) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	if entry == null or decl == null or decl.var_name.is_empty():
		return changes
	if entry.var_name != decl.var_name:
		changes.append(_change(entry, "var_name", decl.var_name))
	if entry.value == null or entry.value.type != decl.type:
		var seeded := decl.clone()
		seeded.resource_name = ""
		changes.append(_change(entry, "value", seeded))
		return changes
	if entry.value.var_name != decl.var_name:
		changes.append(_change(entry.value, "var_name", decl.var_name))
	return changes


static func _change(object: Object, property: String, new_value: Variant) -> Dictionary:
	return {"object": object, "property": property, "old_value": object.get(property), "new_value": new_value}


## Makes sure [param overrides] has an entry for [param decl] (appending a seeded one when missing),
## synced with [method sync_entry]. The enabled flag is not changed. Returns the entry, or null for a
## declaration without a name.
static func ensure_entry(overrides: Array, decl: TryllVariableDecl) -> TryllVariableOverride:
	if decl == null or decl.var_name.is_empty():
		return null
	var index := find_first_override_index(overrides, decl.var_name)
	if index < 0:
		var created := seeded_override(decl)
		overrides.append(created)
		return created
	var existing := overrides[index] as TryllVariableOverride
	if existing == null:
		existing = seeded_override(decl)
		overrides[index] = existing
		return existing
	sync_entry(existing, decl)
	return existing


## Indices (ascending) of the stale / legacy entries of [param overrides] against [param declared]:
## null entries, empty names, names not declared, and repeated names after their first occurrence.
static func collect_legacy_indices(overrides: Array, declared: Array) -> PackedInt32Array:
	var result := PackedInt32Array()
	var declared_names := {}
	for decl: Variant in declared:
		if decl is TryllVariableDecl and not (decl as TryllVariableDecl).var_name.is_empty():
			declared_names[(decl as TryllVariableDecl).var_name] = true
	var seen := {}
	for i in overrides.size():
		var entry := overrides[i] as TryllVariableOverride
		if entry == null or entry.var_name.is_empty():
			result.append(i)
			continue
		if not declared_names.has(entry.var_name) or seen.has(entry.var_name):
			result.append(i)
			continue
		seen[entry.var_name] = true
	return result


## A copy of [param overrides] without the entries at [param indices].
static func without_indices(overrides: Array, indices: PackedInt32Array) -> Array:
	var result := overrides.duplicate()
	var sorted := Array(indices)
	sorted.sort()
	for i in range(sorted.size() - 1, -1, -1):
		var index := int(sorted[i])
		if index >= 0 and index < result.size():
			result.remove_at(index)
	return result


## Removes the stale / legacy entries of [param overrides] in place (highest index first). Returns
## how many were removed.
static func remove_legacy_entries(overrides: Array, declared: Array) -> int:
	var legacy := collect_legacy_indices(overrides, declared)
	for i in range(legacy.size() - 1, -1, -1):
		overrides.remove_at(legacy[i])
	return legacy.size()


## The declared type of [param var_name] in [param declared], or -1 when it is not declared.
static func declared_type_of(declared: Array, var_name: String) -> int:
	if var_name.is_empty():
		return -1
	for decl: Variant in declared:
		if decl is TryllVariableDecl and (decl as TryllVariableDecl).var_name == var_name:
			return (decl as TryllVariableDecl).type
	return -1


## True when [param entry] is ticked, named and its name is not declared (drawn as
## [code]Name (stale)[/code] at half opacity).
static func is_stale(entry: TryllVariableOverride, declared: Array) -> bool:
	return entry != null and entry.enabled and not entry.var_name.is_empty() \
			and declared_type_of(declared, entry.var_name) < 0


## Pushes one row onto a live agent's [param vars] ([TryllAgentVariables] or any object with
## [code]set_int / set_float / set_string / set_bool / set_string_set[/code]): [param override_value]
## when [param enabled], else the declaration's initial value. Errors: no variables ->
## [code]INVALID_AGENT_ID "Agent not ready"[/code]; no declaration ->
## [code]INVALID_VARIABLE_VALUE "Missing declaration"[/code].
static func apply_effective_value(vars: Object, declared: TryllVariableDecl, override_value: TryllVariableDecl,
		enabled: bool) -> TryllError:
	if vars == null:
		return TryllError.make(TryllErrorCode.INVALID_AGENT_ID, AGENT_NOT_READY)
	if declared == null or declared.var_name.is_empty():
		return TryllError.make(TryllErrorCode.INVALID_VARIABLE_VALUE, MISSING_DECLARATION)
	var source := override_value if enabled and override_value != null else declared
	return assign_from_decl(vars, declared.var_name, declared.type, source)


## Writes [param source]'s value of [param type] to the variable [param var_name] of [param vars].
static func assign_from_decl(vars: Object, var_name: String, type: int, source: TryllVariableDecl) -> TryllError:
	if vars == null:
		return TryllError.make(TryllErrorCode.INVALID_AGENT_ID, AGENT_NOT_READY)
	if source == null:
		return TryllError.make(TryllErrorCode.INVALID_VARIABLE_VALUE, MISSING_VALUE)
	var result: Variant = null
	match type:
		TryllVariableDecl.TYPE_INT:
			result = vars.call(&"set_int", var_name, source.int_value)
		TryllVariableDecl.TYPE_FLOAT:
			result = vars.call(&"set_float", var_name, source.float_value)
		TryllVariableDecl.TYPE_STRING:
			result = vars.call(&"set_string", var_name, source.string_value)
		TryllVariableDecl.TYPE_BOOL:
			result = vars.call(&"set_bool", var_name, source.bool_value)
		TryllVariableDecl.TYPE_STRING_SET:
			result = vars.call(&"set_string_set", var_name, PackedStringArray(source.string_set_value))
		_:
			return TryllError.make(TryllErrorCode.INVALID_VARIABLE_VALUE, "Unsupported type %d" % type)
	return result as TryllError if result is TryllError else TryllError.ok()


## A string set as Unity previews it: comma-joined, or [code](empty set)[/code].
static func format_string_set_preview(values: PackedStringArray) -> String:
	if values.is_empty():
		return "(empty set)"
	return ", ".join(values)


## The value of [param decl] as the status lines show it: int as is, float in invariant form, string in
## double quotes, bool [code]true[/code] / [code]false[/code], set comma-joined; [code]?[/code] for none.
static func format_value_preview(decl: TryllVariableDecl) -> String:
	if decl == null:
		return "?"
	match decl.type:
		TryllVariableDecl.TYPE_INT:
			return str(decl.int_value)
		TryllVariableDecl.TYPE_FLOAT:
			return VoiceValidator.format_number(decl.float_value)
		TryllVariableDecl.TYPE_STRING:
			return "\"%s\"" % decl.string_value
		TryllVariableDecl.TYPE_BOOL:
			return "true" if decl.bool_value else "false"
		TryllVariableDecl.TYPE_STRING_SET:
			return format_string_set_preview(decl.string_set_value)
	return "?"


## Status after a row was pushed to the live agent ([param enabled] = ticked).
static func applied_status(var_name: String, preview: String, enabled: bool) -> String:
	if enabled:
		return "Updated '%s'=%s on local mirror (flush deferred until next Send/Resume/ChangeParams, or Flush Now)." % [var_name, preview]
	return "'%s' restored to workflow default (%s) on local mirror (flush deferred)." % [var_name, preview]


## Status when a row could not be pushed.
static func failed_status(err: TryllError) -> String:
	return "Apply failed: %s %s" % [err.get_code_name(), err.message]


## Status when there is no live agent.
static func no_agent_status() -> String:
	return "No live agent — override saved for next CreateAgent."


## The change list of a type change of [param decl] to [param type]: the type, and
## [code]allow_output_substitution = false[/code] for a StringSet (spec 04 7.13).
static func type_changes(decl: TryllVariableDecl, type: int) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	if decl == null:
		return changes
	if decl.type != type:
		changes.append({"object": decl, "property": "type", "old_value": decl.type, "new_value": type})
	if type == TryllVariableDecl.TYPE_STRING_SET and decl.allow_output_substitution:
		changes.append({"object": decl, "property": "allow_output_substitution", "old_value": true, "new_value": false})
	return changes
