// Use only the installed local tool pair. No shell, URLs, playlist demuxers or user filter expressions.
const fs = require('fs'),
  p = require('path'),
  { execFile } = require('child_process')
const { check, free, digest, publish, safe, uid } = require('./files')
const win = process.platform === 'win32'
const base = win ? p.join(process.env.ProgramFiles, 'FFmpeg', 'bin') : '/opt/homebrew/bin'
const tool = (name) => p.join(base, name + (win ? '.exe' : ''))
const ready = () => ['ffmpeg', 'ffprobe'].every((name) => fs.existsSync(tool(name)))
const formats = 'mov,matroska,webm,avi,wav,mp3,flac,aiff,aac,ogg,image2,png_pipe,jpeg_pipe,gif'
const local = ['-v', 'error', '-protocol_whitelist', 'file,pipe', '-format_whitelist', formats]
function invoke(name, args, progress) {
  check(ready(), 'Install FFmpeg and FFprobe in Program Files\\FFmpeg\\bin to enable this codec.')
  return new Promise((resolve, reject) => {
    const child = execFile(
      tool(name),
      args,
      { encoding: 'buffer', windowsHide: true, timeout: 180000, maxBuffer: 4 * 2 ** 20 },
      (e, out) => {
        clearInterval(timer)
        if (e) reject(Error('Local codec unavailable, stopped or unable to decode the selected file.'))
        else resolve(out)
      }
    )
    child.stdin.end()
    const timer = setInterval(() => {
      try {
        progress()
      } catch {
        child.kill()
      }
    }, 200)
  })
}
async function probe(path, progress) {
  const data = JSON.parse(
    await invoke('ffprobe', [...local, '-show_streams', '-show_format', '-of', 'json', path], progress)
  )
  const video = data.streams.find((s) => s.codec_type === 'video'),
    audio = data.streams.find((s) => s.codec_type === 'audio')
  check(!video || video.width * video.height <= 48e6)
  return { video, audio, duration: Number(data.format.duration) || 0 }
}
async function fingerprint(x, progress) {
  const m = await probe(x.path, progress)
  const sound = x.kind === 'Audio',
    values = []
  const ratio = sound ? 1 : m.video.width / m.video.height
  for (const at of x.kind === 'Images' ? [0] : [0.15, 0.5, 0.85]) {
    const sample = await invoke(
      'ffmpeg',
      [
        ...local,
        '-ss',
        String(m.duration * at),
        '-i',
        x.path,
        ...(sound
          ? ['-vn', '-t', '2', '-ac', '1', '-ar', '8000', '-f', 's16le']
          : ['-frames:v', '1', '-vf', 'scale=12:12', '-pix_fmt', 'rgb24', '-f', 'rawvideo']),
        'pipe:1',
      ],
      progress
    )
    check(sample.length > 0)
    if (sound) {
      for (let i = 0; i + 400 <= sample.length; i += 400) {
        let sum = 0
        for (let k = i; k < i + 400; k += 2) sum += Math.abs(sample.readInt16LE(k))
        values.push(Math.round(14 * Math.log(1 + sum / 200)))
      }
    } else values.push(...sample)
  }
  return { x, duration: m.duration, ratio, values }
}
async function media({ files, o, folder, progress, validate, db, root }) {
  if (o.mode === 'Similar media') {
    const samples = [],
      pairs = []
    let skipped = 0
    check(ready(), 'Install FFmpeg and FFprobe for local similarity review.')
    for (const x of files) {
      progress()
      try {
        samples.push(await fingerprint(x, progress))
      } catch {
        skipped++
      }
    }
    for (const [i, a] of samples.entries())
      for (const b of samples.slice(i + 1)) {
        if (
          a.x.kind !== b.x.kind ||
          a.values.length !== b.values.length ||
          Math.abs(a.ratio - b.ratio) > 0.04 ||
          Math.abs(a.duration - b.duration) > 1
        )
          continue
        const diff = a.values.reduce((s, x, i) => s + Math.abs(x - b.values[i]), 0) / a.values.length
        if (diff < 10) pairs.push({ a: a.x, b: b.x, diff, duration: a.duration })
      }
    validate()
    return { pairs, skipped }
  }
  if (o.mode === 'Media details') {
    const summaries = []
    for (const f of files) {
      const { video, audio, duration } = await probe(f.path, progress)
      summaries.push({ video: video?.codec_name, audio: audio?.codec_name, duration })
    }
    validate()
    return summaries
  }
  require('./scope').protect(folder, db, root)
  const { ext, start = 0, end = 0, speed = 1, limit = 0 } = o
  check(
    ['mp4', 'mov', 'webm', 'gif', 'wav', 'flac', 'm4a', 'aiff', 'mp3', 'opus', 'ogg', 'mkv', 'png'].includes(
      ext
    ) &&
      [0.5, 1, 1.5, 2].includes(speed) &&
      [start, end, limit].every((n) => Number.isFinite(n) && n >= 0),
    'Review time, speed and format.'
  )
  const action = o.action || 'Convert'
  check(['Convert', 'Join', 'Split', 'Remux'].includes(action))
  const join = action === 'Join',
    copy = action === 'Remux'
  if (action === 'Split') {
    check(
      files.length === 1 && ext !== 'png' && start > 0 && !end,
      'Choose one file and set Start to the split point, with End at zero.'
    )
    const { duration } = await probe(files[0].path, progress)
    check(start < duration && duration <= 14400, 'Choose a split point inside the clip.')
    const part = (a, b) =>
      media({ files, o: { ...o, action: 'Convert', start: a, end: b }, folder, progress, validate, db, root })
    return [...(await part(0, start)), ...(await part(start, duration))]
  }
  if (join || copy)
    check(
      !start && !end && speed === 1 && !o.square && !o.proxy && !['png', 'gif'].includes(ext),
      'Join and remux use whole clips at normal speed without crop or proxy.'
    )
  if (join) check(files.length >= 2 && files.length <= 10, 'Select two to ten clips.')
  const result = []
  for (const f of join ? files.slice(0, 1) : files) {
    progress()
    const { video, audio, duration } = await probe(f.path, progress)
    const parts = [{ video, audio, duration }]
    if (join) for (const file of files.slice(1)) parts.push(await probe(file.path, progress))
    const clip = join ? parts.reduce((s, x) => s + x.duration, 0) : ((end || duration) - start) / speed
    check(
      duration > 0 && clip > 0 && end <= duration + 0.05 && clip <= 14400,
      'Select a valid segment up to four hours.'
    )
    const sound = ['wav', 'flac', 'm4a', 'aiff', 'mp3', 'opus', 'ogg'].includes(ext),
      still = ext === 'png',
      mute = o.mute || still || ext === 'gif' || !audio
    check(sound ? audio : video, 'Requested stream is unavailable.')
    let args = [
      ...local,
      '-nostdin',
      '-ss',
      String(start),
      '-t',
      String(clip * speed),
      '-i',
      f.path,
      '-map_metadata',
      '-1',
      '-sn',
      '-dn',
    ]
    if (copy) {
      args = [...local, '-nostdin', '-i', f.path, '-map_metadata', '-1', '-map_chapters', '-1']
      if (!sound) args.push('-map', '0:v:0')
      if (sound || !mute) args.push('-map', '0:a:0')
      args.push('-c', 'copy')
    } else if (join) {
      args = ['-nostdin']
      const filters = [],
        labels = []
      const withAudio = sound || !mute
      for (const [i, part] of parts.entries()) {
        check(
          part.duration > 0 &&
            (sound || part.video) &&
            (!withAudio || part.audio) &&
            (sound || o.mute || !!audio === !!part.audio),
          'Choose matching streams or mute all clips.'
        )
        args.push(...local, '-i', files[i].path)
        if (!sound) {
          filters.push(
            '[' +
              i +
              ':v:0]scale=1280:720:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=1280:720:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,setpts=PTS-STARTPTS[v' +
              i +
              ']'
          )
          labels.push('[v' + i + ']')
        }
        if (withAudio) {
          filters.push(
            '[' + i + ':a:0]aresample=48000,aformat=channel_layouts=stereo,asetpts=PTS-STARTPTS[a' + i + ']'
          )
          labels.push('[a' + i + ']')
        }
      }
      filters.push(
        labels.join('') +
          'concat=n=' +
          parts.length +
          ':v=' +
          Number(!sound) +
          ':a=' +
          Number(withAudio) +
          (sound ? '' : '[v]') +
          (withAudio ? '[a]' : '')
      )
      args.push('-filter_complex', filters.join(';'), '-map_metadata', '-1', '-map_chapters', '-1')
      if (!sound) args.push('-map', '[v]', '-pix_fmt', 'yuv420p')
      if (withAudio) args.push('-map', '[a]')
    } else {
      if (sound) args.push('-vn')
      else {
        const filters = ['setpts=(PTS-STARTPTS)/' + speed]
        if (o.square) filters.push('crop=min(iw\\,ih):min(iw\\,ih)')
        if (o.proxy) filters.push('scale=640:-2')
        args.push('-vf', filters.join(','))
        if (still) args.push('-frames:v', '1')
        if (['mp4', 'mov'].includes(ext)) args.push('-pix_fmt', 'yuv420p', '-movflags', '+faststart')
      }
      if (!sound && mute) args.push('-an')
      else args.push('-af', 'atempo=' + speed)
    }
    const codec = { HEVC: 'libx265', 'H.264': 'libx264', AV1: 'libaom-av1' }
    if (!copy && ['ogg', 'opus'].includes(ext)) args.push('-c:a', 'libopus')
    if (o.encoder && o.encoder !== 'Automatic') {
      check(
        !copy && ['mov', 'mp4', 'mkv'].includes(ext) && Object.hasOwn(codec, o.encoder),
        'Choose MP4, MOV or MKV for a video encoder. Remux requires Automatic.'
      )
      if (o.encoder === 'AV1') {
        const available = (await invoke('ffmpeg', ['-hide_banner', '-encoders'], progress)).toString()
        if (!available.includes('libaom-av1') && available.includes('libsvtav1')) codec.AV1 = 'libsvtav1'
      }
      args.push('-c:v', codec[o.encoder])
      if (o.encoder === 'HEVC' && ext !== 'mkv') args.push('-tag:v', 'hvc1')
      if (o.encoder === 'AV1') args.push(codec.AV1 === 'libsvtav1' ? '-preset' : '-cpu-used', '6')
    }
    if (limit && !still && !sound && !copy) {
      const bitrate = Math.floor((limit * 7.4) / clip) - (mute ? 0 : 128000)
      check(bitrate >= 64000, 'Choose a larger size limit or shorter clip.')
      args.push('-b:v', String(bitrate))
      if (!mute) args.push('-b:a', '128000')
    }
    const tmp = p.join(folder, '.floppy-' + uid() + '.' + ext)
    try {
      await invoke('ffmpeg', [...args, '-fs', String(2 ** 31), '-n', tmp], progress)
      const m = await probe(tmp, progress),
        size = fs.statSync(tmp).size
      check(size > 0 && (!limit || size <= limit), 'Output exceeded the requested limit.')
      check(
        (sound ? m.audio : m.video) && (still || Math.abs(m.duration - clip) < Math.max(0.35, 0.01 * clip)),
        'Output timing changed. Try another codec.'
      )
      if (!sound && !mute)
        check(
          m.audio && Math.abs(Number(m.video.start_time || 0) - Number(m.audio.start_time || 0)) < 0.25,
          'Audio timing differs.'
        )
      if (!still)
        await invoke(
          'ffmpeg',
          [...local, '-ss', String(clip / 2), '-i', tmp, '-t', '0.05', '-f', 'null', '-'],
          progress
        )
      if (!sound && !mute && m.audio.duration && m.video.duration)
        check(
          Math.abs(Number(m.audio.duration) - Number(m.video.duration)) < 0.4,
          'Audio and video lengths differ.'
        )
      const hash = digest(tmp, progress)
      validate()
      const target = publish(
        tmp,
        free(p.join(folder, safe(p.parse(f.name).name.slice(0, 70) + ' - Export.' + ext)))
      )
      result.push(
        db.put('activity', {
          id: uid(),
          type: 'Media export',
          action,
          inputs: join ? files.map((x) => x.path) : [f.path],
          source: f.path,
          target,
          size,
          hash,
          time: Date.now(),
        })
      )
    } finally {
      fs.rmSync(tmp, { force: true })
    }
  }
  return result
}
module.exports = media
module.exports.ready = ready
