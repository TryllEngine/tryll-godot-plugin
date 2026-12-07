# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The Welcome window's one-question source survey ("Where did you hear about Tryll Engine?"): the ordered source
## ids, their labels and the person's answer state.
##
## The same survey as the Unity and Unreal Welcome windows. The state lives in the same user-global store as the licence
## acceptance and the install id ([code]TryllUserStore[/code], section [code]welcome[/code], key
## [constant KEY]), so the survey is asked once per person per computer, across projects and addon updates. Its
## value is [constant ANSWERED] or [constant SKIPPED]; no value means not asked yet.
## [br][br]
## [constant SOURCE_IDS] is the one list of the choices, in display order; each id is the stable value the
## [code]tryll.welcome.survey[/code] event sends ([code]tryll_install_telemetry.gd[/code]
## [code]report_survey[/code]), and its label is the UI contract copy
## [code]welcome_survey_source_<id>[/code]. There is no free-text answer. No editor classes.

const Licence := preload("res://addons/tryll/editor/install/tryll_licence.gd")
const Ui := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")

## [code]TryllUserStore[/code] section of the state (the licence's).
const SECTION := Licence.SECTION
## Key of the state.
const KEY := "welcome_survey"
## State after Send.
const ANSWERED := "answered"
## State after Skip.
const SKIPPED := "skipped"
## Prefix of a source's contract copy constant ([code]WELCOME_SURVEY_SOURCE_<ID>[/code]).
const LABEL_PREFIX := "WELCOME_SURVEY_SOURCE_"

## The source ids in display order. Each id is sent as is; never rename one.
const SOURCE_IDS: PackedStringArray = [
	"email",
	"search_engine",
	"ai_assistant",
	"reddit",
	"linkedin",
	"youtube",
	"discord",
	"colleague",
	"event",
	"tryll_colony",
	"other",
]


## The label of [param source_id] from the UI contract, or [code]""[/code] for an unknown id.
static func source_label(source_id: String) -> String:
	var value: Variant = (Ui as Script).get_script_constant_map().get(LABEL_PREFIX + source_id.to_upper(), "")
	return value if value is String else ""


## True when [param source_id] is one of [constant SOURCE_IDS].
static func is_source(source_id: String) -> bool:
	return SOURCE_IDS.has(source_id)


## The stored state: [constant ANSWERED], [constant SKIPPED] or [code]""[/code] (not asked yet).
static func state() -> String:
	var value: Variant = TryllUserStore.get_value(SECTION, KEY, "")
	return value if value is String else ""


## True when the person answered or skipped the survey on this computer.
static func is_done() -> bool:
	return not state().is_empty()


## True when the Welcome window shows the survey card: the licence is accepted ([param licence_accepted]) and the
## survey is not done.
static func should_show(licence_accepted: bool) -> bool:
	return licence_accepted and not is_done()


## Stores [param value] ([constant ANSWERED] or [constant SKIPPED]). Returns the store's result; a failure is
## logged as a warning and the card simply shows again next time.
static func save(value: String) -> Error:
	var err := TryllUserStore.set_value(SECTION, KEY, value)
	if err != OK:
		TryllLog.warning("Could not store the Welcome survey state (%s)." % error_string(err))
	return err


## Removes the stored state, so the survey is asked again (tests).
static func clear() -> Error:
	return TryllUserStore.erase_value(SECTION, KEY)
