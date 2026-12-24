extends RefCounted
## Minimal unit test helper (no external dependencies). Test suites extend this script
## via `extends "res://tests/unit/test_framework.gd"` and implement `run_all()`.

var checks: int = 0
var failures: Array = []
var current_test: String = ""


func begin(test_name: String) -> void:
	current_test = test_name


func _record_failure(message: String) -> void:
	var full: String = "[%s] %s" % [current_test, message]
	failures.append(full)
	print("  [FAIL] ", full)


func check(condition: bool, message: String) -> bool:
	checks += 1
	if not condition:
		_record_failure(message)
	return condition


func eq(actual: Variant, expected: Variant, message: String) -> bool:
	checks += 1
	if not _values_equal(actual, expected):
		_record_failure("%s (expected: %s, got: %s)" % [message, str(expected), str(actual)])
		return false
	return true


func neq(actual: Variant, unexpected: Variant, message: String) -> bool:
	checks += 1
	if _values_equal(actual, unexpected):
		_record_failure("%s (did not expect: %s)" % [message, str(unexpected)])
		return false
	return true


func ok(result: Dictionary, message: String = "") -> bool:
	checks += 1
	if not bool(result.get("success", false)):
		_record_failure("%s: expected success, got %s (%s)" % [message, str(result.get("code", "")), str(result.get("message", ""))])
		return false
	return true


func fail(result: Dictionary, code: String, message: String = "") -> bool:
	checks += 1
	if bool(result.get("success", true)) or str(result.get("code", "")) != code:
		_record_failure("%s: expected failure %s, got success=%s code=%s (%s)" % [message, code, str(result.get("success", "")), str(result.get("code", "")), str(result.get("message", ""))])
		return false
	return true


func _values_equal(a: Variant, b: Variant) -> bool:
	var ta: int = typeof(a)
	var tb: int = typeof(b)
	if (ta == TYPE_INT or ta == TYPE_FLOAT) and (tb == TYPE_INT or tb == TYPE_FLOAT):
		return absf(float(a) - float(b)) < 0.0001
	if ta != tb:
		return false
	return a == b
