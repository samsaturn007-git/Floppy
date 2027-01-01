import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import pngToIco from 'png-to-ico'
const dir = 'app/assets/'
fs.rmSync(dir, { recursive: true, force: true })
fs.cpSync('../Sources/Floppy/Resources', dir, { recursive: true })
for (const [path, name] of Object.entries({
  'node_modules/@hyzyla/pdfium/dist/index.cjs': 'pdfium.cjs',
  'node_modules/@hyzyla/pdfium/dist/pdfium.wasm': 'pdfium.wasm',
  'node_modules/@hyzyla/pdfium/LICENSE.md': 'PDFium-LICENSE.md',
  'node_modules/@hyzyla/pdfium/THIRD_PARTY_NOTICES.md': 'PDFium-NOTICES.md',
  'node_modules/tesseract.js-core/tesseract-core-simd-lstm.js': 'tesseract-core-simd-lstm.js',
  'node_modules/tesseract.js-core/tesseract-core-simd-lstm.wasm': 'tesseract-core-simd-lstm.wasm',
  'node_modules/tesseract.js-core/LICENSE': 'Tesseract-LICENSE.txt',
  'node_modules/@tesseract.js-data/eng/4.0.0_best_int/eng.traineddata.gz': 'eng.traineddata.gz',
  'artwork/icon.png': 'icon.png',
  '../Companion/Floppy-Recovery.html': 'Floppy-Recovery.html',
  'node_modules/lucide/dist/umd/lucide.min.js': 'icons.js',
  'node_modules/lucide/LICENSE': 'Lucide-LICENSE.txt',
  'node_modules/d3-hierarchy/dist/d3-hierarchy.min.js': 'd3.js',
  'node_modules/d3-hierarchy/LICENSE': 'D3-LICENSE.txt',
}))
  fs.copyFileSync(path, dir + name)
const defaultClient = path.join(
  os.homedir(),
  'Library',
  'Application Support',
  'Floppy Developer',
  'GoogleDesktop.json'
)
const client =
  process.env.FLOPPY_GOOGLE_DESKTOP_CLIENT ??
  (process.platform === 'darwin' && fs.existsSync(defaultClient) ? defaultClient : '')
if (client) {
  const { client_id, client_secret } = JSON.parse(fs.readFileSync(client)).installed || {}
  if (
    !/^[A-Za-z0-9_-]{1,220}\.apps\.googleusercontent\.com$/.test(client_id) ||
    typeof client_secret !== 'string' ||
    !/^[ -~]{1,2047}$/.test(client_secret)
  )
    throw Error('Expected Google desktop application credentials.')
  fs.writeFileSync(dir + 'GoogleDesktop.json', JSON.stringify({ installed: { client_id, client_secret } }))
}
fs.writeFileSync(dir + 'Floppy.ico', await pngToIco(['artwork/icon-16.png', 'artwork/icon-32.png', 'artwork/icon-48.png', 'artwork/icon.png']))
// Only the pinned x64 native library is required by the packaged worker.
for (const file of [
  'index.js',
  'indirect.js',
  'package.json',
  'LICENSE.txt',
  'build/koffi/win32_x64/koffi.node',
]) {
  fs.cpSync('node_modules/koffi/' + file, dir + 'koffi/' + file)
}
for (const file of [
  'pdf-lib/LICENSE.md',
  'jsqr/LICENSE',
  'jpeg-js/LICENSE',
  'pngjs/LICENSE',
  'qrcode-generator/dist/qrcode.js',
]) {
  fs.copyFileSync('node_modules/' + file, dir + file.replaceAll('/', '-'))
}
await (
  await import('esbuild')
).build({
  stdin: {
    contents:
      "module.exports={pdf:require('pdf-lib'),qr:require('qrcode-generator'),decode:require('jsqr'),jpeg:require('jpeg-js'),PNG:require('pngjs').PNG}",
    resolveDir: process.cwd(),
  },
  bundle: true,
  platform: 'node',
  outfile: dir + 'studio.cjs',
  minify: true,
  legalComments: 'eof',
})
fs.cpSync('../Companion/Floppy-Tabs', dir + 'Floppy-Tabs', { recursive: true })
for (const name of ['sample.pdf', 'sample.png', 'video.webm']) fs.copyFileSync('tests/' + name, dir + name)
// The WASM CLI runs inside Studio's disposable worker. Keep its loader local
// even on Node versions that provide global fetch.
const qpdf = 'node_modules/@jspawn/qpdf-wasm/'
fs.writeFileSync(dir + 'qpdf.js', 'const fetch=undefined;\n' + fs.readFileSync(qpdf + 'qpdf.js', 'utf8'))
fs.copyFileSync(qpdf + 'qpdf.wasm', dir + 'qpdf.wasm')
fs.copyFileSync(qpdf + 'LICENSE', dir + 'qpdf-LICENSE')
const packages = new Set(['@fontsource/noto-sans', 'harfbuzzjs'])
fs.mkdirSync(dir + 'hb')
for (const file of ['index.mjs', 'harfbuzz.js', 'harfbuzz.wasm'])
  fs.copyFileSync('node_modules/harfbuzzjs/dist/' + file, dir + 'hb/' + file)
fs.writeFileSync(dir + 'hb/package.json', '{"type":"module"}')
fs.writeFileSync(
  dir + 'Noto-devanagari.ttf',
  await (
    await import('wawoff2')
  ).default.decompress(
    fs.readFileSync('node_modules/@fontsource/noto-sans/files/noto-sans-devanagari-400-normal.woff2')
  )
)
for (const script of [
  'latin',
  'latin-ext',
  'greek',
  'greek-ext',
  'cyrillic',
  'cyrillic-ext',
  'vietnamese',
  'devanagari',
])
  fs.copyFileSync(
    'node_modules/@fontsource/noto-sans/files/noto-sans-' + script + '-400-normal.woff',
    dir + 'Noto-' + script + '.woff'
  )
for (const script of [
  'bengali',
  'tamil',
  'telugu',
  'gujarati',
  'thai',
  'kannada',
  'malayalam',
  'gurmukhi',
  'oriya',
  'sinhala',
  'khmer',
  'lao',
]) {
  const pkg = '@fontsource/noto-sans-' + script
  packages.add(pkg)
  const raw = fs.readFileSync(
    'node_modules/' + pkg + '/files/noto-sans-' + script + '-' + script + '-400-normal.woff2'
  )
  fs.writeFileSync(dir + 'Noto-' + script + '.ttf', await (await import('wawoff2')).default.decompress(raw))
}
for (const [name, source] of Object.entries({
  fonts: "require('regenerator-runtime/runtime');module.exports=require('@pdf-lib/fontkit')",
  documents: "module.exports={...require('fflate'),...require('htmlparser2'),...require('saxes')}",
  mailbox: "module.exports=require('imapflow')",
})) {
  const { metafile } = await (
    await import('esbuild')
  ).build({
    stdin: { contents: source, resolveDir: process.cwd() },
    bundle: true,
    platform: 'node',
    target: 'node24',
    outfile: dir + name + '.cjs',
    minify: true,
    legalComments: 'eof',
    metafile: true,
  })
  for (const path of Object.keys(metafile.inputs)) {
    const match = path.match(/^node_modules\/((?:@[^/]+\/)?[^/]+)/)
    if (match) packages.add(match[1])
  }
}
const notices = []
for (const name of [...packages].sort()) {
  const base = 'node_modules/' + name + '/'
  const meta = JSON.parse(fs.readFileSync(base + 'package.json'))
  const file = fs.readdirSync(base).find((x) => /^(license|licence|copying)(\.\w+)?$/i.test(x))
  notices.push(
    name +
      ' ' +
      meta.version +
      ' · ' +
      meta.license +
      '\n' +
      (file ? fs.readFileSync(base + file, 'utf8') : meta.repository?.url || '')
  )
}
fs.writeFileSync(dir + 'Additional-notices.txt', notices.join('\n\n'))

// This is a public verifier only. Do not package an issuer's private key.
if (process.env.FLOPPY_ACTIVATION_CONFIG) {
  const { endpoint, publicKey } = JSON.parse(fs.readFileSync(process.env.FLOPPY_ACTIVATION_CONFIG))
  const url = new URL(endpoint)
  const key = (await import('node:crypto')).createPublicKey(publicKey)
  if (
    url.protocol !== 'https:' ||
    url.username ||
    url.password ||
    url.hash ||
    url.search ||
    key.asymmetricKeyType !== 'ed25519'
  )
    throw Error('Invalid activation configuration.')
  fs.writeFileSync(
    dir + 'Activation.json',
    JSON.stringify({ endpoint: url.href, publicKey: key.export({ type: 'spki', format: 'pem' }) })
  )
}
// Only a publisher-provided SDK build is eligible for registration. The
// unsigned layout fixture is kept separate and never copied into the app.
if (process.env.FLOPPY_EXPLORER_MSIX) {
  const bytes = fs.readFileSync(process.env.FLOPPY_EXPLORER_MSIX)
  if (
    bytes.length > 16 * 1024 * 1024 ||
    !bytes.includes(Buffer.from('AppxSignature.p7x')) ||
    !bytes.includes(Buffer.from('FloppyCommand.dll'))
  )
    throw Error('Signed Explorer MSIX required.')
  fs.writeFileSync(dir + 'Floppy-Explorer.msix', bytes)
}
