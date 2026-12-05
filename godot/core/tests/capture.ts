import { groupFor, writeRows } from './fixture_io.cjs'
import AsyncStorage from '@react-native-async-storage/async-storage'
import { useGameStore } from '../../../src/state/store'
import * as Night from '../../../src/engine/night'
import * as Levels from '../../../src/engine/levels'
import * as Turn from '../../../src/engine/turn'
import * as Hero from '../../../src/engine/hero'
import * as Artifacts from '../../../src/engine/artifacts'
import * as Chest from '../../../src/engine/chest'
import * as Life from '../../../src/engine/resurrection'
import * as Window from '../../../src/ui/window'
import * as Tether from '../../../src/ui/soulTetherLogic'

export type Row = { name: string; op: string; args: unknown[]; want: unknown; rolls?: number[] }
const rows: Row[] = []
const file = expect.getState().testPath!
const group: string = groupFor(file)
const isStore = file.includes('/src/state/')
const custom = group === 'export_fixtures'
const clock = new Date('2026-07-22T08:00:00.123Z')
let depth = 0
let recording = false

function json(value: unknown) {
  return JSON.parse(JSON.stringify(value ?? null))
}

export function record(op: string, args: unknown[], want: unknown, rolls?: number[]) {
  const name = expect.getState().currentTestName!
  rows.push(json({ name, op, args, want, rolls }))
}

function argsFor(op: string, args: unknown[]): unknown[] {
  return args.map((arg) => {
    if (arg instanceof Date) {
      return op === 'nowNightLine' ? { hour: arg.getHours(), minute: arg.getMinutes() } : arg.getTime()
    }
    return arg
  })
}

type Fn = (...args: unknown[]) => unknown
function trace(module: object, key: string) {
  const owner = module as Record<string, Fn>
  const original = owner[key]
  jest.spyOn(owner, key).mockImplementation(function (...args: unknown[]) {
    if (!recording || depth || custom || isStore) return original(...args)
    depth++
    const rolls: number[] = []
    const rngArg = args.findIndex((arg) => typeof arg === 'function')
    const input = argsFor(key, args.filter((_, i) => i !== rngArg))
    if (rngArg >= 0) {
      const rng = args[rngArg] as () => number
      args[rngArg] = () => { const v = rng(); rolls.push(v); return v }
    }
    try {
      const want = original(...args)
      record(key, input, want, rngArg >= 0 ? rolls : undefined)
      return want
    } finally { depth-- }
  })
}

function snapshot() {
  return json(useGameStore.getState()) // functions and undefined event payloads are not JSON fields
}

function traceStore(key: string) {
  const store = useGameStore.getState() as unknown as Record<string, Fn>
  const original = store[key]
  useGameStore.setState({ [key]: (...args: unknown[]) => {
    if (!recording) return original(...args)
    const state = snapshot()
    const rolls: number[] = []
    const input = argsFor(key, args.filter((v) => typeof v !== 'function'))
    if (key === 'openChest') {
      const rng = (args[0] as (() => number) | undefined) ?? Math.random
      args[0] = () => { const v = rng(); rolls.push(v); return v }
    }
    if (key === 'openChest' || key === 'usePhoenix') input.push(Date.now())
    const want = original(...args)
    record('store.' + key, [state, ...input], { state: snapshot(), value: want instanceof Promise ? null : (want ?? null) }, rolls)
    return want
  } })
}

function traceRestore() {
  const persist = useGameStore.persist
  const original = persist.rehydrate.bind(persist)
  jest.spyOn(persist, 'rehydrate').mockImplementation(async () => {
    const state = snapshot()
    const saved = JSON.parse((await AsyncStorage.getItem('8bit-sleep/game'))!).state
    await original()
    record('store.restore', [state, saved], { state: snapshot(), value: null })
  })
}

const catalogs: Record<string, unknown> = {
  artifacts: Artifacts.ARTIFACTS, 'chest-weights': Chest.ARTIFACT_WEIGHTS,
  'inventory-ux': { registry: Artifacts.ARTIFACTS, pool: Chest.ARTIFACT_POOL, weights: Chest.ARTIFACT_WEIGHTS },
}
const bindings: [object, string[]][] = [
  [Night, ['evaluateNight']], [Levels, ['applyNightOutcome', 'levelForXp', 'updateStreak']],
  [Turn, ['applyNightTurn']], [Hero, ['assignHero', 'heroName']],
  [Artifacts, ['applyHourglass', 'canEquipInSlot', 'consumeArtifact']], [Chest, ['rollChestLoot']],
  [Life, ['applyDeathPenalty', 'applyResurrection', 'canResurrect']],
  [Window, ['formatClock', 'formatDuration', 'isValidWindow', 'nowNightLine']],
  [Tether, ['roundZoneWidth', 'isHit']],
]
let firstRow = 0
beforeAll(() => {
  if (custom) return
  if (isStore) {
    // Keep asynchronous persistence timers real. Freeze only Date, including implicit event stamps.
    jest.useFakeTimers({ now: clock, doNotFake: ['setTimeout', 'clearTimeout', 'setInterval',
      'clearInterval', 'setImmediate', 'clearImmediate', 'nextTick', 'queueMicrotask', 'performance', 'hrtime'] })
    for (const [key, value] of Object.entries(useGameStore.getState())) {
      if (typeof value === 'function') traceStore(key)
    }
    traceRestore()
  } else {
    for (const [module, keys] of bindings) for (const key of keys) trace(module, key)
  }
})
beforeEach(() => { firstRow = rows.length; recording = true })
afterEach(() => {
  recording = false
  if (custom) return
  if (rows.length === firstRow && group in catalogs && /registry|star_map|weighted artifact drop table/.test(expect.getState().currentTestName!)) {
    record('catalog.' + group, [], catalogs[group])
  }
  expect(rows.length).toBeGreaterThan(firstRow)
})
afterAll(() => {
  if (!custom) {
    writeGroup(group, rows)
    if (isStore) jest.useRealTimers()
  }
})

export function writeGroup(name: string, cases: Row[]) {
  writeRows(name, cases)
}
