// Run explicitly on the Windows codec test machine, using only generated pixels.
const p = require('node:path')
const assert = require('node:assert/strict')
const app = p.resolve(process.argv[2], 'resources/app/app')
const { pixels, heicPreview } = require(p.join(app, 'pixels'))
const { PNG } = require(p.join(app, 'assets/studio.cjs'))
async function test() {
  const width = 512,
    height = 256
  const bgra = Buffer.alloc(width * height * 4)
  for (let i = 0; i < width * height; i++) {
    bgra[i * 4 + (i % width < width / 2 ? 2 : 0)] = 255
    bgra[i * 4 + 3] = 255
  }
  const encoded = await pixels('heic', bgra, width, height)
  const png = await heicPreview(encoded, width, height)
  const { data } = PNG.sync.read(png)
  const left = (width * 128 + 64) * 4,
    right = (width * 128 + 448) * 4
  assert(data[left] > 180 && data[left + 2] < 50 && data[right] < 50 && data[right + 2] > 180)
  console.log('PASS Windows HEIC encode, decode, dimensions and color channels', encoded.length)
  const faces = await pixels('faces', Buffer.alloc(width * height, 64), width, height)
  assert.deepEqual(faces, [])
  console.log('PASS Windows face detector on blank generated pixels')
}
test().catch((e) => {
  console.error(e)
  process.exitCode = 1
})
