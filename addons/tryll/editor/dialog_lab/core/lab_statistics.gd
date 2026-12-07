# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Per-variant Dialog Lab statistics (spec 06 3.6): pass rates with 95% t-intervals over seeds, failure
## tables and the statistics JSON.
##
## [method compute] is a pure function of a run result and an optional dialogue filter, so the
## Statistics view, the export header and the headless summary report the same numbers. Seeds, not
## turns, are the independent unit: each seed's rate is one sample of the interval. Intervals are
## shown only when every variant has at least [constant MIN_SEEDS_FOR_INTERVAL] seeds.
## [br][br]
## [method Stats.to_json] writes the block embedded in the export header and the batch summary, keys in
## the exact Unity order, numbers as [code]"0.####"[/code], no white space.

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")

## Below this many seeds per variant no interval is shown.
const MIN_SEEDS_FOR_INTERVAL := 5
## Metric keys of [method Stats.difference_from_baseline] and [method VariantStats.metric].
const METRIC_TURNS := "turns"
const METRIC_CHECKS := "checks"
const METRIC_CLEAN_DIALOGUES := "clean_dialogues"
## Two-sided 95% Student-t critical values for df 1..30 (index 0 unused).
const T95: Array[float] = [
	0.0, 12.706, 4.303, 3.182, 2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228,
	2.201, 2.179, 2.160, 2.145, 2.131, 2.120, 2.110, 2.101, 2.093, 2.086,
	2.080, 2.074, 2.069, 2.064, 2.060, 2.056, 2.052, 2.048, 2.045, 2.042,
]


## A pass rate pooled over seeds, plus the per-seed rates its interval comes from.
class Rate:
	extends RefCounted
	## Passed count over all seeds.
	var passed: int = 0
	## Total count over all seeds.
	var total: int = 0
	## One rate per seed that had something to count.
	var per_seed: PackedFloat64Array = PackedFloat64Array()

	## Adds one seed: [param p] passed of [param t].
	func add(p: int, t: int) -> void:
		passed += p
		total += t
		if t > 0:
			per_seed.append(float(p) / float(t))

	## passed / total, 0 when nothing was counted.
	func rate() -> float:
		return float(passed) / float(total) if total > 0 else 0.0

	## Standard error of the mean of the per-seed rates; 0 with fewer than 2 seeds.
	func standard_error() -> float:
		var n := per_seed.size()
		if n < 2:
			return 0.0
		var mean := 0.0
		for x: float in per_seed:
			mean += x
		mean /= float(n)
		var sum_sq := 0.0
		for x: float in per_seed:
			sum_sq += (x - mean) * (x - mean)
		return sqrt(sum_sq / float(n - 1) / float(n))

	## Half-width of the 95% t-interval (df = seeds - 1).
	func half_width() -> float:
		return Rate.t_critical_95(per_seed.size() - 1) * standard_error()

	## Two-sided 95% Student-t critical value; 0 for df < 1, the table up to 30, then 1.96 + 2.4 / df.
	static func t_critical_95(df: int) -> float:
		if df < 1:
			return 0.0
		if df < T95.size():
			return T95[df]
		return 1.96 + 2.4 / float(df)

	## Lower interval bound, at least 0.
	func low() -> float:
		return maxf(0.0, rate() - half_width())

	## Upper interval bound, at most 1.
	func high() -> float:
		return minf(1.0, rate() + half_width())


## One variant's headline numbers.
class VariantStats:
	extends RefCounted
	## Variant position.
	var variant_index: int = 0
	## Variant label.
	var label: String = ""
	## Variant swatch.
	var swatch: Color = Color.WHITE
	## Number of samples (seeds).
	var seeds: int = 0
	## Generated turns whose checks all passed (errors and not-run turns count as not passed).
	var turns: Rate = Rate.new()
	## Authored checks on generated turns (the built-in gate is not counted).
	var checks: Rate = Rate.new()
	## Dialogue x seed runs in which every generated turn passed.
	var clean_dialogues: Rate = Rate.new()
	## Generated turns that ended in an error.
	var errors: int = 0
	## Generated turns that never ran.
	var not_run: int = 0
	## Median words of turns that ran, or [code]null[/code].
	var median_words: Variant = null
	## 90th percentile words, or [code]null[/code].
	var p90_words: Variant = null
	## Median time to first token (turns with one), or [code]null[/code].
	var median_ttft_ms: Variant = null
	## 90th percentile time to first token, or [code]null[/code].
	var p90_ttft_ms: Variant = null

	## The [Rate] of a metric key ([code]turns[/code], [code]checks[/code], [code]clean_dialogues[/code]).
	func metric(key: String) -> Rate:
		match key:
			"checks":
				return checks
			"clean_dialogues":
				return clean_dialogues
		return turns


## One generated turn's failures per variant: failed seeds of seeds.
class TurnFailRow:
	extends RefCounted
	## Dialogue index.
	var dialogue_index: int = 0
	## Step index within the dialogue.
	var step_index: int = 0
	## Index in the sample's flat turn list.
	var flat_index: int = 0
	## The user line.
	var user: String = ""
	## Failed seeds per variant.
	var failed: PackedInt32Array = PackedInt32Array()
	## Seeds per variant.
	var seeds: PackedInt32Array = PackedInt32Array()


## One check type's failures per variant: failed of evaluated.
class CheckTypeRow:
	extends RefCounted
	## Check type id (or the kind when the type is empty).
	var check_type: String = ""
	## Failed outcomes per variant.
	var failed: PackedInt32Array = PackedInt32Array()
	## Evaluated outcomes per variant.
	var evaluated: PackedInt32Array = PackedInt32Array()


## The statistics of one run (and one dialogue filter).
class Stats:
	extends RefCounted
	## Per-variant numbers ([VariantStats]).
	var variants: Array = []
	## One row per generated turn in the filter ([TurnFailRow]).
	var where_turns_fail: Array = []
	## One row per check type, sorted ordinal ([CheckTypeRow]).
	var by_check_type: Array = []
	## The dialogue filter, or -1 for every dialogue.
	var dialogue: int = -1

	## Smallest seed count over the variants.
	func min_seeds() -> int:
		if variants.is_empty():
			return 0
		var lowest := 2147483647
		for v: VariantStats in variants:
			lowest = mini(lowest, v.seeds)
		return lowest

	## True when every variant has enough seeds for an interval.
	func intervals_available() -> bool:
		return min_seeds() >= MIN_SEEDS_FOR_INTERVAL

	## Variant [param vi] minus variant 0 for a metric key, with the half-width of a 95% interval on the
	## difference (Welch's standard error, df = the smaller seed count - 1):
	## [code]{difference: float, half_width: float}[/code].
	func difference_from_baseline(metric_key: String, vi: int) -> Dictionary:
		var a: Rate = (variants[vi] as VariantStats).metric(metric_key)
		var b: Rate = (variants[0] as VariantStats).metric(metric_key)
		var se := sqrt(a.standard_error() * a.standard_error() + b.standard_error() * b.standard_error())
		var df := mini(a.per_seed.size(), b.per_seed.size()) - 1
		return {"difference": a.rate() - b.rate(), "half_width": Rate.t_critical_95(df) * se}

	## The statistics JSON of the export header and the batch summary.
	func to_json() -> String:
		var with_interval := intervals_available()
		var items := PackedStringArray()
		for v: VariantStats in variants:
			items.append("{" + "\"index\":%d,\"label\":%s,\"seeds\":%d," % [v.variant_index, TextFormat.quote(v.label), v.seeds]
					+ "\"turns_passed\":%s,\"checks_passed\":%s," % [_rate_json(v.turns, with_interval), _rate_json(v.checks, with_interval)]
					+ "\"clean_dialogues\":%s," % _rate_json(v.clean_dialogues, with_interval)
					+ "\"errors\":%d,\"not_run\":%d," % [v.errors, v.not_run]
					+ "\"words_median\":%s,\"words_p90\":%s," % [_opt(v.median_words), _opt(v.p90_words)]
					+ "\"ttft_ms_median\":%s,\"ttft_ms_p90\":%s" % [_opt(v.median_ttft_ms), _opt(v.p90_ttft_ms)]
					+ "}")
		return "{\"interval\":\"t95 over per-seed rates\",\"min_seeds_for_interval\":%d,\"variants\":[%s]}" % [
			MIN_SEEDS_FOR_INTERVAL, ",".join(items)]

	static func _rate_json(r: Rate, with_interval: bool) -> String:
		var text := "{\"passed\":%d,\"total\":%d,\"rate\":%s" % [r.passed, r.total, TextFormat.num4(r.rate())]
		if with_interval:
			text += ",\"ci95\":[%s,%s]" % [TextFormat.num4(r.low()), TextFormat.num4(r.high())]
		return text + "}"

	static func _opt(value: Variant) -> String:
		return TextFormat.num4(float(value)) if value != null else "null"


## The statistics of [param run] (a [code]lab_data.gd[/code] [code]RunResult[/code]), over every dialogue or only
## dialogue [param dialogue] (-1 = all).
static func compute(run: LabData.RunResult, dialogue: int = -1) -> Stats:
	var stats := Stats.new()
	stats.dialogue = dialogue
	if run == null or run.snapshot == null:
		return stats
	var snapshot := run.snapshot
	var variant_count := snapshot.variants.size()
	var by_variant: Array = []
	for vi in variant_count:
		var samples: Array = []
		for sample: LabData.SampleResult in run.samples:
			if sample.variant_index == vi:
				samples.append(sample)
		by_variant.append(samples)

	for vi in variant_count:
		var v: LabData.VariantSnapshot = snapshot.variants[vi]
		var vs := VariantStats.new()
		vs.variant_index = vi
		vs.label = v.label
		vs.swatch = v.swatch
		vs.seeds = (by_variant[vi] as Array).size()
		var words: Array[float] = []
		var ttft: Array[float] = []
		for sample: LabData.SampleResult in by_variant[vi]:
			var tk := 0
			var tn := 0
			var ck := 0
			var cn := 0
			var dk := 0
			var dn := 0
			var groups := _group_by_dialogue(sample.turns, dialogue)
			for group: Array in groups:
				var generated: Array = []
				for t: LabData.TurnRecord in group:
					if not t.seeded:
						generated.append(t)
				if generated.is_empty():
					continue
				var clean := true
				for t: LabData.TurnRecord in generated:
					tn += 1
					if t.status == LabData.CellStatus.OK:
						tk += 1
					else:
						clean = false
					if t.status == LabData.CellStatus.ERROR:
						vs.errors += 1
					if t.status == LabData.CellStatus.SKIPPED:
						vs.not_run += 1
					for o: LabData.CheckOutcome in t.check_outcomes:
						if o.scope == LabData.CheckScope.GATE:
							continue
						cn += 1
						if o.passed:
							ck += 1
					if t.status == LabData.CellStatus.OK or t.status == LabData.CellStatus.CHECK_FAIL:
						words.append(float(t.words))
						if t.ttft_ms > 0:
							ttft.append(float(t.ttft_ms))
				dn += 1
				if clean:
					dk += 1
			vs.turns.add(tk, tn)
			vs.checks.add(ck, cn)
			vs.clean_dialogues.add(dk, dn)
		vs.median_words = percentile(words, 0.5)
		vs.p90_words = percentile(words, 0.9)
		vs.median_ttft_ms = percentile(ttft, 0.5)
		vs.p90_ttft_ms = percentile(ttft, 0.9)
		stats.variants.append(vs)

	if not run.samples.is_empty():
		var template: LabData.SampleResult = run.samples[0]
		for g in template.turns.size():
			var t: LabData.TurnRecord = template.turns[g]
			if t.seeded or not _in_filter(t.dialogue_index, dialogue):
				continue
			var row := TurnFailRow.new()
			row.dialogue_index = t.dialogue_index
			row.step_index = t.turn_index
			row.flat_index = g
			row.user = t.user_text
			row.failed.resize(variant_count)
			row.seeds.resize(variant_count)
			for vi in variant_count:
				for sample: LabData.SampleResult in by_variant[vi]:
					if g >= sample.turns.size():
						continue
					row.seeds[vi] += 1
					if (sample.turns[g] as LabData.TurnRecord).status != LabData.CellStatus.OK:
						row.failed[vi] += 1
			stats.where_turns_fail.append(row)

	var types: Dictionary = {}
	for vi in variant_count:
		for sample: LabData.SampleResult in by_variant[vi]:
			for t: LabData.TurnRecord in sample.turns:
				if t.seeded or not _in_filter(t.dialogue_index, dialogue):
					continue
				for o: LabData.CheckOutcome in t.check_outcomes:
					var type_key := o.kind if o.check_type.is_empty() else o.check_type
					if not types.has(type_key):
						var new_row := CheckTypeRow.new()
						new_row.check_type = type_key
						new_row.failed.resize(variant_count)
						new_row.evaluated.resize(variant_count)
						types[type_key] = new_row
					var type_row: CheckTypeRow = types[type_key]
					type_row.evaluated[vi] += 1
					if not o.passed:
						type_row.failed[vi] += 1
	var keys: Array = types.keys()
	keys.sort_custom(_ordinal_less)
	for key: Variant in keys:
		stats.by_check_type.append(types[key])
	return stats


## Two-sided 95% Student-t critical value; 0 for df < 1, the table up to 30, then 1.96 + 2.4 / df.
static func t_critical_95(df: int) -> float:
	return Rate.t_critical_95(df)


## Nearest-rank percentile of [param values]; [code]null[/code] for no data.
static func percentile(values: Array[float], p: float) -> Variant:
	if values.is_empty():
		return null
	var sorted := values.duplicate()
	sorted.sort()
	var rank := ceili(p * sorted.size())
	return sorted[clampi(rank - 1, 0, sorted.size() - 1)]


## [code]"0.####"[/code] number text.
static func format_number(x: float) -> String:
	return TextFormat.num4(x)


static func _in_filter(dialogue_index: int, dialogue: int) -> bool:
	return dialogue < 0 or dialogue == dialogue_index


# Turns grouped by dialogue index, groups in order of first appearance, filter applied.
static func _group_by_dialogue(turns: Array, dialogue: int) -> Array:
	var order: Array[int] = []
	var groups: Dictionary = {}
	for t: LabData.TurnRecord in turns:
		if not _in_filter(t.dialogue_index, dialogue):
			continue
		if not groups.has(t.dialogue_index):
			groups[t.dialogue_index] = []
			order.append(t.dialogue_index)
		(groups[t.dialogue_index] as Array).append(t)
	var result: Array = []
	for d: int in order:
		result.append(groups[d])
	return result


# Ordinal (code point) comparison, like StringComparer.Ordinal.
static func _ordinal_less(a: Variant, b: Variant) -> bool:
	return String(a) < String(b)
