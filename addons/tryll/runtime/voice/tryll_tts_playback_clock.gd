# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllTtsPlaybackClock
extends RefCounted
## Recovers a smooth audible-position estimate from [member TryllSpeaker.consumed_samples].
##
## That counter is a sawtooth that LEADS the true playing position by one mixer refill: the audio thread takes
## audio in blocks, so the counter jumps by a block and then stands still. Feeding it straight to a pose lookup
## puts a face early by up to one block. This estimator is a minimum envelope: the device drains at exactly the
## sample rate and cannot have played more than it was given, so for every past observation
## [code]audible(now) <= C(t) + (now - t) * rate[/code], and the tightest such bound is the best estimate.
## [br][br]
## It does not subtract the device's output latency; the caller does that (see
## [method AudioServer.get_output_latency]).
## [codeblock]
## var clock := TryllTtsPlaybackClock.new()
## clock.sample_rate = 24000
## func _process(_delta: float) -> void:
##     var audible := clock.evaluate(speaker.consumed_samples, Time.get_ticks_usec() / 1000000.0)
## [/codeblock]

## Size of the ring of past raw jumps.
const RAW_HISTORY_SIZE := 128

const _INT64_MAX := 9223372036854775807

## Smooth the raw clock. When false, or while [member sample_rate] is 0, [method evaluate] returns the raw value.
var smooth: bool = true
## How far back (seconds) past raw jumps still bound the estimate.
var window_seconds: float = 1.5
## Extra lead to take off the estimate, in milliseconds.
var output_lead_trim_ms: float = 0.0
## Sample rate of the clock (the TTS rate announced to the speaker).
var sample_rate: int = 0

## Diagnostics: the last raw value seen (-1 before the first observation).
var raw_prev: int:
	get:
		return _raw_prev
## Diagnostics: the last smoothed value returned.
var smoothed: float:
	get:
		return _smoothed_clock
## Diagnostics: observations made after the first one.
var observations: int:
	get:
		return _clock_observations
## Diagnostics: observations whose raw value had not changed.
var no_change: int:
	get:
		return _clock_no_change
## Diagnostics: observations whose raw value had changed.
var step_n: int:
	get:
		return _clock_step_n
## Diagnostics: the smallest raw step seen ([code]9223372036854775807[/code] before any).
var step_min: int:
	get:
		return _clock_step_min
## Diagnostics: the largest raw step seen.
var step_max: int:
	get:
		return _clock_step_max
## Diagnostics: the sum of every raw step seen.
var step_sum: float:
	get:
		return _clock_step_sum

var _raw_history_value: PackedInt64Array = PackedInt64Array()
var _raw_history_at: PackedFloat64Array = PackedFloat64Array()
var _raw_history_next: int = 0
var _raw_prev: int = -1
var _raw_prev_at: float = 0.0
var _smoothed_clock: float = 0.0
var _max_raw_step: int = 0
var _clock_observations: int = 0
var _clock_no_change: int = 0
var _clock_step_n: int = 0
var _clock_step_min: int = _INT64_MAX
var _clock_step_max: int = 0
var _clock_step_sum: float = 0.0


func _init() -> void:
	_raw_history_value.resize(RAW_HISTORY_SIZE)
	_raw_history_at.resize(RAW_HISTORY_SIZE)


## Forgets every observation and the diagnostics.
func reset() -> void:
	_raw_prev = -1
	_raw_prev_at = 0.0
	_smoothed_clock = 0.0
	_raw_history_next = 0
	_max_raw_step = 0
	_clock_observations = 0
	_clock_no_change = 0
	_clock_step_n = 0
	_clock_step_min = _INT64_MAX
	_clock_step_max = 0
	_clock_step_sum = 0.0


## Estimates the audible stream position in TTS samples. [param consumed_samples] is
## [member TryllSpeaker.consumed_samples]; [param now_unscaled] is a time in seconds that ignores the time scale,
## for example [code]Time.get_ticks_usec() / 1000000.0[/code]. The result never goes backwards and never exceeds
## [param consumed_samples].
func evaluate(consumed_samples: int, now_unscaled: float) -> int:
	var raw := consumed_samples
	var now := now_unscaled

	if _raw_prev >= 0:
		var d := raw - _raw_prev
		_clock_observations += 1
		if d == 0:
			_clock_no_change += 1
		else:
			_clock_step_n += 1
			_clock_step_sum += d
			if d < _clock_step_min:
				_clock_step_min = d
			if d > _clock_step_max:
				_clock_step_max = d
			if d > _max_raw_step:
				_max_raw_step = d

	if not smooth or sample_rate <= 0:
		_raw_prev = raw
		_raw_prev_at = now
		_smoothed_clock = raw
		return raw

	if raw != _raw_prev:
		# Anchor on the value BEFORE this jump: the moment the device has just drained what it held. Anchoring on
		# (new raw, now) is when raw most overestimates; the minimum envelope would then be raw itself.
		if _raw_prev >= 0:
			var slot := _raw_history_next % RAW_HISTORY_SIZE
			_raw_history_value[slot] = _raw_prev
			_raw_history_at[slot] = now
			_raw_history_next += 1
		_raw_prev = raw
		_raw_prev_at = now

	var best := INF
	var have := mini(_raw_history_next, RAW_HISTORY_SIZE)
	for i in have:
		var age := now - _raw_history_at[i]
		if age < 0.0 or age > window_seconds:
			continue
		var bound := float(_raw_history_value[i]) + age * sample_rate
		if bound < best:
			best = bound
	if best == INF:
		best = raw
	if best > raw:
		best = raw

	if output_lead_trim_ms != 0.0:
		best -= output_lead_trim_ms * sample_rate / 1000.0
	if best < 0.0:
		best = 0.0
	if best < _smoothed_clock:
		best = minf(_smoothed_clock, raw)

	_smoothed_clock = best
	return int(_smoothed_clock)


## One line describing the raw steps seen so far (for diagnostics output).
func step_summary() -> String:
	if _clock_step_n == 0:
		return "clock: no raw steps observed yet"
	var avg := _clock_step_sum / _clock_step_n
	var frame_spacing := sample_rate * 0.04 if sample_rate > 0 else 640.0
	var text := "clock raw steps over %d Updates: min %d max %d avg %.0f samples (%.1f ms avg), %d Updates saw no change. One curve frame = %.0f samples (40 ms). avg step / frame = %.2f" % [
		_clock_observations, _clock_step_min, _clock_step_max, avg, samples_to_ms(int(avg)), _clock_no_change,
		frame_spacing, avg / frame_spacing]
	if avg >= frame_spacing:
		text += "  <<< >= 1 frame per step: the raw clock alone cannot produce a fractional frame index, which is why the lerp looked bypassed."
	return text


## [param samples] at [member sample_rate] in milliseconds (0 while the rate is unknown).
func samples_to_ms(samples: int) -> float:
	return samples * 1000.0 / sample_rate if sample_rate > 0 else 0.0
