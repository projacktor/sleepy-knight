class_name Routes
extends RefCounted
## Screen route table for the Godot port.
##
## The React Native client navigates with expo-router paths such as "/chest"
## (see app/*.tsx). The port keeps one table of scene paths here so screens and
## the router never spell "res://..." strings themselves.
##
## A route may point at a scene that another agent has not ported yet: SceneRouter
## logs one clear error and stays on the current screen instead of crashing.
## Update a path here when the screen lands; no other file has to change.

const START_HOME: StringName = &"start_home"
const JOURNEY: StringName = &"journey"
const LUMA_TUTORIAL: StringName = &"luma_tutorial"
const TAVERN_ORACLE: StringName = &"tavern_oracle"
const MORNING: StringName = &"morning"
const CHEST: StringName = &"chest"
const DEATH: StringName = &"death"
const RESURRECTION: StringName = &"resurrection"
const INVENTORY: StringName = &"inventory"
const JOURNAL: StringName = &"journal"
const MOSAIC: StringName = &"mosaic"
const HEROES: StringName = &"heroes"
const SETTINGS: StringName = &"settings"
const SLEEP_PLAN: StringName = &"sleep_plan"
const ONBOARDING: StringName = &"onboarding"
const HERO_CEREMONY: StringName = &"hero_ceremony"
const MORNING_CHAT: StringName = &"morning_chat"
const GUIDE: StringName = &"guide"
const ART_GALLERY: StringName = &"art_gallery"

## Paths shared by the main screens and their sub-routes.
const SCENES: Dictionary[StringName, String] = {
	START_HOME: "res://scenes/home/Home.tscn",
	JOURNEY: "res://scenes/journey/JourneyStage.tscn",
	LUMA_TUTORIAL: "res://scenes/tutorial/LumaTutorial.tscn",
	TAVERN_ORACLE: "res://scenes/oracle/Oracle.tscn",
	MORNING: "res://scenes/morning/Morning.tscn",
	CHEST: "res://scenes/chest/Chest.tscn",
	DEATH: "res://scenes/death/Death.tscn",
	RESURRECTION: "res://scenes/resurrection/Resurrection.tscn",
	INVENTORY: "res://scenes/inventory/Inventory.tscn",
	JOURNAL: "res://scenes/journal/Journal.tscn",
	MOSAIC: "res://scenes/mosaic/Mosaic.tscn",
	HEROES: "res://scenes/heroes/Heroes.tscn",
	SETTINGS: "res://scenes/settings/Settings.tscn",
	SLEEP_PLAN: "res://scenes/sleep_plan/SleepPlan.tscn",
	ONBOARDING: "res://scenes/onboarding/Onboarding.tscn",
	HERO_CEREMONY: "res://scenes/ceremony/HeroCeremony.tscn",
	MORNING_CHAT: "res://scenes/morning/MorningChat.tscn",
	GUIDE: "res://scenes/guide/Guide.tscn",
	ART_GALLERY: "res://scenes/art_gallery/ArtGallery.tscn",
}


## Scene path for a route, or "" when the route is unknown.
static func scene_path(route: StringName) -> String:
	return SCENES.get(route, "")
