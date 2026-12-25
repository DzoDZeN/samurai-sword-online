extends Node
## In-game updater: checks the latest GitHub Release against the local version and,
## after user consent, downloads the new Windows exe and swaps it in on exit.
## Active only in an exported Windows client; editor/dev/headless runs are unsupported.
## No class_name: preload("res://scripts/app/update_manager.gd").

signal check_finished(status: String, info: Dictionary, manual: bool)
signal download_progress(received: int, total: int)
signal download_finished(ok: bool, message: String)

const GITHUB_REPO := "DzoDZeN/samurai-sword-online"
const LATEST_RELEASE_API := "https://api.github.com/repos/%s/releases/latest" % GITHUB_REPO
const RELEASES_PAGE_URL := "https://github.com/%s/releases/latest" % GITHUB_REPO
const EXE_ASSET_NAME := "SamuraiSwordOnline.exe"
const CHECK_TIMEOUT := 12.0
const DOWNLOAD_TIMEOUT := 900.0
const MIN_EXE_BYTES := 1_000_000
const UPDATE_DIR := "user://updates"
const UPDATE_FILE_NAME := "SamuraiSwordOnline.exe"
const PROGRESS_INTERVAL_MS := 100

var _check_request: HTTPRequest = null
var _download_request: HTTPRequest = null
var _checking := false
var _downloading := false
var _manual_check := false
var _download_canceled := false
var _download_total := 0
var _downloaded_path := ""
var _last_progress_ms := 0


func _process(_delta: float) -> void:
	if not _downloading or _download_request == null:
		return
	var now := Time.get_ticks_msec()
	if now - _last_progress_ms < PROGRESS_INTERVAL_MS:
		return
	_last_progress_ms = now
	var received := int(_download_request.get_downloaded_bytes())
	var total := _download_total
	if total <= 0:
		total = int(_download_request.get_body_size())
	download_progress.emit(received, total)


# =============================================================================
# Version helpers (static, unit-testable)
# =============================================================================

static func current_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "0.0.0")).strip_edges()


static func normalize_version(raw: String) -> String:
	var s := raw.strip_edges()
	if s.begins_with("v") or s.begins_with("V"):
		s = s.substr(1)
	return s.strip_edges()


static func version_parts(raw: String) -> Array[int]:
	var s := normalize_version(raw)
	for sep in ["-", "+", " "]:
		var idx := s.find(sep)
		if idx >= 0:
			s = s.substr(0, idx)
	var out: Array[int] = []
	for piece in s.split("."):
		var digits := ""
		for i in piece.length():
			var ch := piece.substr(i, 1)
			if ch >= "0" and ch <= "9":
				digits += ch
			else:
				break
		out.append(int(digits) if digits != "" else 0)
	return out


## Returns -1 when a < b, 0 when equal, 1 when a > b (numeric semver comparison).
static func compare_versions(a: String, b: String) -> int:
	var pa := version_parts(a)
	var pb := version_parts(b)
	var count := maxi(pa.size(), pb.size())
	for i in count:
		var va: int = pa[i] if i < pa.size() else 0
		var vb: int = pb[i] if i < pb.size() else 0
		if va > vb:
			return 1
		if va < vb:
			return -1
	return 0


## Parses the GitHub /releases/latest JSON payload.
## Returns {ok, error, update_available, info}.
static func parse_latest_release(data: Variant, current: String = "") -> Dictionary:
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "error": "Некорректный ответ GitHub.", "update_available": false, "info": {}}
	var rel: Dictionary = data
	var tag := str(rel.get("tag_name", "")).strip_edges()
	var latest := normalize_version(tag)
	if latest == "" or not _has_digit(latest):
		return {"ok": false, "error": "В релизе GitHub не указана версия.", "update_available": false, "info": {}}
	var cur := current.strip_edges() if current.strip_edges() != "" else current_version()
	var info := {
		"current_version": cur,
		"latest_version": latest,
		"tag": tag,
		"release_notes": str(rel.get("body", "")),
		"html_url": str(rel.get("html_url", RELEASES_PAGE_URL)),
		"download_url": "",
		"asset_size": 0,
	}
	var assets: Variant = rel.get("assets", [])
	if typeof(assets) == TYPE_ARRAY:
		for raw_asset in assets:
			if typeof(raw_asset) != TYPE_DICTIONARY:
				continue
			var asset: Dictionary = raw_asset
			if str(asset.get("name", "")) != EXE_ASSET_NAME:
				continue
			var url := str(asset.get("browser_download_url", ""))
			if url == "":
				continue
			info["download_url"] = url
			info["asset_size"] = int(asset.get("size", 0))
			break
	if compare_versions(latest, cur) <= 0:
		return {"ok": true, "error": "", "update_available": false, "info": info}
	if str(info["download_url"]) == "":
		return {"ok": false, "error": "В релизе нет файла обновления.", "update_available": false, "info": info}
	return {"ok": true, "error": "", "update_available": true, "info": info}


static func _has_digit(text: String) -> bool:
	for i in text.length():
		var ch := text.substr(i, 1)
		if ch >= "0" and ch <= "9":
			return true
	return false


# =============================================================================
# Support checks
# =============================================================================

static func is_supported() -> bool:
	return OS.get_name() == "Windows" \
		and OS.has_feature("template") \
		and not OS.has_feature("editor") \
		and DisplayServer.get_name() != "headless"


## True when the directory of the running exe is writable (so it can be replaced).
static func can_replace_self() -> bool:
	var exe_path := OS.get_executable_path()
	if exe_path == "":
		return false
	var probe := exe_path.get_base_dir().path_join(".ss_update_probe")
	var f := FileAccess.open(probe, FileAccess.WRITE)
	if f == null:
		return false
	f.close()
	DirAccess.remove_absolute(probe)
	return true


# =============================================================================
# Update check
# =============================================================================

func request_check(manual: bool = false) -> void:
	if _checking or _downloading:
		check_finished.emit("busy", {}, manual)
		return
	if not is_supported():
		check_finished.emit("unsupported", {}, manual)
		return
	_start_check_request(LATEST_RELEASE_API, manual)


func _start_check_request(url: String, manual: bool) -> void:
	_checking = true
	_manual_check = manual
	_check_request = HTTPRequest.new()
	_check_request.timeout = CHECK_TIMEOUT
	add_child(_check_request)
	_check_request.request_completed.connect(_on_check_request_completed)
	var headers := PackedStringArray([
		"User-Agent: SamuraiSwordOnline/%s" % current_version(),
		"Accept: application/vnd.github+json",
	])
	var err := _check_request.request(url, headers, HTTPClient.METHOD_GET, "")
	if err != OK:
		_cleanup_check_request()
		check_finished.emit("error", {"error": "Не удалось проверить обновления."}, manual)


func _cleanup_check_request() -> void:
	_checking = false
	if _check_request != null:
		if _check_request.request_completed.is_connected(_on_check_request_completed):
			_check_request.request_completed.disconnect(_on_check_request_completed)
		_check_request.queue_free()
		_check_request = null


func _on_check_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var manual := _manual_check
	_cleanup_check_request()
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		check_finished.emit("error", {"error": "Не удалось связаться с GitHub."}, manual)
		return
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	var res := parse_latest_release(parsed, current_version())
	if not bool(res.get("ok", false)):
		check_finished.emit("error", {"error": str(res.get("error", ""))}, manual)
		return
	var info: Dictionary = res.get("info", {})
	if bool(res.get("update_available", false)):
		check_finished.emit("available", info, manual)
	else:
		check_finished.emit("up_to_date", info, manual)


# =============================================================================
# Download
# =============================================================================

func request_download(info: Dictionary) -> void:
	if _downloading:
		return
	if not is_supported():
		download_finished.emit(false, "Автообновление доступно только в установленной версии игры.")
		return
	var url := str(info.get("download_url", ""))
	if url == "":
		download_finished.emit(false, "Не указана ссылка на обновление.")
		return
	if not can_replace_self():
		download_finished.emit(false, "Нет прав на запись в папку игры.")
		return
	var target_abs := _prepare_update_path()
	if target_abs == "":
		download_finished.emit(false, "Не удалось подготовить папку обновления.")
		return
	_start_download(url, target_abs, int(info.get("asset_size", 0)))


func _start_download(url: String, target_abs: String, expected_size: int) -> void:
	_downloaded_path = target_abs
	_download_total = expected_size
	_download_canceled = false
	_downloading = true
	_last_progress_ms = 0
	_download_request = HTTPRequest.new()
	_download_request.timeout = DOWNLOAD_TIMEOUT
	_download_request.download_file = target_abs
	_download_request.download_chunk_size = 131072
	_download_request.use_threads = true
	add_child(_download_request)
	_download_request.request_completed.connect(_on_download_request_completed)
	var headers := PackedStringArray(["User-Agent: SamuraiSwordOnline/%s" % current_version()])
	var err := _download_request.request(url, headers, HTTPClient.METHOD_GET, "")
	if err != OK:
		_cleanup_download_request()
		_downloading = false
		download_finished.emit(false, "Не удалось начать загрузку обновления.")


func cancel_download() -> void:
	if not _downloading:
		return
	_download_canceled = true
	if _download_request != null:
		_download_request.cancel_request()


func _cleanup_download_request() -> void:
	if _download_request != null:
		if _download_request.request_completed.is_connected(_on_download_request_completed):
			_download_request.request_completed.disconnect(_on_download_request_completed)
		_download_request.queue_free()
		_download_request = null


func _on_download_request_completed(result: int, response_code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	var path := _downloaded_path
	var expected := _download_total
	var canceled := _download_canceled
	_cleanup_download_request()
	_downloading = false
	if canceled:
		_remove_file(path)
		download_finished.emit(false, "Загрузка обновления отменена.")
		return
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		_remove_file(path)
		download_finished.emit(false, "Не удалось скачать обновление.")
		return
	if not validate_update_file(path, expected):
		_remove_file(path)
		download_finished.emit(false, "Файл обновления повреждён.")
		return
	download_progress.emit(maxi(expected, 1), maxi(expected, 1))
	download_finished.emit(true, "")


func _prepare_update_path() -> String:
	var dir_abs := ProjectSettings.globalize_path(UPDATE_DIR)
	if dir_abs == "":
		return ""
	var err := DirAccess.make_dir_recursive_absolute(dir_abs)
	if err != OK and err != ERR_ALREADY_EXISTS:
		return ""
	var path := dir_abs.path_join(UPDATE_FILE_NAME)
	_remove_file(path)
	return path


static func _remove_file(path: String) -> void:
	if path != "" and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


## Checks size (when known), minimum size and the Windows "MZ" header.
static func validate_update_file(path: String, expected_size: int = 0) -> bool:
	if path == "" or not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var length := int(f.get_length())
	var head := f.get_buffer(2)
	f.close()
	if length < MIN_EXE_BYTES:
		return false
	if expected_size > 0 and length != expected_size:
		return false
	if head.size() < 2 or head[0] != 0x4D or head[1] != 0x5A:
		return false
	return true


# =============================================================================
# Apply & restart
# =============================================================================

## Launches the detached PowerShell helper that waits for this process to exit,
## replaces the exe and starts it again. Returns "" on success or an error text.
func apply_downloaded_update() -> String:
	if not is_supported():
		return "Автообновление недоступно."
	if _downloaded_path == "" or not FileAccess.file_exists(_downloaded_path):
		return "Файл обновления не найден."
	var dst := OS.get_executable_path()
	if dst == "":
		return "Не удалось определить путь к игре."
	if not can_replace_self():
		return "Нет прав на запись в папку игры."
	var command := build_apply_command(_downloaded_path, dst, OS.get_process_id())
	var pid := OS.create_process("powershell.exe", PackedStringArray([
		"-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
		"-WindowStyle", "Hidden", "-Command", command,
	]), false)
	if pid <= 0:
		return "Не удалось запустить установщик обновления."
	return ""


static func _ps_quote(value: String) -> String:
	return "'" + value.replace("'", "''") + "'"


static func build_apply_command(src: String, dst: String, owner_pid: int, restart: bool = true) -> String:
	var parts := PackedStringArray()
	parts.append("$src = %s; $dst = %s; $owner = %d" % [_ps_quote(src), _ps_quote(dst), owner_pid])
	parts.append("for ($i = 0; $i -lt 240; $i++) { if (-not (Get-Process -Id $owner -ErrorAction SilentlyContinue)) { break }; Start-Sleep -Milliseconds 250 }")
	parts.append("Start-Sleep -Milliseconds 500")
	parts.append("$ok = $false; for ($i = 0; $i -lt 60; $i++) { try { Copy-Item -LiteralPath $src -Destination $dst -Force -ErrorAction Stop; $ok = $true; break } catch { Start-Sleep -Milliseconds 250 } }")
	if restart:
		parts.append("if ($ok) { Start-Process -FilePath $dst -WorkingDirectory (Split-Path -LiteralPath $dst); Remove-Item -LiteralPath $src -Force -ErrorAction SilentlyContinue }")
	else:
		parts.append("if ($ok) { Remove-Item -LiteralPath $src -Force -ErrorAction SilentlyContinue }")
	return "; ".join(parts)
