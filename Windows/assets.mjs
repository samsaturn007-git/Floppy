import fs from 'node:fs'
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
if (process.env.FLOPPY_GOOGLE_DESKTOP_CLIENT) {
  const { client_id, client_secret } = JSON.parse(
    fs.readFileSync(process.env.FLOPPY_GOOGLE_DESKTOP_CLIENT)
  ).installed
  fs.writeFileSync(dir + 'GoogleDesktop.json', JSON.stringify({ installed: { client_id, client_secret } }))
}
fs.writeFileSync(dir + 'Floppy.ico', await pngToIco('artwork/icon.png'))
