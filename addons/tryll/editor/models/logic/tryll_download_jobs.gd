# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Model Manager download jobs: the list behind the downloads popover and the toolbar count badge.
##
## Port of Unity's [code]TryllModelManagerPresentation.DownloadJob[/code] reducers (spec 05 section 2.2,
## Downloads popover). Jobs are kept newest first. Speed is an exponential moving average (alpha 0.3) of
## byte deltas measured over intervals of at least 50 ms; the time left is the remaining bytes over that
## speed.
## [br][br]
## Godot addition: [code]TryllNativeModels[/code] runs at most two downloads per connection and queues the
## rest, so a request that has not reported progress yet is a [constant QUEUED] job. A queued job counts as
## active (badge and [method active_count]); its first progress makes it [constant ACTIVE] and starts the
## speed measurement from that moment. Times are seconds from any monotonic clock the caller picks
## ([code]Time.get_ticks_msec() / 1000.0[/code] in the dock).

const Presentation := preload("res://addons/tryll/editor/models/logic/tryll_model_manager_presentation.gd")

## Job phase: requested, waiting for its first progress (the native queue holds it).
const QUEUED := 0
## Job phase: progress is arriving.
const ACTIVE := 1
## Job phase: finished successfully.
const COMPLETED := 2
## Job phase: finished with an error.
const FAILED := 3

## EMA weight of a new speed sample.
const SPEED_ALPHA := 0.3
## Shortest interval, in seconds, that yields a speed sample.
const MIN_SAMPLE_SECONDS := 0.05
## Caption of a queued job card (Godot addition; Unity has no queue).
const QUEUED_CAPTION := "Queued"
## Popover header.
const POPOVER_TITLE := "Downloads"
## Text of the popover's Clear button (removes finished jobs).
const CLEAR_TEXT := "Clear"
## Popover text when there are no jobs.
const EMPTY_TEXT := "No recent downloads."


## One download, as the popover shows it.
class Job:
	extends RefCounted
	## Model name.
	var name: String = ""
	## [constant QUEUED], [constant ACTIVE], [constant COMPLETED] or [constant FAILED] of the outer script.
	var phase: int = 0
	## Bytes downloaded so far.
	var bytes: int = 0
	## Total bytes (0 when unknown).
	var total: int = 0
	## Last reported percent (0 to 100).
	var percent: float = 0.0
	## Error text of a failed job ([code]""[/code] when none was given).
	var error: String = ""
	## Clock time of the last speed sample.
	var last_time: float = 0.0
	## Byte count at the last speed sample.
	var last_bytes: int = 0
	## Smoothed speed in bytes per second (0 until the second sample).
	var speed: float = 0.0

	func _to_string() -> String:
		return "Job(%s, phase %d, %d/%d)" % [name, phase, bytes, total]


## The jobs, newest first.
var jobs: Array[Job] = []


## The job of [param model_name], or [code]null[/code].
func find(model_name: String) -> Job:
	for job: Job in jobs:
		if job.name == model_name:
			return job
	return null


## Records a download request (before any progress). Returns [code]true[/code] when a new job was added
## (the dock opens the popover then). A request for a model whose job is queued or active changes nothing
## (the native side ignores it too); a finished job is restarted as a new queued job on top.
func note_requested(model_name: String, now: float) -> bool:
	var job := find(model_name)
	if job != null and (job.phase == QUEUED or job.phase == ACTIVE):
		return false
	if job != null:
		jobs.erase(job)
	job = Job.new()
	job.name = model_name
	job.phase = QUEUED
	job.last_time = now
	jobs.insert(0, job)
	return true


## Applies a [code]download_progress[/code] event. Returns [code]true[/code] when it created the job
## (progress for a download this dock did not request; the dock opens the popover then).
func apply_progress(model_name: String, bytes: int, total: int, percent: float, now: float) -> bool:
	var job := find(model_name)
	var is_new := job == null
	if is_new:
		job = Job.new()
		job.name = model_name
		jobs.insert(0, job)
	if is_new or job.phase != ACTIVE:
		# First sample of this transfer: start measuring from here.
		job.last_time = now
		job.last_bytes = bytes
		job.speed = 0.0
		job.error = ""
	else:
		var dt := now - job.last_time
		if dt > MIN_SAMPLE_SECONDS and bytes >= job.last_bytes:
			var instant := float(bytes - job.last_bytes) / dt
			job.speed = job.speed + (instant - job.speed) * SPEED_ALPHA if job.speed > 0.0 else instant
			job.last_time = now
			job.last_bytes = bytes
	job.phase = ACTIVE
	job.bytes = bytes
	job.total = total
	job.percent = percent
	return is_new


## Applies a [code]download_complete[/code] event; [param error] is the error message ([code]""[/code]
## when none). Creates the job when it is unknown.
func apply_complete(model_name: String, success: bool, error: String) -> void:
	var job := find(model_name)
	if job == null:
		job = Job.new()
		job.name = model_name
		jobs.insert(0, job)
	job.phase = COMPLETED if success else FAILED
	job.error = error
	job.speed = 0.0
	if success:
		job.percent = 100.0


## Drops the job of [param model_name] (a deleted model). Returns whether one was removed.
func forget(model_name: String) -> bool:
	var job := find(model_name)
	if job == null:
		return false
	jobs.erase(job)
	return true


## Number of queued and active jobs (the toolbar badge; hidden at 0).
func active_count() -> int:
	var count := 0
	for job: Job in jobs:
		if job.phase == QUEUED or job.phase == ACTIVE:
			count += 1
	return count


## Badge text: the active count, or [code]""[/code] when the badge is hidden.
func badge_text() -> String:
	var count := active_count()
	return str(count) if count > 0 else ""


## Removes every finished (completed or failed) job.
func clear_finished() -> void:
	var kept: Array[Job] = []
	for job: Job in jobs:
		if job.phase == QUEUED or job.phase == ACTIVE:
			kept.append(job)
	jobs = kept


## Percent for the selected model's progress bar: the job's percent, 0 for a queued job or no job.
func percent_of(model_name: String) -> float:
	var job := find(model_name)
	if job == null or job.phase == QUEUED:
		return 0.0
	return job.percent


## Seconds left for [param job]: remaining bytes over its speed, or 0 (unknown) while the speed is at
## most 1 B/s or the total is not above the bytes so far.
static func remaining_seconds(job: Job) -> float:
	if job.speed > 1.0 and job.total > job.bytes:
		return float(job.total - job.bytes) / job.speed
	return 0.0


## Bar fraction of an active job (0..1): bytes over total, else the percent when the total is unknown.
static func fraction(job: Job) -> float:
	if job.total > 0:
		return float(job.bytes) / float(job.total)
	return job.percent / 100.0


## One popover card: [code]{name, glyph, glyph_role, show_bar, fraction, caption, caption_role}[/code].
## Queued and active jobs: glyph [code]●[/code] (warn). Active: bar plus
## [code]<bytes> / <total> · <speed> · ETA <eta>[/code]; queued: no bar, [constant QUEUED_CAPTION].
## Completed: [code]✓[/code] (ok), [code]<size> · done[/code]. Failed: [code]✗[/code] (error),
## [code]Failed — <error>[/code] in the error role.
static func card(job: Job) -> Dictionary:
	match job.phase:
		QUEUED:
			return {"name": job.name, "glyph": "●", "glyph_role": "warn", "show_bar": false, "fraction": 0.0,
					"caption": QUEUED_CAPTION, "caption_role": "dim"}
		ACTIVE:
			return {"name": job.name, "glyph": "●", "glyph_role": "warn", "show_bar": true, "fraction": fraction(job),
					"caption": Presentation.format_download_progress(job.bytes, job.total, job.speed, remaining_seconds(job)),
					"caption_role": "dim"}
		FAILED:
			return {"name": job.name, "glyph": "✗", "glyph_role": "error", "show_bar": false, "fraction": 0.0,
					"caption": Presentation.format_download_failed(job.error), "caption_role": "error"}
	var size := job.total if job.total > 0 else job.bytes
	return {"name": job.name, "glyph": "✓", "glyph_role": "ok", "show_bar": false, "fraction": 1.0,
			"caption": Presentation.format_download_done(size), "caption_role": "dim"}


## Every card, newest first.
func cards() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for job: Job in jobs:
		result.append(card(job))
	return result
