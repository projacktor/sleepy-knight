class_name Main
extends ColorRect

func _ready() -> void:
	if not GameState.is_hydrated:
		await GameState.hydrated
	var destination := Routes.START_HOME if bool(GameState.state.game.get("onboardingDone", false)) else Routes.TAVERN_ORACLE
	SceneRouter.dismiss_to(Routes.scene_path(destination))
