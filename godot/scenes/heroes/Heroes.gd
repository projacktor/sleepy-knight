class_name HeroesScreen
extends Control
## Heroes 3×3 summoning grid, ported from src/screens/HeroesScreen.tsx and
## HeroesParts.tsx. This is a reference sheet of the nine classes: bedtime
## rows × duration columns, with the player's current class highlighted.

signal nav_requested(route: StringName)

const BACKGROUND := Color("150d08")
const BUST_PATHS := {
	"monk": "res://assets/ui/misc/heroes_bust_monk.png",
	"ranger": "res://assets/ui/misc/heroes_bust_ranger.png",
	"druid": "res://assets/ui/misc/heroes_bust_druid.png",
	"rogue": "res://assets/ui/misc/heroes_bust_rogue.png",
	"knight": "res://assets/ui/misc/heroes_bust_knight.png",
	"paladin": "res://assets/ui/misc/heroes_bust_paladin.png",
	"ninja": "res://assets/ui/misc/heroes_bust_ninja.png",
	"mage": "res://assets/ui/misc/heroes_bust_mage.png",
	"warlock": "res://assets/ui/misc/heroes_bust_warlock.png",
}
const GRID_ROWS: Array[Array] = [
	["monk", "ranger", "druid"],
	["rogue", "knight", "paladin"],
	["ninja", "mage", "warlock"],
]
## English msgids from godot/i18n/*.po (the catalogs key on the English text).
const CONDITION_MSGIDS := ["7-8 h in bed", "8-9 h in bed", "9+ h in bed"]
const INTRO_MSGID := "Your sleep window picks your hero. All heroes play the same, only looks differ."

const PANEL_SCENE := preload("res://ui/common/PixelPanel.tscn")
const BUTTON_SCENE := preload("res://ui/common/PixelButton.tscn")
const TITLE_SCENE := preload("res://ui/common/ScreenTitle.tscn")
const CARD_SCRIPT := preload("res://scenes/heroes/HeroCard.gd")

const CONTENT_PADDING := 16.0

## The smoke test turns routing off so a missing destination scene cannot log
## an error while it still asserts the requested route.
var navigation_enabled: bool = true

var _game: Node = null
var _locale_node: Node = null
var _title: ScreenTitle = null
var _grid: GridContainer = null
var _cards: Dictionary = {}
var _nav_sleep: PixelButton = null
var _nav_hero_label: Label = null
var _nav_settings: PixelButton = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = KitTheme.get_shared()
	_game = get_node_or_null("/root/GameState")
	_locale_node = get_node_or_null("/root/Locale")
	_build()
	if _game != null:
		_game.connect(&"changed", _on_state_changed)
	if _locale_node != null and _locale_node.has_signal(&"locale_changed"):
		_locale_node.connect(&"locale_changed", _on_locale_changed)
	_refresh()


func get_card_count() -> int:
	return _grid.get_child_count() if _grid != null else 0


func get_card(hero_type: String) -> HeroCard:
	return _cards.get(hero_type) as HeroCard


func is_current(hero_type: String) -> bool:
	var card := get_card(hero_type)
	return card != null and card.is_current


func is_bust_loaded(hero_type: String) -> bool:
	var card := get_card(hero_type)
	return card != null and card.get_bust_texture() != null


func get_bust_path(hero_type: String) -> String:
	return String(BUST_PATHS.get(hero_type, ""))


func get_yours_text() -> String:
	var card := get_card(_current_type())
	return card.get_tag_text() if card != null else ""


## Visible text of a bottom nav item: "sleep", "hero" or "settings".
func get_nav_text(which: String) -> String:
	match which:
		"sleep":
			return _button_text(_nav_sleep)
		"hero":
			return _nav_hero_label.text if _nav_hero_label != null else ""
		"settings":
			return _button_text(_nav_settings)
	return ""


func _button_text(button: PixelButton) -> String:
	if button == null:
		return ""
	var label := button.get_node_or_null("Label") as Label
	return label.text if label != null else ""


func press_nav(name: String) -> void:
	match name:
		"sleep":
			_navigate(Routes.START_HOME)
		"settings":
			_navigate(Routes.SETTINGS)


func _build() -> void:
	var background := ColorRect.new()
	background.name = "Background"
	background.color = BACKGROUND
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var margin := MarginContainer.new()
	margin.name = "SafeMargin"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override(&"margin_left", int(CONTENT_PADDING))
	margin.add_theme_constant_override(&"margin_top", int(CONTENT_PADDING))
	margin.add_theme_constant_override(&"margin_right", int(CONTENT_PADDING))
	margin.add_theme_constant_override(&"margin_bottom", int(CONTENT_PADDING))
	add_child(margin)

	var layout := VBoxContainer.new()
	layout.name = "Layout"
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_theme_constant_override(&"separation", 10)
	margin.add_child(layout)

	_title = TITLE_SCENE.instantiate() as ScreenTitle
	_title.name = "Title"
	_title.title_size = 20
	_title.subtitle_key = INTRO_MSGID
	layout.add_child(_title)
	# The shared subtitle label does not wrap by default; an unwrapped long
	# intro would force the whole 3×3 grid wider than the portrait viewport.
	var subtitle := _title.get_node_or_null("SubtitleLabel") as Label
	if subtitle != null:
		subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	_grid = GridContainer.new()
	_grid.name = "HeroGrid"
	_grid.columns = 3
	_grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override(&"h_separation", 6)
	_grid.add_theme_constant_override(&"v_separation", 6)
	layout.add_child(_grid)
	for hero_type: String in BUST_PATHS.keys():
		var card := CARD_SCRIPT.new() as HeroCard
		card.name = "HeroCard_%s" % hero_type
		card.hero_type = hero_type
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.size_flags_vertical = Control.SIZE_EXPAND_FILL
		card.custom_minimum_size = Vector2(0.0, 118.0)
		_grid.add_child(card)
		_cards[hero_type] = card

	var nav := PANEL_SCENE.instantiate() as PixelPanel
	nav.name = "NavBar"
	nav.variant = "wood"
	layout.add_child(nav)
	var nav_box := HBoxContainer.new()
	nav_box.name = "NavRow"
	nav_box.alignment = BoxContainer.ALIGNMENT_CENTER
	nav_box.add_theme_constant_override(&"separation", 12)
	nav.get_content_box().add_child(nav_box)

	_nav_sleep = BUTTON_SCENE.instantiate() as PixelButton
	_nav_sleep.name = "NavSleep"
	_nav_sleep.compact = true
	_nav_sleep.tone = "wood"
	_nav_sleep.translation_key = "Sleep"
	_nav_sleep.pressed.connect(_navigate.bind(Routes.START_HOME))
	nav_box.add_child(_nav_sleep)

	var hero_badge := PanelContainer.new()
	hero_badge.name = "NavHero"
	hero_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color("4d3018")
	style.border_color = Color("eab54d")
	style.set_border_width_all(2)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	hero_badge.add_theme_stylebox_override(&"panel", style)
	nav_box.add_child(hero_badge)
	_nav_hero_label = Label.new()
	_nav_hero_label.name = "NavHeroLabel"
	_nav_hero_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_nav_hero_label.theme_type_variation = PixelTheme.LABEL_TEXT
	_nav_hero_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_nav_hero_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_nav_hero_label.add_theme_color_override(&"font_color", PixelTheme.COLOR_GOLD)
	_nav_hero_label.add_theme_constant_override(&"letter_spacing", 1)
	hero_badge.add_child(_nav_hero_label)

	_nav_settings = BUTTON_SCENE.instantiate() as PixelButton
	_nav_settings.name = "NavSettings"
	_nav_settings.compact = true
	_nav_settings.tone = "wood"
	_nav_settings.translation_key = "Settings"
	_nav_settings.pressed.connect(_navigate.bind(Routes.SETTINGS))
	nav_box.add_child(_nav_settings)


func _refresh() -> void:
	if _title != null:
		_title.title_text = tr("Heroes").to_upper()
	if _nav_hero_label != null:
		_nav_hero_label.text = tr("HERO")
	var current: String = _current_type()
	for row: int in range(GRID_ROWS.size()):
		for column: int in range(3):
			var hero_type := String(GRID_ROWS[row][column])
			var card: HeroCard = _cards.get(hero_type) as HeroCard
			if card == null:
				continue
			card.display_name = tr(hero_type.capitalize())
			card.condition = tr(String(CONDITION_MSGIDS[column]))
			card.is_current = hero_type == current
			if card.bust == null:
				card.bust = load(String(BUST_PATHS[hero_type])) as Texture2D


func _current_type() -> String:
	if _game == null:
		return ""
	var hero: Variant = _game.state.game.get("hero")
	if hero == null:
		return ""
	return String((hero as Dictionary).get("type", ""))


func _navigate(route: StringName) -> void:
	nav_requested.emit(route)
	if not navigation_enabled:
		return
	var router: Node = get_node_or_null("/root/SceneRouter")
	if router == null:
		return
	var path: String = Routes.scene_path(route)
	if path.is_empty():
		return
	if route == Routes.START_HOME:
		router.call(&"dismiss_to", path)
	else:
		router.call(&"go_to", path)


func _on_state_changed() -> void:
	_refresh()


func _on_locale_changed(_locale: String) -> void:
	_refresh()
