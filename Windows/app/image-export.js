// Inspect the header before decoding so a tiny, highly compressed file cannot
// allocate an unbounded canvas. Unsupported or animated inputs stay untouched.
function staticPhoto(data, ext) {
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength)
  const valid = (w, h) => w > 0 && h > 0 && w <= 48000000 / h
  if (ext === 'png') {
    if (
      data.length < 33 ||
      view.getUint32(0) !== 0x89504e47 ||
      view.getUint32(4) !== 0x0d0a1a0a ||
      view.getUint32(8) !== 13 ||
      view.getUint32(12) !== 0x49484452 ||
      !valid(view.getUint32(16), view.getUint32(20))
    )
      return false
    for (let i = 33; i + 12 <= data.length; i += 12 + view.getUint32(i)) {
      const chunk = view.getUint32(i + 4)
      if (chunk === 0x6163544c) return false // acTL
      if (chunk === 0x49444154) return true // IDAT
    }
  } else if (['jpg', 'jpeg'].includes(ext) && data[0] === 0xff && data[1] === 0xd8) {
    for (let i = 2; i + 9 <= data.length && data[i] === 0xff;) {
      if (data[i + 1] === 0xff) {
        i++
        continue
      }
      const marker = data[i + 1],
        length = view.getUint16(i + 2)
      if (length < 2 || i + 2 + length > data.length || marker === 0xda || marker === 0xd9) return false
      if ([0xc0, 0xc1, 0xc2].includes(marker))
        return length >= 8 && valid(view.getUint16(i + 5), view.getUint16(i + 7))
      i += 2 + length
    }
  }
  return false
}

async function fittedJPEG(source, edge, limit, current) {
  const width = source.width,
    height = source.height
  const factor = Math.min(1, edge / Math.max(width, height))
  const canvas = new OffscreenCanvas(
    Math.max(1, Math.round(width * factor)),
    Math.max(1, Math.round(height * factor))
  )
  const ctx = canvas.getContext('2d', { alpha: false, colorSpace: 'srgb' })
  ctx.fillStyle = 'white'
  ctx.fillRect(0, 0, canvas.width, canvas.height)
  ctx.imageSmoothingQuality = 'high'
  ctx.drawImage(source, 0, 0, canvas.width, canvas.height)
  let best,
    low = 30,
    high = 95
  while (low <= high && current()) {
    const middle = Math.floor((low + high) / 2)
    const blob = await canvas.convertToBlob({ type: 'image/jpeg', quality: middle / 100 })
    if (blob.size <= limit) {
      best = blob
      low = middle + 1
    } else high = middle - 1
  }
  if (!current()) return
  if (!best) throw Error('Choose a shorter edge or a larger file limit.')
  const encoded = await createImageBitmap(best)
  try {
    if (encoded.width !== canvas.width || encoded.height !== canvas.height)
      throw Error('Preview verification failed.')
    return { blob: best, width: encoded.width, height: encoded.height, limit }
  } finally {
    encoded.close()
  }
}

async function fitImage(x) {
  const chooser = (label, id, values, unit) =>
    '<label>' +
    label +
    ' ' +
    select(
      values.map((n) => n + unit),
      values[1] + unit,
      update,
      id
    ) +
    '</label>'
  panel(
    'Fit image',
    '<div class="clip"><b>' +
      esc(x.name) +
      '</b> · ' +
      bytes(x.size) +
      '</div>' +
      '<div class="row spaced">' +
      chooser('Limit', 'fitKB', [100, 500, 1000, 2000], ' KB') +
      chooser('Longest edge', 'fitEdge', [1024, 1600, 2400], ' px') +
      '</div>' +
      '<div id="fitPreview" class="fit-preview"></div><b id="fitSize" role="status">Preparing preview…</b>' +
      '<small>Saves a separate JPEG beside the original. Transparency becomes white, colors convert to sRGB and source metadata is omitted.</small>',
    btn('Cancel', closeDialog) + primary('Save a copy', save, 'copy', true),
    525
  )
  const box = $('#fitPreview'),
    output = $('#fitSize'),
    saveButton = $('dialog .buttons .primary')
  const kb = $('#fitKB'),
    edge = $('#fitEdge')
  let generation = 0,
    source,
    result
  const open = () => box.isConnected && modal.open
  try {
    const data = await call('photoInput', x)
    if (!open()) return
    if (!staticPhoto(data, x.ext)) throw Error('Choose a single JPEG or PNG photo up to 48 megapixels.')
    source = await createImageBitmap(new Blob([data]), { imageOrientation: 'from-image' })
    if (!open()) {
      source.close()
      return
    }
    modal.addEventListener('close', () => source.close(), { once: true })
    await update()
  } catch (e) {
    if (open()) output.textContent = e.message
  }
  async function update() {
    if (!source || !open()) return
    const id = ++generation
    const current = () => open() && generation === id
    result = null
    saveButton.disabled = true
    box.replaceChildren()
    output.textContent = 'Preparing preview…'
    try {
      const image = await fittedJPEG(source, parseInt(edge.value), parseInt(kb.value) * 1000, current)
      if (!current()) return
      const preview = new Image()
      preview.alt = 'JPEG preview'
      preview.src = await new Promise((resolve, reject) => {
        const reader = new FileReader()
        reader.onload = () => resolve(reader.result)
        reader.onerror = () => reject(reader.error)
        reader.readAsDataURL(image.blob)
      })
      await preview.decode()
      if (!current()) return
      result = image
      box.replaceChildren(preview)
      output.textContent =
        'JPEG · ' +
        image.width +
        ' × ' +
        image.height +
        ' px · ' +
        image.blob.size.toLocaleString() +
        ' bytes'
      saveButton.disabled = false
    } catch (e) {
      if (current()) output.textContent = e.message
    }
  }
  async function save() {
    if (!result || saveButton.disabled) return
    kb.disabled = edge.disabled = saveButton.disabled = true
    try {
      const path = await call('exportImage', {
        path: x.path,
        identity: x.identity,
        limit: result.limit,
        buffer: await result.blob.arrayBuffer(),
      })
      if (!open()) {
        toast('Saved ' + base(path))
        return
      }
      output.textContent = 'Saved ' + base(path)
      $('dialog .buttons').innerHTML =
        btn('Show in Explorer', () => call('reveal', { path }), 'folder') + primary('Done', closeDialog)
      icons()
      sweep()
    } catch (e) {
      kb.disabled = edge.disabled = saveButton.disabled = false
      if (open()) fail(e)
      else toast(e.message, true)
    }
  }
}
if (typeof module !== 'undefined') module.exports = { staticPhoto }
