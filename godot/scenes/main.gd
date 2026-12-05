class_name Main
extends Control

const HERO_TYPES: Array[String] = [
	"monk", "ranger", "druid", "rogue", "knight",
	"paladin", "ninja", "mage", "warlock",
]

var _stage: JourneyStage
var _hero_index: int = 4
var _hero_label: Button
var _hp_label: Button


func _ready() -> void:
	var stage_scene: PackedScene = load("res://scenes/journey/JourneyStage.tscn") as PackedScene
	_stage = stage_scene.instantiate() as JourneyStage
	_stage.name = "JourneyStage"
	_stage.set_anchors_preset(Control.PRESET_FULL_RECT)
	_stage.hp = 5
	_stage.xp = 1500
	_stage.level = 3
	_stage.hero_type = "knight"
	add_child(_stage)

	var row: PanelContainer = PanelContainer.new()
	row.name = "DevRow"
	row.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	row.offset_top = -32.0
	row.offset_bottom = 0.0
	add_child(row)
	var box: HBoxContainer = HBoxContainer.new()
	row.add_child(box)
	_hero_label = Button.new()
	_hero_label.text = "DEV hero: knight"
	_hero_label.pressed.connect(_cycle_hero)
	box.add_child(_hero_label)
	_hp_label = Button.new()
	_hp_label.text = "DEV hp: 5"
	_hp_label.pressed.connect(_cycle_hp)
	box.add_child(_hp_label)


func _cycle_hero() -> void:
	_hero_index = (_hero_index + 1) % HERO_TYPES.size()
	_stage.hero_type = HERO_TYPES[_hero_index]
	_hero_label.text = "DEV hero: " + HERO_TYPES[_hero_index]


func _cycle_hp() -> void:
	_stage.hp = (_stage.hp + 1) % 8
	_hp_label.text = "DEV hp: " + str(_stage.hp)
