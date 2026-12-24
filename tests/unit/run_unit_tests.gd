extends SceneTree
## Unit test runner for GameCore.
## Run: godot --headless --path . --script res://tests/unit/run_unit_tests.gd
## Exit code 0 when all checks pass, 1 otherwise.

const TESTS_DIR := "res://tests/unit/"


func _initialize() -> void:
	var files: Array = []
	var dir := DirAccess.open(TESTS_DIR)
	if dir == null:
		print("[ERROR] Cannot open tests directory: ", TESTS_DIR)
		quit(1)
		return
	for file_name in dir.get_files():
		if file_name.begins_with("test_") and file_name.ends_with(".gd"):
			files.append(file_name)
	files.sort()

	var total_checks := 0
	var total_failures := 0
	var suites_run := 0
	var suites_failed := 0
	var t_start := Time.get_ticks_msec()

	for file_name in files:
		var path: String = TESTS_DIR + str(file_name)
		var script: Script = load(path)
		if script == null or not script.can_instantiate():
			print("[ERROR] Cannot load/instantiate test script: ", path)
			total_failures += 1
			suites_failed += 1
			continue
		var instance: Variant = script.new()
		if not (instance is RefCounted) or not instance.has_method("run_all"):
			continue
		var t0 := Time.get_ticks_msec()
		instance.run_all()
		var elapsed := Time.get_ticks_msec() - t0
		suites_run += 1
		total_checks += int(instance.checks)
		var suite_failures: int = instance.failures.size()
		if suite_failures > 0:
			suites_failed += 1
			total_failures += suite_failures
			print("-- %s: FAILED (%d checks, %d failures, %d ms)" % [str(file_name), int(instance.checks), suite_failures, elapsed])
		else:
			print("-- %s: OK (%d checks, %d ms)" % [str(file_name), int(instance.checks), elapsed])

	var total_ms := Time.get_ticks_msec() - t_start
	print("")
	print("UNIT TESTS: %d suites, %d checks, %d failures, %d ms" % [suites_run, total_checks, total_failures, total_ms])
	if suites_run == 0:
		print("[ERROR] No test suites were run.")
		quit(1)
		return
	quit(0 if total_failures == 0 else 1)
