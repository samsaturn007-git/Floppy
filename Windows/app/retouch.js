// Keep enclosed parts of the foreground intact even when they share the
// background color. Only qualifying regions connected to the edge are removed.
function removeBorder(frame) {
  const { width: w, height: h, data: d } = frame
  const count = w * h
  if (!Number.isSafeInteger(count) || count <= 0 || count > 16e6 || d.length !== count * 4)
    throw Error('Invalid raster.')
  const [r, g, b, alpha] = d
  const queue = new Uint32Array(count)
  let head = 0,
    tail = 0
  const visit = (at) => {
    const i = at * 4
    if (!d[i + 3] || !alpha || Math.abs(r - d[i]) + Math.abs(g - d[i + 1]) + Math.abs(b - d[i + 2]) >= 85)
      return
    d[i + 3] = 0
    queue[tail++] = at
  }
  for (let x = 0; x < w; x++) {
    visit(x)
    visit(count - w + x)
  }
  for (let y = 0; y < h; y++) {
    visit(y * w)
    visit(y * w + w - 1)
  }
  while (head < tail) {
    const pos = queue[head++]
    if (pos % w) visit(pos - 1)
    if (pos % w !== w - 1) visit(pos + 1)
    if (pos >= w) visit(pos - w)
    if (pos < count - w) visit(pos + w)
  }
}
// Estimate illumination with a small grid of local paper whites, then
// interpolate between cells. This keeps a soft page shadow out of the text.
function cleanPaper(frame) {
  const { width: w, height: h, data: d } = frame
  const step = Math.max(16, Math.ceil(Math.max(w, h) / 48))
  const cols = Math.ceil(w / step),
    rows = Math.ceil(h / step)
  const bright = new Uint8Array(cols * rows)
  for (let y = 0; y < h; y++)
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4,
        j = Math.floor(y / step) * cols + Math.floor(x / step)
      const value = (d[i] * 77 + d[i + 1] * 150 + d[i + 2] * 29) >> 8
      if (d[i + 3] > 0) bright[j] = Math.max(bright[j], value)
      d[i] = value
    }
  for (let y = 0; y < h; y++) {
    const top = Math.max(0, y / step - 0.5),
      row = Math.floor(top),
      dy = top - row
    for (let x = 0; x < w; x++) {
      const left = Math.max(0, x / step - 0.5),
        col = Math.floor(left),
        dx = left - col
      const a = row * cols + col,
        b = Math.min(row + 1, rows - 1) * cols + col
      const next = col + 1 < cols ? 1 : 0
      const white =
        (bright[a] * (1 - dx) + bright[a + next] * dx) * (1 - dy) +
        (bright[b] * (1 - dx) + bright[b + next] * dx) * dy
      const i = (y * w + x) * 4
      d[i] =
        d[i + 1] =
        d[i + 2] =
          Math.min(255, Math.max(0, Math.round((d[i] / Math.max(white, 96)) * 300 - 37)))
    }
  }
}
function drawAnnotation(ctx, mark) {
  const {
    type,
    color,
    rect: [x, y, w, h],
  } = mark
  const width = Math.max(2, Math.ceil(Math.min(ctx.canvas.width, ctx.canvas.height) / 160))
  ctx.save()
  ctx.lineWidth = width
  ctx.strokeStyle = ctx.fillStyle = color
  ctx.lineJoin = ctx.lineCap = 'round'
  if (type === 'Arrow') {
    const angle = Math.atan2(h, w),
      end = x + w,
      bottom = y + h
    const length = Math.min(Math.hypot(w, h) * 0.4, width * 5)
    ctx.beginPath()
    ctx.moveTo(x, y)
    ctx.lineTo(end, bottom)
    for (const t of [angle - 0.55, angle + 0.55]) {
      ctx.moveTo(end, bottom)
      ctx.lineTo(end - Math.cos(t) * length, bottom - Math.sin(t) * length)
    }
    ctx.stroke()
  } else if (type === 'Highlight') {
    ctx.globalAlpha = 0.4
    ctx.fillRect(x, y, w, h)
  } else ctx.strokeRect(x, y, w, h)
  ctx.restore()
}
if (typeof module !== 'undefined') module.exports = { cleanPaper, removeBorder }

// Estimate multiple edge colors, grow through low-gradient background, and
// feather the transition on foreground pixels. No model or external service.
function segmentSubject(frame) {
  const { width: w, height: h, data: d } = frame,
    n = w * h
  if (!Number.isSafeInteger(n) || n < 1 || n > 16e6 || d.length !== 4 * n) throw Error('Invalid raster.')
  const bins = new Map(),
    queue = new Uint32Array(n),
    mask = new Uint8Array(n)
  function edge(fn) {
    for (let x = 0; x < w; x++) {
      fn(x)
      fn(n - w + x)
    }
    for (let y = 1; y < h - 1; y++) {
      fn(y * w)
      fn(y * w + w - 1)
    }
  }
  edge((at) => {
    const i = at * 4
    if (!d[i + 3]) return
    const key = (d[i] >> 5) * 64 + (d[i + 1] >> 5) * 8 + (d[i + 2] >> 5)
    const bin = bins.get(key) || [0, 0, 0, 0]
    for (let k = 0; k < 3; k++) bin[k] += d[i + k]
    bin[3]++
    bins.set(key, bin)
  })
  const palette = [...bins.values()]
    .sort((a, b) => b[3] - a[3])
    .slice(0, 8)
    .filter((b) => b[3] >= Math.max(1, 0.02 * (w + h)))
    .map((b) => b.map((x) => x / b[3]))
  let head = 0,
    tail = 0
  function visit(at, prev) {
    if (mask[at]) return
    const i = at * 4,
      j = prev * 4
    if (d[i + 3]) {
      if (
        d[j + 3] &&
        Math.abs(d[i] - d[j]) + Math.abs(d[i + 1] - d[j + 1]) + Math.abs(d[i + 2] - d[j + 2]) > 64
      )
        return
      let diff = Infinity
      for (const color of palette)
        diff = Math.min(
          diff,
          (color[0] - d[i]) ** 2 + (color[1] - d[i + 1]) ** 2 + (color[2] - d[i + 2]) ** 2
        )
      if (diff > (at === prev ? 32 : 54) ** 2) return
    }
    mask[at] = 1
    queue[tail++] = at
  }
  edge((i) => visit(i, i))
  while (head < tail) {
    const i = queue[head++]
    if (i >= w) visit(i - w, i)
    if (i < n - w) visit(i + w, i)
    if (i % w) visit(i - 1, i)
    if (i % w !== w - 1) visit(i + 1, i)
  }
  if (tail === n) throw Error('Could not separate a subject. Try Remove color or Original.')
  for (let i = 0; i < n; i++) {
    const a = i * 4 + 3
    if (mask[i]) d[a] = 0
    else if (i >= w && i < n - w && i % w && i % w !== w - 1)
      d[a] = Math.round(d[a] * (1 - (mask[i - 1] + mask[i + 1] + mask[i - w] + mask[i + w]) * 0.12))
  }
}
if (typeof module !== 'undefined') module.exports.segmentSubject = segmentSubject

// Two seeded geodesic distance maps. Edges carry a higher traversal cost
// than flat regions. Fit the maps to a bounded grid, then interpolate the
// matte, weighting neighbors by their match to the full-resolution pixel.
function guidedCutout({ width: w, height: h, data: d }, seeds) {
  if (
    !Number.isInteger(w) ||
    !Number.isInteger(h) ||
    w < 2 ||
    h < 2 ||
    w * h > 16e6 ||
    d.length !== w * h * 4 ||
    seeds.length > 128 ||
    !seeds.some((s) => s.keep)
  )
    throw Error('Add a point inside the subject.')
  const scale = Math.max(w, h, 512) / 512,
    W = Math.ceil(w / scale),
    H = Math.ceil(h / scale),
    n = W * H
  const pixels = new Int32Array(n),
    keep = new Float32Array(n).fill(Infinity),
    drop = new Float32Array(n).fill(Infinity)
  const coord = (x, y) => 4 * (Math.floor(((y + 0.5) * h) / H) * w + Math.floor(((x + 0.5) * w) / W))
  for (let y = 0; y < H; y++)
    for (let x = 0; x < W; x++) {
      const i = y * W + x
      pixels[i] = coord(x, y)
      if (!x || !y || x === W - 1 || y === H - 1) drop[i] = 20
    }
  for (const s of seeds) {
    if (![s.x, s.y].every(Number.isFinite) || s.x < 0 || s.x >= w || s.y < 0 || s.y >= h)
      throw Error('Pick a pixel inside the image.')
    const i = Math.floor((s.y * H) / h) * W + Math.floor((s.x * W) / w)
    keep[i] = s.keep ? 0 : Infinity
    drop[i] = s.keep ? Infinity : 0
  }
  if (!keep.includes(0) || !drop.some(Number.isFinite))
    throw Error('Mark separate subject and background pixels.')
  const difference = (a, b) =>
    (d[a] - d[b]) ** 2 + (d[a + 1] - d[b + 1]) ** 2 + (d[a + 2] - d[b + 2]) ** 2 + (d[a + 3] - d[b + 3]) ** 2
  const left = new Float32Array(n),
    up = new Float32Array(n)
  for (let i = 0; i < n; i++) {
    if (i % W) left[i] = 1 + difference(pixels[i], pixels[i - 1]) / 32
    if (i >= W) up[i] = 1 + difference(pixels[i], pixels[i - W]) / 32
  }
  for (const dist of [keep, drop]) {
    for (let pass = 0; pass < 6; pass++) {
      let changed = false
      for (let i = 0; i < n; i++) {
        const v = Math.min(
          dist[i],
          i % W ? dist[i - 1] + left[i] : Infinity,
          i >= W ? dist[i - W] + up[i] : Infinity
        )
        if (v < dist[i]) {
          dist[i] = v
          changed = true
        }
      }
      for (let i = n - 1; i >= 0; i--) {
        const v = Math.min(
          dist[i],
          (i + 1) % W ? dist[i + 1] + left[i + 1] : Infinity,
          i < n - W ? dist[i + W] + up[i + W] : Infinity
        )
        if (v < dist[i]) {
          dist[i] = v
          changed = true
        }
      }
      if (!changed) break
    }
  }
  const matte = keep.map((k, i) =>
    Math.min(1, Math.max(0, 0.5 + (drop[i] - k) / Math.min(80, 2 + 0.3 * (drop[i] + k))))
  )
  for (let y = 0; y < h; y++)
    for (let x = 0; x < w; x++) {
      const j = 4 * (y * w + x),
        gx = ((x + 0.5) * W) / w - 0.5,
        gy = ((y + 0.5) * H) / h - 0.5
      const l = Math.floor(gx),
        t = Math.floor(gy)
      let a = 0,
        total = 0
      for (let yy = Math.max(0, t); yy <= Math.min(H - 1, t + 1); yy++)
        for (let xx = Math.max(0, l); xx <= Math.min(W - 1, l + 1); xx++) {
          const i = yy * W + xx,
            weight = ((1 - Math.abs(xx - gx)) * (1 - Math.abs(yy - gy))) / (256 + difference(j, pixels[i]))
          a += matte[i] * weight
          total += weight
        }
      d[j + 3] = Math.round((d[j + 3] * a) / total)
    }
}
if (typeof module !== 'undefined') module.exports.guidedCutout = guidedCutout
