// All calls are local. Never turn a missing driver or unsupported filesystem into a positive capability.
const p = require('node:path')
const windows = process.platform === 'win32'
const ffi = windows && require('./assets/koffi')
const kernel = windows && ffi.load('kernel32.dll')
const attributes = windows && kernel.func('uint32_t GetFileAttributesW(str16)')
const open =
  windows && kernel.func('intptr_t CreateFileW(str16,uint32_t,uint32_t,void *,uint32_t,uint32_t,void *)')
const query = windows && kernel.func('int GetFileInformationByHandleEx(intptr_t,int,void *,uint32_t)')
const close = windows && kernel.func('int CloseHandle(intptr_t)')
const volumeName = windows && kernel.func('int GetVolumeNameForVolumeMountPointW(str16, void *, uint32_t)')
const driveType = windows && kernel.func('uint32_t GetDriveTypeW(str16)')
function local(path) {
  if (!windows) return true
  const root = p.parse(path).root
  return /^[a-z]:\\$/i.test(root) && [2, 3].includes(driveType(root))
}
function volume(path) {
  if (!windows) return String(require('fs').statSync(path).dev)
  const data = Buffer.alloc(256)
  if (local(path) && volumeName(p.parse(path).root, data, 128)) return data.toString('utf16le').split('\0')[0]
  return null
}
function blocked(path, placement = false) {
  if (!windows) return false
  const mask = attributes(p.toNamespacedPath(path))
  // Reparse, offline, encrypted, recall-on-open/data-access and system. Keep sparse inputs out of plans.
  return !!(mask & (0x400 | 0x1000 | 0x4000 | 0x40000 | 0x400000 | 4 | (placement ? 0x200 : 0)))
}
function allocation(path, s) {
  if (windows) {
    // FILE_STANDARD_INFO reports allocation separately from end of file.
    const handle = open(p.toNamespacedPath(path), 0x80, 7, null, 3, 0x200000, null)
    if (Number(handle) === -1) return null
    try {
      const data = Buffer.alloc(24)
      if (query(handle, 1, data, 24)) {
        const bytes = Number(data.readBigInt64LE())
        if (Number.isSafeInteger(bytes) && bytes >= 0) return bytes
      }
    } finally {
      close(handle)
    }
  } else if (s.blocks != null) return Number(s.blocks) * 512
  return null
}
module.exports = { blocked, allocation, local, volume }
