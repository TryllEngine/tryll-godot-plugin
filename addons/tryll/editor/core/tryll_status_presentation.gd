# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Pure status model of the Tryll docks: owner phase + panel operation -> what the status bar shows.
##
## Port of Unity's [code]TryllStatusPresentation.cs[/code] and [code]TryllEditorOwnerPhase[/code]
## (spec 05 section 0.5, spec 04 sections 11 and 12). No UI and no editor classes: unit-tested headless.
## [br][br]
## A presentation is a [Dictionary] [code]{severity: Severity, caption: String, detail: String,
## action: ActionIntent}[/code]; [code]detail[/code] is [code]""[/code] when there is none. Render it with
## [code]editor/ui/tryll_status_bar.gd[/code]. Every caption comes from
## [code]tryll_editor_ui_contract.gd[/code].

const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")

## Phase of the shared editor connection that owns the dock's session.
enum OwnerPhase { IDLE, CONNECTING, CONFIGURING, READY, ERROR }
## Work the dock itself is doing (it does not change the owner phase).
enum PanelOperation { NONE, CREATING_AGENT, CREATING_VOICE_INPUT, REFRESHING, LISTING, WAITING, CAPTURING }
## The dock asking for a presentation.
enum EditorPanel { CHAT, MODEL_MANAGER, MEMORY, AGENT_LOG, DIALOG_LAB, KNOWLEDGE }
## Colour and cue of a presentation.
enum Severity { NEUTRAL, PROGRESS, SUCCESS, WARNING, ERROR }
## The button the status bar may offer.
enum ActionIntent { NONE, RETRY, START, STOP }


## A presentation dictionary.
static func make(severity: Severity, caption: String, detail: String = "", action: ActionIntent = ActionIntent.NONE) -> Dictionary:
	return {"severity": severity, "caption": caption, "detail": detail, "action": action}


## What the status bar shows for [param owner_phase] (with its [param owner_detail]), the dock's own
## [param local_op] and [param panel]. [param model_count] is used by the Model Manager's Ready caption.
## First match wins:
## [br]1. Agent Log while Idle: Neutral, [constant Contract.STATUS_AGENT_LOG_IDLE] (attach-only, never a start offer).
## [br]2. Error: Error, caption = detail or [constant Contract.STATUS_ERROR], action Retry (owner error beats local work).
## [br]3. A panel operation: its caption.
## [br]4. Connecting / Configuring: Progress, detail or the default caption; Ready: Success; else Neutral Idle.
static func compose(owner_phase: OwnerPhase, owner_detail: String, local_op: PanelOperation, panel: EditorPanel, model_count: int = 0) -> Dictionary:
	if panel == EditorPanel.AGENT_LOG and owner_phase == OwnerPhase.IDLE:
		return make(Severity.NEUTRAL, Contract.STATUS_AGENT_LOG_IDLE)

	if owner_phase == OwnerPhase.ERROR:
		return make(Severity.ERROR, owner_detail if not owner_detail.is_empty() else Contract.STATUS_ERROR, owner_detail, ActionIntent.RETRY)

	if local_op != PanelOperation.NONE:
		match local_op:
			PanelOperation.CREATING_AGENT:
				return make(Severity.PROGRESS, Contract.STATUS_CREATING_AGENT)
			PanelOperation.CREATING_VOICE_INPUT:
				return make(Severity.PROGRESS, Contract.STATUS_CREATING_VOICE_INPUT)
			PanelOperation.REFRESHING:
				return make(Severity.PROGRESS, Contract.STATUS_REFRESHING)
			PanelOperation.LISTING:
				return make(Severity.PROGRESS, Contract.STATUS_LISTING)
			PanelOperation.WAITING:
				return make(Severity.NEUTRAL, Contract.STATUS_WAITING)
			PanelOperation.CAPTURING:
				return make(Severity.PROGRESS, Contract.STATUS_CAPTURING)
			_:
				return make(Severity.NEUTRAL, Contract.STATUS_IDLE)

	match owner_phase:
		OwnerPhase.CONNECTING:
			return make(Severity.PROGRESS, owner_detail if not owner_detail.is_empty() else Contract.STATUS_CONNECTING)
		OwnerPhase.CONFIGURING:
			return make(Severity.PROGRESS, owner_detail if not owner_detail.is_empty() else Contract.STATUS_CONFIGURING)
		OwnerPhase.READY:
			if panel == EditorPanel.MODEL_MANAGER:
				return make(Severity.SUCCESS, Contract.format_ready_models(model_count))
			return make(Severity.SUCCESS, Contract.STATUS_READY)
	return make(Severity.NEUTRAL, Contract.STATUS_IDLE)


## Owner phase of a dock that does not own an editor session (attach-only, like the Agent Log), from the
## shared client's state: no client -> Idle; session ready -> Ready; connected -> Configuring; connect
## retries remaining -> Connecting; [param last_error] non-empty -> Error with that detail; else Idle.
## Returns [code]{phase: OwnerPhase, detail: String}[/code].
static func owner_phase_from_state(has_client: bool, session_ready: bool, connected: bool, retries_remaining: bool, last_error: String) -> Dictionary:
	if not has_client:
		return {"phase": OwnerPhase.IDLE, "detail": ""}
	if session_ready:
		return {"phase": OwnerPhase.READY, "detail": ""}
	if connected:
		return {"phase": OwnerPhase.CONFIGURING, "detail": ""}
	if retries_remaining:
		return {"phase": OwnerPhase.CONNECTING, "detail": ""}
	if not last_error.is_empty():
		return {"phase": OwnerPhase.ERROR, "detail": last_error}
	return {"phase": OwnerPhase.IDLE, "detail": ""}


## [method owner_phase_from_state] read from a [code]TryllClientNode[/code] (duck-typed: [code]is_session_ready()[/code],
## [code]is_connection_open()[/code], [code]has_connect_retries_remaining()[/code]; a missing method reads as false).
## A null or freed [param client] is "no client".
static func owner_phase_from_client(client: Object, last_error: String) -> Dictionary:
	if client == null or not is_instance_valid(client):
		return owner_phase_from_state(false, false, false, false, last_error)
	return owner_phase_from_state(
		true,
		_ask(client, &"is_session_ready"),
		_ask(client, &"is_connection_open"),
		_ask(client, &"has_connect_retries_remaining"),
		last_error)


## The status-bar button text of [param action] ("" for None).
static func action_text(action: ActionIntent) -> String:
	match action:
		ActionIntent.RETRY:
			return "Retry"
		ActionIntent.START:
			return "Start"
		ActionIntent.STOP:
			return "Stop"
	return ""


static func _ask(client: Object, method: StringName) -> bool:
	return client.has_method(method) and bool(client.call(method))
