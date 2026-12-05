/* global __dirname */
const { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } = require('node:fs')
const { tmpdir } = require('node:os')
const path = require('node:path')
const { execFileSync } = require('node:child_process')

const root = path.resolve(__dirname, '../../..')
const engine = 'src/engine/__tests__/'
const suites = [
  ...['night', 'turn', 'levels', 'hero', 'artifacts', 'artifact-effects', 'inventory-ux',
    'chest', 'chest-weights', 'resurrection', 'death-penalty'].map((s) => engine + s),
  'src/ui/__tests__/window', 'src/ui/__tests__/soulTetherLogic',
  'src/state/__tests__/store', 'src/state/__tests__/modifiers',
].map((s) => s + '.test.ts')
const temp = mkdtempSync(path.join(process.env.TMPDIR || tmpdir(), 'sleepy-parity-'))
const fixtures = path.join(__dirname, 'fixtures')
const outputFile = (suite) => path.basename(suite).replace('.test.ts', '.json')

try {
  const config = {
    ...require(path.join(root, 'jest.config.js')), rootDir: root,
    roots: ['<rootDir>/src', '<rootDir>/godot/core/tests'],
    testMatch: ['**/*.test.ts'], setupFilesAfterEnv: [path.join(__dirname, 'capture.ts')],
  }
  const paths = [...suites, 'godot/core/tests/export_fixtures.test.ts']
  execFileSync('pnpm', ['exec', 'jest', '--config', JSON.stringify(config), '--runInBand',
    '--runTestsByPath', ...paths], {
    cwd: root, stdio: 'inherit', env: { ...process.env, TZ: 'UTC', PARITY_TEMP: temp },
  })
  const names = [...suites.map(outputFile), 'edges.json', 'differential.json']
  const files = names.map((name) => [name, readFileSync(path.join(temp, name), 'utf8')])
  const groups = Object.fromEntries(files.map(([name, content]) => [name, JSON.parse(content).length]))
  mkdirSync(fixtures, { recursive: true })
  for (const [name, content] of files) writeFileSync(path.join(fixtures, name), content)
  writeFileSync(path.join(fixtures, 'manifest.json'), JSON.stringify(groups, null, 2) + '\n')
  console.log('Exported TypeScript reference groups:', groups)
} finally {
  rmSync(temp, { recursive: true, force: true })
}
