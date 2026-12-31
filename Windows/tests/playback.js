// Local R2 decoder fixture. A 25-frame generated test pattern repeats in a
// virtual MP4. No credentials, user media, driver, or large disk image.
const assert = require('node:assert/strict')
const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os'),
  http = require('node:http')
const { execFileSync, execFile } = require('node:child_process')
const run = require('node:util').promisify(execFile)
const { createHash } = require('node:crypto')
const { setTimeout: wait } = require('node:timers/promises')
const binary =
  process.env.FLOPPY_TEST_FFMPEG ||
  (process.platform === 'win32'
    ? p.join(process.env.ProgramFiles, 'FFmpeg/bin/ffmpeg.exe')
    : '/opt/homebrew/bin/ffmpeg')
const fps = 25,
  frameSize = 40000,
  second = frameSize * fps,
  total = 20000000000,
  seconds = 19999
const frames = seconds * fps,
  duration = seconds * 1000
const digest = (buf) => createHash('sha256').update(buf).digest('hex')
const uint = (...numbers) => {
  const b = Buffer.alloc(numbers.length * 4)
  numbers.forEach((x, i) => b.writeUInt32BE(x, i * 4))
  return b
}
function box(type, ...parts) {
  const data = Buffer.concat(parts)
  return Buffer.concat([uint(8 + data.length), Buffer.from(type), data])
}
function boxes(buf) {
  const map = {}
  for (let i = 0; i < buf.length;) {
    const size = buf.readUInt32BE(i)
    assert(size >= 8 && size <= buf.length - i)
    const type = buf.toString('ascii', i + 4, i + 8)
    map[type] = buf.subarray(i + 8, i + size)
    i += size
  }
  return map
}
function generate(folder) {
  const file = p.join(folder, 'pattern.mp4')
  execFileSync(binary, [
    '-nostdin',
    '-v',
    'error',
    '-f',
    'lavfi',
    '-i',
    'testsrc2=size=320x180:rate=25',
    '-an',
    '-frames:v',
    '25',
    '-c:v',
    'libx264',
    '-threads',
    '1',
    '-g',
    '1',
    '-pix_fmt',
    'yuv420p',
    '-video_track_timescale',
    '1000',
    '-movie_timescale',
    '1000',
    file,
  ])
  const source = fs.readFileSync(file)
  const { ftyp, moov, mdat } = boxes(source)
  const { mvhd, trak } = boxes(moov)
  const { tkhd, mdia } = boxes(trak)
  const { mdhd, hdlr, minf } = boxes(mdia)
  const { vmhd, dinf, stbl } = boxes(minf)
  const { stsd, stsz } = boxes(stbl)
  assert.equal(stsz.readUInt32BE(8), fps)
  assert.equal(stsz.readUInt32BE(4), 0)
  for (const h of [mvhd, mdhd]) {
    assert.equal(h[0], 0)
    assert.equal(h.readUInt32BE(12), 1000)
    h.writeUInt32BE(duration, 16)
  }
  assert.equal(tkhd[0], 0)
  tkhd.writeUInt32BE(duration, 20)
  // ISO AVC length-prefixed filler NAL keeps the payload exactly 8 Mb/s.
  const pattern = Buffer.alloc(second, 255)
  let at = 0
  for (let i = 0; i < fps; i++) {
    const size = stsz.readUInt32BE(12 + i * 4)
    assert(size < frameSize - 6)
    mdat.copy(pattern, i * frameSize, at, at + size)
    at += size
    const start = i * frameSize + size
    pattern.writeUInt32BE(frameSize - size - 4, start)
    pattern[start + 4] = 12
    pattern[(i + 1) * frameSize - 1] = 128
  }
  assert.equal(at, mdat.length)
  const offsets = Buffer.alloc(seconds * 8)
  function metadata() {
    const samples = box(
      'stbl',
      box('stsd', stsd),
      box('stts', uint(0, 1, frames, 40)),
      box('stsc', uint(0, 1, 1, fps, 1)),
      box('stsz', uint(0, frameSize, frames)),
      box('co64', uint(0, seconds), offsets)
    )
    const media = box(
      'mdia',
      box('mdhd', mdhd),
      box('hdlr', hdlr),
      box('minf', box('vmhd', vmhd), box('dinf', dinf), samples)
    )
    const mdatHeader = Buffer.concat([uint(1), Buffer.from('mdat'), Buffer.alloc(8)])
    mdatHeader.writeBigUInt64BE(BigInt(seconds * second + 16), 8)
    return Buffer.concat([
      box('ftyp', ftyp),
      box('moov', box('mvhd', mvhd), box('trak', box('tkhd', tkhd), media)),
      mdatHeader,
    ])
  }
  const length = metadata().length
  for (let i = 0; i < seconds; i++) offsets.writeBigUInt64BE(BigInt(length + i * second), i * 8)
  const head = metadata()
  const end = head.length + seconds * second
  assert(end < total - 8)
  const tail = box('free', Buffer.alloc(total - end - 8))
  const read = (offset, count) => {
    if (offset < head.length) return head.subarray(offset, offset + count)
    if (offset >= end) return tail.subarray(offset - end, offset - end + count)
    const pos = (offset - head.length) % second
    return pattern.subarray(pos, pos + count)
  }
  const raw = execFileSync(
    binary,
    [
      '-nostdin',
      '-v',
      'error',
      '-threads',
      '1',
      '-i',
      file,
      '-an',
      '-pix_fmt',
      'yuv420p',
      '-f',
      'rawvideo',
      'pipe:1',
    ],
    { maxBuffer: 4 * 1024 * 1024 }
  )
  const size = (320 * 180 * 3) / 2
  assert.equal(raw.length, fps * size)
  const hashes = Array.from({ length: fps }, (_, i) => digest(raw.subarray(i * size, (i + 1) * size)))
  return { read, hashes, disk: source.length }
}
async function benchmark({ read, hashes, disk }) {
  let payload = 0,
    requests = 0,
    wire = 0
  const server = http.createServer(async (req, res) => {
    const m = req.headers.range?.match(/^bytes=(\d+)-(\d*)$/)
    if (req.url !== '/fixture.mp4' || req.method !== 'GET' || !m) {
      res.writeHead(416).end()
      return
    }
    const start = +m[1],
      end = m[2] ? +m[2] : total - 1
    if (start < 0 || start > end || end >= total) {
      res.writeHead(416).end()
      return
    }
    requests++
    await wait(40)
    if (res.destroyed) return
    res.writeHead(206, {
      'Content-Type': 'video/mp4',
      'Content-Length': end - start + 1,
      'Content-Range': 'bytes ' + start + '-' + end + '/' + total,
      'Accept-Ranges': 'bytes',
      Connection: 'close',
    })
    let cursor = start
    const before = performance.now()
    while (cursor <= end && !res.destroyed) {
      const bytes = read(cursor, Math.min(end - cursor + 1, 65536))
      const due = ((cursor - start + bytes.length) * 8) / 100000
      await wait(Math.max(1, due - (performance.now() - before)))
      if (res.destroyed) break
      if (!res.write(bytes))
        await new Promise((resolve) => {
          function done() {
            res.off('drain', done)
            res.off('close', done)
            resolve()
          }
          res.once('drain', done)
          res.once('close', done)
        })
      cursor += bytes.length
      payload += bytes.length
    }
    res.end()
  })
  server.on('connection', (socket) =>
    socket.on('close', () => {
      wire += socket.bytesWritten
    })
  )
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve))
  try {
    const url = 'http://127.0.0.1:' + server.address().port + '/fixture.mp4'
    async function decode(frame) {
      const start = performance.now()
      const { stdout } = await run(
        binary,
        [
          '-nostdin',
          '-v',
          'error',
          '-protocol_whitelist',
          'http,tcp',
          '-threads',
          '1',
          '-ss',
          (frame / fps).toFixed(3),
          '-i',
          url,
          '-frames:v',
          '1',
          '-an',
          '-pix_fmt',
          'yuv420p',
          '-f',
          'rawvideo',
          'pipe:1',
        ],
        { encoding: 'buffer', timeout: 10000, maxBuffer: 1024 * 1024 }
      )
      const elapsed = performance.now() - start
      assert.equal(digest(stdout), hashes[frame % fps], 'decoded the wrong frame at ' + frame)
      return elapsed
    }
    const first = await decode(0)
    const initial = payload
    console.log('First frame', first.toFixed(1), 'ms, payload', initial)
    const times = []
    let seed = 17
    for (let i = 0; i < 100; i++) {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0
      times.push(await decode(seed % frames))
    }
    const p95 = times.sort((a, b) => a - b)[94]
    await wait(50)
    console.log(
      JSON.stringify({
        total,
        frames,
        seconds,
        first,
        initial,
        p95,
        requests,
        payload,
        wire,
        disk,
        decoded: 101,
      })
    )
    assert(initial < 32 * 2 ** 20 && first < 3000 && p95 < 2000)
  } finally {
    server.close()
    server.closeAllConnections()
  }
}
async function main() {
  const root = fs.mkdtempSync(p.join(os.tmpdir(), 'floppy-decoder-'))
  try {
    await benchmark(generate(root))
  } finally {
    fs.rmSync(root, { recursive: true, force: true })
  }
}
main().catch((e) => {
  console.error(e.message.slice(0, 600))
  process.exitCode = 1
})
