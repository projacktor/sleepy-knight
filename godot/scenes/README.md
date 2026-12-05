# Scenes and navigation

Every screen of the Godot port travels through one router, `SceneRouter`
(`res://scenes/SceneRouter.tscn`, autoload in `project.godot`). It is the port of
`src/ui/screenTransition.tsx` from the React Native client: preload the next
scene, sweep the cloud curtain across the display, swap while the display is
covered, sweep out. Screens never load or free each other directly.

## Using the router

```gdscript
# Any screen, after the usual extends:
func _ready() -> void:
    # Forward navigation: params are handed to the target's setup() before it
    # enters the tree. The screen you leave stays on the history stack.
    SceneRouter.go_to(Routes.scene_path(Routes.INVENTORY))

    # Replacing the stack entry, like expo-router's replace: no history entry.
    SceneRouter.go_to(Routes.scene_path(Routes.LUMA_TUTORIAL), {"step": 2}, true)

    # Finish a flow by clearing the entire back stack.
    SceneRouter.dismiss_to(Routes.scene_path(Routes.START_HOME))

    # Where the route table points, without navigating:
    var path: String = Routes.scene_path(Routes.CHEST)
```

```gdscript
# The arriving screen. setup() runs before add_child(), so it is safe to read
# params; is_inside_tree() is still false there.
extends Screen

var _source: String = ""

func setup(params: Dictionary) -> void:
    _source = String(params.get("source", ""))

func _ready() -> void:
    super()
    title = tr("Inventory")
    var chest := Button.new()
    chest.text = tr("Chest")
    chest.pressed.connect(func() -> void: SceneRouter.go_to(Routes.scene_path(Routes.CHEST), {"source": "inventory"}))
    get_body().add_child(chest)
```

`back()` returns to the screen the router left (the top of its history stack).
Call it from a custom button, or inherit `godot/ui/Screen.tscn` and use its Back
button. `change_scene_to_file()` must not be used for routed navigation: it
frees the old scene in its own frame and cannot preload.

### Signals

- `transition_started(target: String)` — a transition began.
- `scene_changed(scene_path: String, params: Dictionary)` — the swap happened.
- `transition_finished(target: String)` — the curtain is gone and the router is
  idle again (also emitted on a failed load, without `scene_changed`).

### Why the class is called `SceneRouterNode`

Godot rejects a `class_name` that hides an autoload singleton with the same
name, so the autoload is `SceneRouter` (what screens call) and the script's
global class is `SceneRouterNode` (what typed code and tests name). Both refer
to the same node.

## Route table

`res://scenes/routes.gd` (`class_name Routes`) maps `StringName` route constants
to scene paths. Paths are provisional until each screen's owner lands the
scene; navigate by constant so a path change touches one file.

| Constant | Screen | Scene path |
| --- | --- | --- |
| `Routes.START_HOME` | Start / Home | `res://scenes/home/Home.tscn` |
| `Routes.JOURNEY` | Journey | `res://scenes/journey/JourneyStage.tscn` |
| `Routes.LUMA_TUTORIAL` | Luma tutorial | `res://scenes/tutorial/LumaTutorial.tscn` |
| `Routes.TAVERN_ORACLE` | Tavern / Oracle | `res://scenes/oracle/Oracle.tscn` |
| `Routes.MORNING` | Morning result | `res://scenes/morning/Morning.tscn` |
| `Routes.CHEST` | Chest | `res://scenes/chest/Chest.tscn` |
| `Routes.DEATH` | Death | `res://scenes/death/Death.tscn` |
| `Routes.RESURRECTION` | Resurrection | `res://scenes/resurrection/Resurrection.tscn` |
| `Routes.INVENTORY` | Inventory | `res://scenes/inventory/Inventory.tscn` |
| `Routes.JOURNAL` | Journal | `res://scenes/journal/Journal.tscn` |
| `Routes.MOSAIC` | Mosaic | `res://scenes/mosaic/Mosaic.tscn` |
| `Routes.HEROES` | Heroes | `res://scenes/heroes/Heroes.tscn` |
| `Routes.SETTINGS` | Settings | `res://scenes/settings/Settings.tscn` |
| `Routes.SLEEP_PLAN` | Sleep plan | `res://scenes/sleep_plan/SleepPlan.tscn` |
| `Routes.ONBOARDING` | Onboarding | `res://scenes/onboarding/Onboarding.tscn` |
| `Routes.HERO_CEREMONY` | Hero ceremony | `res://scenes/ceremony/HeroCeremony.tscn` |
| `Routes.MORNING_CHAT` | Morning chat | `res://scenes/morning/MorningChat.tscn` |
| `Routes.GUIDE` | Guide | `res://scenes/guide/Guide.tscn` |
| `Routes.ART_GALLERY` | Art gallery | `res://scenes/art_gallery/ArtGallery.tscn` |

Navigating to a path that does not exist logs one `push_error` and leaves the
current screen untouched. That is intentional while screens are still being
ported.

## The transition contract

1. `go_to()` checks the path, then starts a threaded `ResourceLoader` request.
   The current scene keeps rendering and animating during the load.
2. The cloud curtain covers the display in **140 ms**. Geometry matches
   `WipePanel` in `screenTransition.tsx`: height = 102 % of the viewport, width
   = max(height × 2, viewport × 1.75), sweeping left→center→right.
3. Under full cover the router waits for the threaded load (minimum 40 ms), then
   instantiates the scene, calls `setup(params)` if it exists, adds the new
   scene, makes it `current_scene` and removes the old one **in the same
   frame**. There is never a frame with no scene.
4. The curtain holds fully opaque for **50 ms** so the new scene paints at least
   once, then reveals in **140 ms**. A typical transition is ~370 ms; a slow
   disk only extends the covered hold.
5. The router ignores `go_to()`, `back()` and `dismiss_to()` during a transition.
   `go_to()` with `replace = true` keeps existing history. `dismiss_to()` clears
   history once it accepts the destination.

## Common screen chrome

`res://ui/Screen.tscn` (`class_name Screen`) is the port of `src/ui/Screen.tsx`:
`#221812` background (or an optional texture), one 16 px inset plus
`DisplayServer.get_display_safe_area()` insets converted from window pixels to
the 360×640 canvas, an optional gold title with a 48×1 rule, and an optional
Back button wired to `SceneRouter.back()`. Screens inherit it and add content to
`get_body()`; it deliberately does not style whole screens.

Set `title`, `show_back` and `background_texture` from the editor or from
`_ready()`. Hide the Back button (`show_back = false`) on screens that leave via
`dismissTo`/replace instead of a stack pop.

## Developer tools

`res://scenes/dev/` holds the headless smoke test, two flat-colour test screens
and the frame-capture harness. See [dev/README.md](dev/README.md).
