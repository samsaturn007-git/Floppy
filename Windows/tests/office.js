const { editable } = require('../app/documents')
const { documentJob } = require('../app/studio')
const assert = require('node:assert/strict'),
  fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os')
async function qualify() {
  const tmp = fs.mkdtempSync(p.join(os.tmpdir(), 'office test '))
  try {
    const path = p.join(tmp, 'source.docx')
    fs.writeFileSync(path, editable(['Layout test 1', 'Second page']).bytes)
    const r = await documentJob([{ path, ext: 'docx' }], { mode: 'Create PDF', officeLayout: true }, () => {})
    assert.equal(r.pages, 2)
    assert.equal(r.bytes.subarray(0, 5).toString(), '%PDF-')
    console.log('PASS Office layout', r.pages, r.bytes.length)
    if (process.argv[2]) {
      for (const [ext, expected] of [
        ['docx', 2],
        ['xlsx', 1],
        ['pptx', 2],
      ]) {
        const source = p.join(process.argv[2], 'source.' + ext)
        const result = await documentJob(
          [{ path: source, ext }],
          { mode: 'Create PDF', officeLayout: true },
          () => {}
        )
        assert.equal(result.pages, expected)
        const doc = await require('../app/assets/studio.cjs').pdf.PDFDocument.load(result.bytes)
        const first = doc.getPage(0)
        if (ext === 'pptx') assert(first.getWidth() > first.getHeight())
        assert(!first.node.Annots()?.size())
        console.log('PASS', ext, result.pages, result.bytes.length)
      }
    }
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true })
  }
}
qualify().catch((e) => {
  console.error(e)
  process.exitCode = 1
})
