# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllSilentCaptureDetector
extends RefCounted
## Spots a microphone that opens but delivers only digital silence.
##
## Some systems do not fail to open the microphone when the app has no microphone access (macOS does this, and a
## muted input looks the same): the device opens and every sample is exactly zero. A working microphone never does
## that for long, because its noise floor is not zero. So a run of zero samples from the start of a capture means
## access is blocked or the input is muted, and the utterance would otherwise just never end.
## [br][br]
## Call [method reset] when a capture starts, then feed every block with [method add_frames] (stereo frames from
## [TryllMicCapture]) or [method add] (mono samples). The call that completes [constant SILENT_SECONDS] of
## all-zero audio returns [code]true[/code]; that happens at most once per capture.

## Seconds of zero samples, from the start of a capture, that count as silent.
const SILENT_SECONDS := 2.0

## True once any non-zero sample arrived in this capture.
var heard_signal: bool:
	get:
		return _heard_signal

var _samples: int = 0
var _heard_signal: bool = false
var _reported: bool = false


## Starts a new capture.
func reset() -> void:
	_samples = 0
	_heard_signal = false
	_reported = false


## Feeds the first [param count] mono [param samples] (all of them when [param count] is negative). Returns true
## exactly once per capture: when [constant SILENT_SECONDS] of audio has arrived and all of it was zero.
func add(samples: PackedFloat32Array, sample_rate: int, count: int = -1) -> bool:
	if _heard_signal or _reported or sample_rate <= 0:
		return false
	var n := samples.size() if count < 0 else mini(count, samples.size())
	for i in n:
		if samples[i] != 0.0:
			_heard_signal = true
			return false
	return _count(n, sample_rate)


## Feeds stereo [param frames] (one frame counts as one sample; both channels must be zero). Same result rule as
## [method add].
func add_frames(frames: PackedVector2Array, sample_rate: int) -> bool:
	if _heard_signal or _reported or sample_rate <= 0:
		return false
	if not TryllPcm.frames_all_zero(frames):
		_heard_signal = true
		return false
	return _count(frames.size(), sample_rate)


func _count(n: int, sample_rate: int) -> bool:
	_samples += n
	if _samples < int(sample_rate * SILENT_SECONDS):
		return false
	_reported = true
	return true
