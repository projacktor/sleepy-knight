extends SceneTree
## Smoke test for the Luma tutorial scene.
##
##   godot --headless --path godot --script res://scenes/tutorial/_dev/tutorial_smoke.gd
##
## Walks the three steps through the same code path as the Next button
## (LumaTutorial.next_pressed) and asserts:
##   (a) env_fire and env_candle keep advancing monotonically with the wall
##       clock and are never reset or stopped by step changes (their playback
##       must survive pose swaps untouched);
##   (b) the background node's transform is identical before and after every
##       step (the art never moves or scrolls);
##   (c) the shown text changes on every step and equals the strings.ts msgids;
##   (d) finished(skipped=false) fires after the last step ("Got it") and
##       finished(skipped=true) fires from Skip.
## Also checks the Luma gesture strips swap per step (welcome/question pose).
## Prints every assertion and exits non-zero on failure.

const TUTORIAL_SCENE: PackedScene = preload("res://scenes/tutorial/LumaTutorial.tscn")
const WELCOME_BLINK: SpriteFrames = preload("res://assets/luma/tavern_welcome/luma_blink.tres")
const WELCOME_TALK: SpriteFrames = preload("res://assets/luma/tavern_welcome/luma_talk.tres")
const QUESTION_BLINK: SpriteFrames = preload("res://assets/luma/tavern_question/luma_blink.tres")
const QUESTION_TALK: SpriteFrames = preload("res://assets/luma/tavern_question/luma_talk.tres")

const AMBIENT_FPS := 1.43 # env_* strips: one frame per 700 ms (scene.json)
const SAMPLE_SECS := 0.2
const DELTA_TOLERANCE := 1.5 # frames; wraps/restarts blow well past this
# Language enum of the Locale autoload (godot/state/locale.gd).
const LANGUAGE_RUSSIAN := 1
const LANGUAGE_ENGLISH := 2
const LANGUAGE_CHINESE := 3

# Expected shown text per step: title + "\n" + body, exactly the strings.ts
# msgids (the English pin in _run keeps tr() on those msgids).
const STEP_TEXTS: Array[String] = [
	"1. Tap Sleep at night\nBedtime? One tap on Sleep and your hero sets off on a night adventure while you rest.",
	"2. Wake up on time\nWake up near your window and the hero comes home with loot and XP. Short or late nights cost hearts.",
	"3. Survive the week\n7 clean nights in a row: level up plus a loot chest. At 0 hearts your hero dies. One resurrection per 7 days.",
]

var _checks := 0
var _failures := 0
var _original_language := 0
var _wall_start_msec := 0
var _wall_prev_msec := 0
var _last_pos := [-1.0, -1.0] # frame + frame_progress per ambient (0=fire, 1=candle)
var _advance_total := [0.0, 0.0]
var _loop_len := [6.0, 6.0] # frame_order loops of the env strips


func _initialize() -> void:
	_run() # async entry: drives the test while the tree processes


func _run() -> void:
	await process_frame
	# The Locale autoload applies the persisted user://locale.cfg choice during
	# its own _ready, so the ambient language here is whatever the last manual
	# run left behind and the English assertions below failed whenever the file
	# held ru or zh-Hans. Pin English before spawning anything, like
	# screens_batch_c1_smoke.gd does — but through the Locale node itself, not
	# just TranslationServer, because the locale checks below switch with
	# set_language() and only real changes emit the locale_changed signal that
	# LumaTutorial refreshes on. The ambient choice is restored at the end.
	var locale := root.get_node(^"Locale")
	_original_language = int(locale.call("get_language"))
	locale.call("set_language", LANGUAGE_ENGLISH)
	var tutorial := TUTORIAL_SCENE.instantiate() as LumaTutorial
	root.add_child(tutorial)
	await process_frame

	var fire := tutorial.get_node(^"Stage/EnvFire") as AnimatedSprite2D
	var candle := tutorial.get_node(^"Stage/EnvCandle") as AnimatedSprite2D
	var luma := tutorial.get_node(^"Stage/Luma") as LumaActor
	var background := tutorial.get_node(^"Stage/Background") as Node2D
	var stage := tutorial.get_node(^"Stage") as Node2D
	_loop_len = [
		float(fire.sprite_frames.get_frame_count(&"default")),
		float(candle.sprite_frames.get_frame_count(&"default")),
	]

	var bg_transform := background.transform
	var stage_transform := stage.transform
	var finished_args: Array = []
	tutorial.finished.connect(func(skipped: bool): finished_args.append(skipped))

	_wall_start_msec = Time.get_ticks_msec()
	_wall_prev_msec = _wall_start_msec
	_sample_ambients(fire, candle, "start")

	var talk_strips := [WELCOME_TALK, QUESTION_TALK, WELCOME_TALK]
	var blink_strips := [WELCOME_BLINK, QUESTION_BLINK, WELCOME_BLINK]
	var prev_text := ""
	for step in 3:
		# (c) after the typewriter reveal the step's full line is shown
		while tutorial.is_revealing():
			_check(luma.sprite_frames == talk_strips[step],
				"step %d: Luma talks while the line is revealing" % (step + 1))
			await create_timer(SAMPLE_SECS).timeout
			_sample_ambients(fire, candle, "step %d reveal" % (step + 1))
		await create_timer(0.15).timeout # Luma settles back to blinks
		_sample_ambients(fire, candle, "step %d shown" % (step + 1))

		var shown := tutorial.shown_text()
		_check(shown != prev_text, "step %d: shown text changed" % (step + 1))
		_check(shown == STEP_TEXTS[step],
			"step %d: shown text matches the strings.ts msgids" % (step + 1))
		prev_text = shown
		_check(luma.sprite_frames == blink_strips[step],
			"step %d: Luma gesture strips match the step pose" % (step + 1))

		# advance through the same code path as the Next button
		var fire_before := _pos(fire)
		var candle_before := _pos(candle)
		tutorial.next_pressed()
		await process_frame
		await process_frame
		_sample_ambients(fire, candle, "step %d after Next" % (step + 1))
		_check_advance(fire, 0, fire_before, "step %d env_fire" % (step + 1))
		_check_advance(candle, 1, candle_before, "step %d env_candle" % (step + 1))
		# (b) the art layers never move
		_check(background.transform == bg_transform,
			"step %d: background transform identical before and after" % (step + 1))
		_check(stage.transform == stage_transform,
			"step %d: stage transform identical before and after" % (step + 1))
		if step == 2:
			break

	# (d) the last Next press was "Got it" and finished with skipped=false
	_check(tutorial.next_label() == "Got it", "step 3: the Next button reads 'Got it'")
	_check(finished_args == [false], "finished(skipped=false) after the last step")

	# (d) Skip finishes immediately with skipped=true, on a fresh instance
	var skip_run := TUTORIAL_SCENE.instantiate() as LumaTutorial
	root.add_child(skip_run)
	await process_frame
	var skip_args: Array = []
	skip_run.finished.connect(func(skipped: bool): skip_args.append(skipped))
	skip_run.skip_pressed()
	await process_frame
	_check(skip_args == [true], "finished(skipped=true) from Skip")

	# (a) both flames advanced over the whole run and never stopped
	var wall_total := (Time.get_ticks_msec() - _wall_start_msec) / 1000.0
	_check(_advance_total[0] > 3.0, "env_fire advanced over the run (%.1f frames)" % _advance_total[0])
	_check(_advance_total[1] > 3.0, "env_candle advanced over the run (%.1f frames)" % _advance_total[1])
	_check(absf(_advance_total[0] - wall_total * AMBIENT_FPS) <= 4.0,
		"env_fire total advance matches the wall clock (%.1f vs %.1f frames)" % [_advance_total[0], wall_total * AMBIENT_FPS])
	_check(absf(_advance_total[1] - wall_total * AMBIENT_FPS) <= 4.0,
		"env_candle total advance matches the wall clock (%.1f vs %.1f frames)" % [_advance_total[1], wall_total * AMBIENT_FPS])

	var localized_run := TUTORIAL_SCENE.instantiate() as LumaTutorial
	root.add_child(localized_run)
	await process_frame
	var localized_nameplate := localized_run.get_node(^"Stage/Nameplate") as Label
	var localized_title := localized_run.get_node(^"Stage/SpeechTitle") as Label
	var localized_body := localized_run.get_node(^"Stage/SpeechBody") as TypewriterLabel
	var localized_next := localized_run.get_node(^"Stage/NextButton") as Button
	var localized_skip := localized_run.get_node(^"Stage/SkipButton") as Button

	locale.call("set_language", LANGUAGE_RUSSIAN)
	await _wait_for_reveal(localized_run)
	_check(localized_nameplate.text == "ЛУМА, ОРАКУЛ СНА", "Russian locale refreshes the nameplate")
	_check(localized_title.text == "1. Нажмите «Спать» ночью", "Russian locale refreshes the step title")
	_check(localized_body.text == "Пора спать? Одно нажатие на «Спать» — и герой отправится в ночное приключение, пока вы отдыхаете.",
		"Russian locale refreshes the step body")
	_check(localized_next.text == "Далее", "Russian locale translates Next")
	_check(localized_skip.text == "ПРОПУСТИТЬ", "Russian locale translates Skip")

	locale.call("set_language", LANGUAGE_CHINESE)
	await _wait_for_reveal(localized_run)
	_check(localized_nameplate.text == "露玛, 睡眠先知", "Chinese locale refreshes the nameplate")
	_check(localized_title.text == "1. 晚上点击“睡觉”", "Chinese locale refreshes the step title")
	_check(localized_body.text == "该睡觉了？轻轻一点“睡觉”，英雄就会在你休息时踏上夜间冒险。",
		"Chinese locale refreshes the step body")
	_check(localized_next.text == "下一步", "Chinese locale translates Next")
	_check(localized_skip.text == "跳过", "Chinese locale translates Skip")

	localized_run.next_pressed()
	await _wait_for_reveal(localized_run)
	localized_run.next_pressed()
	await _wait_for_reveal(localized_run)
	_check(localized_title.text == "3. 撑过一周", "Chinese locale refreshes the current step title")
	_check(localized_body.text == "连续 7 个良好夜晚：升级并获得一个战利品宝箱。生命为 0 时英雄死亡。每 7 天可复活一次。",
		"Chinese locale refreshes the current step body")
	_check(localized_next.text == "明白了", "Chinese locale translates Got it")

	locale.call("set_language", LANGUAGE_RUSSIAN)
	await _wait_for_reveal(localized_run)
	_check(localized_title.text == "3. Переживите неделю", "Russian locale refreshes the current step title")
	_check(localized_body.text == "7 чистых ночей подряд: новый уровень и сундук с добычей. При 0 сердцах герой погибает. Одно воскрешение раз в 7 дней.",
		"Russian locale refreshes the current step body")
	_check(localized_next.text == "Понятно", "Russian locale translates Got it")
	locale.call("set_language", _original_language)

	var router := root.get_node(^"SceneRouter") as SceneRouterNode
	router.go_to(Routes.scene_path(Routes.JOURNEY))
	_check(await _wait_for_router(router), "SceneRouter opens Journey")
	router.go_to(Routes.scene_path(Routes.LUMA_TUTORIAL))
	_check(await _wait_for_router(router), "SceneRouter opens LumaTutorial")
	var routed_tutorial := current_scene as LumaTutorial
	if routed_tutorial == null:
		_check(false, "routed scene is a LumaTutorial instance")
	else:
		var routed_finished: Array = []
		routed_tutorial.finished.connect(func(skipped: bool):
			routed_finished.append(skipped)
			_check(not router.is_transitioning(), "finished emits before router navigation")
		)
		routed_tutorial.skip_pressed()
		_check(routed_finished == [true], "routed tutorial emits finished before navigation")
		_check(await _wait_for_router(router), "SceneRouter returns after tutorial completion")
		_check(router.current_path() == Routes.scene_path(Routes.JOURNEY),
			"routed tutorial completion returns to the previous screen")

	print("tutorial_smoke: %d checks, %d failures" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func _wait_for_reveal(tutorial: LumaTutorial) -> void:
	while tutorial.is_revealing():
		await process_frame


func _wait_for_router(router: SceneRouterNode) -> bool:
	var frames := 0
	while router.is_transitioning() and frames < 600:
		await process_frame
		frames += 1
	return not router.is_transitioning()


## (a) between two samples around a step change the playback must step a small
## amount forward — a restart would jump back to frame 0 (or stop entirely).
## A jump to ~0 is only natural right after a loop wrap (position near the end).
func _check_advance(sprite: AnimatedSprite2D, idx: int, before: float, tag: String) -> void:
	var pos := _pos(sprite)
	var delta := fposmod(pos - before, _loop_len[idx])
	_check(delta < 1.5, "%s: playback stepped %.2f frames forward (never reset)" % [tag, delta])
	var wrapped_naturally: bool = before > float(_loop_len[idx]) - 1.5
	_check(pos >= 0.5 or wrapped_naturally or before <= 0.5,
		"%s: frame index was not zeroed by the step change" % tag)


func _sample_ambients(fire: AnimatedSprite2D, candle: AnimatedSprite2D, tag: String) -> void:
	var now := Time.get_ticks_msec()
	var elapsed := (now - _wall_prev_msec) / 1000.0
	_wall_prev_msec = now
	_track(fire, 0, elapsed, tag + " env_fire")
	_track(candle, 1, elapsed, tag + " env_candle")


func _track(sprite: AnimatedSprite2D, idx: int, elapsed: float, tag: String) -> void:
	_check(sprite.is_playing(), "%s: still playing (never stopped)" % tag)
	var pos := _pos(sprite)
	var last: float = _last_pos[idx]
	if last >= 0.0:
		var delta := fposmod(pos - last, _loop_len[idx])
		var expected := elapsed * AMBIENT_FPS
		_check(delta >= 0.0, "%s: advanced monotonically" % tag)
		_check(absf(delta - expected) <= DELTA_TOLERANCE,
			"%s: advanced %.2f frames in %.2fs (wall clock: %.2f) — never reset" % [tag, delta, elapsed, expected])
		_advance_total[idx] += delta
	_last_pos[idx] = pos


func _pos(sprite: AnimatedSprite2D) -> float:
	return float(sprite.frame) + sprite.frame_progress


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if condition:
		print("  ok   - ", label)
	else:
		_failures += 1
		print("  FAIL - ", label)
