// Explicit codec qualification with a generated test card and silence.
const assert = require('node:assert/strict')
const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os')
const { execFileSync } = require('node:child_process')
const app = process.argv[2] ? p.resolve(process.argv[2], 'resources/app/app') : p.resolve('app')
const media = require(p.join(app, 'media'))
const { info, digest } = require(p.join(app, 'files'))
const base = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-codecs-')),
  root = p.join(base, 'profile'),
  source = p.join(base, 'input.mp4')
const db = require(p.join(app, 'state'))(root)
const ffmpeg =
  process.platform === 'win32'
    ? p.join(process.env.ProgramFiles, 'FFmpeg/bin/ffmpeg.exe')
    : '/opt/homebrew/bin/ffmpeg'
async function run() {
  assert(media.ready())
  execFileSync(ffmpeg, [
    '-v',
    'error',
    '-nostdin',
    '-f',
    'lavfi',
    '-i',
    'testsrc2=size=320x180:rate=25',
    '-f',
    'lavfi',
    '-i',
    'anullsrc=r=48000:cl=stereo',
    '-t',
    '1',
    '-c:v',
    'libx264',
    '-c:a',
    'aac',
    source,
  ])
  const input = digest(source)
  for (const [ext, encoder, codec] of [
    ['mp3', null, 'mp3'],
    ['ogg', null, 'opus'],
    ['opus', null, 'opus'],
    ['mkv', 'H.264', 'h264'],
    ['mp4', 'HEVC', 'hevc'],
    ['mkv', 'AV1', 'av1'],
  ]) {
    const opts = {
      folder: base,
      files: [info(source)],
      db,
      root,
      progress() {},
      validate() {
        assert.equal(digest(source), input)
      },
    }
    const [record] = await media({ ...opts, o: { mode: 'Convert', ext, encoder } })
    assert.equal(digest(record.target), record.hash)
    const [result] = await media({ ...opts, files: [info(record.target)], o: { mode: 'Media details' } })
    assert.equal(encoder ? result.video : result.audio, codec)
    assert(result.duration > 0.9 && result.duration < 1.2)
    console.log('PASS', ext, codec, result.duration)
  }
}
run()
  .catch((e) => {
    console.error(e)
    process.exitCode = 1
  })
  .finally(() => {
    db.close()
    fs.rmSync(base, { recursive: true, force: true })
  })
