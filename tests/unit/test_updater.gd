extends "res://tests/unit/test_framework.gd"
## Tests for the in-game updater: version comparison, GitHub release parsing and file validation.

const UpdateManager = preload("res://scripts/app/update_manager.gd")


func run_all() -> void:
	test_version_compare()
	test_parse_latest_release()
	test_validate_update_file()
	test_apply_command()


func test_version_compare() -> void:
	begin("updater: version normalization and comparison")
	eq(UpdateManager.normalize_version("v0.4.0"), "0.4.0", "leading v stripped")
	eq(UpdateManager.normalize_version(" V1.2.3 "), "1.2.3", "leading V and spaces stripped")
	eq(UpdateManager.compare_versions("0.4.0", "0.4.0"), 0, "equal")
	eq(UpdateManager.compare_versions("v0.4.0", "0.4.0"), 0, "tag vs version equal")
	eq(UpdateManager.compare_versions("0.4.0", "0.3.9"), 1, "newer minor")
	eq(UpdateManager.compare_versions("0.3.0", "0.3.1"), -1, "newer patch")
	eq(UpdateManager.compare_versions("1.0", "1.0.0"), 0, "missing parts are zero")
	eq(UpdateManager.compare_versions("0.10.0", "0.9.9"), 1, "numeric not string compare")
	eq(UpdateManager.compare_versions("0.4.0", "0.4.0-beta"), 0, "suffix ignored for ordering")
	eq(UpdateManager.compare_versions("0.3.0", "0.4.0"), -1, "older version")
	check(UpdateManager.current_version() != "", "current_version is non-empty")


func test_parse_latest_release() -> void:
	begin("updater: GitHub latest release parsing")
	var payload := {
		"tag_name": "v0.5.0",
		"body": "release notes",
		"html_url": "https://github.com/example/releases/v0.5.0",
		"assets": [
			{"name": "notes.txt", "size": 10, "browser_download_url": "https://example.invalid/notes.txt"},
			{"name": "SamuraiSwordOnline.exe", "size": 123456, "browser_download_url": "https://example.invalid/SamuraiSwordOnline.exe"},
		],
	}
	var res := UpdateManager.parse_latest_release(payload, "0.4.0")
	check(bool(res.get("ok", false)), "valid payload ok")
	check(bool(res.get("update_available", false)), "newer release available")
	var info: Dictionary = res.get("info", {})
	eq(str(info.get("latest_version", "")), "0.5.0", "latest version normalized")
	eq(str(info.get("current_version", "")), "0.4.0", "current version echoed")
	eq(str(info.get("download_url", "")), "https://example.invalid/SamuraiSwordOnline.exe", "exe asset selected")
	eq(int(info.get("asset_size", 0)), 123456, "asset size parsed")

	var same := UpdateManager.parse_latest_release(payload, "0.5.0")
	check(bool(same.get("ok", false)), "same version ok")
	check(not bool(same.get("update_available", true)), "same version not available")

	var older := UpdateManager.parse_latest_release(payload, "0.6.0")
	check(bool(older.get("ok", false)), "older release ok")
	check(not bool(older.get("update_available", true)), "no downgrade")

	var no_asset := UpdateManager.parse_latest_release({"tag_name": "v0.5.0", "assets": []}, "0.4.0")
	check(not bool(no_asset.get("ok", true)), "missing exe asset rejected")
	eq(str(no_asset.get("error", "")), "В релизе нет файла обновления.", "missing asset error")

	var bad := UpdateManager.parse_latest_release("not a dict", "0.4.0")
	check(not bool(bad.get("ok", true)), "non-dict payload rejected")
	var no_tag := UpdateManager.parse_latest_release({"assets": []}, "0.4.0")
	check(not bool(no_tag.get("ok", true)), "missing tag rejected")
	var bad_tag := UpdateManager.parse_latest_release({"tag_name": "latest", "assets": []}, "0.4.0")
	check(not bool(bad_tag.get("ok", true)), "tag without digits rejected")


func test_validate_update_file() -> void:
	begin("updater: downloaded exe validation")
	var path := "user://_updater_test_tmp.exe"
	UpdateManager._remove_file(path)
	check(not UpdateManager.validate_update_file(path, 0), "missing file rejected")

	var small := PackedByteArray()
	small.resize(1024)
	small[0] = 0x4D
	small[1] = 0x5A
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(small)
	f.close()
	check(not UpdateManager.validate_update_file(path, 0), "too small file rejected")

	var good := PackedByteArray()
	good.resize(UpdateManager.MIN_EXE_BYTES + 16)
	good[0] = 0x4D
	good[1] = 0x5A
	f = FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(good)
	f.close()
	check(UpdateManager.validate_update_file(path, good.size()), "valid exe accepted")
	check(UpdateManager.validate_update_file(path, 0), "valid exe accepted without expected size")
	check(not UpdateManager.validate_update_file(path, good.size() + 1), "size mismatch rejected")

	good[0] = 0x00
	good[1] = 0x00
	f = FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(good)
	f.close()
	check(not UpdateManager.validate_update_file(path, 0), "bad MZ header rejected")
	UpdateManager._remove_file(path)


func test_apply_command() -> void:
	begin("updater: PowerShell apply command quoting")
	var cmd := UpdateManager.build_apply_command("C:/Temp/it's new.exe", "C:/Game/SamuraiSwordOnline.exe", 4242)
	check(cmd.contains("'C:/Temp/it''s new.exe'"), "single quotes escaped in source path")
	check(cmd.contains("'C:/Game/SamuraiSwordOnline.exe'"), "target path quoted")
	check(cmd.contains("$owner = 4242"), "owner pid embedded")
	check(cmd.contains("Copy-Item -LiteralPath $src -Destination $dst -Force"), "copy step present")
	check(cmd.contains("Start-Process -FilePath $dst"), "restart step present")
	check(cmd.contains("Get-Process -Id $owner"), "waits for old process")
	var no_restart := UpdateManager.build_apply_command("C:/a.exe", "C:/b.exe", 1, false)
	check(not no_restart.contains("Start-Process"), "restart can be disabled for tests")
