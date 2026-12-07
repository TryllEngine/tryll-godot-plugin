# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Pure presentation core of the [code]Tryll Memory[/code] dock: formatters, the stale-state reducers, the column
## descriptors and the row projections of a memory snapshot (spec 05 section 3).
##
## Port of Unity's [code]TryllMemoryPresentation.cs[/code] and [code]TryllMemoryTableColumns.cs[/code]. No UI and no
## editor classes: unit-tested headless. A snapshot is the [Dictionary] of
## [method TryllClientNode.request_get_memory_consumption] ([code]captured_at_ms[/code],
## [code]process_working_set_bytes[/code], [code]process_private_bytes[/code], [code]backend_initialized[/code],
## [code]unattributed_ram_bytes[/code], [code]devices[/code], [code]components[/code]; see
## [code]TryllNativeModels.get_memory_consumption[/code]). Column weights come from
## [code]tryll_editor_ui_contract.gd[/code]; labels stay here.
## [br][br]
## Godot difference (spec 05 section 3, G): the first System row is the Godot editor process
## ([code]OS.get_static_memory_usage()[/code]) instead of Unity's reserved memory, and the not-connected note says
## "Godot editor memory is shown below."

const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Formatters := preload("res://addons/tryll/editor/core/tryll_formatters.gd")

## Colour family of a chip or a value; the dock maps it to a theme role.
enum Tone { DIM, OK, ACCENT, WARN, ERR }
## What the Devices block shows.
enum DeviceSection { UNINITIALIZED, EMPTY, TABLE }
## What the body shows: the not-connected note, the click-Refresh note, or the four snapshot blocks.
enum BodyState { NOT_CONNECTED, NO_SNAPSHOT, SNAPSHOT }

## Body note while the session is not Ready and no snapshot exists (Godot wording of the Unity note).
const NOT_CONNECTED_NOTE := "Not connected. The window will launch or reuse the shared Tryll session. Godot editor memory is shown below."
## Body note while the session is Ready and no snapshot was taken yet.
const NO_SNAPSHOT_NOTE := "Click Refresh to take a snapshot. This is a pull — nothing updates until you ask."
## System note when most of the working set is unattributed and a model holds memory.
const UNATTRIBUTED_MAPPED_NOTE := "Most of the working set is unattributed. Memory-mapped model files count as resident pages but are not allocations we make, so a VRAM-placed model shows up here rather than under its own row."
## Start of the System note when the Unattributed component is an estimate (the estimate basis follows).
const UNATTRIBUTED_ESTIMATED_PREFIX := "Unattributed inherits Estimated because some components are estimates. "
## Devices note before the backend registered any device.
const DEVICES_UNINITIALIZED_NOTE := "No backend initialised yet — devices register on the first model load. This is not an error."
## Devices note when the backend reported no device.
const DEVICES_EMPTY_NOTE := "Backend is initialised but no devices were reported."
## Footer of the Devices table.
const DEVICES_FOOTER_NOTE := "Other is everything on the device that is not Tryll — the editor, the compositor, other processes. The editor's own VRAM cannot be split out of that number."
## First note of the KV block.
const CONTEXT_HEADROOM_NOTE := "Context used is headroom to the limit, not memory growth: the KV buffer is allocated for the full context size when the agent is created and does not grow with the conversation."
## KV block note when no agent context exists.
const EMPTY_KV_NOTE := "No language-model contexts yet."
## End of the KV footer that names the background bytes.
const BACKGROUND_KV_SUFFIX := " of KV belongs to background work — nobody is waiting on it."
## Stale error of a refresh that failed without a message.
const REFRESH_FAILED := "Refresh failed"
## Stale error of a session that went Error or Idle without a status text.
const DISCONNECTED := "Disconnected"

## Block headings.
const HEADING_SYSTEM := "System memory"
const HEADING_DEVICES := "Devices"
const HEADING_KV := "KV cache by agent"
const HEADING_COMPONENTS := "Components"
## Separator between the KV heading and its total (Unity's four spaces).
const KV_HEADING_GAP := "    "

## System row labels and notes.
const SYSTEM_EDITOR_SOURCE := "Godot editor"
const SYSTEM_EDITOR_NOTE := "This editor process — RAM, not editor VRAM"
const SYSTEM_WORKING_SET := "Working set"
const SYSTEM_WORKING_SET_NOTE := "Resident pages for tryll_server"
const SYSTEM_PRIVATE := "Private"
const SYSTEM_PRIVATE_NOTE := "Commit that is not shareable"
const SYSTEM_UNATTRIBUTED := "Unattributed"
const SYSTEM_UNATTRIBUTED_NOTE := "Working set minus attributed RAM"

## Text of an empty name or kind.
const EMPTY_NAME := "—"
## Minimum width (unscaled px) of the Context used cell.
const CONTEXT_CELL_MIN_WIDTH := 110.0

## Column descriptors of the System table: [code]{header, weight, numeric}[/code], weights from the contract.
static func system_columns() -> Array[Dictionary]:
	var w := Contract.MEMORY_SYSTEM_WEIGHTS
	return [_column("Source", w[0]), _column("Bytes", w[1], true), _column("Note", w[2])]


## Column descriptors of the Devices table.
static func device_columns() -> Array[Dictionary]:
	var w := Contract.MEMORY_DEVICES_WEIGHTS
	return [_column("Device", w[0]), _column("Kind", w[1]), _column("Ours", w[2], true), _column("Other", w[3], true),
		_column("Free", w[4], true), _column("Total", w[5], true)]


## Column descriptors of the KV table.
static func kv_columns() -> Array[Dictionary]:
	var w := Contract.MEMORY_KV_WEIGHTS
	return [_column("Agent / node", w[0]), _column("Class", w[1]), _column("When", w[2]), _column("Context used", w[3]),
		_column("Reserved", w[4], true)]


## Column descriptors of the Components table.
static func component_columns() -> Array[Dictionary]:
	var w := Contract.MEMORY_COMPONENTS_WEIGHTS
	return [_column("Kind", w[0]), _column("Name", w[1]), _column("Confidence", w[2]), _column("RAM", w[3], true),
		_column("VRAM", w[4], true)]


## The dock's refresh state: the last good snapshot, the stale error and whether a refresh is in flight.
class State:
	extends RefCounted
	## The last snapshot that arrived, or null before the first.
	var snapshot: Variant = null
	## Why the snapshot shown is stale ([code]""[/code] when it is current).
	var stale_error: String = ""
	## True while a Refresh request is on its way.
	var refresh_in_flight: bool = false


## One System row: [code]source[/code], [code]bytes[/code] (formatted) and the muted [code]note[/code].
class SystemRow:
	extends RefCounted
	var source: String = ""
	var bytes: String = ""
	var note: String = ""


## One Devices row (all strings, ready to show).
class DeviceRow:
	extends RefCounted
	var label: String = ""
	var kind: String = ""
	var self_bytes: String = ""
	var other_bytes: String = ""
	var free_bytes: String = ""
	var total_bytes: String = ""


## One KV row of an agent node.
class KvRow:
	extends RefCounted
	var row_name: String = ""
	var class_label: String = ""
	var class_tone: Tone = Tone.DIM
	var is_background: bool = false
	var occupancy_stale: bool = false
	var used_tokens: int = 0
	var capacity_tokens: int = 0
	## used / capacity clamped to 0..1 (0 when the capacity is 0).
	var occupancy_frac: float = 0.0
	var context_caption: String = ""
	var when: String = ""
	var reserved: String = ""


## One Components row.
class ComponentRow:
	extends RefCounted
	var kind: String = ""
	var row_name: String = ""
	var tier_label: String = ""
	var tier_tone: Tone = Tone.DIM
	var ram: String = ""
	var ram_warn: bool = false
	var vram: String = ""
	## The component's estimate basis ([code]""[/code] when none).
	var tooltip: String = ""


## Everything the snapshot blocks show, projected from one snapshot.
class Tables:
	extends RefCounted
	var system_notes: PackedStringArray = PackedStringArray()
	var devices_kind: DeviceSection = DeviceSection.UNINITIALIZED
	var devices: Array[DeviceRow] = []
	var kv_total_label: String = "0 B"
	## The background footer, or [code]""[/code] when no KV belongs to background work.
	var background_kv_note: String = ""
	var kv_rows: Array[KvRow] = []
	var component_rows: Array[ComponentRow] = []


# ── Formatters ──────────────────────────────────────────────────────────────

## Memory size, base 1024 ([code]0.00 GiB[/code], [code]0.0 MiB[/code], [code]0.0 KiB[/code], [code]<n> B[/code]).
static func fmt_binary_bytes(bytes: int) -> String:
	return Formatters.binary_bytes(bytes)


## [code]HH:mm:ss[/code] of [param unix_ms] in local time; [code]—[/code] for zero or less.
static func fmt_clock(unix_ms: int) -> String:
	if unix_ms <= 0:
		return EMPTY_NAME
	var bias_minutes := int(Time.get_time_zone_from_system().get("bias", 0))
	var local_seconds := floori(float(unix_ms) / 1000.0) + bias_minutes * 60
	var parts := Time.get_datetime_dict_from_unix_time(local_seconds)
	return "%02d:%02d:%02d" % [int(parts["hour"]), int(parts["minute"]), int(parts["second"])]


## How long ago the last turn ran: [code]never run[/code] (0 or less), [code]now[/code] (under 1 s),
## [code]<n>s ago[/code], [code]<n>m ago[/code], [code]<n.n>h ago[/code].
static func fmt_idle(last_turn_at_ms: int, now_ms: int) -> String:
	if last_turn_at_ms <= 0:
		return "never run"
	var seconds := maxf(0.0, float(now_ms - last_turn_at_ms) / 1000.0)
	if seconds < 1.0:
		return "now"
	if seconds < 60.0:
		return Formatters.fixed(seconds, 0) + "s ago"
	if seconds < 3600.0:
		return Formatters.fixed(seconds / 60.0, 0) + "m ago"
	return Formatters.fixed(seconds / 3600.0, 1) + "h ago"


## Sort order of a consumer class: Background 0, Interactive Buffered 1, Interactive Visible 2, other 9.
static func class_order(consumer_class: int) -> int:
	match consumer_class:
		TryllEnums.INFERENCE_CONSUMER_CLASS_BACKGROUND:
			return 0
		TryllEnums.INFERENCE_CONSUMER_CLASS_INTERACTIVE_BUFFERED:
			return 1
		TryllEnums.INFERENCE_CONSUMER_CLASS_INTERACTIVE_VISIBLE:
			return 2
	return 9


## Chip text of a consumer class: [code]visible[/code] / [code]buffered[/code] / [code]background[/code] /
## [code]""[/code]; a context that is not resident gets [code] · evicted[/code] (or just [code]evicted[/code]).
static func consumer_class_label(consumer_class: int, resident: bool) -> String:
	var label := ""
	match consumer_class:
		TryllEnums.INFERENCE_CONSUMER_CLASS_INTERACTIVE_VISIBLE:
			label = "visible"
		TryllEnums.INFERENCE_CONSUMER_CLASS_INTERACTIVE_BUFFERED:
			label = "buffered"
		TryllEnums.INFERENCE_CONSUMER_CLASS_BACKGROUND:
			label = "background"
	if not resident:
		label = "evicted" if label.is_empty() else label + " · evicted"
	return label


## Chip tone of a consumer class: Err when not resident, else visible Ok, buffered Accent, background Warn, other Dim.
static func class_tone(consumer_class: int, resident: bool) -> Tone:
	if not resident:
		return Tone.ERR
	match consumer_class:
		TryllEnums.INFERENCE_CONSUMER_CLASS_INTERACTIVE_VISIBLE:
			return Tone.OK
		TryllEnums.INFERENCE_CONSUMER_CLASS_INTERACTIVE_BUFFERED:
			return Tone.ACCENT
		TryllEnums.INFERENCE_CONSUMER_CLASS_BACKGROUND:
			return Tone.WARN
	return Tone.DIM


## Confidence chip of a memory tier: [code]{label, tone}[/code]: measured Ok, derived Accent, estimated Warn,
## else the lower-cased tier name in Dim.
static func tier_presentation(tier: int) -> Dictionary:
	match tier:
		TryllEnums.MEMORY_TIER_MEASURED:
			return {"label": "measured", "tone": Tone.OK}
		TryllEnums.MEMORY_TIER_DERIVED:
			return {"label": "derived", "tone": Tone.ACCENT}
		TryllEnums.MEMORY_TIER_ESTIMATED:
			return {"label": "estimated", "tone": Tone.WARN}
	return {"label": str(tier).to_lower(), "tone": Tone.DIM}


## RAM cell: [code]~<low> – <high>[/code] with a high bound, [code]~<x>[/code] for an estimate without one, else
## [code]<x>[/code].
static func format_ram_range(ram_bytes: int, ram_bytes_high: int, tier: int) -> String:
	var ram := ("~%s – %s" % [fmt_binary_bytes(ram_bytes), fmt_binary_bytes(ram_bytes_high)]) if ram_bytes_high > 0 \
		else fmt_binary_bytes(ram_bytes)
	if tier == TryllEnums.MEMORY_TIER_ESTIMATED and ram_bytes_high == 0:
		ram = "~" + ram
	return ram


## Context used caption: [code]—[/code] without a capacity, else [code]<used> / <capacity> (<pct>%)[/code], with
## [code]  stale[/code] appended when the occupancy is stale.
static func context_caption(used_tokens: int, capacity_tokens: int, occupancy_stale: bool) -> String:
	if capacity_tokens == 0:
		return EMPTY_NAME
	var frac := clampf(float(used_tokens) / float(capacity_tokens), 0.0, 1.0)
	var caption := "%d / %d (%s%%)" % [used_tokens, capacity_tokens, Formatters.fixed(frac * 100.0, 0)]
	if occupancy_stale:
		caption += "  stale"
	return caption


## The stale banner: [code]""[/code] without a stale error; with a snapshot
## [code]Showing a stale snapshot from <HH:mm:ss>.\n<error>[/code], else just the error.
static func stale_banner_text(snapshot: Variant, stale_error: String) -> String:
	if stale_error.is_empty():
		return ""
	if snapshot is Dictionary:
		return "Showing a stale snapshot from %s.\n%s" % [fmt_clock(_int(snapshot, "captured_at_ms")), stale_error]
	return stale_error


## [code]—[/code] for an empty name, else the name.
static func display_name(text: String) -> String:
	return EMPTY_NAME if text.is_empty() else text


## A device label: the description, else the name, else [code]—[/code].
static func device_label(description: String, device_name: String) -> String:
	if not description.is_empty():
		return description
	if not device_name.is_empty():
		return device_name
	return EMPTY_NAME


## The bytes of a device that belong to Tryll: model + context + compute (Unity [code]SelfBytes[/code]).
static func device_self_bytes(device: Dictionary) -> int:
	return _int(device, "self_model_bytes") + _int(device, "self_context_bytes") + _int(device, "self_compute_bytes")


# ── Reducers ────────────────────────────────────────────────────────────────

## A Refresh went out.
static func apply_refresh_started(state: State) -> State:
	state.refresh_in_flight = true
	return state


## A Refresh succeeded: keep [param snapshot] and clear the stale error.
static func apply_refresh_succeeded(state: State, snapshot: Dictionary) -> State:
	state.refresh_in_flight = false
	state.stale_error = ""
	state.snapshot = snapshot
	return state


## A Refresh failed: keep the old snapshot; the stale error is [param error] (or [constant REFRESH_FAILED]).
static func apply_refresh_failed(state: State, error: String) -> State:
	state.refresh_in_flight = false
	state.stale_error = REFRESH_FAILED if error.is_empty() else error
	return state


## The session went Error or Idle: with a snapshot and no stale error yet, the stale error becomes [param reason]
## (or [constant DISCONNECTED]).
static func apply_disconnected(state: State, reason: String) -> State:
	if state.snapshot is Dictionary and state.stale_error.is_empty():
		state.stale_error = DISCONNECTED if reason.is_empty() else reason
	return state


# ── Body and rows ───────────────────────────────────────────────────────────

## What the body shows for a session that is (not) Ready and a snapshot that does (not) exist.
static func body_state(session_ready: bool, has_snapshot: bool) -> BodyState:
	if has_snapshot:
		return BodyState.SNAPSHOT
	return BodyState.NO_SNAPSHOT if session_ready else BodyState.NOT_CONNECTED


## The note above the System table for [param state] ([code]""[/code] when the snapshot blocks show).
static func body_note(state: BodyState) -> String:
	match state:
		BodyState.NOT_CONNECTED:
			return NOT_CONNECTED_NOTE
		BodyState.NO_SNAPSHOT:
			return NO_SNAPSHOT_NOTE
	return ""


## The System rows: the Godot editor ([param editor_bytes]) first, then working set, private and unattributed when
## [param snapshot] is a snapshot [Dictionary].
static func system_rows(snapshot: Variant, editor_bytes: int) -> Array[SystemRow]:
	var rows: Array[SystemRow] = [_system_row(SYSTEM_EDITOR_SOURCE, editor_bytes, SYSTEM_EDITOR_NOTE)]
	if snapshot is Dictionary:
		var data: Dictionary = snapshot
		rows.append(_system_row(SYSTEM_WORKING_SET, _int(data, "process_working_set_bytes"), SYSTEM_WORKING_SET_NOTE))
		rows.append(_system_row(SYSTEM_PRIVATE, _int(data, "process_private_bytes"), SYSTEM_PRIVATE_NOTE))
		rows.append(_system_row(SYSTEM_UNATTRIBUTED, _int(data, "unattributed_ram_bytes"), SYSTEM_UNATTRIBUTED_NOTE))
	return rows


## The KV heading with the summed RAM + VRAM of every agent node: [code]KV cache by agent    <total>[/code].
static func kv_heading(tables: Tables) -> String:
	return HEADING_KV + KV_HEADING_GAP + tables.kv_total_label


## Orders two agent-node components: by [method class_order], then by RAM + VRAM, largest first.
static func compare_kv(a: Dictionary, b: Dictionary) -> bool:
	var oa := class_order(_int(a, "consumer_class"))
	var ob := class_order(_int(b, "consumer_class"))
	if oa != ob:
		return oa < ob
	return _int(a, "ram_bytes") + _int(a, "vram_bytes") > _int(b, "ram_bytes") + _int(b, "vram_bytes")


## Projects [param snapshot] at [param now_ms] (Unix ms) into the rows and notes of the four blocks. A value that is
## not a [Dictionary] gives empty tables.
static func project(snapshot: Variant, now_ms: int) -> Tables:
	var tables := Tables.new()
	if not snapshot is Dictionary:
		return tables
	var data: Dictionary = snapshot

	var residual: Dictionary = {}
	var kv: Array[Dictionary] = []
	var any_model_resident := false
	for entry: Variant in _array(data, "components"):
		if not entry is Dictionary:
			continue
		var component: Dictionary = entry
		var owner := _int(component, "owner")
		if owner == TryllEnums.MEMORY_OWNER_KIND_AGENT_NODE:
			kv.append(component)
		elif owner == TryllEnums.MEMORY_OWNER_KIND_MODEL and (_int(component, "ram_bytes") > 0 or _int(component, "vram_bytes") > 0):
			any_model_resident = true
		if owner == TryllEnums.MEMORY_OWNER_KIND_UNATTRIBUTED and residual.is_empty():
			residual = component
		if owner != TryllEnums.MEMORY_OWNER_KIND_AGENT_NODE:
			tables.component_rows.append(_project_component(component))

	var working_set := _int(data, "process_working_set_bytes")
	var resid_pct := (float(_int(data, "unattributed_ram_bytes")) / float(working_set)) * 100.0 if working_set > 0 else 0.0
	if resid_pct > 50.0 and any_model_resident:
		tables.system_notes.append(UNATTRIBUTED_MAPPED_NOTE)
	if not residual.is_empty() and _int(residual, "tier") == TryllEnums.MEMORY_TIER_ESTIMATED:
		tables.system_notes.append(UNATTRIBUTED_ESTIMATED_PREFIX + str(residual.get("estimate_basis", "")))

	var devices := _array(data, "devices")
	if not bool(data.get("backend_initialized", false)):
		tables.devices_kind = DeviceSection.UNINITIALIZED
	elif devices.is_empty():
		tables.devices_kind = DeviceSection.EMPTY
	else:
		tables.devices_kind = DeviceSection.TABLE
		for entry: Variant in devices:
			if not entry is Dictionary:
				continue
			var device: Dictionary = entry
			var row := DeviceRow.new()
			row.label = device_label(str(device.get("description", "")), str(device.get("name", "")))
			var kind := str(device.get("kind", ""))
			row.kind = EMPTY_NAME if kind.is_empty() else kind
			row.self_bytes = fmt_binary_bytes(device_self_bytes(device))
			row.other_bytes = fmt_binary_bytes(_int(device, "other_bytes"))
			row.free_bytes = fmt_binary_bytes(_int(device, "free_bytes"))
			row.total_bytes = fmt_binary_bytes(_int(device, "total_bytes"))
			tables.devices.append(row)

	kv.sort_custom(compare_kv)
	var kv_total := 0
	var background_total := 0
	for component: Dictionary in kv:
		var component_bytes := _int(component, "ram_bytes") + _int(component, "vram_bytes")
		kv_total += component_bytes
		if _int(component, "consumer_class") == TryllEnums.INFERENCE_CONSUMER_CLASS_BACKGROUND:
			background_total += component_bytes
		tables.kv_rows.append(_project_kv(component, now_ms))
	tables.kv_total_label = fmt_binary_bytes(kv_total)
	if background_total > 0:
		tables.background_kv_note = fmt_binary_bytes(background_total) + BACKGROUND_KV_SUFFIX
	return tables


## Component names of [param tables] in row order (the [code]rows[/code] of the dock's test snapshot).
static func component_names(tables: Tables) -> PackedStringArray:
	var names := PackedStringArray()
	for row: ComponentRow in tables.component_rows:
		names.append(row.row_name)
	return names


# ── Internals ───────────────────────────────────────────────────────────────

static func _column(header: String, weight: float, numeric: bool = false) -> Dictionary:
	return {"header": header, "weight": weight, "numeric": numeric}


static func _system_row(source: String, bytes: int, note: String) -> SystemRow:
	var row := SystemRow.new()
	row.source = source
	row.bytes = fmt_binary_bytes(bytes)
	row.note = note
	return row


static func _project_kv(component: Dictionary, now_ms: int) -> KvRow:
	var row := KvRow.new()
	var capacity := _int(component, "capacity_tokens")
	var used := _int(component, "used_tokens")
	var consumer_class := _int(component, "consumer_class")
	var resident := bool(component.get("resident", true))
	row.row_name = display_name(str(component.get("name", "")))
	row.class_label = consumer_class_label(consumer_class, resident)
	row.class_tone = class_tone(consumer_class, resident)
	row.is_background = consumer_class == TryllEnums.INFERENCE_CONSUMER_CLASS_BACKGROUND
	row.occupancy_stale = bool(component.get("occupancy_stale", false))
	row.used_tokens = used
	row.capacity_tokens = capacity
	row.occupancy_frac = 0.0 if capacity == 0 else clampf(float(used) / float(capacity), 0.0, 1.0)
	row.context_caption = context_caption(used, capacity, row.occupancy_stale)
	row.when = fmt_idle(_int(component, "last_turn_at_ms"), now_ms)
	row.reserved = fmt_binary_bytes(_int(component, "ram_bytes") + _int(component, "vram_bytes"))
	return row


static func _project_component(component: Dictionary) -> ComponentRow:
	var row := ComponentRow.new()
	var tier := _int(component, "tier")
	var presentation := tier_presentation(tier)
	row.kind = display_name(str(component.get("kind", "")))
	row.row_name = display_name(str(component.get("name", "")))
	row.tier_label = str(presentation["label"])
	row.tier_tone = presentation["tone"]
	row.ram = format_ram_range(_int(component, "ram_bytes"), _int(component, "ram_bytes_high"), tier)
	row.ram_warn = tier == TryllEnums.MEMORY_TIER_ESTIMATED
	row.vram = fmt_binary_bytes(_int(component, "vram_bytes"))
	row.tooltip = str(component.get("estimate_basis", ""))
	return row


static func _int(data: Dictionary, key: String) -> int:
	var value: Variant = data.get(key, 0)
	if value is int or value is float or value is bool:
		return int(value)
	return 0


static func _array(data: Dictionary, key: String) -> Array:
	var value: Variant = data.get(key, [])
	return value if value is Array else []
