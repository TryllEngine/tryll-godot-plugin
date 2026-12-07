# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Folds turns of the projected timeline (spec 06 1.5, "Turn collapse").
##
## A port of Unity [code]AgentLogTurnCollapse[/code] and [code]AgentLogTurnCollapseState[/code]. [method apply] walks
## the rows and takes each maximal run of consecutive rows with the same turn as one collapse unit: a run of one
## row cannot collapse; a collapsed run shows only its first row with the suffix [code]"  ·  N events"[/code]; an
## expanded run shows a header and its body rows. A row of another turn in between splits a turn into several
## runs that share one override. Output rows are clones, so the projection result is never changed.
## [br][br]
## [State] keeps the session-local overrides: the chevron turns the current look into a sticky
## [constant FORCED_EXPANDED] or [constant FORCED_COLLAPSED]; without an override a run is collapsed when
## "Collapse Completed" is on and the run holds a terminal row.

const RowProjection := preload("res://addons/tryll/editor/agent_log/core/agent_log_projection.gd")

## No override: the Collapse Completed toggle decides.
const OVERRIDE_NONE := 0
## The user expanded the turn.
const FORCED_EXPANDED := 1
## The user collapsed the turn.
const FORCED_COLLAPSED := 2


## Session-local per-turn collapse overrides (Unity [code]AgentLogTurnCollapseState[/code]).
class State:
	extends RefCounted

	var _overrides: Dictionary = {}  # turn id -> override

	## Forgets every override (Clear in the toolbar).
	func clear() -> void:
		_overrides.clear()

	## The override of [param turn] ([constant OVERRIDE_NONE] for none or for no turn).
	func get_override(turn: String) -> int:
		if turn.is_empty():
			return OVERRIDE_NONE
		return int(_overrides.get(turn, OVERRIDE_NONE))

	## True when a run of [param turn] is drawn collapsed. [param turn_complete]: the run holds a terminal row.
	func is_collapsed(turn: String, turn_complete: bool, collapse_completed_turns: bool) -> bool:
		if turn.is_empty():
			return false
		match get_override(turn):
			FORCED_EXPANDED:
				return false
			FORCED_COLLAPSED:
				return true
		return collapse_completed_turns and turn_complete

	## The chevron: turns the current look of [param turn] into a sticky override.
	func toggle(turn: String, currently_collapsed: bool) -> void:
		if turn.is_empty():
			return
		_overrides[turn] = FORCED_EXPANDED if currently_collapsed else FORCED_COLLAPSED


## The visible rows of [param rows] (projected rows) under [param state]. With a null [param state] the rows are
## returned as they are.
static func apply(rows: Array, state: State, collapse_completed_turns: bool) -> Array[RowProjection.Row]:
	var output: Array[RowProjection.Row] = []
	if rows.is_empty() or state == null:
		for row: RowProjection.Row in rows:
			output.append(row)
		return output
	var index := 0
	while index < rows.size():
		var row: RowProjection.Row = rows[index]
		if row == null or not row.has_turn():
			if row != null:
				output.append(_clone_with(row, false, false, 0))
			index += 1
			continue
		var start := index
		var end := index + 1
		while end < rows.size() and rows[end] != null and (rows[end] as RowProjection.Row).turn == row.turn:
			end += 1
		var count := end - start
		var complete := false
		for i in range(start, end):
			if (rows[i] as RowProjection.Row).is_turn_terminal:
				complete = true
				break
		var can_collapse := count > 1
		var collapsed := can_collapse and state.is_collapsed(row.turn, complete, collapse_completed_turns)
		if not can_collapse:
			output.append(_clone_with(rows[start], false, false, 0))
		elif collapsed:
			output.append(_clone_with(rows[start], true, true, count - 1))
		else:
			output.append(_clone_with(rows[start], true, false, 0))
			for i in range(start + 1, end):
				output.append(_clone_with(rows[i], false, false, 0))
		index = end
	return output


## The summary of a collapsed header: [code]"<summary>  ·  <count> events"[/code].
static func collapsed_summary(summary: String, event_count: int) -> String:
	return "%s  ·  %d events" % [summary, event_count]


static func _clone_with(source: RowProjection.Row, can_collapse: bool, collapsed: bool, hidden_body: int) -> RowProjection.Row:
	var copy := source.clone()
	if collapsed and hidden_body > 0:
		copy.summary_text = collapsed_summary(source.summary_text, hidden_body + 1)
	copy.can_collapse_turn = can_collapse
	copy.is_turn_collapsed = collapsed
	copy.hidden_body_count = hidden_body
	return copy
