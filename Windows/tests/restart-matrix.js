// Exercise the actual Windows queue and WAL with simulated transport.
// No provider network calls. Each worker uses an independent temporary tree.
const { promisify } = require('node:util'),
  exec = promisify(require('node:child_process').execFile)
const cases = [
  ...['Google Drive', 'OneDrive', 'Box', 'Dropbox', 'Nextcloud', 'WebDAV', 'pCloud', 'Drime'].map((x) => [
    'session',
    x,
  ]),
  ...['S3', 'Google Cloud Storage', 'Local folder'].map((x) => ['exclusive', x]),
]
const rounds = Number(process.argv[2] || 1)
if (!Number.isInteger(rounds) || rounds < 1 || rounds > 1000) throw Error('Invalid repetition count.')
async function worker() {
  while (cases.length) {
    const [kind, name] = cases.shift()
    const { stdout } = await exec(process.execPath, [
      require.resolve('./restart'),
      String(rounds),
      kind,
      name,
    ])
    process.stdout.write(stdout)
  }
}
Promise.all(Array.from({ length: 4 }, worker)).catch((e) => {
  console.error(e)
  process.exitCode = 1
})
