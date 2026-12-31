import fs from 'node:fs'
import { NtExecutable, NtExecutableResource, Resource, Data } from 'resedit'
const setup = process.argv[2] === 'setup'
const input = setup ? 'build/Floppy-Setup.exe' : 'build/Floppy/electron.exe'
const target = setup ? input : 'build/Floppy/Floppy.exe'
const exe = NtExecutable.from(fs.readFileSync(input), { ignoreCert: true })
const res = NtExecutableResource.from(exe)
const file = Data.IconFile.from(fs.readFileSync('app/assets/Floppy.ico'))
const groups = Resource.IconGroupEntry.fromEntries(res.entries)
for (const group of groups.length ? groups : [{ id: 1, lang: 1033 }])
  Resource.IconGroupEntry.replaceIconsForResource(
    res.entries,
    group.id,
    group.lang,
    file.icons.map((i) => i.data)
  )
const info = Resource.VersionInfo.fromEntries(res.entries)[0] || Resource.VersionInfo.createEmpty()
const version = JSON.parse(fs.readFileSync('package.json')).windowsVersion.split('.').map(Number)
info.setFileVersion(...version, 1033)
info.setProductVersion(...version, 1033)
info.setStringValues(
  { lang: 1033, codepage: 1200 },
  {
    FileDescription: setup ? 'Floppy Setup' : 'Floppy',
    CompanyName: 'Floppy',
    ProductName: 'Floppy',
    InternalName: 'Floppy',
    OriginalFilename: setup ? 'Floppy-Setup-x64.exe' : 'Floppy.exe',
    LegalCopyright: 'Floppy · See included licenses',
  }
)
info.outputToResourceEntries(res.entries)
res.outputResource(exe)
fs.writeFileSync(target, Buffer.from(exe.generate()))
if (!setup) fs.unlinkSync(input)
