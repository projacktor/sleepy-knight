# Game rules (Godot 4.7)

Use `SleepNight.evaluate_night(window, bed_time, wake_time)` to preview a night, `SleepTurn.apply_night_turn(game, options)` for a raw engine turn, or **`SleepActions.run_night_turn(store, now_ms)`** to commit pending check-ins. The last one also updates weekly charges, clears check-ins, records events and sets the pending chest. Calling it again without check-ins is a no-op, not another night.

These are static functions. None read the clock, use a global RNG, access storage, emit signals or require a scene tree. Pass the result forward rather than mutating the input. Scripts can also be preloaded by `res://core/<file>.gd` without an editor import.

## Module map

| TypeScript source                                                        | GDScript file / class                   | Responsibility                                                                     |
| ------------------------------------------------------------------------ | --------------------------------------- | ---------------------------------------------------------------------------------- |
| `src/contracts/types.ts`, `flags.ts`                                     | `types.gd` / `SleepTypes`               | String-valued enums, feature flags, JSON-shape constructors, empty game/meta/store |
| `src/engine/time.ts`                                                     | `time.gd` / `SleepTime`                 | Local night-line minutes, UTC dates, millisecond timestamps and weekly intervals   |
| `src/engine/night.ts`                                                    | `night.gd` / `SleepNight`               | Session validity, deviations, tolerances, outcome bands and base XP/HP             |
| `src/engine/levels.ts`                                                   | `levels.gd` / `SleepLevels`             | Damage protection in order, HP clamp, streak and 700-XP levels                     |
| `src/engine/turn.ts`                                                     | `turn.gd` / `SleepTurn`                 | Night Watch, equipped effects, evaluation, hero and history update                 |
| `src/engine/hero.ts`, `state/actions.ts:freshHero`                       | `hero.gd` / `SleepHero`                 | Bedtime × duration grid, name, fresh hero                                          |
| `src/engine/artifacts.ts`                                                | `artifacts.gd` / `SleepArtifacts`       | Registry, slot eligibility, single-item removal, retroactive Hourglass             |
| `src/engine/chest.ts`                                                    | `chest.gd` / `SleepChest`               | Rarity and item rolls (including Lucky Coin)                                       |
| `src/engine/resurrection.ts`, `state/actions.ts:startNewHeroWithPenalty` | `resurrection.gd` / `SleepResurrection` | Cooldown query, resurrection, shuffled inventory loss and replacement hero         |
| `src/ui/soulTetherLogic.ts`                                              | `soul_tether.gd` / `SleepSoulTether`    | Zone widths, inclusive hit test and win/round constants                            |
| `src/ui/window.ts`                                                       | `window.gd` / `SleepWindow`             | Target duration validity, clock/duration formatting                                |
| `src/state/store.ts`, `src/state/actions.ts`, `src/contracts/events.ts`  | `actions.gd` / `SleepActions`           | Pure store transitions, ordered events, save projection and restore                |

There is no `src/state/modifiers.ts` at this revision. `src/state/__tests__/modifiers.test.ts` exercises `store.ts`, `actions.ts` and the engine; those real calls are included in the fixtures.

## Boundary contracts

GDScript functions use `snake_case`; save and API **keys, enum values, IDs, event names and array order stay exactly as in TypeScript**. String unions are represented by the literal collections in `SleepTypes`, not integer Godot enum ordinals. Records are `Dictionary`, lists are `Array`, nullable values are `Variant` (`null` is not zero or an empty string).

| Shape              | JSON fields                                                                                                                                                                |
| ------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `SleepWindow`      | `bedMin`, `wakeMin` (minutes from noon)                                                                                                                                    |
| `Hero`             | `type`, `name`, `level`, `xp`                                                                                                                                              |
| `NightEvaluation`  | `bedTime`, `wakeTime`, `score`, `outcome`, `hpDelta`, `xp`, `pixel`                                                                                                        |
| `NightRecord`      | `date`, `bedTime`, `wakeTime`, `score`, `outcome`, `hpDelta`, `pixel` (**no** `xp`)                                                                                        |
| `GameState`        | `window`, `hero`, `hp`, `perfectWeekStreak`, `nights`, `artifacts`, `cosmetics`, `equipped: {armor, utilities, charm}`, `lastResurrectionAt`, `onboardingDone`, `demoMode` |
| `NightTurnOptions` | `bedTime`, `wakeTime`, `secondWindAvailable`, `nightWatchAvailable`, `date`                                                                                                |
| `NightTurnResult`  | `game`, `evaluation`, `leveledUp`, `died`, `ironArmorConsumed`, `secondWindUsed`, `nightWatchUsed`                                                                         |
| `ChestLoot`        | `rarity`, `artifactId`, `cosmeticId`                                                                                                                                       |
| `EngineMeta`       | `windowChangedAt`, `secondWindUsedAt`, `nightWatchUsedAt`, `coffeeAmuletActivatedAt`, `alarmBellActivatedAt` (including legacy fields)                                     |
| Store snapshot     | `game`, `meta`, `pendingBedTime`, `pendingWakeTime`, `lastEvaluation`, `pendingChest`, `hydrated`, `events`                                                                |
| `GameEvent`        | `type`, `at`, optional `payload` (omitted when absent)                                                                                                                     |

- Pass `now_ms` as **Unix milliseconds**, equivalent to `Date.getTime()` (not Unix seconds). `today_date()` uses UTC; `iso_stamp()` writes `YYYY-MM-DDTHH:mm:ss.sssZ`. For `now_night_line()` pass the **local** datetime dictionary with `hour` and `minute`; the caller supplies the local clock at the tap, including across DST. Pass check-in times as whole night-line minutes; midnight is 720.
- A random source is a zero-argument `Callable` returning a float in `[0, 1)`. Chests draw for both rarity and item, even for the one-item epic pool. A denied chest draws nothing. Death uses Fisher–Yates; duplicate artifacts are distinct inventory entries.
- `SleepActions` mutators without a TS return value return the **next snapshot**. Actions with a TS result (`run_night_turn`, `open_granted_chest`, `try_use_hourglass`, `try_change_window`, `use_phoenix_feather`) return **`{state, value}`**. For example, set `store = result.state` and show `result.value` after waking. `SleepActions.save_fields(store)` returns the six persisted fields; `restore(store, saved)` keeps events out of the save and marks the result hydrated. Neither does I/O.
- `SleepTypes.initial_store()` starts at 7 HP with no hero, window, history or pending times. Onboard with `set_window` → `assign_hero_for_window`, then call `check_in(state, "bed"/"wake", at_min)`. Do not replace a stored pending bedtime on re-entry.

## Parity suite

From the repository root:

```sh
# Replays the checked-in JSON; only Godot is required.
godot --headless --path godot --script res://core/tests/run_parity.gd

# Regenerate from the TypeScript reference, then check for drift.
pnpm install --frozen-lockfile
node godot/core/tests/export_fixtures.cjs
git diff --exit-code -- godot/core/tests/fixtures
pnpm exec jest --runInBand
```

The exporter runs the original engine, store/modifier, window and Soul Tether Jest suites with call-through instrumentation; their assertions still run. One row represents one invocation (a multi-night test contributes multiple rows). Registry-only tests export the real catalogs. Store cases capture the **complete serializable snapshot before and after**, plus the public return value. Dates and injected RNG draws are recorded. The exporter fixes the implicit store-event clock, runs in UTC and uses Jest's existing in-memory AsyncStorage. The GDScript runner itself needs none of that tooling. `tests/.gdignore` keeps test-only data out of editor imports and game exports.

`edges.json` adds the saved-bedtime/repeated-wake sequence, threshold and millisecond boundaries, inventory duplicates, event ordering/retention and malformed-input guards. `differential.json` contains **320** generated combinations; seed `203307` selects per-case seeds. For each one the runner replays the supplied window, check-ins, game state and RNG seed, comparing the full evaluation, turn, loot, death penalty and final RNG position to TypeScript. The runner checks for modified inputs, missing/extra keys, array order, RNG consumption and exact numeric equality (JSON has no separate integer kind). A failing row prints the first differing field and exits the suite nonzero.

## Differences and open questions

**No intentional gameplay differences.** Time and random defaults are explicitly injected; wall-clock capture, persistence, scene transitions and event delivery belong to the caller. The `GAME_LOGIC.md` description of a Soul Tether run says “up to 3 rounds”; the RN component actually decides victory **after round 3**, not after a second early hit. The port exposes `ROUND_COUNT = 3` and `ROUNDS_TO_WIN = 2`; a later scene should make its decision after the last round.

Keep these reference behaviors when wiring screens: Night Watch can fill a missing night in the raw engine, but not via an empty store wake; HP at its cap may still record `hpDelta: 1`; seven `GOOD` nights reset the streak without a chest; manual Phoenix does not stamp the Soul Tether cooldown; crafting a new hero without a window clears all equipped slots. Hourglass uses the first date match and a UTC date cutoff, not a precise sleep timestamp.

**Open questions:** none block the rules port. Device storage and notification/widget delivery are deliberately not exercised here.
