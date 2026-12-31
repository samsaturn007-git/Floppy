const fs = require('node:fs'),
  p = require('node:path'),
  c = require('node:crypto')
const { parentPort, workerData } = require('node:worker_threads')
const { info, check, reviewedFile, free, staged, write, safe, uid } = require('./files')
const { pdf, PNG, qr, decode, jpeg } = require('./assets/studio.cjs')
const { PDFDocument, degrees, rgb } = pdf
const { staticPhoto } = require('./image-export')
const { recognize, excerpt } = require('./naming')
const { importText, editable, passwordCopy } = require('./documents')
const { protect } = require('./scope')
const clean = (text) =>
  String(text || '')
    .replace(/[^\x20-\x7e]/g, ' ')
    .slice(0, 180)
function qrImage(text) {
  check(typeof text === 'string' && text.length && text.length <= 800, 'Use 1 to 800 characters.')
  const code = qr(0, 'M')
  code.addData(Buffer.from(text).toString('latin1'), 'Byte')
  code.make()
  const cells = code.getModuleCount(),
    size = (cells + 8) * 6
  const img = new PNG({ width: size, height: size })
  img.data.fill(255)
  for (let y = 0; y < cells; y++)
    for (let x = 0; x < cells; x++)
      if (code.isDark(y, x)) {
        for (let i = 0; i < 6; i++)
          for (let k = 0; k < 6; k++) {
            const idx = ((y * 6 + 24 + i) * size + x * 6 + 24 + k) * 4
            img.data.fill(0, idx, idx + 3)
          }
      }
  check(
    Buffer.from(decode(new Uint8ClampedArray(img.data), size, size)?.binaryData || []).equals(
      Buffer.from(text)
    ),
    'QR readback failed.'
  )
  return PNG.sync.write(img)
}
function raster(input, ext) {
  check(staticPhoto(input, ext), 'Use a single-frame JPEG or PNG under 48 MP.')
  return ext === 'png'
    ? PNG.sync.read(input)
    : jpeg.decode(input, { useTArray: true, maxMemoryUsageInMB: 320, maxResolutionInMP: 48 })
}
async function pageRaster(input, i, edge) {
  const original = input.getPage(i)
  const { originalWidth: w, originalHeight: h } = original.getOriginalSize()
  check(w > 0 && h > 0 && w <= 14400 && h <= 14400)
  const scale = Math.min(2, edge / Math.max(w, h))
  const pic = await original.render({ scale, colorSpace: 'RGBA', renderFormFields: true })
  return { pic, w, h, original }
}
async function documentJob(files, o, progress, edge = 1900, quality = 70) {
  const doc = await PDFDocument.create()
  const type = require('./typeset')(doc)
  const text = []
  let sheet,
    slot = 0
  if (o.mode === 'Invoice') {
    const { draft, lines, subtotal, breakdown, total } = require('./invoice')(o)
    const { layout, currency } = draft
    const page = doc.addPage([595, 842])
    const money = (n) => (n / 100).toFixed(2)
    const draw = (s, x, y, size = 11, width = 552 - x) => type.single(page, s, x, y, size, width)
    await draw(
      { GST: 'TAX INVOICE', Services: 'SERVICE INVOICE', Estimate: 'ESTIMATE', Receipt: 'RECEIPT' }[layout],
      42,
      768,
      24
    )
    await draw(draft.seller, 42, 725, 14)
    await draw(layout === 'GST' ? 'GSTIN ' + draft.gstin : draft.terms, 42, 700)
    await draw('Reference ' + draft.number + '    ' + draft.date, 42, 671)
    await draw('Bill to  ' + draft.buyer, 42, 641)
    for (const [s, x] of [
      ['Description', 42],
      ['Qty', 236],
      ['Unit', 270],
      ['Rate', 350],
      ['Tax', 388],
      ['Amount', 468],
    ])
      await draw(s, x, 598, 10)
    const rule = (y) =>
      page.drawLine({ start: { x: 42, y }, end: { x: 552, y }, thickness: 0.6, color: rgb(0.45, 0.47, 0.5) })
    rule(589)
    for (const [i, row] of lines.entries()) {
      progress()
      const y = 570 - i * 23
      await draw(row.description, 42, y, 10, 187)
      await draw(String(row.quantity), 236, y, 9, 31)
      await draw(row.price, 270, y, 9, 75)
      await draw(row.tax + '%', 350, y, 9, 34)
      await draw(money(row.extra), 388, y, 9, 75)
      await draw(money(row.amount), 468, y, 9, 84)
    }
    rule(570 - lines.length * 23 + 8)
    let y = 570 - lines.length * 23 - 21
    for (const [label, n] of [
      ['Subtotal', subtotal],
      ...breakdown,
      [layout === 'Receipt' ? 'Paid' : 'Total', total],
    ]) {
      const size = label === 'Total' || label === 'Paid' ? 13 : 11
      await draw(label, 275, y, size, 91)
      await draw(currency + ' ' + money(n), 382, y, size)
      y -= 27
    }
    if (draft.qr)
      page.drawImage(await doc.embedPng(qrImage(draft.qr)), { x: 42, y: 85, width: 158, height: 158 })
  } else
    for (const f of files) {
      progress()
      const data = fs.readFileSync(f.path)
      if (f.ext === 'pdf') {
        check(data.subarray(0, 5).toString() === '%PDF-', 'Unexpected document format.')
        const source = await PDFDocument.load(data)
        const n = source.getPageCount()
        check(n > 0 && n <= 200, 'Use 1–200 pages.')
        const order = o.pages ? o.pages.split(',').map((x) => Number(x.trim()) - 1) : source.getPageIndices()
        check(
          order.length <= 200 && order.every((i) => Number.isInteger(i) && i >= 0 && i < n),
          'Enter valid page numbers separated by commas.'
        )
        if (
          ['PDF text', 'Editable DOCX'].includes(o.mode) ||
          o.mode === 'Searchable PDF' ||
          o.mode === 'Compact PDF'
        ) {
          const library = await require('./assets/pdfium.cjs').PDFiumLibrary.init()
          const input = await library.loadDocument(data)
          try {
            for (const i of order) {
              progress()
              const { pic, w, h, original } = await pageRaster(input, i, edge)
              const png =
                o.mode === 'Compact PDF' ? null : PNG.sync.write({ ...pic, data: Buffer.from(pic.data) })
              if (o.mode === 'Compact PDF') {
                const jpg = jpeg.encode(pic, quality)
                doc.addPage([w, h]).drawImage(await doc.embedJpg(Uint8Array.from(jpg.data)), {
                  x: 0,
                  y: 0,
                  width: w,
                  height: h,
                })
              } else {
                const words = original.getText().trim() || (await recognize(png))
                if (['PDF text', 'Editable DOCX'].includes(o.mode)) text.push(words)
                else {
                  const page = doc.addPage([w, h])
                  page.drawImage(await doc.embedPng(png), { x: 0, y: 0, width: w, height: h })
                  let y = h - 10
                  for (const row of words.split(/\r?\n/)) {
                    page.drawText(clean(row), { x: 3, y, size: 4, opacity: 0, maxWidth: w - 6 })
                    y = Math.max(0, y - 6)
                  }
                }
              }
            }
          } finally {
            input.destroy()
            library.destroy()
          }
        } else {
          if (o.mode === 'Fill fields') {
            const form = source.getForm()
            const entries = JSON.parse(o.fields)
            for (const [key, value] of Object.entries(entries)) {
              if (typeof value === 'boolean') {
                const box = form.getCheckBox(key)
                if (value) box.check()
                else box.uncheck()
              } else {
                check(
                  typeof value === 'string' && value.length <= 180 && clean(value) === value,
                  'Enter text supported by the local font.'
                )
                form.getTextField(key).setText(value)
              }
            }
            form.flatten()
          }
          if (o.mode === 'A4 pages' || o.mode === 'Two-up print') {
            const multiple = o.mode === 'Two-up print'
            for (const part of await doc.embedPdf(source, order)) {
              const k = slot++
              if (!multiple || k % 2 === 0) sheet = doc.addPage([595, 842])
              const height = multiple ? 401 : 814
              const scale = Math.min(563 / part.width, height / part.height)
              sheet.drawPage(part, {
                x: (595 - part.width * scale) / 2,
                y: (multiple ? (k % 2 === 0 ? 421 : 0) : 0) + (height - part.height * scale) / 2 + 10,
                xScale: scale,
                yScale: scale,
              })
            }
          } else for (const page of await doc.copyPages(source, order)) doc.addPage(page)
        }
      } else if (['jpg', 'jpeg', 'png'].includes(f.ext)) {
        check(staticPhoto(data, f.ext))
        const img = f.ext === 'png' ? await doc.embedPng(data) : await doc.embedJpg(Uint8Array.from(data))
        const fit = img.scaleToFit(545, 790)
        if (o.mode === 'Photo sheet') {
          // 4 by 6 inch sheet, two columns and four rows. Use 35 x 45 mm landscape slots.
          check(Math.abs(img.width / img.height - 35 / 45) < 0.01, 'Crop to a 35 × 45 portrait first.')
          const page = doc.addPage([288, 432])
          const width = (45 * 72) / 25.4,
            height = (35 * 72) / 25.4
          for (let k = 0; k < 8; k++) {
            const x = (k % 2) * 144 + (144 - width) / 2,
              y = Math.floor(k / 2) * 108 + (108 - height) / 2
            page.drawImage(img, { x: x + width, y, width: height, height: width, rotate: degrees(90) })
          }
          continue
        }
        let page = doc.addPage([595, 842])
        if (o.mode === 'ID front and back') {
          if (doc.getPageCount() > 1) {
            doc.removePage(1)
            page = doc.getPage(0)
          }
          const { width, height } = img.scaleToFit(243, 155)
          page.drawImage(img, { x: 170, y: f === files[0] ? 510 : 275, width, height })
        } else page.drawImage(img, { x: (595 - fit.width) / 2, y: (842 - fit.height) / 2, ...fit })
        if (o.mode === 'Searchable PDF')
          page.drawText(clean(await recognize(data)), { x: 22, y: 800, size: 5, opacity: 0, maxWidth: 550 })
      } else if (['txt', 'md', 'html', 'htm', 'docx', 'pptx', 'xlsx'].includes(f.ext)) {
        if (['docx', 'xlsx', 'pptx'].includes(f.ext)) {
          if (o.officeLayout === true) {
            const bytes = await require('./office-layout').convert(data, f.ext, progress)
            const source = await PDFDocument.load(bytes)
            check(
              source.getPageCount() > 0 && source.getPageCount() + doc.getPageCount() <= 200,
              'Use 1–200 pages.'
            )
            for (const page of await doc.copyPages(source, source.getPageIndices())) {
              for (const key of ['Annots', 'AA']) page.node.delete(pdf.PDFName.of(key))
              doc.addPage(page)
            }
          } else await require('./office')(doc, type, data, f.ext, progress)
          continue
        }
        const plain = ['txt', 'md'].includes(f.ext)
        if (plain) check(data.length <= 64000 && !data.includes(0))
        const content = plain
          ? new TextDecoder('utf-8', { fatal: true }).decode(data)
          : importText(data, f.ext)
        let page = doc.addPage([595, 842]),
          y = 790
        for (const row of content.split(/\r\n?|\n/)) {
          for (const line of await type.lines(row, 11, 515)) {
            if (y < 42) {
              check(doc.getPageCount() < 200, 'Use a shorter document.')
              page = doc.addPage([595, 842])
              y = 790
            }
            type.draw(page, line, 40, y, 11)
            y -= 17
          }
        }
      } else throw Error('Choose a supported local document or image.')
      check(doc.getPageCount() <= 200, 'Use at most 200 pages.')
    }
  if (o.mode === 'Editable DOCX') return editable(text)
  if (o.mode === 'PDF text') return { bytes: Buffer.from(text.join('\n\n')), ext: 'txt' }
  const n = doc.getPageCount()
  check(n > 0 && n <= 200, 'No pages produced.')
  const turn = Number(o.rotate || 0)
  check([0, 90, 180, 270].includes(turn))
  for (const [i, page] of doc.getPages().entries()) {
    if (turn) page.setRotation(degrees((page.getRotation().angle + turn) % 360))
    if (o.signature && i === n - 1) {
      const signature = Buffer.from(o.signature)
      check(signature.length <= 200000 && staticPhoto(signature, 'png'))
      page.drawImage(await doc.embedPng(signature), {
        x: Math.max(8, page.getWidth() - 158),
        y: 20,
        width: 135,
        height: 45,
      })
    }
    if (o.numberPages) page.drawText(String(i + 1) + ' / ' + n, { x: 20, y: 12, size: 9 })
    if (o.mark) await type.single(page, o.mark, 28, 40, 15, page.getWidth() - 56, rgb(0.1, 0.2, 0.4))
  }
  const bytes = Buffer.from(await doc.save())
  check((await PDFDocument.load(bytes)).getPageCount() === n, 'Page count changed.')
  return { bytes, ext: 'pdf', pages: n }
}
async function processJob({ root, items, options: o, folder, stop }) {
  const db = require('./state')(root)
  const progress = () => check(!stop || !Atomics.load(stop, 0), 'Stopped. Originals kept.')
  try {
    check(
      items.length <= 20 && (items.length || ['Invoice', 'Invoice draft', 'QR'].includes(o.mode)),
      'Use 1–20 files.'
    )
    const validate = () =>
      items.map((x) => {
        progress()
        protect(x.path, db, root)
        check(x.identity && reviewedFile(x.path, x.identity) === x.identity)
        return info(x.path)
      })
    const files = validate()
    if (o.mode === 'Media details' || o.mode === 'Media' || o.mode === 'Similar media')
      return await require('./media')({ files, o, folder, progress, validate, db, root })
    check(files.reduce((s, f) => s + f.size, 0) <= 128 * 2 ** 20, 'Use up to 128 MiB total.')
    if (o.mode === 'Read invoice draft') {
      check(
        files.length === 1 && files[0].ext === 'floppyinvoice' && files[0].size <= 65536,
        'Choose a Floppy invoice draft up to 64 KiB.'
      )
      const data = JSON.parse(fs.readFileSync(files[0].path, 'utf8'))
      validate()
      check(data?.format === 'Floppy.Invoice.1' && Array.isArray(data.lines), 'Unsupported invoice draft.')
      return require('./invoice')(data).draft
    }
    if (o.mode === 'Split PDF' || o.mode === 'Page PNG') {
      const images = o.mode === 'Page PNG'
      check((images || files.length === 1) && files.every((x) => x.ext === 'pdf'), 'Select a PDF.')
      check(
        !o.signature && !o.mark && !o.numberPages && !o.rotate,
        'Page exports preserve orientation. Apply marks separately.'
      )
      const jobs = []
      let total = 0
      for (const f of files) {
        progress()
        const source = await PDFDocument.load(fs.readFileSync(f.path))
        const count = source.getPageCount()
        check(count > 0 && count <= 200, 'Use 1–200 pages.')
        const ranges = o.pages ? o.pages.split(',') : source.getPageIndices().map((i) => String(i + 1))
        check(ranges.length > 0 && ranges.length <= 200)
        const parts = ranges.map((range) => {
          const match = range.trim().match(/^(\d+)(?:-(\d+))?$/)
          check(match, 'Use ranges like 1-3,4,5-7.')
          const a = Number(match[1]),
            b = Number(match[2] || a)
          check(
            a >= 1 && a <= b && b <= count && (total += b - a + 1) <= 200,
            'Choose valid ranges totaling up to 200 pages.'
          )
          return Array.from({ length: b - a + 1 }, (_, i) => a + i - 1)
        })
        jobs.push({ f, parts: images ? parts.flat().map((i) => [i]) : parts })
      }
      const receipts = []
      protect(folder, db, root)
      const disk = fs.statSync(folder, { bigint: true })
      check(disk.isDirectory(), 'Choose an output folder.')
      const checkFolder = () => {
        protect(folder, db, root)
        const s = fs.statSync(folder, { bigint: true })
        check(s.dev === disk.dev && s.ino === disk.ino, 'Output folder changed.')
      }
      const library = images ? await require('./assets/pdfium.cjs').PDFiumLibrary.init() : null
      try {
        for (const { f, parts } of jobs) {
          validate()
          const data = fs.readFileSync(f.path)
          const input = images ? await library.loadDocument(data) : await PDFDocument.load(data)
          try {
            for (const [index, pages] of parts.entries()) {
              validate()
              let bytes
              if (images) {
                const { pic } = await pageRaster(input, pages[0], 1900)
                bytes = PNG.sync.write({ ...pic, data: Buffer.from(pic.data) })
                const decoded = PNG.sync.read(bytes)
                check(decoded.width === pic.width && decoded.height === pic.height, 'Image readback failed.')
              } else {
                const part = await PDFDocument.create()
                for (const pg of await part.copyPages(input, pages)) part.addPage(pg)
                bytes = await part.save()
                check((await PDFDocument.load(bytes)).getPageCount() === pages.length)
              }
              const hash = c.hash('sha256', bytes)
              const name = safe(
                p.parse(f.name).name.slice(0, 48) +
                  (images ? ' - Page ' : ' - Part ') +
                  String(index + 1).padStart(3, '0') +
                  (images ? ' (p' + (pages[0] + 1) + ').png' : '.pdf')
              )
              validate()
              checkFolder()
              const target = staged(
                free(p.join(folder, name)),
                (fd) => {
                  write(fd, bytes)
                  validate()
                  checkFolder()
                },
                hash,
                true
              )
              receipts.push(
                db.put('activity', {
                  id: uid(),
                  type: 'Studio',
                  source: f.path,
                  target,
                  hash,
                  pages: pages.length,
                  time: Date.now(),
                  size: bytes.length,
                })
              )
            }
          } finally {
            if (images) input.destroy()
          }
        }
      } finally {
        library?.destroy()
      }
      return images && receipts.length === 1 ? receipts[0] : receipts
    }
    if (o.mode === 'Form fields') {
      check(files.length === 1 && files[0].ext === 'pdf')
      const source = await PDFDocument.load(fs.readFileSync(files[0].path))
      const fields = source.getForm().getFields()
      check(fields.length <= 100, 'Use a form with at most 100 fields.')
      return fields
        .filter(
          (f) =>
            !f.isReadOnly() &&
            (f instanceof pdf.PDFCheckBox || (f instanceof pdf.PDFTextField && !f.isPassword()))
        )
        .map((f) => ({
          name: f.getName(),
          box: f instanceof pdf.PDFCheckBox,
          value: f instanceof pdf.PDFCheckBox ? f.isChecked() : f.getText() || '',
        }))
    }
    if (o.mode === 'Count') {
      const counts = []
      for (const x of files) {
        const doc = await PDFDocument.load(fs.readFileSync(x.path), { ignoreEncryption: true })
        counts.push(doc.isEncrypted ? null : doc.getPageCount())
      }
      return counts
    }
    if (o.mode === 'Windows still') {
      const x = files[0]
      check(files.length === 1 && ['heic', 'heif', 'webp'].includes(x.ext) && x.size <= 16 * 1024 * 1024)
      const data = fs.readFileSync(x.path)
      if (x.ext === 'webp') {
        check(
          data.toString('ascii', 0, 4) === 'RIFF' &&
            data.toString('ascii', 8, 12) === 'WEBP' &&
            data.readUInt32LE(4) + 8 === data.length
        )
        const header = data.toString('ascii', 12, 16)
        let w, h
        if (header === 'VP8X') {
          check(!(data[20] & 2), 'Animated WebP is unsupported.')
          w = 1 + data.readUIntLE(24, 3)
          h = 1 + data.readUIntLE(27, 3)
        } else if (header === 'VP8L') {
          w = 1 + (data.readUInt32LE(21) & 16383)
          h = 1 + ((data.readUInt32LE(21) >>> 14) & 16383)
        } else if (header === 'VP8 ') {
          w = data.readUInt16LE(26) & 16383
          h = data.readUInt16LE(28) & 16383
        }
        check(w > 0 && h > 0 && w * h <= 16e6)
        validate()
        return data
      }
      check(data.toString('ascii', 4, 8) === 'ftyp')
      const png = await require('./pixels').pixels('decode', data)
      check(staticPhoto(png, 'png'))
      validate()
      return png
    }
    if (o.mode === 'HEIC preview') {
      const png = Buffer.from(o.buffer)
      check(png.length <= 64 * 2 ** 20 && staticPhoto(png, 'png'))
      const { width, height, data } = PNG.sync.read(png)
      check(width * height <= 16e6 && width <= 8000 && height <= 8000)
      for (let i = 0; i < data.length; i += 4) {
        check(data[i + 3] === 255, 'Flatten transparency before HEIC export.')
        const red = data[i]
        data[i] = data[i + 2]
        data[i + 2] = red
      }
      const { pixels, heicPreview } = require('./pixels')
      const buffer = await pixels('heic', data, width, height)
      progress()
      const preview = await heicPreview(buffer, width, height)
      validate()
      return { buffer, preview }
    }
    if (o.mode === 'Suggest masks') {
      const bytes = Buffer.from(o.buffer)
      check(bytes.length < 64 * 1024 * 1024 && staticPhoto(bytes, 'png'))
      const { pixels, textMasks } = require('./pixels')
      const { width, height, data } = PNG.sync.read(bytes)
      const gray = Buffer.alloc(width * height)
      for (let i = 0; i < gray.length; i++)
        gray[i] = (data[i * 4] * 77 + data[i * 4 + 1] * 150 + data[i * 4 + 2] * 29) >> 8
      let faces = [],
        text = [],
        unavailable = []
      try {
        faces = (await pixels('faces', gray, width, height)).map((x) => [
          x.X - x.Width * 0.1,
          x.Y - x.Height * 0.15,
          x.Width * 1.2,
          x.Height * 1.3,
        ])
      } catch {
        unavailable.push('Face detection')
      }
      try {
        text = textMasks(await recognize(bytes, null, true))
      } catch {
        unavailable.push('Text detection')
      }
      return { faces, text, unavailable }
    }
    if (o.mode === 'Check masks') {
      const bytes = Buffer.from(o.buffer)
      check(bytes.length < 64 * 2 ** 20)
      return { text: await recognize(bytes).catch(() => 'OCR unavailable. Review manually.') }
    }
    if (o.mode === 'OCR') return { text: (await excerpt(files[0])).slice(0, 64000) }
    if (o.mode === 'Read QR') {
      const { data, width, height } = raster(fs.readFileSync(files[0].path), files[0].ext)
      return { text: decode(new Uint8ClampedArray(data), width, height)?.data || 'No readable QR code.' }
    }
    const modes = [
      'Merge PDF',
      'PDF text',
      'Editable DOCX',
      'Protect PDF',
      'Unlock PDF',
      'Compact PDF',
      'Searchable PDF',
      'Images to PDF',
      'Create PDF',
      'ID front and back',
      'A4 pages',
      'Two-up print',
      'Photo sheet',
      'Fill fields',
      'Invoice',
      'Invoice draft',
      'QR',
      'Image',
    ]
    check(modes.includes(o.mode), 'Unknown export operation.')
    if (
      [
        'PDF text',
        'Editable DOCX',
        'Protect PDF',
        'Unlock PDF',
        'Compact PDF',
        'Fill fields',
        'Merge PDF',
        'Two-up print',
        'A4 pages',
      ].includes(o.mode)
    )
      check(files.every((x) => x.ext === 'pdf'))
    if (o.mode === 'Photo sheet')
      check(
        files.length === 1 && ['jpg', 'jpeg', 'png'].includes(files[0].ext),
        'Choose one 35 × 45 mm portrait.'
      )
    if (o.mode === 'ID front and back')
      check(files.length === 2 && files.every((x) => ['jpg', 'jpeg', 'png'].includes(x.ext)))
    let output
    if (['Protect PDF', 'Unlock PDF'].includes(o.mode)) {
      check(files.length === 1 && files[0].ext === 'pdf')
      output = await passwordCopy(fs.readFileSync(files[0].path), o.password, o.mode === 'Protect PDF')
    } else if (o.mode === 'Invoice draft') {
      check(!files.length)
      output = {
        bytes: Buffer.from(JSON.stringify(require('./invoice')(o).draft, null, 2)),
        ext: 'floppyinvoice',
      }
    } else if (o.mode === 'QR') output = { bytes: qrImage(o.text), ext: 'png' }
    else if (o.mode === 'Image') {
      const bytes = Buffer.from(o.buffer)
      check(
        files.length &&
          files.every((x) => ['jpg', 'jpeg', 'png', 'heic', 'heif', 'webp'].includes(x.ext)) &&
          ['jpg', 'webp', 'png', 'heic'].includes(o.ext)
      )
      check(
        bytes.length <= 64 * 2 ** 20 && (!o.limit || bytes.length <= o.limit),
        'File size limit exceeded.'
      )
      if (o.ext === 'webp')
        check(
          bytes.toString('ascii', 0, 4) === 'RIFF' &&
            bytes.toString('ascii', 8, 12) === 'WEBP' &&
            bytes.readUInt32LE(4) + 8 === bytes.length
        )
      else if (o.ext === 'heic') await require('./pixels').heicPreview(bytes, o.width, o.height)
      else raster(bytes, o.ext)
      output = { bytes, ext: o.ext }
    } else if (o.mode === 'Compact PDF' && o.limit !== undefined) {
      check(
        Number.isSafeInteger(o.limit) && o.limit >= 0 && o.limit <= 256 * 2 ** 20,
        'Choose a valid PDF byte limit.'
      )
      for (const [edge, quality] of [
        [1900, 75],
        [1500, 65],
        [1250, 55],
        [1000, 45],
        [800, 38],
      ]) {
        progress()
        output = await documentJob(files, o, progress, edge, quality)
        if (!o.limit || output.bytes.length <= o.limit) break
      }
      check(
        !o.limit || output.bytes.length <= o.limit,
        'Cannot fit the selected pages within that limit. Try fewer pages or a larger limit.'
      )
    } else output = await documentJob(files, o, progress)
    validate()
    protect(folder, db, root)
    const { bytes, ext, pages } = output
    check(bytes.length > 0 && bytes.length <= 256 * 2 ** 20, 'Empty or oversized result.')
    const name = safe(
      (files.length ? p.parse(files[0].name).name.slice(0, 52) + ' - ' : 'Floppy ') + safe(o.mode) + '.' + ext
    )
    const hash = c.hash('sha256', bytes)
    const target = staged(
      free(p.join(folder, name)),
      (fd) => {
        write(fd, bytes)
        validate()
      },
      hash,
      true
    )
    return db.put('activity', {
      id: uid(),
      type: 'Studio',
      source: files[0]?.path || name,
      target,
      hash,
      pages,
      time: Date.now(),
      size: bytes.length,
    })
  } finally {
    db.close()
  }
}
module.exports = { processJob, qrImage, documentJob }
if (require.main === module)
  processJob(workerData).then(
    (result) => parentPort.postMessage({ result }),
    (e) => parentPort.postMessage({ error: e.message })
  )
