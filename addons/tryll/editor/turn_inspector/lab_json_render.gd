# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Pure text rendering over schema_version 2 turn diagnostics, plus the prompt line diff (spec 06 2.3).
##
## Port of Unity's [code]TryllLabJsonRender[/code]. Every function is a function of its arguments that returns
## text or plain data, so the Turn Inspector view, the Dialog Lab and the unit tests share one implementation.
## [br][br]
## [method prompt_segments] cuts a turn's [code]debug_info.nodes[][/code] into [PromptSegment]s: one per node execution
## that carries prompt messages or output text, keyed by its index in [code]nodes[][/code] (a node re-entered within a
## turn appears once per execution, so the name is not an identity). [method diff_segments] pairs two turns'
## segments by [method PromptSegment.pair_key] (name and type) with an LCS, and [method diff_lines] diffs one pair's
## transcripts line by line (LCS over trimmed lines, with an order-insensitive fallback above
## [constant MAX_DIFF_LINES] lines). [method no_diagnostics_note] explains why a turn has no diagnostics, and
## [method pretty_print_json] renders a parsed document the way the Raw JSON section shows it.
## [br][br]
## Trimming follows .NET [code]String.Trim[/code] ([code]Char.IsWhiteSpace[/code]), not Godot's
## [code]strip_edges[/code], so two engines agree on which lines are equal.

const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")
const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")

## One line of a diff: unchanged, only in mine (added), or only in theirs (removed).
enum DiffOp { SAME, ADDED, REMOVED }
## Which side of an A/B comparison a prompt segment appeared on.
enum SegmentPairing { BOTH, ONLY_MINE, ONLY_THEIRS }

## Above this many lines on either side, [method diff_lines] falls back to a set comparison.
const MAX_DIFF_LINES := 800
## [method render_segments] of a turn without prompt data.
const NO_PROMPT_DATA := "(no prompt data on this turn)"

## Absence note of a seeded turn.
const NOTE_SEEDED := "Seeded turn — injected with AppendInteractions, so the graph never ran and there are no diagnostics for it."
## Absence note of a skipped turn.
const NOTE_SKIPPED := "Not run — an earlier turn in this column errored, so this one never executed."
## Absence note of a payload with another schema version.
const NOTE_UNSUPPORTED_SCHEMA := "Unsupported diagnostics schema — this inspector renders schema_version 2 only."
## Absence note of an empty or unreadable payload.
const NOTE_EMPTY := "Diagnostics payload was empty or unreadable."
## Absence note of an agent created before diagnostics capture began.
const NOTE_CREATED_BEFORE_CAPTURE := "This agent was created before diagnostics capture began. New turns created after capture will include diagnostics when the server provides them."
## Absence note of every other case.
const NOTE_DEFAULT := "No diagnostics for this turn."


## One message of a node's [code]diagnostics.input.prompt[][/code].
class PromptMessage:
	extends RefCounted
	## Message role ([code]system[/code], [code]user[/code], ...).
	var role: String = ""
	## Message text (never empty: empty messages are skipped).
	var content: String = ""


## One prompt-bearing node execution: its prompt messages and its output text, under the identity of the node
## that produced them.
class PromptSegment:
	extends RefCounted
	## Position in [code]debug_info.nodes[][/code] (the only stable identity).
	var node_index: int = 0
	## Node name.
	var node_name: String = ""
	## Node type ([code]_type[/code]).
	var node_type: String = ""
	## Exit route the node took.
	var exit_route: String = ""
	## The prompt messages ([PromptMessage]).
	var prompt: Array = []
	## [code]diagnostics.output.text[/code].
	var output_text: String = ""

	## Pairing key of the A/B match: name and type, so a renamed node reads as a route change.
	func pair_key() -> String:
		return node_name + " " + node_type

	## True when the segment has prompt messages or output text.
	func has_content() -> bool:
		return not prompt.is_empty() or not output_text.is_empty()


## One segment of an A/B comparison: a matched pair with its line diff, or a segment found on one side only.
class SegmentDiff:
	extends RefCounted
	## [enum SegmentPairing].
	var pairing: int = SegmentPairing.BOTH
	## My segment, or [code]null[/code] when [member pairing] is [constant SegmentPairing.ONLY_THEIRS].
	var mine: PromptSegment = null
	## Their segment, or [code]null[/code] when [member pairing] is [constant SegmentPairing.ONLY_MINE].
	var theirs: PromptSegment = null
	## The line diff: [code][{op: DiffOp, line: String}][/code].
	var lines: Array = []

	## The segment that exists ([member mine] first).
	func either() -> PromptSegment:
		return mine if mine != null else theirs


## Every prompt-bearing node execution of [param debug_info] in node order ([PromptSegment]s). Messages with empty
## content are skipped, and a node with neither prompt messages nor output text gives no segment.
static func prompt_segments(debug_info: Variant) -> Array:
	var segments: Array = []
	var nodes := Json.jarr(Json.jget(debug_info, "nodes"))
	for i in nodes.size():
		var node: Variant = nodes[i]
		var diag: Variant = Json.jget(node, "diagnostics")
		var seg := PromptSegment.new()
		seg.node_index = i
		seg.node_name = Json.jstr(Json.jget(node, "name"))
		seg.node_type = Json.jstr(Json.jget(node, "_type"))
		seg.exit_route = Json.jstr(Json.jget(node, "exit_route"))
		seg.output_text = Json.jstr(Json.jget(Json.jget(diag, "output"), "text"))
		for msg: Variant in Json.jarr(Json.jget(Json.jget(diag, "input"), "prompt")):
			var content := Json.jstr(Json.jget(msg, "content"))
			# An empty entry must not emit a bare role header.
			if content.is_empty():
				continue
			var message := PromptMessage.new()
			message.role = Json.jstr(Json.jget(msg, "role"))
			message.content = content
			seg.prompt.append(message)
		if seg.has_content():
			segments.append(seg)
	return segments


## The heading that names a segment's producer: [code]── #{index} {name} ({type}) [{exit}] ──[/code] (type and exit
## only when present).
static func segment_header(seg: PromptSegment) -> String:
	var text := "── #%d %s" % [seg.node_index, seg.node_name]
	if not seg.node_type.is_empty():
		text += " (" + seg.node_type + ")"
	if not seg.exit_route.is_empty():
		text += " [" + seg.exit_route + "]"
	return text + " ──"


## One segment's role-labelled transcript without its heading: [code]<|role|>\ncontent\n\n[/code] per message, then the
## output as an [code]assistant[/code] message; trailing white space trimmed.
static func render_segment_body(seg: PromptSegment) -> String:
	var parts := PackedStringArray()
	for msg: PromptMessage in seg.prompt:
		parts.append("<|" + msg.role + "|>\n" + msg.content + "\n\n")
	if not seg.output_text.is_empty():
		parts.append("<|assistant|>\n" + seg.output_text + "\n\n")
	return net_trim_end("".join(parts))


## The readable and copyable transcript of [param segments]: [constant NO_PROMPT_DATA] for none, the body alone for
## one, and [code]header + "\n" + body[/code] per segment, joined by a blank line, for several.
static func render_segments(segments: Array) -> String:
	if segments == null or segments.is_empty():
		return NO_PROMPT_DATA
	var label := segments.size() > 1
	var parts := PackedStringArray()
	for seg: PromptSegment in segments:
		var body := render_segment_body(seg)
		parts.append(segment_header(seg) + "\n" + body if label else body)
	return "\n\n".join(parts)


## The whole turn as one node-attributed transcript.
static func rendered_prompt_from_json(debug_info: Variant) -> String:
	return render_segments(prompt_segments(debug_info))


## Pairs [param mine] with [param theirs] ([PromptSegment]s) by an LCS over [method PromptSegment.pair_key] and diffs
## each pair's transcript ([SegmentDiff]s). A segment found on one side only is reported as such, with all its body
## lines added (mine) or removed (theirs).
static func diff_segments(mine: Array, theirs: Array) -> Array:
	var a: Array = theirs if theirs != null else []
	var b: Array = mine if mine != null else []
	var n := a.size()
	var m := b.size()
	var a_keys := PackedStringArray()
	var b_keys := PackedStringArray()
	for seg: PromptSegment in a:
		a_keys.append(seg.pair_key())
	for seg: PromptSegment in b:
		b_keys.append(seg.pair_key())
	var lcs := _lcs_table(a_keys, b_keys)
	var width := m + 1
	var result: Array = []
	var x := 0
	var y := 0
	while x < n and y < m:
		if a_keys[x] == b_keys[y]:
			result.append(_paired(b[y], a[x]))
			x += 1
			y += 1
		elif lcs[(x + 1) * width + y] >= lcs[x * width + y + 1]:
			result.append(_only_theirs(a[x]))
			x += 1
		else:
			result.append(_only_mine(b[y]))
			y += 1
	while x < n:
		result.append(_only_theirs(a[x]))
		x += 1
	while y < m:
		result.append(_only_mine(b[y]))
		y += 1
	return result


## Line diff of two rendered prompts, both sides interleaved in their original order:
## [code][{op: DiffOp, line: String}][/code]. Lines only in [param mine] are [constant DiffOp.ADDED], lines only in
## [param theirs] [constant DiffOp.REMOVED]. Lines match on their trimmed text (a [constant DiffOp.SAME] row carries
## the line as written in [param mine]). When either side has more than [constant MAX_DIFF_LINES] lines, every line
## of [param mine] is SAME or ADDED by set membership, followed by the lines of [param theirs] not in [param mine].
static func diff_lines(mine: String, theirs: String) -> Array:
	var a := theirs.split("\n") # baseline: REMOVED comes from here
	var b := mine.split("\n") # current: ADDED comes from here
	var a_trim := PackedStringArray()
	var b_trim := PackedStringArray()
	for line: String in a:
		a_trim.append(net_trim(line))
	for line: String in b:
		b_trim.append(net_trim(line))
	var result: Array = []

	if a.size() > MAX_DIFF_LINES or b.size() > MAX_DIFF_LINES:
		var set_a: Dictionary = {}
		var set_b: Dictionary = {}
		for line: String in a_trim:
			set_a[line] = true
		for line: String in b_trim:
			set_b[line] = true
		for i in b.size():
			result.append(_line(DiffOp.SAME if set_a.has(b_trim[i]) else DiffOp.ADDED, b[i]))
		for i in a.size():
			if not set_b.has(a_trim[i]):
				result.append(_line(DiffOp.REMOVED, a[i]))
		return result

	var n := a.size()
	var m := b.size()
	var lcs := _lcs_table(a_trim, b_trim)
	var width := m + 1
	var x := 0
	var y := 0
	while x < n and y < m:
		if a_trim[x] == b_trim[y]:
			result.append(_line(DiffOp.SAME, b[y]))
			x += 1
			y += 1
		elif lcs[(x + 1) * width + y] >= lcs[x * width + y + 1]:
			result.append(_line(DiffOp.REMOVED, a[x]))
			x += 1
		else:
			result.append(_line(DiffOp.ADDED, b[y]))
			y += 1
	while x < n:
		result.append(_line(DiffOp.REMOVED, a[x]))
		x += 1
	while y < m:
		result.append(_line(DiffOp.ADDED, b[y]))
		y += 1
	return result


## Why a turn carries no diagnostics, for an absence reason ([code]lab_data.gd[/code] [code]Absence[/code]).
static func no_diagnostics_note(reason: int) -> String:
	match reason:
		LabData.Absence.SEEDED:
			return NOTE_SEEDED
		LabData.Absence.SKIPPED:
			return NOTE_SKIPPED
		LabData.Absence.UNSUPPORTED_SCHEMA:
			return NOTE_UNSUPPORTED_SCHEMA
		LabData.Absence.EMPTY:
			return NOTE_EMPTY
		LabData.Absence.CREATED_BEFORE_DIAGNOSTICS_CAPTURE:
			return NOTE_CREATED_BEFORE_CAPTURE
	return NOTE_DEFAULT


## A JSON value as one short text: a string as is, a number in its shortest round-trip form, [code]true[/code] /
## [code]false[/code], [code]null[/code], an array as [code][{count}][/code] and an object as [code]{{count}}[/code].
static func json_scalar_to_string(value: Variant) -> String:
	match Json.kind(value):
		Json.Kind.STRING:
			return String(value)
		Json.Kind.NUMBER:
			return TextFormat.shortest(float(value))
		Json.Kind.BOOL:
			return "true" if bool(value) else "false"
		Json.Kind.ARRAY:
			return "[%d]" % Json.jarr(value).size()
		Json.Kind.OBJECT:
			return "{%d}" % Json.jobj(value).size()
	return "null"


## [param value] as indented JSON: two spaces per level from [param indent], [code]"key": value[/code], [code]{}[/code] and
## [code][][/code] for empty containers, strings escaped only for [code]\[/code], [code]"[/code] and newline. Keys are
## written as they are.
static func pretty_print_json(value: Variant, indent: int = 0) -> String:
	var pad := "  ".repeat(indent)
	var child_pad := "  ".repeat(indent + 1)
	match Json.kind(value):
		Json.Kind.OBJECT:
			var dict := Json.jobj(value)
			if dict.is_empty():
				return "{}"
			var lines := PackedStringArray()
			for key: Variant in dict:
				lines.append("%s\"%s\": %s" % [child_pad, str(key), pretty_print_json(dict[key], indent + 1)])
			return "{\n" + ",\n".join(lines) + "\n" + pad + "}"
		Json.Kind.ARRAY:
			var items := Json.jarr(value)
			if items.is_empty():
				return "[]"
			var lines := PackedStringArray()
			for item: Variant in items:
				lines.append(child_pad + pretty_print_json(item, indent + 1))
			return "[\n" + ",\n".join(lines) + "\n" + pad + "]"
		Json.Kind.STRING:
			return "\"" + String(value).replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n") + "\""
		Json.Kind.NUMBER:
			return TextFormat.shortest(float(value))
		Json.Kind.BOOL:
			return "true" if bool(value) else "false"
	return "null"


## [code]{}[/code] for empty [param text], the pretty-printed document when it parses, else the text unchanged.
static func pretty_json_or_raw(text: String) -> String:
	if text.is_empty():
		return "{}"
	var parsed := Json.parse(text)
	return pretty_print_json(parsed["value"], 0) if bool(parsed["ok"]) else text


## [param text] without leading and trailing white space as .NET [code]String.Trim()[/code] defines it.
static func net_trim(text: String) -> String:
	var start := 0
	var end := text.length()
	while start < end and is_net_white_space(text.unicode_at(start)):
		start += 1
	while end > start and is_net_white_space(text.unicode_at(end - 1)):
		end -= 1
	return text.substr(start, end - start)


## [param text] without trailing white space as .NET [code]String.TrimEnd()[/code] defines it.
static func net_trim_end(text: String) -> String:
	var end := text.length()
	while end > 0 and is_net_white_space(text.unicode_at(end - 1)):
		end -= 1
	return text.substr(0, end)


## True for the characters .NET [code]Char.IsWhiteSpace[/code] accepts.
static func is_net_white_space(code: int) -> bool:
	if code == 0x20 or (code >= 0x09 and code <= 0x0D) or code == 0x85 or code == 0xA0:
		return true
	if code < 0x1680:
		return false
	return code == 0x1680 or (code >= 0x2000 and code <= 0x200A) or code == 0x2028 or code == 0x2029 \
			or code == 0x202F or code == 0x205F or code == 0x3000


# The LCS suffix table of two key lists, flat: entry (i, j) at i * (b.size() + 1) + j.
static func _lcs_table(a: PackedStringArray, b: PackedStringArray) -> PackedInt32Array:
	var n := a.size()
	var m := b.size()
	var width := m + 1
	var lcs := PackedInt32Array()
	lcs.resize((n + 1) * width)
	lcs.fill(0)
	for i in range(n - 1, -1, -1):
		var row := i * width
		var next_row := row + width
		var key := a[i]
		for j in range(m - 1, -1, -1):
			if key == b[j]:
				lcs[row + j] = lcs[next_row + j + 1] + 1
			else:
				var down := lcs[next_row + j]
				var right := lcs[row + j + 1]
				lcs[row + j] = down if down >= right else right
	return lcs


static func _line(op: int, text: String) -> Dictionary:
	return {"op": op, "line": text}


static func _paired(mine: PromptSegment, theirs: PromptSegment) -> SegmentDiff:
	var diff := SegmentDiff.new()
	diff.pairing = SegmentPairing.BOTH
	diff.mine = mine
	diff.theirs = theirs
	diff.lines = diff_lines(render_segment_body(mine), render_segment_body(theirs))
	return diff


static func _only_mine(seg: PromptSegment) -> SegmentDiff:
	var diff := SegmentDiff.new()
	diff.pairing = SegmentPairing.ONLY_MINE
	diff.mine = seg
	for line: String in render_segment_body(seg).split("\n"):
		diff.lines.append(_line(DiffOp.ADDED, line))
	return diff


static func _only_theirs(seg: PromptSegment) -> SegmentDiff:
	var diff := SegmentDiff.new()
	diff.pairing = SegmentPairing.ONLY_THEIRS
	diff.theirs = seg
	for line: String in render_segment_body(seg).split("\n"):
		diff.lines.append(_line(DiffOp.REMOVED, line))
	return diff
