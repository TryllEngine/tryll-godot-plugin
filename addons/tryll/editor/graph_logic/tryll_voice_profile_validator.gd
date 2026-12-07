# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Checks of a [TryllVoiceProfile] that can be made in the editor (Unity
## [code]TryllWorkflowValidator.ValidateVoiceProfile[/code], spec 04 6.2).
##
## Mirrors the server where it can: required model, value ranges, delivery-mode names, text limits,
## clip paths and, when the catalog declares the model's TTS capabilities, every field the model
## cannot use. [method validate_voice_profile] reads those inputs from the project (offline model
## catalog, model manifest languages, storage root); [method validate_voice_profile_data] takes them
## as arguments. Every message starts with [code]Voice profile '<label>'[/code].
## [br][br]
## A capabilities dictionary has the keys of the server's [code]TtsCapabilitiesInfo[/code]:
## [code]voice_description, delivery_instruction, reference_voice, speed, language_per_call,
## expressiveness, loudness[/code] (bool), [code]num_speakers[/code] (int),
## [code]voice_presets[/code], [code]inline_tags[/code] and [code]emotions[/code]
## ([code][{name, guide}][/code]). Missing keys read as false / 0 / empty.

const Issue := preload("res://addons/tryll/editor/graph_logic/tryll_validation_issue.gd")
const Catalog := preload("res://addons/tryll/editor/graph_logic/tryll_model_catalog_file.gd")
const Env := preload("res://addons/tryll/editor/graph_logic/tryll_logic_env.gd")

## Largest voice description or delivery instruction, in UTF-8 bytes.
const MAX_VOICE_TEXT_BYTES := 1024
## Message of a validation run that found nothing (after the label).
const OK_SUFFIX := ": OK — no issues found."


## Validates [param profile] with the project's inputs: catalog capabilities of its TTS model
## ([method TryllModelCatalogFile.try_get_tts_capabilities]), the languages the project manifest
## declares for the model and the storage root. Null gives no issues.
static func validate_voice_profile(profile: TryllVoiceProfile) -> Array:
	if profile == null:
		return []
	var caps: Variant = Catalog.try_get_tts_capabilities(profile.tts_model_name)
	var languages := PackedStringArray()
	if not profile.tts_model_name.is_empty():
		var manifest := Env.manifest()
		if manifest != null:
			languages = manifest.languages_of(profile.tts_model_name)
	return validate_voice_profile_data(profile, asset_label(profile), caps, Env.storage_root(), languages)


## Validates [param data] under the name [param label]. [param caps] is the model's capabilities
## dictionary, or [code]null[/code] when unknown (those checks are skipped). [param storage_root]
## empty skips the clip existence check; [param declared_languages] empty skips the language check.
static func validate_voice_profile_data(data: TryllVoiceProfile, label: String, caps: Variant = null,
		storage_root: String = "", declared_languages: PackedStringArray = PackedStringArray()) -> Array:
	var issues: Array = []
	var who := "Voice profile '%s'" % label
	if data == null:
		issues.append(Issue.new(Issue.Level.ERROR, "%s has no data." % who))
		return issues
	var err := func(message: String) -> void: issues.append(Issue.new(Issue.Level.ERROR, "%s: %s" % [who, message]))
	var warn := func(message: String) -> void: issues.append(Issue.new(Issue.Level.WARNING, "%s: %s" % [who, message]))

	if data.tts_model_name.is_empty():
		err.call("Tts Model Name is required (there is no default TTS model).")
	if data.speaker_id < 0:
		err.call("Speaker Id %d must be 0 or more." % data.speaker_id)
	if data.speed < 0.1 or data.speed > 3.0:
		err.call("Speed %s is outside 0.1-3.0." % format_number(data.speed))
	if data.expressiveness < 0.0 or data.expressiveness > 2.0:
		err.call("Expressiveness %s is outside 0.0-2.0." % format_number(data.expressiveness))
	if data.loudness < 0.1 or data.loudness > 2.0:
		err.call("Loudness %s is outside 0.1-2.0." % format_number(data.loudness))
	if not (data.sentence_gap_ms >= 0.0 and data.sentence_gap_ms <= 2000.0):
		err.call("Sentence Gap %s ms is outside 0-2000." % format_number(data.sentence_gap_ms))
	if not data.lang.is_empty() and not declared_languages.is_empty() \
			and not declared_languages.has(TryllLanguages.language_of(data.lang)):
		err.call("Lang '%s' is not a language '%s' speaks (%s). Agent creation fails otherwise." \
				% [data.lang, data.tts_model_name, ", ".join(declared_languages)])
	var description_problem := check_voice_text(data.voice_description, "Voice Description")
	if not description_problem.is_empty():
		err.call(description_problem)

	# Delivery modes.
	var mode_names := {}
	for i in data.delivery_modes.size():
		var mode := data.delivery_modes[i]
		if mode == null:
			continue
		var mw := ("mode #%d" % i) if mode.mode_name.is_empty() else ("mode '%s'" % mode.mode_name)
		if not TryllVoiceProfile.is_valid_mode_name(mode.mode_name):
			err.call("%s: name must be 1-32 characters of a-z, 0-9 and '_'." % mw)
		elif mode.mode_name == TryllVoiceProfile.NEUTRAL_MODE:
			err.call("'neutral' is built in and cannot be defined as a delivery mode.")
		elif mode_names.has(mode.mode_name):
			err.call("%s is defined more than once." % mw)
		else:
			mode_names[mode.mode_name] = true
		if mode.speed_scale < 0.5 or mode.speed_scale > 2.0:
			err.call("%s: Speed Scale %s is outside 0.5-2.0." % [mw, format_number(mode.speed_scale)])
		if mode.expressiveness > 2.0:
			err.call("%s: Expressiveness %s is above 2.0." % [mw, format_number(mode.expressiveness)])
		if mode.loudness_scale < 0.5 or mode.loudness_scale > 2.0:
			err.call("%s: Loudness Scale %s is outside 0.5-2.0." % [mw, format_number(mode.loudness_scale)])
		if mode.sentence_gap_ms > 2000.0 or is_nan(mode.sentence_gap_ms):
			err.call("%s: Sentence Gap %s ms is above 2000 (-1 = the profile's)." % [mw, format_number(mode.sentence_gap_ms)])
		var instruction_problem := check_voice_text(mode.instruction, "%s Instruction" % mw)
		if not instruction_problem.is_empty():
			err.call(instruction_problem)
	if not data.default_delivery_mode.is_empty() and data.default_delivery_mode != TryllVoiceProfile.NEUTRAL_MODE \
			and not mode_names.has(data.default_delivery_mode):
		err.call("Default Delivery Mode '%s' is not one of the profile's delivery modes." % data.default_delivery_mode)

	# Clip paths.
	for clip: Dictionary in data.reference_clips():
		var owner: String = clip["owner"]
		var path: String = clip["path"]
		if _is_absolute(path):
			err.call("%s has an absolute path '%s'; it must be relative to the storage root." % [owner, path])
			continue
		if path.contains(".."):
			err.call("%s path '%s' contains '..'; directory traversal is not allowed." % [owner, path])
			continue
		if not storage_root.is_empty() and not FileAccess.file_exists(storage_root.path_join(path)):
			warn.call("%s: file '%s' not found under storage root '%s'." % [owner, path, storage_root])

	# Capabilities of the model (catalog), mirroring the server's InvalidVoiceProfile rules.
	if caps is Dictionary and not data.tts_model_name.is_empty():
		var c: Dictionary = caps
		var model := "'%s'" % data.tts_model_name
		var num_speakers := int(c.get("num_speakers", 0))
		if num_speakers > 0 and data.speaker_id >= num_speakers:
			err.call("Speaker Id %d is out of range; %s has %d speaker(s)." % [data.speaker_id, model, num_speakers])
		if not _cap(c, "speed") and not is_equal_approx(data.speed, 1.0):
			err.call("%s has no speed control; Speed must stay 1.0." % model)
		if not _cap(c, "reference_voice") and not data.reference_voice.is_empty():
			err.call("%s cannot clone a voice; clear Reference Voice." % model)
		if not _cap(c, "voice_description") and not data.voice_description.is_empty():
			err.call("%s does not take a voice description; clear Voice Description." % model)
		if not _cap(c, "language_per_call") and not data.lang.is_empty():
			err.call("%s has a fixed language; clear Lang." % model)
		if not _cap(c, "loudness") and not is_equal_approx(data.loudness, 1.0):
			err.call("%s has no loudness control; Loudness must stay 1.0." % model)
		var emotions := _emotion_names(c)
		for mode: TryllDeliveryMode in data.delivery_modes:
			if mode == null:
				continue
			var mw := "mode '%s'" % mode.mode_name
			if not _cap(c, "reference_voice") and not mode.reference_voice.is_empty():
				err.call("%s: %s cannot clone a voice; clear Reference Voice." % [mw, model])
			if not _cap(c, "delivery_instruction") and not mode.instruction.is_empty():
				err.call("%s: %s does not take a delivery instruction; clear Instruction." % [mw, model])
			if not _cap(c, "speed") and not is_equal_approx(mode.speed_scale, 1.0):
				err.call("%s: %s has no speed control; Speed Scale must stay 1.0." % [mw, model])
			if not _cap(c, "expressiveness") and mode.expressiveness >= 0.0:
				err.call("%s: %s has no expressiveness control; set Expressiveness to -1." % [mw, model])
			if not _cap(c, "loudness") and not is_equal_approx(mode.loudness_scale, 1.0):
				err.call("%s: %s has no loudness control; Loudness Scale must stay 1.0." % [mw, model])
			if not mode.emotion.is_empty():
				if emotions.is_empty():
					err.call("%s: %s has no emotion control; clear Emotion." % [mw, model])
				elif not emotions.has(mode.emotion):
					err.call("%s: '%s' is not one of %s's emotions." % [mw, mode.emotion, model])
	return issues


## The server's text rule for descriptions and instructions: [code]""[/code] when [param text] is
## fine, else the message for [param field]. Over 1024 UTF-8 bytes; a quote, [code]<[/code] or
## [code]>[/code]; a control character other than tab, CR and LF. Only the first character problem
## is reported.
static func check_voice_text(text: String, field: String) -> String:
	if text.is_empty():
		return ""
	if text.to_utf8_buffer().size() > MAX_VOICE_TEXT_BYTES:
		return "%s is longer than 1024 bytes." % field
	for i in text.length():
		var c := text.unicode_at(i)
		if c == 0x22 or c == 0x3C or c == 0x3E:
			return "%s must not contain '\"', '<' or '>'." % field
		if _is_control(c) and c != 0x09 and c != 0x0D and c != 0x0A:
			return "%s must not contain control characters (tab and line breaks are allowed)." % field
	return ""


## A number as .NET prints a float: whole values without a fraction ([code]4[/code]), others in the
## shortest form ([code]0.05[/code]), [code]NaN[/code] for NaN.
static func format_number(value: float) -> String:
	if is_nan(value):
		return "NaN"
	if is_inf(value):
		return "Infinity" if value > 0.0 else "-Infinity"
	if value == floorf(value) and absf(value) < 1e15:
		return str(int(value))
	return str(value)


## Name shown for a resource in messages: its [member Resource.resource_name], else its file name
## without extension, else [code]""[/code].
static func asset_label(resource: Resource) -> String:
	if resource == null:
		return ""
	if not resource.resource_name.is_empty():
		return resource.resource_name
	return resource.resource_path.get_file().get_basename()


## The log lines of a voice-profile validation (Unity "Validate Workflow" on a profile):
## [code][{level, text}][/code] without the [code][Tryll][/code] prefix; one info line
## ([code]level = -1[/code]) when there are no issues.
static func report_lines(issues: Array, profile_name: String) -> Array[Dictionary]:
	var lines: Array[Dictionary] = []
	if issues.is_empty():
		lines.append({"level": -1, "text": "Voice profile '%s'%s" % [profile_name, OK_SUFFIX]})
		return lines
	for issue: Variant in issues:
		lines.append({"level": int(issue.level), "text": str(issue.message)})
	return lines


## Logs [method report_lines] through [TryllLog].
static func report(issues: Array, profile_name: String) -> void:
	for line: Dictionary in report_lines(issues, profile_name):
		match int(line["level"]):
			Issue.Level.ERROR:
				TryllLog.error(line["text"])
			Issue.Level.WARNING:
				TryllLog.warning(line["text"])
			_:
				TryllLog.info(line["text"])


static func _cap(caps: Dictionary, key: String) -> bool:
	return bool(caps.get(key, false))


static func _emotion_names(caps: Dictionary) -> PackedStringArray:
	var result := PackedStringArray()
	var listed: Variant = caps.get("emotions", [])
	if listed is Array:
		for emotion: Variant in listed:
			if emotion is Dictionary:
				result.append(str(emotion.get("name", "")))
			elif emotion is String:
				result.append(emotion)
	return result


static func _is_absolute(path: String) -> bool:
	if path.is_empty():
		return false
	if path[0] == "/" or path[0] == "\\":
		return true
	return path.length() >= 2 and path[1] == ":"


# .NET char.IsControl: U+0000-U+001F and U+007F-U+009F.
static func _is_control(c: int) -> bool:
	return c <= 0x1F or (c >= 0x7F and c <= 0x9F)
