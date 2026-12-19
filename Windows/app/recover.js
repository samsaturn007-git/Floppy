const { Vault } = require('./crypto'),
  fs = require('fs'),
  p = require('path')
try {
  const [root, kit, out] = process.argv.slice(2)
  if (!out) throw Error('Usage: floppy-recover VAULT KIT OUTPUT_FOLDER|--verify')
  const vault = new Vault(root, kit),
    items = vault.items.filter((x) => !x.deleted)
  for (const item of items) vault.restore(item)
  console.log('Verified', items.length, 'versions.')
  if (out !== '--verify') {
    fs.mkdirSync(out, { recursive: true })
    const { free, child, digest } = require('./files')
    let report = ''
    for (const item of items) {
      const file = child(out, item.path)
      const target = fs.existsSync(file) && digest(file) === item.hash ? file : vault.restore(item, out)
      report += item.hash + '  ' + p.relative(out, target) + '\n'
    }
    fs.writeFileSync(free(p.join(out, 'Floppy-checksums.txt')), report, { flag: 'wx' })
  }
} catch (e) {
  console.error(e.message)
  process.exitCode = 1
}
