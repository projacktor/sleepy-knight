const { writeFileSync } = require('node:fs')
const { basename, join } = require('node:path')

exports.groupFor = (path) => basename(path).replace('.test.ts', '')
exports.writeRows = (name, cases) => {
  const lines = cases.map((row) => '  ' + JSON.stringify(row))
  writeFileSync(join(process.env.PARITY_TEMP, name + '.json'), '[\n' + lines.join(',\n') + '\n]\n')
}
