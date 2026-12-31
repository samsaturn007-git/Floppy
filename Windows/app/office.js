// Render structured OOXML text. Use the same bounded, data-only reader as
// text extraction. No formula execution, Office automation or external links.
const { check } = require('./files')
async function renderOffice(doc, type, data, ext, progress) {
  const { importText } = require('./documents')
  const blocks = []
  importText(data, ext, blocks)
  let page, y
  const landscape = ext !== 'docx',
    width = landscape ? 842 : 595,
    height = landscape ? 595 : 842
  function newPage() {
    check(doc.getPageCount() < 200, 'Use a shorter document.')
    page = doc.addPage([width, height])
    y = height - 52
  }
  for (const b of blocks) {
    progress()
    if (b.page) {
      newPage()
      continue
    }
    if (!page) newPage()
    if (b.cells) {
      if (!b.cells.length) continue
      check(b.cells.length <= 24, 'Choose a sheet with up to 24 columns.')
      const cell = (width - 72) / b.columns,
        rows = []
      for (const value of b.cells) rows.push(await type.lines(value, 9, cell - 8))
      const h = Math.max(...rows.map((x) => x.length)) * 13 + 9
      check(h < height - 100, 'A row is too tall for one page.')
      if (y - h < 35) newPage()
      for (const [i, lines] of rows.entries()) {
        const x = 36 + i * cell
        page.drawRectangle({
          x,
          y: y - h,
          width: cell,
          height: h,
          borderWidth: 0.5,
          borderColor: require('./assets/studio.cjs').pdf.rgb(0.68, 0.73, 0.78),
        })
        for (const [j, line] of lines.entries()) type.draw(page, line, x + 4, y - 14 - j * 13, 9)
      }
      y -= h
    } else {
      const size = b.title ? 22 : ext === 'pptx' ? 15 : 11
      const lines = await type.lines(b.text, size, width - 80)
      for (const line of lines) {
        if (y < 44) newPage()
        const length = line.reduce((s, r) => s + r.font.pdf.widthOfTextAtSize(r.text, size), 0)
        const x = b.align === 'center' ? (width - length) / 2 : b.align === 'right' ? width - 40 - length : 40
        type.draw(page, line, x, y, size)
        y -= size * 1.45
      }
      y -= b.title ? 10 : 4
    }
  }
}
module.exports = renderOffice
