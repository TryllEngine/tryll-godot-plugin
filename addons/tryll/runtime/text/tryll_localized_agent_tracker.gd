# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllLocalizedAgentTracker
extends RefCounted
## Re-resolves the localized prompts of live agents when the game's language changes.
##
## The client owns one tracker and tracks every agent created with ticked localizable fields. On a language
## change it calls [method refresh_all]. Each refresh starts from the agent's [i]current[/i] params baseline,
## so runtime [code]change_params[/code] edits survive, and resolves only ticked, non-structural fields
## (structural values were fixed when the agent was created).
## [br][br]
## One agent is all or nothing: if one field fails to resolve, nothing is sent for that agent and
## [code]on_failed(target, error)[/code] runs. Otherwise every node whose text changed is sent with
## [code]send_resolved_params[/code]; once every send has a reply, the agent gets one outcome:
## [code]on_failed(target, first_error)[/code] if the server rejected any update, else
## [code]on_applied(target)[/code]. An [code]AgentBusy[/code] reply marks the agent dirty and holds the outcome;
## the agent's next turn end ([method note_turn_ended]) refreshes it again. A newer refresh of the same agent
## supersedes an older one. No ticked field, or no text that changed, runs [code]on_applied[/code] at once.
## [br][br]
## [b]Target contract[/b] (duck-typed; the agent handle implements it, tests use a fake):
## [br]- [code]get_text_table() -> String[/code]: table passed to the provider with every Text ID;
## [br]- [code]get_text_asset_name() -> String[/code]: asset name used in Text ID errors;
## [br]- [code]get_baseline_node_names() -> PackedStringArray[/code]: nodes that have a params baseline;
## [br]- [code]get_node_params_baseline(node_name: String) -> TryllNodeParams[/code]: a deep copy of the node's
## current params, or null;
## [br]- [code]send_resolved_params(node_name: String, params: TryllNodeParams, on_complete: Callable)[/code]:
## sends already-resolved params (no second resolve, no client error for [code]AgentBusy[/code]) and calls
## [code]on_complete(error: TryllError)[/code] exactly once, now or later.
## [br][br]
## Callbacks: [code]on_failed: func(target: Object, error: TryllError)[/code] and
## [code]on_applied: func(target: Object)[/code]; an empty [Callable] is skipped. The provider is a
## [TryllTextProvider] or any object with [code]get_text(table, id)[/code].

const _TARGET_METHODS := [
	"get_text_table", "get_text_asset_name", "get_baseline_node_names", "get_node_params_baseline",
	"send_resolved_params",
]


class _Binding:
	extends RefCounted
	var dirty: bool = false
	var generation: int = 0


# target (Object) -> _Binding
var _by_target: Dictionary = {}


## Starts tracking [param target]. Null and already tracked targets are ignored.
func track(target: Object) -> void:
	if target == null or _by_target.has(target):
		return
	_by_target[target] = _Binding.new()


## True when [param target] is tracked.
func is_tracked(target: Object) -> bool:
	return target != null and _by_target.has(target)


## Stops tracking [param target]. A refresh of it that is still waiting reports nothing.
func forget(target: Object) -> void:
	if target != null:
		_by_target.erase(target)


## Stops tracking every target.
func forget_all() -> void:
	_by_target.clear()


## The tracked targets, in tracking order.
func tracked_targets() -> Array[Object]:
	var result: Array[Object] = []
	for target: Variant in _by_target:
		result.append(target)
	return result


## Refresh [param target] at its next turn end.
func mark_dirty(target: Object) -> void:
	var binding: _Binding = _binding_of(target)
	if binding != null:
		binding.dirty = true


## True when [param target] has an update that waits for its next turn end.
func has_pending(target: Object) -> bool:
	var binding: _Binding = _binding_of(target)
	return binding != null and binding.dirty


## Refreshes every tracked target, one after the other. Awaitable. Does nothing without a provider.
func refresh_all(provider: Object, on_failed: Callable, on_applied: Callable) -> void:
	if provider == null or _by_target.is_empty():
		return
	for target: Object in tracked_targets():
		await refresh(target, provider, on_failed, on_applied)


## A turn of [param target] ended: if an update came back [code]AgentBusy[/code], refresh that target again
## from its current baseline. Awaitable.
func note_turn_ended(target: Object, provider: Object, on_failed: Callable, on_applied: Callable) -> void:
	if not has_pending(target):
		return
	await refresh(target, provider, on_failed, on_applied)


## Refreshes [param target] from its current params baseline (see the class description). Awaitable; it
## returns once every update has been sent, not when the replies arrive.
func refresh(target: Object, provider: Object, on_failed: Callable, on_applied: Callable) -> void:
	if provider == null or target == null:
		return
	var binding: _Binding = _binding_of(target)
	if binding == null:
		return
	binding.dirty = false
	binding.generation += 1
	var generation := binding.generation

	var missing := _missing_methods(target)
	if not missing.is_empty():
		var bad := TryllError.make(TryllErrorCode.INVALID_PARAM_VALUE,
				"Localized text: the agent cannot be refreshed: it has no %s method." % ", ".join(missing))
		TryllLog.warning(bad.message)
		_call(on_failed, [target, bad])
		return

	# Scratch graph of baseline copies. Nothing is sent until every ticked field of every node resolved.
	var graph := TryllGraphDescription.new()
	graph.text_table = str(target.call("get_text_table"))
	var names: Variant = target.call("get_baseline_node_names")
	if names is PackedStringArray or names is Array:
		for name_value: Variant in names:
			var node_name := str(name_value)
			var copy: Variant = target.call("get_node_params_baseline", node_name)
			if not (copy is TryllNodeParams) or not TryllTextResolver.has_ticked_fields(copy):
				continue
			var node := TryllNodeDescription.new()
			node.node_name = node_name
			node.params = copy
			graph.nodes.append(node)
	if graph.nodes.is_empty():
		_call(on_applied, [target])
		return

	var result: TryllTextResolver.Result = await TryllTextResolver.resolve(
			graph, provider, str(target.call("get_text_asset_name")), true)

	# Forgotten, or a newer refresh of this target started while we waited.
	if not _is_current(target, binding, generation):
		return

	if not result.error.is_ok():
		TryllLog.warning(result.error.message)
		_call(on_failed, [target, result.error])
		return

	if result.live_nodes.is_empty():
		_call(on_applied, [target])
		return

	var state := {"remaining": result.live_nodes.size(), "busy": false, "first_error": TryllError.ok()}
	for live: Dictionary in result.live_nodes:
		var node_name: String = live["node_name"]
		var on_complete := func(error: TryllError) -> void:
			_on_send_complete(target, binding, generation, node_name, error, state, on_failed, on_applied)
		target.call("send_resolved_params", node_name, live["params"], on_complete)


func _on_send_complete(target: Object, binding: _Binding, generation: int, node_name: String, error: TryllError,
		state: Dictionary, on_failed: Callable, on_applied: Callable) -> void:
	var outcome: TryllError = error if error != null else TryllError.make(-1, "no reply")
	if outcome.code == TryllErrorCode.AGENT_BUSY:
		var current: _Binding = _binding_of(target)
		if current != null:
			current.dirty = true
		state["busy"] = true
	elif not outcome.is_ok():
		TryllLog.warning("Localized text: node '%s' was not updated: %s" % [node_name, outcome.message])
		if (state["first_error"] as TryllError).is_ok():
			state["first_error"] = outcome
	state["remaining"] = int(state["remaining"]) - 1
	if int(state["remaining"]) > 0 or bool(state["busy"]):
		return
	if not _is_current(target, binding, generation):
		return
	var first_error: TryllError = state["first_error"]
	if not first_error.is_ok():
		_call(on_failed, [target, first_error])
		return
	_call(on_applied, [target])


func _binding_of(target: Object) -> _Binding:
	if target == null:
		return null
	var binding: Variant = _by_target.get(target)
	return binding as _Binding if binding is _Binding else null


func _is_current(target: Object, binding: _Binding, generation: int) -> bool:
	var current: _Binding = _binding_of(target)
	return current != null and current == binding and generation == binding.generation


static func _missing_methods(target: Object) -> PackedStringArray:
	var missing := PackedStringArray()
	for method: String in _TARGET_METHODS:
		if not target.has_method(method):
			missing.append(method + "()")
	return missing


static func _call(callback: Callable, args: Array) -> void:
	if callback.is_valid():
		callback.callv(args)
