extends Node
## Boot scene controller: chooses dedicated server mode or client mode.
## Server mode: "--server" in command line args or the "dedicated_server" feature tag.
## Client mode: creates the "Client" (ClientController) and "UI" (UIManager) child nodes.

const SERVER_SCENE_PATH := "res://scenes/server/server_main.tscn"
const CLIENT_SCRIPT_PATH := "res://scripts/client/client_controller.gd"
const UPDATE_MANAGER_PATH := "res://scripts/app/update_manager.gd"
const UI_SCRIPT_PATH := "res://scripts/ui/ui_manager.gd"


func _ready() -> void:
	if is_server_mode():
		_boot_server()
	else:
		_boot_client()


static func is_server_mode() -> bool:
	if OS.has_feature("dedicated_server"):
		return true
	for arg in OS.get_cmdline_args():
		if arg == "--server":
			return true
	for arg in OS.get_cmdline_user_args():
		if arg == "--server":
			return true
	return false


func _boot_server() -> void:
	if not ResourceLoader.exists(SERVER_SCENE_PATH):
		push_error("AppManager: server scene not found: " + SERVER_SCENE_PATH)
		get_tree().quit(1)
		return
	get_tree().change_scene_to_file.call_deferred(SERVER_SCENE_PATH)


func _boot_client() -> void:
	if not ResourceLoader.exists(CLIENT_SCRIPT_PATH):
		push_error("AppManager: client controller not found: " + CLIENT_SCRIPT_PATH)
		get_tree().quit(1)
		return
	if not ResourceLoader.exists(UI_SCRIPT_PATH):
		push_error("AppManager: UI manager not found: " + UI_SCRIPT_PATH)
		get_tree().quit(1)
		return
	var client_script: Script = load(CLIENT_SCRIPT_PATH)
	var client: Node = client_script.new()
	client.name = "Client"
	add_child(client)
	if ResourceLoader.exists(UPDATE_MANAGER_PATH):
		var updater_script: Script = load(UPDATE_MANAGER_PATH)
		var updater: Node = updater_script.new()
		updater.name = "Updater"
		add_child(updater)
	var ui_script: Script = load(UI_SCRIPT_PATH)
	var ui: Node = ui_script.new()
	ui.name = "UI"
	add_child(ui)
