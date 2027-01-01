// Sign the exact app archive or installer produced by the platform packaging script.
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
import crypto from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const [platform, directory, mode] = process.argv.slice(2)
if (!['windows', 'mac'].includes(platform) || !directory)
  throw Error('Usage: node Scripts/sign-update.mjs mac|windows <package directory>')
const root = fileURLToPath(new URL('../', import.meta.url))
const file = path.join(directory, 'Floppy-Update.json')
const keyFile = process.env.FLOPPY_UPDATE_KEY ||
  path.join(os.homedir(), 'Library/Application Support/Floppy Developer/UpdateSigning.pem')
if (mode === '--if-configured' && !fs.existsSync(keyFile)) {
  if (fs.existsSync(file)) throw Error('Stale update manifest. Use a new package directory.')
  console.log('Local build without a publisher update signature.')
  process.exit(0)
}
const key = crypto.createPrivateKey(fs.readFileSync(keyFile))
const pub = crypto.createPublicKey(key).export({format:'jwk'})
const expected = fs.readFileSync(path.join(root, 'Sources/Floppy/Resources/UpdateKey.txt'), 'utf8').trim()
if (pub.crv !== 'Ed25519' || Buffer.from(pub.x, 'base64url').toString('base64') !== expected)
  throw Error('Signing key does not match Floppy’s update key.')
const mac = platform === 'mac'
const asset = mac ? 'Floppy-Mac.zip' : 'Floppy-Setup-x64.exe'
const archive = path.join(directory, mac ? asset : 'Floppy-Windows-x64.zip')
const read = name => execFileSync('unzip', ['-p', archive, name], {maxBuffer: 65536})
const prefix = mac ? 'Floppy.app/Contents/' : 'Floppy/resources/app/'
if (read(prefix + (mac ? 'Resources/' : 'app/assets/') + 'UpdateKey.txt').toString().trim() !== expected)
  throw Error('Packaged update key mismatch.')
let tag, build
if (mac) {
  const info = read(prefix + 'Info.plist')
  const field = name => execFileSync('plutil', ['-extract', name, 'raw', '-'], {input: info}).toString().trim()
  tag = field('FloppyReleaseTag')
  build = Number(field('CFBundleVersion'))
  if (tag.split('-')[0] !== 'v' + field('CFBundleShortVersionString') ||
      !/^v\d+\.\d+\.\d+-mac(?:-rc\.[1-9]\d*)?$/.test(tag) || !Number.isSafeInteger(build) || build < 1)
    throw Error('Invalid Mac release metadata.')
} else {
  const pkg = JSON.parse(read(prefix+'package.json'))
  tag = 'v' + pkg.version.replace(/(-rc\.\d+)?$/, '-windows$1')
  build = pkg.windowsVersion
  if (!/^v\d+\.\d+\.\d+-windows(?:-rc\.[1-9]\d*)?$/.test(tag) ||
      !/^\d+\.\d+\.\d+\.\d+$/.test(build) || !build.startsWith(pkg.version.split('-')[0]+'.'))
    throw Error('Invalid Windows release metadata.')
}
const target = path.join(directory, asset)
const hash = crypto.createHash('sha256')
for await (const chunk of fs.createReadStream(target)) hash.update(chunk)
const payload = Buffer.from(JSON.stringify({
  platform, tag, build, asset, bytes: fs.statSync(target).size, sha256: hash.digest('hex')
}))
const signature = crypto.sign(null, payload, key)
fs.writeFileSync(file, JSON.stringify({payload: payload.toString('base64'), signature: signature.toString('base64')}) + '\n')
console.log('Signed', tag, asset, '→', file)
