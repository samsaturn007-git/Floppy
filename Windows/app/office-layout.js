// Optional conversion of trusted documents only. Keep the built-in data-only
// importer as the default. Never provide a path or a profile supplied by IPC.
const fs = require('node:fs'),
  p = require('node:path')
const { pathToFileURL } = require('node:url')
const { spawn } = require('node:child_process')
const { check } = require('./files')
const { unzipSync, zipSync, SaxesParser } = require('./assets/documents.cjs')
const { staticPhoto } = require('./image-export')
const note = 'Use the built-in text conversion for linked, active or unsupported Office content.'
const valid = (x) => check(x, note)
function officePackage(data, ext) {
  const main = { docx: 'word/document.xml', xlsx: 'xl/workbook.xml', pptx: 'ppt/presentation.xml' }[ext]
  valid(typeof main === 'string' && data.length <= 32 * 1024 * 1024)
  const names = new Set()
  let size = 0,
    count = 0,
    nodes = 0,
    linked = false
  const parts = unzipSync(data, {
    filter: (f) => {
      const n = f.name.toLowerCase()
      valid(
        ++count <= 2048 &&
          n.length < 200 &&
          !names.has(n) &&
          !n.includes('..') &&
          !n.startsWith('/') &&
          !n.includes('//')
      )
      names.add(n)
      // Drop printer-driver blobs. Common presentation templates carry
      // these even before the author has printed the document.
      if (n.endsWith('/') || /^(?:ppt|word|xl)\/printersettings\/printersettings\d+\.bin$/.test(n))
        return false
      valid(
        (n === '[content_types].xml' || /^[a-z0-9_ .\/-]+\.(xml|rels|png|jpe?g)$/.test(n)) &&
          !/activex|vbaproject|customui|embedding|macros|externallinks|connections|oleobject|webextension|querytables/.test(
            n
          )
      )
      valid(f.originalSize <= 16 * 1024 * 1024 && (size += f.originalSize) <= 64 * 1024 * 1024)
      return true
    },
  })
  valid(parts[main] && parts['_rels/.rels'] && parts['[Content_Types].xml'])
  for (const [name, bytes] of Object.entries(parts)) {
    if (/\.(png|jpe?g)$/i.test(name)) {
      valid(staticPhoto(Buffer.from(bytes), /png$/i.test(name) ? 'png' : 'jpg'))
      continue
    }
    let xml = new TextDecoder('utf-8', { fatal: true }).decode(bytes)
    if (name.endsWith('.rels')) {
      xml = xml.replace(/<Relationship\b[^<>]*\/>/g, (rel) =>
        /\sType="http:\/\/schemas\.openxmlformats\.org\/officeDocument\/2006\/relationships\/printerSettings"/.test(
          rel
        )
          ? ''
          : rel
      )
      parts[name] = Buffer.from(xml)
    }
    valid(!xml.includes('\0') && !/<!DOCTYPE/i.test(xml))
    let depth = 0
    const parser = new SaxesParser({ xmlns: true })
    parser.on('xmldecl', (d) => valid(!d.encoding || /^utf-8$/i.test(d.encoding)))
    parser.on('doctype', () => valid(false))
    parser.on('processinginstruction', () => valid(false))
    parser.on('opentag', (tag) => {
      valid(++nodes <= 500000 && ++depth <= 128)
      valid(
        !/^(?:instrText|fldSimple|fldChar|delInstrText|altChunk|externalData|externalReference|oleObject|object|ddeLink|control|webPr|hyperlink|hlinkClick|hlinkHover|script|attachedTemplate|f|formula\d*|definedName)$/i.test(
          tag.local
        )
      )
      const attrs = {}
      for (const a of Object.values(tag.attributes)) {
        const key = a.local.toLowerCase()
        if (a.prefix === 'xmlns' || a.name === 'xmlns') continue
        valid(
          !['base', 'href', 'src', 'action', 'onload'].includes(key) &&
            !/macroenabled|vbaproject|activex|oleobject|attachedtemplate|externallink|^file:|^\\\\/i.test(
              a.value
            )
        )
        attrs[key] = a.value
      }
      if (tag.local.toLowerCase() === 'relationship') {
        const target = attrs.target
        valid(
          name.endsWith('.rels') &&
            (!attrs.targetmode || attrs.targetmode === 'Internal') &&
            typeof target === 'string' &&
            /^[a-zA-Z0-9_. /-]+$/.test(target) &&
            !target.includes('//')
        )
        const resolved = p.posix.normalize(
          target.startsWith('/')
            ? target.slice(1)
            : p.posix.join(p.posix.dirname(p.posix.dirname(name)), target)
        )
        valid(!resolved.startsWith('../') && Object.hasOwn(parts, resolved))
        if (name === '_rels/.rels' && attrs.type?.endsWith('/officeDocument')) {
          valid(!linked && resolved === main)
          linked = true
        }
      }
    })
    parser.on('closetag', () => depth--)
    parser.write(xml).close()
  }
  valid(linked)
  return zipSync(parts, { level: 1 })
}
function installed() {
  const exe =
    process.platform === 'win32'
      ? p.join(process.env.ProgramFiles || 'C:\\Program Files', 'LibreOffice', 'program', 'soffice.com')
      : process.env.FLOPPY_TEST_SOFFICE
  check(
    exe && p.isAbsolute(exe) && fs.existsSync(exe) && fs.statSync(exe).isFile(),
    'LibreOffice is unavailable. Install it in Program Files or use built-in conversion.'
  )
  return exe
}
async function convert(data, ext, progress) {
  const input = officePackage(data, ext),
    exe = installed()
  const dir = fs.mkdtempSync(p.join(require('node:os').tmpdir(), 'Floppy-Office-'))
  try {
    const profile = p.join(dir, 'profile'),
      src = p.join(dir, 'document.' + ext),
      output = p.join(dir, 'document.pdf')
    fs.mkdirSync(p.join(profile, 'user'), { recursive: true })
    fs.writeFileSync(
      p.join(profile, 'user', 'registrymodifications.xcu'),
      '<?xml version="1.0" encoding="UTF-8"?><oor:items xmlns:oor="http://openoffice.org/2001/registry"><item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="MacroSecurityLevel" oor:op="fuse"><value>3</value></prop><prop oor:name="DisableMacrosExecution" oor:op="fuse"><value>true</value></prop></item><item oor:path="/org.openoffice.Office.Jobs/Jobs/UpdateCheck/Arguments"><prop oor:name="AutoCheckEnabled" oor:op="fuse"><value>false</value></prop></item></oor:items>'
    )
    fs.writeFileSync(src, input, { flag: 'wx' })
    progress()
    await new Promise((resolve, reject) => {
      const child = spawn(
        exe,
        [
          '-env:UserInstallation=' + pathToFileURL(profile).href,
          '--headless',
          '--nologo',
          '--nodefault',
          '--norestore',
          '--convert-to',
          'pdf',
          '--outdir',
          dir,
          src,
        ],
        { cwd: dir, windowsHide: true, stdio: 'ignore' }
      )
      let failure
      const start = Date.now()
      const timer = setInterval(() => {
        try {
          progress()
          check(Date.now() - start <= 90000, 'Layout conversion timed out.')
        } catch (e) {
          failure = e
          child.kill()
        }
      }, 250)
      child.once('error', (e) => {
        failure = e
      })
      child.once('close', (code) => {
        clearInterval(timer)
        if (failure || code !== 0) reject(failure || Error('Layout conversion failed.'))
        else resolve()
      })
    })
    progress()
    check(
      fs.existsSync(output) && fs.lstatSync(output).isFile() && fs.statSync(output).size <= 128 * 1024 * 1024,
      'No usable PDF was produced.'
    )
    const pdf = fs.readFileSync(output)
    check(pdf.subarray(0, 5).toString() === '%PDF-')
    return pdf
  } finally {
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5 })
  }
}
module.exports = { officePackage, convert }
