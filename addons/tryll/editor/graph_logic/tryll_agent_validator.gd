# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Checks of an agent node's workflow and voice pairing (Unity
## [code]TryllWorkflowValidator.ValidateAgentComponent[/code], spec 04 6.1).
##
## A workflow with a speaking node (Speak, GenerateAndSpeak) and no voice profile is an error, as
## the server's AgentVoiceRequired. An assigned profile is checked with the voice-profile validator,
## and a voice-delivery override must name a mode the profile defines.
## [br][br]
## The agent is read duck-typed through its exported properties ([code]workflow[/code],
## [code]voice[/code], [code]override_voice_delivery[/code], [code]voice_delivery[/code]), so a scene
## node that is not running, or any object with those properties, can be checked.

const Issue := preload("res://addons/tryll/editor/graph_logic/tryll_validation_issue.gd")
const VoiceValidator := preload("res://addons/tryll/editor/graph_logic/tryll_voice_profile_validator.gd")


## Every finding for [param component] (a [code]TryllAgent[/code] node or an object with the same
## properties). Null gives no issues. A speaking workflow without a voice reports only that error.
static func validate_agent_component(component: Object) -> Array:
	var issues: Array = []
	if component == null:
		return issues
	var workflow := component.get("workflow") as TryllWorkflow
	var graph: TryllGraphDescription = workflow.graph if workflow != null else null
	var speaks := TryllNodeMeta.graph_uses_tts(graph)
	var voice := component.get("voice") as TryllVoiceProfile
	if speaks and voice == null:
		issues.append(Issue.new(Issue.Level.ERROR,
				"Workflow '%s' speaks (Speak / GenerateAndSpeak) but no Voice profile is assigned. Agent creation fails with AgentVoiceRequired. New Resource ▸ TryllVoiceProfile, then assign it as Voice."
				% VoiceValidator.asset_label(workflow)))
		return issues
	if voice != null:
		issues.append_array(VoiceValidator.validate_voice_profile(voice))
	if voice != null and bool(component.get("override_voice_delivery")):
		var delivery: Variant = component.get("voice_delivery")
		var mode := normalize_voice_delivery("" if delivery == null else str(delivery))
		var defined := mode.is_empty()
		if not defined:
			for delivery_mode: TryllDeliveryMode in voice.delivery_modes:
				if delivery_mode != null and delivery_mode.mode_name == mode:
					defined = true
					break
		if not defined:
			issues.append(Issue.new(Issue.Level.ERROR,
					"Voice Delivery override '%s' is not defined by Voice profile '%s'." % [mode, VoiceValidator.asset_label(voice)]))
	return issues


## [param mode] with the built-in [code]neutral[/code] mapped to [code]""[/code] (Unity
## [code]NormalizeVoiceDelivery[/code]).
static func normalize_voice_delivery(mode: String) -> String:
	return "" if mode == TryllVoiceProfile.NEUTRAL_MODE else mode
