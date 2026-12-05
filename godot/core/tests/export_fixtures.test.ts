import { FLAGS } from '../../../src/contracts/flags'
import type { ArtifactId, GameState, NightRecord } from '../../../src/contracts/types'
import { makeGame, makeNight, TURN, WINDOW } from '../../../src/engine/__tests__/fixtures'
import { applyHourglass } from '../../../src/engine/artifacts'
import { ARTIFACT_POOL, ARTIFACT_WEIGHTS, rollChestLoot } from '../../../src/engine/chest'
import { clamp, evaluateNight } from '../../../src/engine/night'
import { applyDeathPenalty, canResurrect } from '../../../src/engine/resurrection'
import { isWithinMs, todayDate, WEEK_MS } from '../../../src/engine/time'
import { applyNightTurn } from '../../../src/engine/turn'
import { startNewHeroWithPenalty } from '../../../src/state/actions'
import { useGameStore } from '../../../src/state/store'
import AsyncStorage from '@react-native-async-storage/async-storage'
import { formatClock } from '../../../src/ui/window'
import { roundZoneWidth } from '../../../src/ui/soulTetherLogic'
import { type Row, writeGroup } from './capture'

const now = Date.parse('2026-07-22T00:00:00.001Z')
const date = new Date(now)
const edges: Row[] = []
function edge(name: string, op: string, args: unknown[], want: unknown, rolls?: number[]) {
  edges.push(JSON.parse(JSON.stringify({ name, op, args, want, rolls })))
}

function seeded(seed: number) {
  return () => {
    seed = (seed * 48271) % 2147483647
    return seed / 2147483647
  }
}

function differential(seed: number): Row {
  const rng = seeded(seed)
  const pick = (n: number) => Math.floor(rng() * n)
  const bedMin = 360 + pick(420)
  const window = { bedMin, wakeMin: bedMin + 420 + pick(301) }
  const utilities: (ArtifactId | null)[] = [null, 'second_wind', 'coffee_amulet', 'alarm_bell', 'warm_blanket', 'night_watch']
  const utility = utilities[pick(utilities.length)]
  const armor = pick(3) === 0 ? 'iron_armor' : null
  const artifacts = Array.from({ length: pick(6) }, () => ARTIFACT_POOL[pick(ARTIFACT_POOL.length)])
  if (armor) artifacts.push(armor)
  if (utility) artifacts.push(utility)
  const state = makeGame({ window,
    hero: pick(15) ? { type: 'knight', name: 'Knight', level: 1 + pick(4), xp: pick(2800) } : null,
    hp: pick(8), perfectWeekStreak: pick(7), artifacts, cosmetics: ['cosmetic_pet'],
    equipped: { armor, utilities: utility, charm: 'cosmetic_pet' }, nights: pick(2) ? [makeNight()] : [],
  })
  const bedTime = pick(9) ? bedMin + pick(401) - 200 : null
  const wakeTime = pick(9) ? window.wakeMin + pick(401) - 200 : null
  const options = { bedTime, wakeTime, secondWindAvailable: utility === 'second_wind' && !!pick(2),
    nightWatchAvailable: utility === 'night_watch' && !!pick(2), date: todayDate(new Date(now + pick(60) * 86400000)) }
  const rollSeed = 1 + pick(2147483646)
  const roll = seeded(rollSeed)
  const results = {
    evaluation: evaluateNight(window, bedTime, wakeTime), turn: applyNightTurn(state, options),
    loot: rollChestLoot(roll, artifacts.includes('lucky_coin')), penalty: applyDeathPenalty(state, roll),
    nextRngState: Math.round(roll() * 2147483647),
  }
  return { name: `seed ${seed}`, op: 'differential', args: [state, options, rollSeed], want: results }
}

it('exports seeded differential fixtures from independent TypeScript implementations', () => {
  const rng = seeded(203307)
  const cases = Array.from({ length: 320 }, () => differential(1 + Math.floor(rng() * 2147483646)))
  expect(new Set(cases.map((c) => c.name)).size).toBe(cases.length)
  writeGroup('differential', cases)
})

it('exports exact session, score, RNG and calendar boundaries', () => {
  edge('runtime feature flags', 'flags', [], FLAGS)
  edge('sleep window field names', 'windowShape', [WINDOW.bedMin, WINDOW.wakeMin], WINDOW)
  for (const n of [-1, 6.5, 8]) edge(`clamp ${n} to HP range`, 'clamp', [n, 0, 7], clamp(n, 0, 7))
  for (const duration of [0, 1, 570, 571, 1080, 1081]) {
    edge(`duration ${duration}`, 'evaluateNight', [WINDOW, 300, 300 + duration], evaluateNight(WINDOW, 300, 300 + duration))
  }
  for (const late of [60, 61, 119, 120, 121]) {
    edge(`wake deviation ${late}`, 'evaluateNight', [WINDOW, 690, 1140 + late], evaluateNight(WINDOW, 690, 1140 + late))
  }
  edge('UTC rollover despite negative local offset', 'todayDate', [now], todayDate(date))
  for (const last of [null, '2026-07-15T00:00:00.001Z', '2026-07-15T00:00:00.002Z',
    '2026-07-15T00:00:00.000Z', '2026-07-15T03:00:00.001+03:00', '2026-07-22T00:01Z']) {
    edge(`weekly charge ${last}`, 'isWithinMs', [last, now, WEEK_MS], isWithinMs(last, date, WEEK_MS))
    edge(`resurrection charge ${last}`, 'canResurrect', [last, now], canResurrect(last, date))
  }
  edge('negative clock wraps', 'formatClock', [-721], formatClock(-721))
  for (const round of [-1, 3]) edge(`round outside 0..2: ${round}`, 'roundZoneWidth', [round], roundZoneWidth(round) ?? null)
  edge('invalid ISO does not qualify for resurrection', 'canResurrect', ['2026-07-15T00:00:00.badZ', now],
    canResurrect('2026-07-15T00:00:00.badZ', date))
  const turns = { ...TURN, bedTime: null, wakeTime: null, nightWatchAvailable: true }
  const noWindow = makeGame({ window: null, hero: null })
  edge('Night Watch without window has distinct record times', 'applyNightTurn', [noWindow, turns], applyNightTurn(noWindow, turns))
  let threshold = 0
  for (const [id, weight] of ARTIFACT_WEIGHTS) {
    threshold += weight
    if (threshold === 100) break
    for (const pick of [threshold / 100, (threshold + 0.0001) / 100]) {
      const rolls = [0.7, pick]
      const values = [...rolls]
      edge(`rare ${id} at ${pick}`, 'rollChestLoot', [], rollChestLoot(() => values.shift()!), rolls)
    }
  }
  for (const [roll, guarantee] of [[0.7, false], [0.95, false], [0.25 / (0.25 + 0.05), true]] as const) {
    const rolls = [roll, 0.6]
    const values = [...rolls]
    edge(`rarity ${roll} guaranteed=${guarantee}`, 'rollChestLoot', [guarantee], rollChestLoot(() => values.shift()!, guarantee), rolls)
  }
})

it('exports Hourglass history and new-hero boundaries', () => {
  const record = makeNight({ outcome: 'TERRIBLE', hpDelta: -2, score: 32 })
  const scenarios: NightRecord[][] = [
    [record, makeNight({ ...record, date: record.date })], [makeNight(), record],
    [record, ...Array.from({ length: 7 }, () => makeNight())],
    [record, makeNight({ outcome: 'MISSED', hpDelta: 0 }), makeNight()],
    [makeNight({ ...record, outcome: 'MISSED', hpDelta: 0, score: 70 })],
  ]
  for (const [i, nights] of scenarios.entries()) {
    const s = makeGame({ hp: 6, artifacts: ['hourglass', 'hourglass'], nights })
    edge(`Hourglass history ${i}`, 'applyHourglass', [s, record.date, now], applyHourglass(s, record.date, date))
  }
  for (const window of [null, WINDOW]) {
    const state = makeGame({ window, hp: 0, artifacts: ['iron_armor', 'iron_armor', 'alarm_bell'],
      equipped: { armor: 'iron_armor', utilities: 'alarm_bell', charm: 'cosmetic_hat' },
      cosmetics: ['cosmetic_hat'], nights: [record], perfectWeekStreak: 4 })
    const rolls: number[] = []
    const rng = seeded(12345)
    const spy = jest.spyOn(Math, 'random').mockImplementation(() => { const v = rng(); rolls.push(v); return v })
    try { edge(`new hero window=${!!window}`, 'startNewHeroWithPenalty', [state], startNewHeroWithPenalty(state), rolls) }
    finally { spy.mockRestore() }
  }
})

it('exports store transitions around duplicate loot, equipment and event retention', () => {
  jest.useFakeTimers({ now: date })
  try {
    const get = useGameStore.getState
    const snapshot = () => JSON.parse(JSON.stringify(get()))
    const step = (key: string, args: unknown[], act: () => unknown, rolls?: number[]) => {
      const s = snapshot()
      const result = act()
      const value = result instanceof Promise ? null : (result ?? null)
      edge(key, 'store.' + key, [s, ...args], { state: snapshot(), value }, rolls)
    }
    const state: GameState = makeGame({ artifacts: ['iron_armor', 'lucky_coin', 'lucky_coin', 'hourglass'],
      cosmetics: ['cosmetic_hat'], nights: [makeNight({ outcome: 'BAD', hpDelta: -1 })] })
    useGameStore.setState({ game: state, pendingChest: true })
    step('equip', ['utilities', 'hourglass'], () => get().equip('utilities', 'hourglass'))
    step('equip', ['utilities', 'coffee_amulet'], () => get().equip('utilities', 'coffee_amulet'))
    step('equip', ['armor', 'iron_armor'], () => get().equip('armor', 'iron_armor'))
    step('equipCosmetic', ['cosmetic_gold'], () => get().equipCosmetic('cosmetic_gold'))
    step('equipCosmetic', ['cosmetic_hat'], () => get().equipCosmetic('cosmetic_hat'))
    step('unequip', ['armor'], () => get().unequip('armor'))
    step('useHourglass', ['2026-07-21', now], () => get().useHourglass('2026-07-21', date))
    step('useHourglass', ['2026-07-21', now], () => get().useHourglass('2026-07-21', date))
    step('openChest', [now], () => get().openChest(() => 0.95), [0.95, 0.95])
    useGameStore.setState({ pendingChest: true })
    step('openChest', [now], () => get().openChest(() => 0.2), [0.2, 0.2])
    const watch = makeGame({ equipped: { armor: null, utilities: 'night_watch', charm: null } })
    useGameStore.setState({ game: watch, pendingBedTime: null, pendingWakeTime: null })
    step('evaluateCurrentNight', [now], () => get().evaluateCurrentNight(date))
    useGameStore.setState({ pendingBedTime: 690, pendingWakeTime: 1140, pendingChest: true,
      events: Array.from({ length: 100 }, (_, i) => ({ type: 'NIGHT_EVALUATED', at: new Date(i).toISOString() })) })
    step('evaluateCurrentNight', [now], () => get().evaluateCurrentNight(date))
  } finally { jest.useRealTimers() }
})

it('plays through a saved bedtime and an idempotent wake using the real store', async () => {
  const get = useGameStore.getState
  const snapshot = () => JSON.parse(JSON.stringify(get()))
  get().reset()
  const initial = snapshot()
  get().setWindow(WINDOW)
  get().assignHeroForWindow()
  get().checkIn('bed', WINDOW.bedMin)
  const asleep = snapshot()
  const savedText = (await AsyncStorage.getItem('8bit-sleep/game'))!
  const saved = JSON.parse(savedText).state
  edge('persist only the six game fields (including pending bedtime)', 'saveFields', [asleep], saved)
  get().reset()
  await AsyncStorage.setItem('8bit-sleep/game', savedText)
  await useGameStore.persist.rehydrate()
  const restored = snapshot()
  get().checkIn('wake', WINDOW.wakeMin)
  const evaluation = get().evaluateCurrentNight(date)
  get().checkIn('wake', WINDOW.wakeMin + 1)
  const repeated = get().evaluateCurrentNight(date)
  const result = { saved, restored, evaluation, repeated, state: snapshot() }
  edge('onboard / bed / save / reset / restore / wake / stale wake', 'sleepReloadWake',
    [initial, WINDOW, WINDOW.bedMin, WINDOW.wakeMin, now, WINDOW.wakeMin + 1], result)
})

it('exports seven GOOD nights without a chest and a non-Perfect-Week level-up', () => {
  const get = useGameStore.getState
  get().reset()
  get().setWindow(WINDOW)
  get().assignHeroForWindow()
  for (let i = 0; i < 7; i++) {
    get().checkIn('bed', 730)
    get().checkIn('wake', 1100)
    const current = now + i * 86400000
    const input = JSON.parse(JSON.stringify(get()))
    const value = get().evaluateCurrentNight(new Date(current))
    edge(`GOOD night ${i + 1}`, 'store.evaluateCurrentNight', [input, current], { state: get(), value })
  }
  expect(get().pendingChest).toBe(false)
  useGameStore.setState({ game: { ...get().game, hero: { type: 'rogue', name: 'Rogue', level: 1, xp: 690 } } })
  get().checkIn('bed', 690)
  get().checkIn('wake', 1020)
  const input = JSON.parse(JSON.stringify(get()))
  const value = get().evaluateCurrentNight(date)
  edge('BAD night crossing XP threshold awards a chest', 'store.evaluateCurrentNight', [input, now], { state: get(), value })
  expect(get().pendingChest).toBe(true)
})

afterAll(() => writeGroup('edges', edges))
