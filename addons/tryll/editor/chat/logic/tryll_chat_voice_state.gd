# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Voice flags, voice sources and voice rules of the Tryll Chat dock (spec 05 section 1.4, master design 7.8).
##
## A port of Unity [code]TryllChatVoiceState[/code], [code]TryllChatVoiceUi[/code] and [code]TryllChatVoiceSource[/code],
## plus the pure voice rules the Unity window keeps inline (source labels, STT dropdown choices, the switch to the
## [code]Chat[/code] source, the tier badge text, the create config of the [code]Chat[/code] source). No microphone
## and no editor classes: the dock owns capture and calls these rules.
## [br][br]
## [b]Voice sources[/b] are the ints [constant SOURCE_OFF] (0), [constant SOURCE_CHAT] (1) and
## [constant SOURCE_COMPONENT] (2, [code]Actor component[/code]), kept as saved with no remapping (design 7.8). In
## Godot the editor owns the voice input for both voice sources, also without a running game, so sources 1 and 2
## behave alike in [method voice_controls_ready], [method can_begin_utterance] and [method mic_tooltip]. Unity's
## "Play Mode only" rule and banner are therefore not ported.
## [br][br]
## [b]Flags[/b] live in a [VoiceUi] object that the transition functions change in place (Unity passes the struct by
## [code]ref[/code]). [member VoiceUi.inline_capturing] is the Chat-owned mic path; [code]component_utterance_active[/code]
## parameters stay for parity and default to false.

## Voice Input dropdown value: no speech-to-text.
const SOURCE_OFF := 0
## Voice Input dropdown value: editor-owned STT with the model and mic chosen in Chat.
const SOURCE_CHAT := 1
## Voice Input dropdown value: STT configured by a TryllVoiceInput node (the agent's, or one dragged in).
const SOURCE_COMPONENT := 2
## Dropdown labels, indexed by source.
const SOURCE_LABELS: PackedStringArray = ["Off", "Chat", "Actor component"]

## Voice mode: hold the mic (or Ctrl+D) to record (Unity [code]VoiceMode.PushToTalk[/code]).
const MODE_PUSH_TO_TALK := 0
## Voice mode: click to start, the server ends each utterance on silence (Unity [code]VoiceMode.HandsFree[/code]).
const MODE_HANDS_FREE := 1
## Mode caret menu labels, indexed by mode.
const MODE_LABELS: PackedStringArray = ["Push-to-talk", "Hands-free"]

## Manifest registration: not registered ([code]TryllModelManifestEntry.REGISTRATION_NONE[/code]).
const REGISTRATION_NONE := 0
## Manifest registration: Experimental.
const REGISTRATION_EXPERIMENTAL := 1
## Manifest registration: Production.
const REGISTRATION_PRODUCTION := 2

## Start rejection when the source is Actor component and no TryllVoiceInput was resolved ([code]%s[/code] = the
## agent node's name).
const MISSING_COMPONENT := "No TryllVoiceInput on %s — add one or drag one here"
## Tooltip of the Voice Component slot.
const VOICE_COMPONENT_TOOLTIP := "Filled from the agent's node. Drag another TryllVoiceInput node to use that instead."
## Failure when the voice component names no STT model.
const COMPONENT_NO_STT_MODEL := "CreateVoiceInput failed: The voice component has no STT model."
## Mic tooltip when the voice controls are not ready.
const TOOLTIP_NOT_READY := "Voice not ready"
## Mic tooltip in push-to-talk mode.
const TOOLTIP_PUSH_TO_TALK := "Push-to-talk: hold to record (Ctrl+D)"
## Mic tooltip in hands-free mode while it runs.
const TOOLTIP_HANDS_FREE_STOP := "Hands-free: click to stop"
## Mic tooltip in hands-free mode while it is off.
const TOOLTIP_HANDS_FREE_START := "Hands-free: click to start"
## Label of the system-default entry of the Mic Device dropdown.
const DEFAULT_MIC_DEVICE_LABEL := "Default (system)"
## Longest utterance Chat asks for, in milliseconds.
const MAX_UTTERANCE_MS := 60000
## VAD threshold of the Chat source.
const CHAT_VAD_THRESHOLD := 0.5
## VAD minimum silence of the Chat source, in milliseconds.
const CHAT_VAD_MIN_SILENCE_MS := 1000
## VAD speech padding of the Chat source, in milliseconds.
const CHAT_VAD_SPEECH_PAD_MS := 250
## Mic stall time before capture is restarted, in milliseconds.
const STALL_RESTART_MS := 2000
## Log line when mic capture stalls.
const STALL_WARNING := "[Tryll Voice] Mic capture stalled — restarting"


## Transient voice-UI flags (Unity [code]TryllChatVoiceUi[/code]).
class VoiceUi:
	extends RefCounted

	## The push-to-talk control is held.
	var ptt_held: bool = false
	## Hands-free mode is running.
	var hands_free_active: bool = false
	## end_utterance was sent; waiting for the UtteranceFinal transcript.
	var awaiting_utterance_final: bool = false
	## begin_utterance was sent and not acknowledged yet.
	var voice_begin_in_flight: bool = false
	## The Chat-owned mic capture is running.
	var inline_capturing: bool = false
	## The live partial transcript.
	var partial: String = ""

	## A copy with the same flags.
	func clone() -> VoiceUi:
		var copy := VoiceUi.new()
		copy.ptt_held = ptt_held
		copy.hands_free_active = hands_free_active
		copy.awaiting_utterance_final = awaiting_utterance_final
		copy.voice_begin_in_flight = voice_begin_in_flight
		copy.inline_capturing = inline_capturing
		copy.partial = partial
		return copy

	## The flags as a Dictionary (tests, debugging).
	func to_dictionary() -> Dictionary:
		return {
			"ptt_held": ptt_held,
			"hands_free_active": hands_free_active,
			"awaiting_utterance_final": awaiting_utterance_final,
			"voice_begin_in_flight": voice_begin_in_flight,
			"inline_capturing": inline_capturing,
			"partial": partial,
		}


## [param saved] when it is a known source (0, 1 or 2), else [constant SOURCE_OFF]. A saved 2 stays 2.
static func clamp_source(saved: int) -> int:
	if saved < SOURCE_OFF or saved > SOURCE_COMPONENT:
		return SOURCE_OFF
	return saved


## The source of a config saved before the selector existed: voice off -> Off; on with a voice component
## reference -> Actor component; on without one -> Chat.
static func from_legacy(enable_voice: bool, had_component_ref: bool) -> int:
	if not enable_voice:
		return SOURCE_OFF
	return SOURCE_COMPONENT if had_component_ref else SOURCE_CHAT


## True when [param source] uses speech-to-text (Chat or Actor component).
static func is_voice_enabled(source: int) -> bool:
	return source == SOURCE_CHAT or source == SOURCE_COMPONENT


## The dropdown label of [param source] (an unknown value reads as [code]Off[/code]).
static func source_label(source: int) -> String:
	return SOURCE_LABELS[clamp_source(source)]


## The source of dropdown [param label], or -1 when the label is unknown.
static func parse_source_label(label: String) -> int:
	return SOURCE_LABELS.find(label)


## The voice node Chat uses: the dragged-in [param component_override] when set, else [param sibling] (the node
## [code]TryllVoiceInputConfig.find_for_agent[/code] found for the agent).
static func resolve_component(component_override: Object, sibling: Object) -> Object:
	return component_override if component_override != null else sibling


## True while a voice turn occupies the input lane: capturing, waiting for the final transcript, a begin in
## flight, or an active component utterance.
static func is_recording(ui: VoiceUi, component_utterance_active: bool = false) -> bool:
	return ui.inline_capturing or ui.awaiting_utterance_final or ui.voice_begin_in_flight or component_utterance_active


## True when the mic button is painted as recording: capturing, hands-free running, push-to-talk held, or an
## active component utterance.
static func is_mic_highlighted(ui: VoiceUi, component_utterance_active: bool = false) -> bool:
	return ui.inline_capturing or ui.hands_free_active or ui.ptt_held or component_utterance_active


## True when a new utterance may begin: [param voice_source] uses voice (Chat and Actor component alike), no
## utterance is active, none is awaiting its final transcript and no begin is in flight.
static func can_begin_utterance(ui: VoiceUi, utterance_active: bool, voice_source: int = SOURCE_CHAT) -> bool:
	if not is_voice_enabled(voice_source):
		return false
	return not utterance_active and not ui.awaiting_utterance_final and not ui.voice_begin_in_flight


## True when the mic and mode controls are usable: [param voice_source] uses voice (Chat and Actor component
## alike), Chat is Ready, a valid voice handle exists and no turn is busy.
static func voice_controls_ready(voice_source: int, ready: bool, has_voice: bool, turn_busy: bool) -> bool:
	return is_voice_enabled(voice_source) and ready and not turn_busy and has_voice


## True when the Ctrl+D push-to-talk key may start recording: controls ready, push-to-talk mode, and the key is
## not already held nor an utterance awaiting its final.
static func can_press_ptt_key(ui: VoiceUi, voice_source: int, ready: bool, has_voice: bool, turn_busy: bool,
		mode: int) -> bool:
	return voice_controls_ready(voice_source, ready, has_voice, turn_busy) and mode == MODE_PUSH_TO_TALK \
		and not ui.ptt_held and not ui.awaiting_utterance_final


## The mic button tooltip: "" with voice off; [constant TOOLTIP_NOT_READY] when the controls are not ready; then
## the push-to-talk or hands-free hint.
static func mic_tooltip(voice_source: int, voice_ready: bool, mode: int, hands_free_active: bool) -> String:
	if not is_voice_enabled(voice_source):
		return ""
	if not voice_ready:
		return TOOLTIP_NOT_READY
	if mode == MODE_PUSH_TO_TALK:
		return TOOLTIP_PUSH_TO_TALK
	return TOOLTIP_HANDS_FREE_STOP if hands_free_active else TOOLTIP_HANDS_FREE_START


## [param saved] when it is a known voice mode, else [constant MODE_PUSH_TO_TALK].
static func clamp_mode(saved: int) -> int:
	return saved if saved == MODE_PUSH_TO_TALK or saved == MODE_HANDS_FREE else MODE_PUSH_TO_TALK


## Push-to-talk pressed: held, partial cleared.
static func on_ptt_press(ui: VoiceUi) -> void:
	ui.ptt_held = true
	ui.partial = ""


## A component utterance began: partial cleared.
static func on_component_begin(ui: VoiceUi) -> void:
	ui.partial = ""


## begin_utterance was queued on the Chat-owned path (set before the call, so a typed send cannot slip in).
static func on_inline_begin_queued(ui: VoiceUi) -> void:
	ui.partial = ""
	ui.voice_begin_in_flight = true


## begin_utterance failed: begin, held, awaiting, capturing and partial cleared.
static func on_begin_failed(ui: VoiceUi) -> void:
	ui.voice_begin_in_flight = false
	ui.ptt_held = false
	ui.awaiting_utterance_final = false
	ui.inline_capturing = false
	ui.partial = ""


## begin_utterance was acknowledged.
static func on_inline_begin_acked(ui: VoiceUi) -> void:
	ui.voice_begin_in_flight = false


## end_utterance was sent: released, awaiting the final transcript.
static func on_end_committed(ui: VoiceUi) -> void:
	ui.ptt_held = false
	ui.awaiting_utterance_final = true


## end_utterance failed: held, awaiting, begin and partial cleared.
static func on_end_failed(ui: VoiceUi) -> void:
	ui.ptt_held = false
	ui.awaiting_utterance_final = false
	ui.voice_begin_in_flight = false
	ui.partial = ""


## The utterance was cancelled: every transient flag cleared; hands-free mode is left to the caller.
static func on_cancel(ui: VoiceUi) -> void:
	ui.ptt_held = false
	ui.awaiting_utterance_final = false
	ui.voice_begin_in_flight = false
	ui.inline_capturing = false
	ui.partial = ""


## Chat stopped: [method on_cancel] and hands-free off.
static func on_stop(ui: VoiceUi) -> void:
	on_cancel(ui)
	ui.hands_free_active = false


## The UtteranceFinal transcript arrived: awaiting, held and partial cleared.
static func on_utterance_final(ui: VoiceUi) -> void:
	ui.awaiting_utterance_final = false
	ui.ptt_held = false
	ui.partial = ""


## A voice error: same as [method on_stop].
static func on_voice_error(ui: VoiceUi) -> void:
	on_stop(ui)


## The STT Model dropdown names: [param registered] (manifest models of type [code]stt[/code]) plus
## [param saved] when it is set and not among them.
static func stt_dropdown_names(registered: PackedStringArray, saved: String) -> PackedStringArray:
	var names := registered.duplicate()
	if not saved.is_empty() and not names.has(saved):
		names.append(saved)
	return names


## The STT Model dropdown choices: [method stt_dropdown_names], or one empty choice when that is empty.
static func stt_dropdown_choices(registered: PackedStringArray, saved: String) -> PackedStringArray:
	var names := stt_dropdown_names(registered, saved)
	if names.is_empty():
		names.append("")
	return names


## True when the Chat source can be chosen: the manifest has an STT model, or a name is saved.
static func can_enable_chat_source(registered: PackedStringArray, saved: String) -> bool:
	return registered.size() > 0 or not saved.is_empty()


## The outcome of switching the dropdown to [param source]: [code]{allowed: bool, stt_model_name: String}[/code].
## Chat is refused (the dropdown snaps back) when [method can_enable_chat_source] is false; when allowed it keeps
## [param saved] if registered, else picks the first registered STT model. Other sources are always allowed and
## keep [param saved].
static func choose_source(source: int, registered: PackedStringArray, saved: String) -> Dictionary:
	if source != SOURCE_CHAT:
		return {"allowed": true, "stt_model_name": saved}
	if not can_enable_chat_source(registered, saved):
		return {"allowed": false, "stt_model_name": saved}
	var chosen := saved
	if (chosen.is_empty() or not registered.has(chosen)) and registered.size() > 0:
		chosen = registered[0]
	return {"allowed": true, "stt_model_name": chosen}


## The tier badge text of a manifest registration: [code]Production[/code], [code]Experimental[/code] or
## [code]Unregistered[/code].
static func tier_label(registration: int) -> String:
	match registration:
		REGISTRATION_PRODUCTION:
			return "Production"
		REGISTRATION_EXPERIMENTAL:
			return "Experimental"
	return "Unregistered"


## The tier badge theme role of a registration: [code]ok[/code], [code]warn[/code] or [code]faint[/code].
static func tier_role(registration: int) -> String:
	match registration:
		REGISTRATION_PRODUCTION:
			return "ok"
		REGISTRATION_EXPERIMENTAL:
			return "warn"
	return "faint"


## The [code]create_voice_input[/code] config of the Chat source (design 4.7 keys): the trimmed STT name, the mic
## rate, mono 16-bit, VAD 0.5 / 1000 ms / 250 ms.
static func chat_voice_config(stt_model_name: String, sample_rate: int) -> Dictionary:
	return {
		"model_name": stt_model_name.strip_edges(),
		"sample_rate": sample_rate,
		"channels": 1,
		"bits_per_sample": 16,
		"vad_threshold": CHAT_VAD_THRESHOLD,
		"vad_min_silence_ms": CHAT_VAD_MIN_SILENCE_MS,
		"vad_speech_pad_ms": CHAT_VAD_SPEECH_PAD_MS,
	}


## The begin_utterance options: for the Actor component source the node's [code]utterance[/code] values from
## [param component_config] ([code]TryllVoiceInputConfig.from_node[/code]); otherwise
## [code]{auto_finish_on_silence: param, max_utterance_ms: 60000}[/code] (push-to-talk passes false, hands-free true).
static func utterance_options(voice_source: int, auto_finish_on_silence: bool,
		component_config: Dictionary = {}) -> Dictionary:
	if voice_source == SOURCE_COMPONENT and component_config.get("utterance") is Dictionary:
		var utterance: Dictionary = component_config["utterance"]
		return {
			"auto_finish_on_silence": bool(utterance.get("auto_finish_on_silence", auto_finish_on_silence)),
			"max_utterance_ms": int(utterance.get("max_utterance_ms", MAX_UTTERANCE_MS)),
		}
	return {"auto_finish_on_silence": auto_finish_on_silence, "max_utterance_ms": MAX_UTTERANCE_MS}


## The create failure of an Actor component config: [constant COMPONENT_NO_STT_MODEL] when its
## [code]model_name[/code] is empty, else "".
static func component_config_error(component_config: Dictionary) -> String:
	if str(component_config.get("model_name", "")).strip_edges().is_empty():
		return COMPONENT_NO_STT_MODEL
	return ""


## The failure text of a CreateVoiceInput error [param message].
static func create_voice_input_failed(message: String) -> String:
	return "CreateVoiceInput failed: %s" % message


## The Start rejection when the Actor component source has no TryllVoiceInput for [param agent_name].
static func missing_component_message(agent_name: String) -> String:
	return MISSING_COMPONENT % agent_name


## [param sample] clamped to [-1, 1] and scaled to int16 ([code]round(s * 32767)[/code]).
static func to_pcm16(sample: float) -> int:
	return roundi(clampf(sample, -1.0, 1.0) * 32767.0)
