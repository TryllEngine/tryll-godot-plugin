# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Godot export of the cross-engine editor UI contract [code]tryll/schema/editor_ui.json[/code].
##
## Hand-written like Unity's [code]TryllEditorUiContract.cs[/code]. Every constant whose name is the
## upper-case form of a JSON key holds the JSON value unchanged; the parity unit test
## ([code]tests/unit/ed_core/test_ui_contract.gd[/code]) loads the JSON and compares both ways. Every status
## label, pane minimum and memory column weight of the Godot docks comes from here.
## [br][br]
## Godot additions that are not in the JSON (each one listed in [constant ENGINE_LOCAL_CONSTANTS]):
## [br]- Godot wording overrides ([code]*_GODOT[/code]) for copy that names a Unity menu. The JSON key stays
## the same; the override is [method godot_wording] applied to the JSON text.
## [br]- The Godot glyph of each icon binding: the Unity glyph (the JSON has no [code]godot[/code] column yet).
## [br]- Stable control names for tests ([code]NAME_*[/code]); engine-local like Unity's
## [code]TryllEditorElementNames[/code].
## [br][br]
## Sizes are unscaled pixels; multiply by [code]EditorInterface.get_editor_scale()[/code] before layout.

# ── geometry ────────────────────────────────────────────────────────────────

const AGENT_LIST_MIN_WIDTH := 160.0
const INSPECTOR_MIN_WIDTH := 260.0
const INSPECTOR_DEFAULT_WIDTH := 400.0
const CHAT_MIN_WIDTH := 280.0
const TIMELINE_MIN_WIDTH := 240.0
const STAGE_MIN_WIDTH := 200.0
const PANEL_MIN_WIDTH := 760.0
const PANEL_MIN_HEIGHT := 520.0
const CELL_WIDTH_SMALL := 212.0
const CELL_WIDTH_MEDIUM := 276.0
const CELL_WIDTH_LARGE := 360.0
const FOLLOW_TAIL_THRESHOLD := 24.0
const MODEL_FILTER_MIN_WIDTH := 250.0
const MODEL_FILTER_DEFAULT_WIDTH := 250.0
const MODEL_LIST_MIN_WIDTH := 340.0
const MODEL_PROPS_MIN_WIDTH := 280.0
const MODEL_PROPS_DEFAULT_WIDTH := 360.0
const KNOWLEDGE_STORE_MIN_WIDTH := 220.0
const KNOWLEDGE_STORE_DEFAULT_WIDTH := 260.0
const KNOWLEDGE_RECORDS_MIN_WIDTH := 280.0
const KNOWLEDGE_INSPECTOR_MIN_WIDTH := 280.0
const KNOWLEDGE_INSPECTOR_DEFAULT_WIDTH := 320.0
const DENSITY_LINES: PackedInt32Array = [3, 8, 0]

# ── memory_columns ──────────────────────────────────────────────────────────

const MEMORY_SYSTEM_WEIGHTS: PackedFloat64Array = [2.2, 1.2, 2.6]
const MEMORY_DEVICES_WEIGHTS: PackedFloat64Array = [2.6, 0.7, 0.9, 0.9, 0.9, 0.9]
const MEMORY_KV_WEIGHTS: PackedFloat64Array = [2.0, 1.1, 0.9, 2.2, 0.9]
const MEMORY_COMPONENTS_WEIGHTS: PackedFloat64Array = [1.4, 2.2, 1.2, 1.4, 1.0]

# ── formatters ──────────────────────────────────────────────────────────────

const BINARY_BYTE_BASE := 1024
const BINARY_UNITS: PackedStringArray = ["B", "KiB", "MiB", "GiB"]
const DECIMAL_BYTE_BASE := 1000
const DECIMAL_ZERO_OR_NEGATIVE := "—"
const DECIMAL_UNITS: PackedStringArray = ["KB", "MB", "GB"]

# ── copy ────────────────────────────────────────────────────────────────────

const INSPECTOR_EMPTY_LAB := "Select a cell to inspect its turn.\n\nPin two columns (⇧-click a cell, or ⊙ in a header) to diff their rendered prompts."
const INSPECTOR_EMPTY_CHAT := "Select an assistant answer to inspect its turn."
const INSPECTOR_NO_PARAMETERS := "No parameters on this turn's nodes."
const INSPECTOR_NO_DIFF_PEER := "No diff — peer carries no diagnostics for this turn."
const MODEL_MANAGER_SELECT := "Select a model to view its details and controls."
const MODEL_LICENCE_NOTICE := "Check the model's licence before you ship it with your game."
const MODEL_LICENCE_MISSING := "No licence_url in the catalog for this model. Check its licence at the source before you ship it."
const AGENT_LOG_EMPTY := "No observations captured yet."
const KNOWLEDGE_SELECT_STORE := "Select a store to inspect its records."
const KNOWLEDGE_SELECT_RECORD := "Select a record to edit it, or write a new one below."
const KNOWLEDGE_FILTER_HINT := "Substring match on this store's loaded records. Does not call the server."
const KNOWLEDGE_QUERY_HINT := "Dense retrieval against the selected store. Results replace the list until you switch back to Filter."
const KNOWLEDGE_TRUNCATED := "This store has more records than the window can show. Showing the first {count}."
const STATUS_CREATING_AGENT := "Creating agent…"
const STATUS_CREATING_VOICE_INPUT := "Creating VoiceInput…"
const STATUS_REFRESHING := "Refreshing…"
const STATUS_LISTING := "Listing…"
const STATUS_WAITING := "Waiting…"
const STATUS_CAPTURING := "Capturing…"
const STATUS_IDLE := "Idle"
const STATUS_CONNECTING := "Connecting…"
const STATUS_CONFIGURING := "Configuring…"
const STATUS_READY := "Ready"
const STATUS_READY_MODELS := "Ready · {count} models"
const STATUS_ERROR := "Error"
const STATUS_AGENT_LOG_IDLE := "Waiting for a shared Tryll connection"
const WELCOME_TITLE := "Welcome to Tryll"
const WELCOME_INTRO := "Run language, speech and voice models on the player's own machine. Finish the setup below once, then open the Tryll Chat window from Window > Tryll to talk to your first agent."
const WELCOME_GET_STARTED := "Get started"
const WELCOME_JOIN_DISCORD := "Join our Discord"
const WELCOME_SETUP_HEADER := "Setup"
const WELCOME_SETUP_PROGRESS := "{done} of {total} done"
const WELCOME_STEP_DONE := "Done"
const WELCOME_STEP_REQUIRED := "Required"
const WELCOME_STEP_UNAVAILABLE := "Not available"
const WELCOME_LICENCE_HEADER := "Licence"
const WELCOME_LICENCE_BODY := "The Tryll server is covered by the Tryll Runtime Licence. It includes telemetry, which is always on in the editor. Accept the licence to run the server."
const WELCOME_LICENCE_PLAYERS := "Your players are never measured. Shipped games contain no telemetry."
const WELCOME_LICENCE_PENDING := "This plugin has no LICENSE.md yet. Until the licence is published, the server is for evaluation only."
const WELCOME_LICENCE_ACCEPT := "Accept licence"
const WELCOME_LICENCE_ACCEPTED := "You accepted the licence."
const WELCOME_LICENCE_WITHDRAW := "Withdraw"
const WELCOME_LICENCE_READ := "Read the licence"
const WELCOME_TELEMETRY_LINK := "Telemetry"
const WELCOME_LICENCE_LOCAL_COPY := "Open local copy"
const TEXT_EDITOR_OPEN := "Edit in a window"
const TEXT_EDITOR_TITLE := "Edit {field}"
const TEXT_EDITOR_GONE := "This field is gone: its object was deleted or reloaded. Open it again from the inspector."
const WELCOME_SERVER_HEADER := "Server"
const WELCOME_SERVER_BUNDLED := "This plugin bundles its server. Nothing to download."
const WELCOME_SERVER_AFTER_SETUP := "The server starts after you accept the licence."
const WELCOME_SERVER_NOT_FOUND := "No server found in this plugin. Add the Tryll server zip as the README describes."
const WELCOME_SERVER_INSTALLED := "Installed: Tryll server {version} ({variant})."
const WELCOME_SERVER_MISSING := "Not installed. Download it once; every project on this computer shares it."
const WELCOME_SERVER_NO_PIN := "This plugin does not name a server build. Use a plugin from a Tryll release."
const WELCOME_DOWNLOAD_LITE := "Download server ({size})"
const WELCOME_DOWNLOAD_FULL := "Download CUDA build ({size})"
const WELCOME_DOWNLOAD_FULL_HINT := "For NVIDIA GPUs. Includes the CPU and Vulkan builds."
const WELCOME_INSTALL_ZIP := "Install from zip…"
const WELCOME_CANCEL := "Cancel"
const WELCOME_DOWNLOADING := "Downloading… {percent}%"
const WELCOME_INSTALLING := "Installing…"
const WELCOME_NEEDS_LICENCE := "Accept the licence first."
const SERVER_NEEDS_LICENCE := "Accept the Tryll Runtime Licence in the Tryll Welcome window first."
const WELCOME_INSTALL_FAILED := "Install failed: {reason}"
const WELCOME_INSTALL_DONE := "Server installed."
const WELCOME_COMMUNITY_HEADER := "Community"
const WELCOME_SHOW_AT_STARTUP := "Show this window at startup"
const WELCOME_OPEN_HELP := "Help & Community"
const WELCOME_SURVEY_HEADER := "One quick question"
const WELCOME_SURVEY_QUESTION := "Where did you hear about Tryll Engine?"
const WELCOME_SURVEY_NOTE := "Optional. We ask only once."
const WELCOME_SURVEY_SEND := "Send"
const WELCOME_SURVEY_SKIP := "Skip"
const WELCOME_SURVEY_THANKS := "Thank you for your answer."
const WELCOME_SURVEY_SOURCE_EMAIL := "E-mail from us"
const WELCOME_SURVEY_SOURCE_SEARCH_ENGINE := "Search engine (Google, etc.)"
const WELCOME_SURVEY_SOURCE_AI_ASSISTANT := "ChatGPT, Claude or another AI assistant"
const WELCOME_SURVEY_SOURCE_REDDIT := "Reddit"
const WELCOME_SURVEY_SOURCE_LINKEDIN := "LinkedIn"
const WELCOME_SURVEY_SOURCE_YOUTUBE := "YouTube"
const WELCOME_SURVEY_SOURCE_DISCORD := "Discord"
const WELCOME_SURVEY_SOURCE_COLLEAGUE := "A colleague or friend recommended it"
const WELCOME_SURVEY_SOURCE_EVENT := "Event / Conference"
const WELCOME_SURVEY_SOURCE_TRYLL_COLONY := "Tryll Colony"
const WELCOME_SURVEY_SOURCE_OTHER := "Other"
const HELP_TITLE := "Help & Community"
const HELP_INTRO := "Questions, bugs or ideas? Ask on Discord, read the docs, or email the team."
const HELP_ABOUT_HEADER := "About this install"
const HELP_ROW_CLIENT := "Tryll client"
const HELP_ROW_SERVER := "Tryll server"
const HELP_ROW_PROTOCOL := "Protocol"
const HELP_ROW_UPDATES := "Updates"
const HELP_SERVER_BUNDLED := "Bundled with the plugin"
const HELP_SERVER_MISSING := "Not installed"
const HELP_INSTALL_SERVER := "Install"
const HELP_PROTOCOL_MISMATCH := "Server uses protocol {protocol}"
const HELP_GET_HELP_HEADER := "Get help"
const HELP_REPORT_BUG := "Report a bug"
const HELP_OPEN_WELCOME := "Open the Welcome window"
const HELP_CHECK_UPDATES := "Check for updates"
const HELP_CHECKING := "Checking…"
const HELP_UP_TO_DATE := "You have the latest version."
const HELP_UPDATE_AVAILABLE := "Tryll {version} is available."
const HELP_VIEW_RELEASE := "View release"
const HELP_UPDATE_FAILED := "Could not check for updates."
const HELP_OPEN_LOGS := "Open logs folder"
const HELP_LOGS_NOT_CREATED := "This project has no Tryll logs yet. Opened {folder} instead."
const HELP_UPDATES_UNAVAILABLE := "Not available for this build."
const LINK_DOCS := "Documentation"
const LINK_DISCORD := "Discord"
const LINK_WEBSITE := "Website"
const LINK_GITHUB := "GitHub"
const LINK_REPORT_ISSUE := "Report an issue"
const LINK_YOUTUBE := "YouTube"
const LINK_X := "X"
const LINK_LINKEDIN := "LinkedIn"
const LINK_INSTAGRAM := "Instagram"
const LINK_TIKTOK := "TikTok"
const LINK_EMAIL := "Email us"

# ── Godot wording overrides (not JSON keys; see godot_wording) ──────────────

## [constant WELCOME_INTRO] with the Godot menu path. The JSON names Unity's [code]Window > Tryll[/code].
const WELCOME_INTRO_GODOT := "Run language, speech and voice models on the player's own machine. Finish the setup below once, then open the Tryll Chat window from Project > Tools > Tryll to talk to your first agent."

## Menu wording replacements of master design section 7, applied in this order by [method godot_wording].
const GODOT_WORDING: Array = [
	["Project Settings > Tryll Client", "Project > Tools > Tryll > Settings"],
	["Window > Tryll", "Project > Tools > Tryll"],
]

# ── roles, components, nodes ────────────────────────────────────────────────

const ROLES: PackedStringArray = ["ok", "warn", "error", "accent", "diff_added", "diff_removed", "loaded"]
const COMPONENTS: PackedStringArray = [
	"bubble", "chip", "heading", "section", "placeholder", "banner", "timing_segment", "code_block",
]
const NODES: PackedStringArray = [
	"RetrieveNode", "TransformNode", "GenerateNode", "CannedResponseNode",
	"BranchNode", "GenerateAndSpeakNode", "ToolCallNode", "RegexGuardrailNode",
	"ClassifyIntentNode", "ClassifyIntentLLMNode", "ClassifyAttributesLLMNode", "IntentToInstructionNode",
	"InstructionNode", "SpeakNode", "PauseNode",
]

# ── icons ───────────────────────────────────────────────────────────────────

const ICON_IDS: PackedStringArray = ["warning", "download", "capture_gap", "voice_input", "expand", "collapse"]
const ICON_WARNING := "⚠"
const ICON_DOWNLOAD := "⤓"
const ICON_CAPTURE_GAP := "·"
const ICON_VOICE_INPUT := "🎤"
const ICON_EXPAND := "▶"
const ICON_COLLAPSE := "▼"
const ICON_WARNING_UNREAL := "Icons.Warning"
const ICON_DOWNLOAD_UNREAL := "Icons.Download"
const ICON_CAPTURE_GAP_UNREAL := "·"
const ICON_VOICE_INPUT_UNREAL := "ClassIcon.AudioComponent"
const ICON_EXPAND_UNREAL := "▶"
const ICON_COLLAPSE_UNREAL := "▼"
## Per-icon bindings in JSON order: id, the Unity glyph, the Unreal binding and the Godot glyph. Godot uses
## the Unity glyphs (the editor font has them).
const ICON_BINDINGS: Array[Dictionary] = [
	{"id": "warning", "unity": ICON_WARNING, "unreal": ICON_WARNING_UNREAL, "godot": ICON_WARNING},
	{"id": "download", "unity": ICON_DOWNLOAD, "unreal": ICON_DOWNLOAD_UNREAL, "godot": ICON_DOWNLOAD},
	{"id": "capture_gap", "unity": ICON_CAPTURE_GAP, "unreal": ICON_CAPTURE_GAP_UNREAL, "godot": ICON_CAPTURE_GAP},
	{"id": "voice_input", "unity": ICON_VOICE_INPUT, "unreal": ICON_VOICE_INPUT_UNREAL, "godot": ICON_VOICE_INPUT},
	{"id": "expand", "unity": ICON_EXPAND, "unreal": ICON_EXPAND_UNREAL, "godot": ICON_EXPAND},
	{"id": "collapse", "unity": ICON_COLLAPSE, "unreal": ICON_COLLAPSE_UNREAL, "godot": ICON_COLLAPSE},
]

# ── Stable control names for tests (engine-local, not in the JSON) ──────────

const NAME_STATUS_CUE := "tryll-status-cue"
const NAME_STATUS_CAPTION := "tryll-status-caption"
const NAME_STATUS_ACTION := "tryll-status-action"
const NAME_BANNER := "tryll-banner"
const NAME_REFRESH := "tryll-refresh"
const NAME_MODEL_ROW := "tryll-model-row"
const NAME_CHAT_START := "tryll-chat-start"
const NAME_CHAT_INPUT := "tryll-chat-input"
const NAME_CHAT_SEND := "tryll-chat-send"
const NAME_CHAT_USER_BUBBLE := "tryll-chat-user-bubble"
const NAME_CHAT_ASSISTANT_BUBBLE := "tryll-chat-assistant-bubble"

## Constants of this file that are not a JSON value: the Godot wording overrides, the Godot glyph
## table, and the test control names. The parity test skips exactly these.
const ENGINE_LOCAL_CONSTANTS: PackedStringArray = [
	"WELCOME_INTRO_GODOT", "GODOT_WORDING", "ICON_BINDINGS", "ENGINE_LOCAL_CONSTANTS",
	"NAME_STATUS_CUE", "NAME_STATUS_CAPTION", "NAME_STATUS_ACTION", "NAME_BANNER", "NAME_REFRESH",
	"NAME_MODEL_ROW", "NAME_CHAT_START", "NAME_CHAT_INPUT", "NAME_CHAT_SEND",
	"NAME_CHAT_USER_BUBBLE", "NAME_CHAT_ASSISTANT_BUBBLE",
]


## [constant STATUS_READY_MODELS] with [param count] filled in ([code]Ready · 3 models[/code]).
static func format_ready_models(count: int) -> String:
	return STATUS_READY_MODELS.replace("{count}", str(count))


## [constant KNOWLEDGE_TRUNCATED] with [param count] filled in.
static func format_knowledge_truncated(count: int) -> String:
	return KNOWLEDGE_TRUNCATED.replace("{count}", str(count))


## [param text] with the Unity menu wording replaced by the Godot menu path
## ([code]Window > Tryll[/code] becomes [code]Project > Tools > Tryll[/code],
## [code]Project Settings > Tryll Client[/code] becomes [code]Project > Tools > Tryll > Settings[/code]).
static func godot_wording(text: String) -> String:
	var result := text
	for pair: Array in GODOT_WORDING:
		result = result.replace(str(pair[0]), str(pair[1]))
	return result


## The Godot glyph of icon [param icon_id] ("" for an unknown id).
static func icon(icon_id: String) -> String:
	for binding: Dictionary in ICON_BINDINGS:
		if str(binding["id"]) == icon_id:
			return str(binding["godot"])
	return ""
