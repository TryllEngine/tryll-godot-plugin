# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Parsing and text helpers for RetrieveNode diagnostics (spec 06 2.3, retrieval helpers).
##
## Port of Unity's [code]TryllDialogLabRetrieval[/code]. [method parse_hits] reads
## [code]diagnostics.output.results[][/code] in server rank order into [HitRow]s; an optional number stays
## [code]null[/code] when the server sent JSON null or nothing (a lexical-only hit has no distance), and is never
## read as 0. The [code]format_*[/code] functions give the Turn Inspector's Retrieval strings verbatim.

const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")

## The retrieval mode used when the parameters name none.
const DEFAULT_MODE := "Dense"
## [code]rrf_k[/code] used when the parameters carry none.
const DEFAULT_RRF_K := 60
## Shown for a missing distance.
const DASH := "—"


## One retrieval hit.
class HitRow:
	extends RefCounted
	## Record id.
	var id: String = ""
	## Record text.
	var text: String = ""
	## Distance, or [code]null[/code] (lexical-only hit, no dense leg).
	var distance: Variant = null
	## BM25 score, or [code]null[/code].
	var bm25_score: Variant = null
	## Rank in the dense leg ([int]), or [code]null[/code].
	var rank_dense: Variant = null
	## Rank in the sparse leg ([int]), or [code]null[/code].
	var rank_sparse: Variant = null

	## The distance as [code]0.0000[/code], or [code]—[/code] when there is none.
	func format_distance() -> String:
		return TextFormat.fixed(float(distance), 4) if distance != null else "—"


## The hits of [param results] (the [code]output.results[][/code] value) in server order. Null entries are skipped.
static func parse_hits(results: Variant) -> Array:
	var rows: Array = []
	for hit: Variant in Json.jarr(results):
		if Json.is_null(hit):
			continue
		var row := HitRow.new()
		row.id = Json.jstr(Json.jget(hit, "id"))
		row.text = Json.jstr(Json.jget(hit, "text"))
		row.distance = Json.opt_num(Json.jget(hit, "distance"))
		row.bm25_score = Json.opt_num(Json.jget(hit, "bm25_score"))
		var rank_dense: Variant = Json.jget(hit, "rank_dense")
		if Json.is_number(rank_dense):
			row.rank_dense = Json.jint(rank_dense)
		var rank_sparse: Variant = Json.jget(hit, "rank_sparse")
		if Json.is_number(rank_sparse):
			row.rank_sparse = Json.jint(rank_sparse)
		rows.append(row)
	return rows


## [param distance] as [code]0.0000[/code], or [code]—[/code] for [code]null[/code].
static func format_distance(distance: Variant) -> String:
	return TextFormat.fixed(float(distance), 4) if distance != null else DASH


## [code]{count} results · {mode}[/code], plus [code] · rrf_k {k}[/code] in Hybrid mode (any case), then
## [code] · threshold {0.00}[/code]. An empty mode reads as [constant DEFAULT_MODE].
static func format_header(result_count: int, retrieval_mode: String, threshold: float, rrf_k: int) -> String:
	var mode := DEFAULT_MODE if retrieval_mode.is_empty() else retrieval_mode
	var text := "%d results · %s" % [result_count, mode]
	if mode.to_lower() == "hybrid":
		text += " · rrf_k %d" % rrf_k
	return text + " · threshold " + TextFormat.fixed(threshold, 2)


## The message shown for a retrieval with no hits, by mode (any case; empty reads as Dense).
static func format_empty_message(retrieval_mode: String) -> String:
	var mode := (DEFAULT_MODE if retrieval_mode.is_empty() else retrieval_mode).to_lower()
	if mode == "lexical":
		return "No BM25 hits → not_found exit."
	if mode == "hybrid":
		return "No fused hits → not_found exit."
	return "No hit under threshold → not_found exit."


## The meta line of a hit: [code]bm25 {0.###}[/code], [code]d#{rank_dense}[/code] and [code]s#{rank_sparse}[/code] (the
## present ones) joined by [code] · [/code]; [code]""[/code] when none is present.
static func format_hit_meta(hit: HitRow) -> String:
	var parts := PackedStringArray()
	if hit.bm25_score != null:
		parts.append("bm25 " + TextFormat.fixed(float(hit.bm25_score), 3, true))
	if hit.rank_dense != null:
		parts.append("d#%d" % int(hit.rank_dense))
	if hit.rank_sparse != null:
		parts.append("s#%d" % int(hit.rank_sparse))
	return " · ".join(parts)
