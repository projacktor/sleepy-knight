@tool
extends EditorPlugin

var _exporter := AndroidExport.new()

func _enter_tree() -> void:
	add_export_plugin(_exporter)

func _exit_tree() -> void:
	remove_export_plugin(_exporter)

class AndroidExport extends EditorExportPlugin:
	const ENABLED := "plugins/EightBitSleep"
	const LIBRARY := "res://android/plugins/eightbitsleep-plugin.aar"

	func _get_name() -> String:
		return "EightBitSleep"

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _get_export_options(platform: EditorExportPlatform) -> Array[Dictionary]:
		if not _supports_platform(platform):
			return []
		return [{"option": {"name": ENABLED, "type": TYPE_BOOL}, "default_value": false}]

	func _get_export_option_warning(_platform: EditorExportPlatform, option: String) -> String:
		if option == ENABLED and get_option(ENABLED):
			if not get_option("gradle_build/use_gradle_build"):
				return "EightBitSleep requires Use Gradle Build."
			if not FileAccess.file_exists(LIBRARY):
				return "Build the EightBitSleep AAR with :plugin:assembleRelease before exporting."
		return ""

	func _get_android_libraries(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		return PackedStringArray([LIBRARY]) if get_option(ENABLED) else PackedStringArray()

	func _get_android_dependencies(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		return PackedStringArray(["androidx.core:core:1.13.1"]) if get_option(ENABLED) else PackedStringArray()
