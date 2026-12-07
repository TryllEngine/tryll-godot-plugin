# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Byte, speed and time-left formats shared by the Tryll docks.
##
## Ports of Unity's [code]TryllMemoryPresentation.FmtBinaryBytes[/code] and
## [code]TryllModelManagerPresentation.FmtDecimalBytes / FmtSpeed / FmtEta[/code], with the bases and units
## of the contract's [code]formatters[/code] block. The output does not depend on the locale.
## [br][br]
## Rounding matches .NET: fixed-point numbers ([code]"0.0"[/code] style) are taken to 15 significant digits
## and then rounded half away from zero, so [code]2.345[/code] gives [code]2.35[/code]; [method eta] rounds
## the seconds half to even like [code]Math.Round[/code].

const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")


## Memory sizes, base 1024: [code]1023 B[/code], [code]1.0 KiB[/code], [code]1.0 MiB[/code], [code]1.00 GiB[/code].
static func binary_bytes(bytes: int) -> String:
	var base := float(Contract.BINARY_BYTE_BASE)
	var kib := base
	var mib := kib * base
	var gib := mib * base
	var b := float(bytes)
	if b >= gib:
		return fixed(b / gib, 2) + " " + Contract.BINARY_UNITS[3]
	if b >= mib:
		return fixed(b / mib, 1) + " " + Contract.BINARY_UNITS[2]
	if b >= kib:
		return fixed(b / kib, 1) + " " + Contract.BINARY_UNITS[1]
	return str(bytes) + " " + Contract.BINARY_UNITS[0]


## Download and file sizes, base 1000: [code]—[/code] for zero or less, [code]1 KB[/code], [code]1 MB[/code],
## [code]1.00 GB[/code].
static func decimal_bytes(bytes: int) -> String:
	var base := float(Contract.DECIMAL_BYTE_BASE)
	var b := float(bytes)
	if b >= base * base * base:
		return fixed(b / (base * base * base), 2) + " " + Contract.DECIMAL_UNITS[2]
	if b >= base * base:
		return fixed(b / (base * base), 0) + " " + Contract.DECIMAL_UNITS[1]
	if bytes <= 0:
		return Contract.DECIMAL_ZERO_OR_NEGATIVE
	return fixed(b / base, 0) + " " + Contract.DECIMAL_UNITS[0]


## Transfer speed: [code]500 B/s[/code], [code]2 KB/s[/code], [code]1.5 MB/s[/code].
static func speed(bytes_per_second: float) -> String:
	if bytes_per_second >= 1000000.0:
		return fixed(bytes_per_second / 1000000.0, 1) + " MB/s"
	if bytes_per_second >= 1000.0:
		return fixed(bytes_per_second / 1000.0, 0) + " KB/s"
	return fixed(bytes_per_second, 0) + " B/s"


## Time left: [code]—[/code] for zero, negative, infinite or NaN; [code]m:ss[/code] under an hour, else
## [code]h:mm:ss[/code] ([code]65[/code] -> [code]1:05[/code], [code]3661[/code] -> [code]1:01:01[/code]).
@warning_ignore("integer_division")
static func eta(seconds: float) -> String:
	if seconds <= 0.0 or is_inf(seconds) or is_nan(seconds):
		return "—"
	var total := round_half_even(seconds)
	var h := total / 3600
	var m := (total % 3600) / 60
	var s := total % 60
	if h > 0:
		return "%d:%02d:%02d" % [h, m, s]
	return "%d:%02d" % [m, s]


## [param value] with exactly [param decimals] digits after the point, rounded like .NET's
## [code]ToString("0.00")[/code] (15 significant digits, then half away from zero). Never uses an exponent.
@warning_ignore("integer_division")
static func fixed(value: float, decimals: int) -> String:
	decimals = clampi(decimals, 0, 9)
	if is_nan(value) or is_inf(value):
		return str(value)
	var magnitude := absf(value)
	var scaled := _scaled_half_away(magnitude, decimals)
	var unit := 1
	for i in decimals:
		unit *= 10
	var whole := scaled / unit
	var text := str(whole)
	if decimals > 0:
		text += "." + str(scaled % unit).pad_zeros(decimals)
	if value < 0.0 and scaled > 0:
		text = "-" + text
	return text


## [param value] rounded to the nearest integer, ties to even (.NET [code]Math.Round[/code]).
static func round_half_even(value: float) -> int:
	var floor_value := floorf(value)
	var diff := value - floor_value
	var result := int(floor_value)
	if diff > 0.5:
		result += 1
	elif diff == 0.5 and result % 2 != 0:
		result += 1
	return result


## [param magnitude] (>= 0) times 10^decimals, as an integer: first reduced to 15 significant digits,
## then rounded half away from zero.
@warning_ignore("integer_division")
static func _scaled_half_away(magnitude: float, decimals: int) -> int:
	var unit := pow(10.0, decimals)
	if magnitude * unit < 0.4:
		return 0
	var digits_before := int(floorf(log(magnitude) / log(10.0))) + 1
	var sig_shift := 15 - digits_before
	var significant := int(roundf(magnitude * pow(10.0, sig_shift)))
	# significant == magnitude * 10^sig_shift; take it down to 10^decimals.
	var drop := sig_shift - decimals
	if drop <= 0:
		var result := significant
		for i in -drop:
			result *= 10
		return result
	var divisor := 1
	for i in drop:
		divisor *= 10
	var quotient := significant / divisor
	var remainder := significant % divisor
	if remainder * 2 >= divisor:
		quotient += 1
	return quotient
