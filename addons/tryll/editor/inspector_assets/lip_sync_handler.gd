# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Object handler for [TryllLipSync] (design 7.4 object table; spec 04 7.16, Unity
## [code]TryllLipSyncEditor[/code]).
##
## Above the stock rows, a warning box shows why the node's agent will send no viseme track
## ([method TryllLipSync.viseme_setup_problem]: no voice profile, or Emit Visemes off). The agent is the
## node [member TryllLipSync.agent] points at, else the parent node, as the runtime resolves it. The
## box is refreshed in place while the inspector is open.

const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")


## Adds the warning box and its watcher.
func parse_begin(plugin: Object, object: Object) -> void:
	var lip_sync := object as TryllLipSync
	if lip_sync == null:
		return
	var box := Util.message_box(problem_of(lip_sync), Util.Severity.WARNING, "TryllLipSyncProblem")
	plugin.call(&"add_custom_control", box)
	plugin.call(&"add_custom_control", Util.watch(Callable(), Callable(),
			func() -> void: Util.set_message(box, problem_of(lip_sync), Util.Severity.WARNING)))


## The viseme setup problem of [param lip_sync]'s agent, or [code]""[/code].
static func problem_of(lip_sync: TryllLipSync) -> String:
	return TryllLipSync.viseme_setup_problem(agent_of(lip_sync))


## The agent node of [param lip_sync]: [member TryllLipSync.agent] when set, else the parent (null when
## neither resolves).
static func agent_of(lip_sync: TryllLipSync) -> Node:
	if lip_sync == null or not is_instance_valid(lip_sync):
		return null
	if not lip_sync.agent.is_empty():
		return lip_sync.get_node_or_null(lip_sync.agent)
	return lip_sync.get_parent()
