function studioPage() {
  return (
    '<div class="stack">' +
    hero('Studio') +
    feature(
      'files',
      'Documents and images',
      'Merge PDFs, rotate pages, read text from images or resize a photo for upload.',
      primary('Choose files…', chooseStudio, 'folder-open')
    ) +
    feature(
      'film',
      'Audio and video',
      sys.codecs
        ? 'Trim a clip, resize a video or extract its audio on this PC.'
        : 'Install FFmpeg and FFprobe in Program Files\\FFmpeg\\bin for conversion. WebM clipping is available here.',
      btn('Record WebM clip…', () => editMovie(''), 'scissors') +
        btn('Convert…', chooseStudio, 'film', '', !sys.codecs)
    ) +
    '<div class="studioTools">' +
    feature(
      'qr-code',
      'QR codes',
      'Turn text or a link into a QR image on this PC.',
      btn('New QR', () => template('QR'), 'plus')
    ) +
    feature(
      'receipt-text',
      'GST invoices',
      'Start with a template or continue a saved draft.',
      btn('Invoice templates', () => invoiceEditor(), 'layout-template') +
        btn('Open invoice draft…', loadInvoice, 'folder-open')
    ) +
    '</div>' +
    '</div>'
  )
}
async function chooseStudio() {
  const paths = await pick('file', true)
  if (paths.length) await studio(await call('files', { paths }))
}
async function studioSave(items, options) {
  const folder = await pick()
  if (!folder) return
  await perform('studio', { items, options, folder }, null, (result) => {
    const list = [result].flat()
    panel(
      'Saved separately',
      list
        .map((j) =>
          line(
            pathText(j.target) + '<b>' + bytes(j.size) + (j.pages ? ' · ' + j.pages + ' pages' : '') + '</b>',
            btn('Show in Explorer', () => call('reveal', { path: j.target }))
          )
        )
        .join(''),
      primary('Done', closeDialog)
    )
  })
}
async function readResult(x, mode) {
  const { text } = await call('studio', { items: [x], options: { mode } })
  panel(
    mode,
    '<pre>' +
      esc(text || 'No text recognized.') +
      '</pre><small>Check the result before use. Links stay inactive.</small>',
    btn('Copy text', () => call('clipboard', { text }))
  )
}
function studioSelection(items) {
  if (!items.length || items.length > 20) return null
  if (items.every((x) => ['Video', 'Audio'].includes(x.kind))) return 'media'
  if (
    items.every((x) =>
      ['pdf', 'md', 'txt', 'docx', 'xlsx', 'pptx', 'html', 'htm', 'jpeg', 'png', 'jpg'].includes(x.ext)
    )
  )
    return 'documents'
  if (items.every((x) => ['jpg', 'jpeg', 'png', 'heif', 'heic', 'webp'].includes(x.ext))) return 'images'
  return null
}
async function studio(input) {
  const items = [...input]
  if (!items.length || items.length > 20) throw Error('Choose 1–20 files.')
  const first = items[0]
  const type = studioSelection(items)
  if (type === 'media') return mediaPanel(items)
  if (type === 'images') return imageStudio(first, items)
  const images = items.every((x) => ['jpeg', 'jpg', 'png'].includes(x.ext))
  const pdf = items.every((x) => x.ext === 'pdf')
  if (!type) throw Error('Choose PDF, text, HTML, DOCX, XLSX, PPTX, PNG, JPEG or supported media.')
  const modes = pdf
    ? [
        'Merge PDF',
        'Searchable PDF',
        'Compact PDF',
        'PDF text',
        'Editable DOCX',
        'Page PNG',
        ...(items.length === 1 ? ['Fill fields', 'Split PDF'] : []),
        'Two-up print',
        'A4 pages',
      ]
    : images
      ? [
          'Images to PDF',
          'Searchable PDF',
          ...(items.length === 1 ? ['Photo sheet'] : []),
          ...(items.length === 2 ? ['ID front and back'] : []),
        ]
      : ['Create PDF']
  const counts = pdf ? await call('studio', { items, options: { mode: 'Count' } }) : []
  const passwordPanel = (lock) => {
    const mode = lock ? 'Protect PDF' : 'Unlock PDF'
    panel(
      mode,
      pathText(first.name) +
        '<p>' +
        (lock
          ? 'Keep this password safe. A new copy will require it to open.'
          : 'Use your password to create an unprotected copy. Anyone with access to the copy can read it.') +
        ' Digital signatures can become invalid.</p>' +
        field(lock ? 'New password · 8 or more characters' : 'PDF password', 'pdfKey', '', 'password') +
        (lock ? field('Repeat password', 'pdfRepeat', '', 'password') : ''),
      btn('Cancel', closeDialog) +
        primary('Save a copy…', () => {
          const password = $('#pdfKey').value
          if (lock && password !== $('#pdfRepeat').value) throw Error('Passwords differ.')
          return studioSave(items, { mode, password })
        })
    )
  }
  if (counts.includes(null)) {
    if (items.length > 1) throw Error('Open each protected PDF separately with its password first.')
    return passwordPanel(false)
  }
  let form = []
  const loadFields = async () => {
    const box = $('#formFields')
    box.textContent = 'Looking for editable fields…'
    form = await call('studio', { items, options: { mode: 'Form fields' } })
    if (!box.isConnected) return
    box.innerHTML =
      form
        .map((f, i) =>
          f.box
            ? '<label><input type="checkbox" id="field' +
              i +
              '" ' +
              (f.value ? 'checked' : '') +
              '>' +
              esc(f.name) +
              '</label>'
            : line(
                field(f.name, 'field' + i, f.value),
                btn('Today', () => {
                  $('#field' + i).value = new Date().toLocaleDateString()
                })
              )
        )
        .join('') || '<p>No supported checkboxes or text fields found.</p>'
    icons()
    sweep()
  }
  const formJSON = () =>
    JSON.stringify(
      Object.fromEntries(
        form.map((f, i) => [f.name, f.box ? $('#field' + i).checked : $('#field' + i).value])
      )
    )
  const order = () => {
    $('#docOrder').innerHTML = items
      .map((x, i) =>
        line(
          esc(x.name) + (pdf ? ' · ' + counts[i] + ' pages' : ''),
          btn(
            'Up',
            () => {
              for (const list of [items, counts])
                if (list.length) [list[i - 1], list[i]] = [list[i], list[i - 1]]
              order()
            },
            'arrow-up',
            '',
            !i
          )
        )
      )
      .join('')
    icons()
    sweep()
  }
  panel(
    'Document studio',
    '<div id="docOrder"></div>' +
      (pdf && items.length === 1 ? btn('Protect PDF…', () => passwordPanel(true), 'lock') : '') +
      (items.some((x) => ['docx', 'pptx', 'xlsx', 'html', 'htm'].includes(x.ext))
        ? '<p>Structured text in file order. Slides and sheets start on new pages. Images, formatting, formulas and layout can be lost. Hidden text may appear. Macros and linked content never run.</p>'
        : '') +
      (images
        ? line(
            'Image tools',
            btn('Edit image', () => imageStudio(first), 'image') +
              (items.length > 1 ? btn('Collage', () => imageStudio(items[0], items)) : '') +
              btn('Read QR', () => readResult(first, 'Read QR')) +
              btn('Copy OCR text', () => readResult(first, 'OCR'))
          )
        : '') +
      '<div class="row wrap">' +
      select(
        modes,
        modes[0],
        (v) => {
          $('#formFields').hidden = v !== 'Fill fields'
          $('#pdfLimits').hidden = v !== 'Compact PDF'
          $('#splitHint').hidden = !['Split PDF', 'Page PNG'].includes(v)
          if (v === 'Fill fields') return loadFields()
        },
        'docMode'
      ) +
      (pdf ? field('Pages per file, e.g. 3,1,2', 'pages') : '') +
      '</div>' +
      (items.some((x) => ['docx', 'pptx', 'xlsx'].includes(x.ext))
        ? '<label><input id="officeLayout" type="checkbox"> Preserve Office layout with installed LibreOffice</label><small>For trusted files only. Opens a temporary copy with a fresh profile. Linked files, fields, formulas and active content are excluded. Leave off for built-in text and table conversion.</small>'
        : '') +
      '<p hidden id="splitHint">Split creates one PDF per range. Page PNG creates one image per selected page in order. Enter 1-3,4,5-7 or leave Pages empty for every page. Choose up to 200 pages in total. Rotation, numbering and marks must be off. Completed parts remain in Activity if interrupted.</p>' +
      '<div id="pdfLimits" hidden>' +
      field('Maximum KB · 0 for no limit', 'pdfLimit', 500, 'number') +
      '<p>Compact PDF flattens pages into images and removes searchable text. Check fine details before sharing.</p></div>' +
      '<div id="formFields" hidden>' +
      '</div>' +
      '<div class="row wrap">Rotate ' +
      select(['0', '90', '180', '270'], '0', () => {}, 'rotate') +
      '<label><input type="checkbox" id="pageNos"> Number pages</label></div>' +
      field('Visible mark or typed signature', 'docMark') +
      (pdf
        ? '<details><summary>Draw a signature on the last page</summary><canvas id="signature" width="450" height="150" aria-label="Draw a visual signature"></canvas>' +
          btn('Clear drawing', () => {
            const pad = $('#signature')
            pad.getContext('2d').clearRect(0, 0, pad.width, pad.height)
            delete pad.dataset.signed
          }) +
          '</details>'
        : '') +
      (images
        ? '<small>For a photo sheet, use a prepared 35 × 45 mm portrait. Print eight copies at actual size on 4 × 6 inch paper.</small>'
        : '') +
      '<small>Changes can flatten annotations, affect layout and invalidate digital signatures. A visible mark has no cryptographic effect. Text recognition uses English. Text conversion includes Latin, Cyrillic, Greek, Devanagari, Bengali, Gujarati, Tamil, Telugu, Thai, Kannada, Malayalam, Gurmukhi, Odia, Sinhala, Khmer and Lao fonts. Review spacing and complex scripts. DOCX exports editable text only. Password protection applies to the whole original document.</small>',
    btn('Cancel', closeDialog) +
      primary('Save a copy…', () =>
        studioSave(items, {
          mode: val('docMode'),
          officeLayout: !!$('#officeLayout')?.checked,
          pages: val('pages'),
          limit: +val('pdfLimit') * 1000,
          rotate: +val('rotate'),
          numberPages: $('#pageNos').checked,
          mark: val('docMark'),
          fields: val('docMode') === 'Fill fields' ? formJSON() : undefined,
          signature: $('#signature')?.dataset.signed
            ? Uint8Array.from(atob($('#signature').toDataURL().split(',')[1]), (x) => x.charCodeAt(0))
            : undefined,
        })
      ),
    650
  )
  order()
  if (pdf) {
    const pad = $('#signature'),
      ctx = pad.getContext('2d')
    ctx.lineWidth = 2.5
    ctx.lineCap = 'round'
    ctx.strokeStyle = '#152b5b'
    const pos = (e) => [
      (e.offsetX * pad.width) / pad.clientWidth,
      (e.offsetY * pad.height) / pad.clientHeight,
    ]
    pad.onpointerdown = (e) => {
      pad.setPointerCapture(e.pointerId)
      ctx.beginPath()
      ctx.moveTo(...pos(e))
    }
    pad.onpointermove = (e) => {
      if (pad.hasPointerCapture(e.pointerId)) {
        ctx.lineTo(...pos(e))
        ctx.stroke()
        pad.dataset.signed = '1'
      }
    }
  }
}
function template(mode) {
  panel(
    'Create QR',
    select(
      ['Text or link', 'Wi-Fi', 'UPI'],
      'Text or link',
      (kind) => {
        $('#wifi').hidden = kind !== 'Wi-Fi'
        $('#upi').hidden = kind !== 'UPI'
      },
      'qrType'
    ) +
      field('Text, network name or UPI address', 'qrText') +
      '<div id="wifi" hidden>' +
      field('Wi-Fi password', 'wifiPass', '', 'password') +
      '</div><div id="upi" hidden>' +
      field('Recipient', 'payee') +
      field('Amount in INR', 'rupees', '1', 'number') +
      '</div>' +
      '<p>Floppy decodes the finished QR locally to check it. Anyone who sees the image can read it. No payment is started.</p>',
    btn('Cancel', closeDialog) +
      primary('Save a copy…', () => {
        let text = val('qrText')
        const escape = (s) => s.replace(/[\\;,:"]/g, '\\$&')
        if (val('qrType') === 'Wi-Fi')
          text = 'WIFI:T:WPA;S:' + escape(text) + ';P:' + escape($('#wifiPass').value) + ';;'
        if (val('qrType') === 'UPI') {
          const value = Number(val('rupees'))
          if (!/^[\w.-]+@[\w.-]+$/.test(text) || !val('payee') || !Number.isFinite(value) || value <= 0)
            throw Error('Check recipient, address and amount.')
          text =
            'upi://pay?' +
            new URLSearchParams({ pa: text, pn: val('payee'), am: value.toFixed(2), cu: 'INR' })
        }
        if (val('qrType') === 'UPI')
          return confirmAction(
            'Verify payment details',
            line('Recipient', esc(val('payee'))) +
              line('Address', esc(val('qrText'))) +
              line('Amount', 'INR ' + Number(val('rupees')).toFixed(2)) +
              '<p>Creates a QR image only. No payment will be started.</p>',
            'Save QR…',
            () => studioSave([], { mode, text })
          )
        return studioSave([], { mode, text })
      })
  )
}
async function imageStudio(x, inputs = [x]) {
  if (inputs.length > 9) throw Error('Use up to nine images.')
  const sources = []
  let pixels = 0
  for (const item of inputs) {
    const native = ['heic', 'heif', 'webp'].includes(item.ext)
    const data = native
      ? await call('studio', { items: [item], options: { mode: 'Windows still' } })
      : await call('photoInput', item)
    if (!native && !staticPhoto(data, item.ext)) throw Error('Select a still JPEG or PNG.')
    const image = await createImageBitmap(new Blob([data]), { imageOrientation: 'from-image' })
    pixels += image.width * image.height
    if (pixels > 48e6) {
      image.close()
      sources.forEach((x) => x.close())
      throw Error('Use up to 48 MP total.')
    }
    sources.push(image)
  }
  let src = sources[0]
  if (sources.length > 1) {
    const cols = Math.ceil(Math.sqrt(sources.length)),
      rows = Math.ceil(sources.length / cols)
    const c = new OffscreenCanvas(cols * 800, rows * 800),
      ctx = c.getContext('2d')
    sources.forEach((img, i) => {
      const size = Math.min(img.width, img.height)
      ctx.drawImage(
        img,
        (img.width - size) / 2,
        (img.height - size) / 2,
        size,
        size,
        (i % cols) * 800 + 5,
        Math.floor(i / cols) * 800 + 5,
        790,
        790
      )
      img.close()
    })
    src = c.transferToImageBitmap()
  }
  let geometry
  const presets = {
    Original: [src.width, src.height, 0],
    'Form portrait': [200, 230, 50],
    Signature: [140, 60, 20],
    '35 × 45 mm at 300 dpi': [413, 531, 0],
    Square: [800, 800, 500],
    'Landscape 16 × 9': [1600, 900, 0],
    'Portrait 4 × 5': [1080, 1350, 0],
    'Print 3 × 2': [1800, 1200, 0],
  }
  const seeds = [],
    masks = [],
    marks = []
  function setPreset(name) {
    if (seeds.length || masks.length || marks.length)
      throw Error('Clear cutout points, masks and annotations before changing the crop.')
    const [w, h, k] = presets[name]
    $('#outW').value = w
    $('#outH').value = h
    $('#outKB').value = k
    masks.length = 0
    paint()
  }
  function paint() {
    const canvas = $('#editCanvas'),
      w = Number(val('outW')),
      h = Number(val('outH')),
      degrees = +val('turn')
    if (
      !Number.isInteger(w) ||
      !Number.isInteger(h) ||
      w <= 0 ||
      h <= 0 ||
      w * h > 16000000 ||
      Math.max(w, h) > 8000
    )
      throw Error('Choose dimensions up to 16 MP and 8000 px per side.')
    const angle = Number(val('deskew'))
    if (!Number.isFinite(angle) || Math.abs(angle) > 20) throw Error('Deskew up to 20 degrees.')
    const key = [w, h, degrees, angle].join(':')
    if ((seeds.length || masks.length || marks.length) && key !== geometry)
      throw Error('Clear cutout points, masks and annotations before changing geometry.')
    geometry = key
    canvas.width = w
    canvas.height = h
    const ctx = canvas.getContext('2d')
    if (['jpg', 'heic'].includes(val('outType'))) {
      ctx.fillStyle = 'white'
      ctx.fillRect(0, 0, w, h)
    }
    const ratio = Math.max(
      w / (degrees % 180 ? src.height : src.width),
      h / (degrees % 180 ? src.width : src.height)
    )
    ctx.save()
    ctx.translate(w / 2, h / 2)
    ctx.rotate(((degrees + angle) * Math.PI) / 180)
    ctx.scale(ratio, ratio)
    ctx.drawImage(src, -src.width / 2, -src.height / 2)
    ctx.restore()
    const effect = val('background')
    $('#guidePanel').hidden = effect !== 'Guided cutout'
    $('#pointCount').textContent =
      seeds.filter((s) => s.keep).length + ' keep · ' + seeds.filter((s) => !s.keep).length + ' remove'
    if (effect !== 'Original') {
      const frame = ctx.getImageData(0, 0, w, h)
      if (effect === 'Paper cleanup') cleanPaper(frame)
      else if (effect === 'Separate subject') segmentSubject(frame)
      else if (effect === 'Guided cutout') {
        if (seeds.some((s) => s.keep)) guidedCutout(frame, seeds)
      } else removeBorder(frame)
      const layer = new OffscreenCanvas(w, h)
      layer.getContext('2d').putImageData(frame, 0, 0)
      ctx.clearRect(0, 0, w, h)
      if (effect === 'Replace color' || ['jpg', 'heic'].includes(val('outType'))) {
        ctx.fillStyle = effect === 'Replace color' ? val('backColor') : 'white'
        ctx.fillRect(0, 0, w, h)
      }
      if ($('#shadow').checked) {
        ctx.shadowBlur = w * 0.015
        ctx.shadowColor = '#0008'
        ctx.shadowOffsetY = h * 0.012
      }
      ctx.drawImage(layer, 0, 0)
      ctx.shadowOffsetY = 0
    }
    ctx.font = 'bold ' + Math.max(10, w / 25) + 'px Segoe UI'
    ctx.fillStyle = '#fff'
    ctx.shadowColor = 'black'
    ctx.shadowBlur = 5
    ctx.fillText(val('watermark'), w * 0.04, h * 0.91, w * 0.9)
    ctx.shadowBlur = 0
    ctx.fillStyle = 'black'
    for (const mark of marks) drawAnnotation(ctx, mark)
    for (const [x, y, width, height] of masks) {
      const left = Math.floor(Math.min(x, x + width)),
        top = Math.floor(Math.min(y, y + height))
      ctx.fillRect(
        left,
        top,
        Math.ceil(Math.max(x, x + width)) - left,
        Math.ceil(Math.max(y, y + height)) - top
      )
    }
    return canvas
  }
  async function previewExport() {
    if (val('background') === 'Guided cutout' && !seeds.some((s) => s.keep))
      throw Error('Add a point inside the subject.')
    const canvas = paint(),
      ext = val('outType'),
      limit = Number(val('outKB')) * 1000
    if (limit < 0 || !Number.isSafeInteger(limit)) throw Error('Check the limit in KB.')
    let blob, encoded
    if (ext === 'heic') {
      const input = await new Promise((resolve) => canvas.toBlob(resolve, 'image/png'))
      if (!input) throw Error('Unable to prepare the image.')
      const result = await call('studio', {
        items: inputs,
        options: { mode: 'HEIC preview', buffer: new Uint8Array(await input.arrayBuffer()) },
      })
      if (!canvas.isConnected) return
      encoded = result.buffer
      blob = new Blob([result.preview], { type: 'image/png' })
    } else
      for (let i = 95; i >= 25; i -= 5) {
        blob = await new Promise((r) =>
          canvas.toBlob(r, ext === 'jpg' ? 'image/jpeg' : 'image/' + ext, i / 100)
        )
        if (!blob) throw Error('Encoder unavailable.')
        if (!limit || blob.size <= limit) break
        if (ext === 'png') break
      }
    const actual = encoded?.byteLength ?? blob.size
    if (limit && actual > limit) throw Error('Cannot meet that limit. Reduce dimensions.')
    const check = await createImageBitmap(blob)
    if (check.width !== canvas.width || check.height !== canvas.height) throw Error('Reopen failed.')
    check.close()
    const preview = new Uint8Array(await blob.arrayBuffer())
    const buffer = encoded || preview
    const url = await new Promise((resolve, reject) => {
      const reader = new FileReader()
      reader.onload = () => resolve(reader.result)
      reader.onerror = () => reject(Error('Cannot open preview.'))
      reader.readAsDataURL(blob)
    })
    const text = masks.length
      ? await call('studio', { items: [x], options: { mode: 'Check masks', buffer: preview } })
      : null
    if (!canvas.isConnected) return
    panel(
      'Review image',
      '<img class="editPreview" alt="Output preview" src="' +
        url +
        '"><p>' +
        canvas.width +
        ' × ' +
        canvas.height +
        ' · ' +
        actual +
        ' bytes</p>' +
        (masks.length
          ? '<b>Inspect every mask. OCR can miss private text.</b><pre>' + esc(text.text) + '</pre>'
          : ''),
      btn('Cancel', closeDialog) +
        primary('Save a copy…', () =>
          studioSave(inputs, {
            mode: 'Image',
            ext,
            limit,
            buffer,
            width: canvas.width,
            height: canvas.height,
          })
        )
    )
  }
  panel(
    'Edit image',
    '<div class="row wrap">' +
      select(Object.keys(presets), 'Original', setPreset) +
      select(['jpg', 'png', 'webp', ...(sys.windows ? ['heic'] : [])], 'jpg', paint, 'outType') +
      'Rotate ' +
      select(['0', '90', '180', '270'], '0', paint, 'turn') +
      '</div>' +
      '<div class="row wrap dimensions">' +
      field('Width', 'outW', src.width, 'number') +
      field('Height', 'outH', src.height, 'number') +
      field('Max KB', 'outKB', 0, 'number') +
      '</div>' +
      '<div class="row wrap">' +
      field('Deskew °', 'deskew', 0, 'number') +
      select(
        ['Original', 'Separate subject', 'Guided cutout', 'Remove color', 'Replace color', 'Paper cleanup'],
        'Original',
        paint,
        'background'
      ) +
      field('Fill', 'backColor', '#ffffff', 'color') +
      '<label><input type="checkbox" id="shadow"> Shadow</label></div>' +
      '<small>Separate subject samples several edge colors and softens boundaries. Remove color uses the top-left color. Check orientation, foreground, transparency and color changes before saving.</small>' +
      '<div id="guidePanel" hidden><p>Click the subject to keep it. Add points on unwanted areas to remove them. Image edges start as background.</p><div class="row wrap">' +
      select(['Keep', 'Remove', 'Draw annotations'], 'Keep', () => {}, 'guideMode') +
      field('Pixel X', 'guideX', Math.floor(src.width / 2), 'number') +
      field('Pixel Y', 'guideY', Math.floor(src.height / 2), 'number') +
      btn('Add point', () => addPoint(+val('guideX'), +val('guideY'))) +
      btn('Undo point', () => {
        seeds.pop()
        paint()
      }) +
      btn('Clear points', () => {
        seeds.length = 0
        paint()
      }) +
      '<span role="status" id="pointCount"></span></div></div>' +
      field('Caption or watermark', 'watermark') +
      '<div class="row wrap">Draw ' +
      select(['Mask', 'Arrow', 'Outline', 'Highlight'], 'Mask', () => {}, 'markType') +
      field('Ink', 'markColor', '#e84f27', 'color') +
      btn('Undo annotation', () => {
        marks.pop()
        paint()
      }) +
      '</div>' +
      '<details><summary>Enter start and end pixels</summary><div class="row wrap dimensions">' +
      ['Start X', 'Start Y', 'End X', 'End Y']
        .map((label, i) => field(label, 'mark' + i, 0, 'number'))
        .join('') +
      btn('Add to image', () => mark(...[0, 1, 2, 3].map((i) => Number(val('mark' + i))))) +
      '</div></details>' +
      '<div id="suggestions" role="status"></div>' +
      '<canvas id="editCanvas" class="editPreview"></canvas><small>Center crop. Drag to draw. Only Mask conceals content. Inspect the exported copy. JPEG and HEIC flatten transparency to white. HEIC requires Windows codecs. Export strips original metadata and can change color. Use 0 for no size limit.</small>',
    btn('Clear masks', () => {
      masks.length = 0
      paint()
    }) +
      btn('Suggest masks', async () => {
        const canvas = paint(),
          key = geometry
        const blob = await new Promise((r) => canvas.toBlob(r, 'image/png'))
        const result = await call('studio', {
          items: inputs,
          options: { mode: 'Suggest masks', buffer: new Uint8Array(await blob.arrayBuffer()) },
        })
        if (!canvas.isConnected || geometry !== key) return
        masks.push(...result.text, ...result.faces)
        $('#suggestions').textContent =
          result.text.length +
          ' text lines · ' +
          result.faces.length +
          ' faces. ' +
          (result.unavailable.length ? result.unavailable.join(', ') + ' unavailable. ' : '') +
          'Inspect for missed content and false matches.'
        paint()
      }) +
      btn('Undo mask', () => {
        masks.pop()
        paint()
      }) +
      btn('Apply', paint) +
      primary('Check output', previewExport),
    680
  )
  const canvas = paint()
  let from
  const point = (e) => [
    (e.offsetX * canvas.width) / canvas.clientWidth,
    (e.offsetY * canvas.height) / canvas.clientHeight,
  ]
  function addPoint(x, y) {
    if (
      !Number.isFinite(x) ||
      !Number.isFinite(y) ||
      x < 0 ||
      y < 0 ||
      x >= canvas.width ||
      y >= canvas.height ||
      seeds.length >= 128 ||
      val('guideMode') === 'Draw annotations'
    )
      throw Error('Choose Keep or Remove and a pixel inside the image. Limit 128 points.')
    seeds.push({ x, y, keep: val('guideMode') === 'Keep' })
    try {
      paint()
    } catch (e) {
      seeds.pop()
      paint()
      throw e
    }
  }
  canvas.onpointerdown = (e) => {
    from = point(e)
    canvas.setPointerCapture(e.pointerId)
  }
  canvas.onpointerup = (e) => {
    if (!from) return
    const [a, b] = point(e)
    const [x, y] = from
    from = null
    try {
      if (val('background') === 'Guided cutout' && val('guideMode') !== 'Draw annotations')
        return addPoint(x, y)
      mark(x, y, Math.max(0, Math.min(canvas.width, a)), Math.max(0, Math.min(canvas.height, b)))
    } catch (e) {
      fail(e)
    }
  }
  canvas.onpointercancel = () => {
    from = null
  }
  function mark(x, y, a, b) {
    const type = val('markType')
    if (
      ![x, y, a, b].every(Number.isFinite) ||
      Math.min(x, y, a, b) < 0 ||
      Math.max(x, a) > canvas.width ||
      Math.max(y, b) > canvas.height ||
      (type === 'Arrow' ? a === x && b === y : a === x || b === y)
    )
      throw Error('Select a nonempty area within the image.')
    const rect = [x, y, a - x, b - y]
    if (type === 'Mask') masks.push(rect)
    else marks.push({ type, rect, color: val('markColor') })
    paint()
  }
  modal.addEventListener('close', () => src.close(), { once: true })
}
async function mediaPanel(items) {
  const details = sys.codecs ? await call('studio', { items, options: { mode: 'Media details' } }) : []
  const reorder = () => {
    $('#mediaOrder').innerHTML = items
      .map((x, i) =>
        line(
          pathText(x.name) +
            (details[i]
              ? [details[i].video, details[i].audio, details[i].duration.toFixed(2) + ' s']
                  .filter(Boolean)
                  .join(' · ')
              : 'Codec unavailable'),
          btn(
            'Up',
            () => {
              for (const list of [items, details])
                if (list.length) [list[i - 1], list[i]] = [list[i], list[i - 1]]
              reorder()
            },
            'arrow-up',
            '',
            !i
          )
        )
      )
      .join('')
    icons()
    sweep()
  }
  panel(
    'Export media',
    '<div id="mediaOrder"></div>' +
      select(
        ['Convert', 'Remux', ...(items.length === 1 ? ['Split'] : ['Join'])],
        'Convert',
        () => {},
        'mediaAction'
      ) +
      '<small>Split uses Start as the dividing point. Join uses the displayed order, 720p video and stereo audio. Remux copies compatible streams. Join and remux take whole clips.</small>' +
      '<div class="row wrap">Format ' +
      select(
        ['mp4', 'mov', 'webm', 'gif', 'png', 'wav', 'm4a', 'flac', 'aiff', 'mp3', 'opus', 'ogg', 'mkv'],
        'mp4',
        () => {},
        'codec'
      ) +
      'Video encoder ' +
      select(['Automatic', 'H.264', 'HEVC', 'AV1'], 'Automatic', () => {}, 'encoder') +
      'Speed ' +
      select(['0.5', '1', '1.5', '2'], '1', () => {}, 'speed') +
      '</div>' +
      '<div class="row wrap dimensions">' +
      field('Start (s)', 'begin', 0, 'number') +
      field('End (s)', 'finish', 0, 'number') +
      field('Max MB', 'sizeMB', 0, 'number') +
      '</div>' +
      '<label><input type="checkbox" id="silent"> Mute</label><label><input type="checkbox" id="square"> Square crop</label><label><input type="checkbox" id="proxy"> 640 px proxy</label>' +
      '<p id="estimate"></p><p>Zero end or size means unlimited. PNG captures a frame. HDR, subtitles, metadata and extra tracks may be lost. Review completed files in Activity if interrupted.</p>',
    btn('Cancel', closeDialog) +
      primary(
        'Export…',
        () =>
          studioSave(items, {
            mode: 'Media',
            action: val('mediaAction'),
            ext: val('codec'),
            encoder: val('encoder'),
            speed: +val('speed'),
            start: +val('begin'),
            end: +val('finish'),
            limit: +val('sizeMB') * 1e6,
            mute: $('#silent').checked,
            square: $('#square').checked,
            proxy: $('#proxy').checked,
          }),
        'video',
        !sys.codecs
      )
  )
  reorder()
  const estimate = () => {
    const mb = Number(val('sizeMB'))
    const seconds = details.reduce(
      (n, x) => n + ((+val('finish') || x.duration) - Number(val('begin'))) / Number(val('speed')),
      0
    )
    $('#estimate').textContent =
      mb > 0 &&
      seconds > 0 &&
      ['Convert', 'Join'].includes(val('mediaAction')) &&
      ['mp4', 'mov', 'webm'].includes(val('codec'))
        ? 'Approximate video budget · ' +
          Math.round(
            (mb * 7400 * (val('mediaAction') === 'Join' ? 1 : items.length)) / seconds -
              ($('#silent').checked ? 0 : 128)
          ) +
          ' kb/s after overhead. Size checked before saving.'
        : 'Source size · ' + bytes(items.reduce((s, x) => s + x.size, 0)) + '. Any limit applies per output.'
  }
  for (const id of ['sizeMB', 'begin', 'finish', 'speed', 'codec', 'mediaAction', 'silent'])
    $('#' + id).addEventListener('input', estimate)
  estimate()
}
async function similarMedia(items) {
  const media = items.filter((x) => ['Images', 'Video', 'Audio'].includes(x.kind) && !x.linked).slice(0, 20)
  if (!media.length) throw Error('Select local images, audio or video.')
  await perform(
    'studio',
    { items: media, options: { mode: 'Similar media' } },
    null,
    ({ pairs, skipped }) => {
      panel(
        'Similar media',
        '<p>' +
          media.length +
          ' examined · ' +
          skipped +
          ' skipped. Comparisons use small color samples, three video frames or audio levels and duration. Review visually. No automatic removal.</p>' +
          (pairs
            .map(({ a, b, diff }) =>
              line(
                pathText(a.name) + pathText(b.name) + 'Sample difference ' + diff.toFixed(1),
                btn('First', () => preview(a)) + btn('Second', () => preview(b))
              )
            )
            .join('') || 'No close matches.')
      )
    }
  )
}
