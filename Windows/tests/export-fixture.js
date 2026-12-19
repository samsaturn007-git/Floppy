// Generate disposable Windows vault and share fixtures for the Swift reader.
// All keys here protect generated test strings only.
const fs = require('node:fs')
const p = require('node:path')
const { Vault, send } = require('../app/crypto')
const root = p.resolve('build/QA/Interop')
fs.mkdirSync(root, { recursive: true })
const at = (name) => p.join(root, name)
const vault = Vault.create(at('WindowsVault'), at('Windows.floppykit'))
const shares = ['Zero.txt', 'Résumé.txt', 'Large.dat'].map((name, i) => {
  fs.writeFileSync(at(name), Buffer.alloc([0, 79, 1048581][i], i + 1), { flag: 'wx' })
  vault.store(at(name), 'Documents/' + name)
  const { target, code } = send(at(name), root)
  return { name, object: p.basename(target), code }
})
fs.writeFileSync(at('windows.json'), JSON.stringify(shares))
