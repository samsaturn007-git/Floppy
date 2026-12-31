// Compare streamed content only on explicit request, scoped to two versioned files.
// This grants no permission for a remote mutation.
const { check } = require('./files')
const crypto = require('node:crypto')
async function compare({ run, remote, notify }, { id, paths, size }) {
  check(
    Array.isArray(paths) &&
      paths.length === 2 &&
      paths[0] !== paths[1] &&
      Number.isSafeInteger(size) &&
      size > 0
  )
  const sources = paths.map((path) => remote(id, path))
  const version = async (source) => {
    const record = JSON.parse(await run(['lsjson', source, '--stat', '--hash', '--retries', '1']))
    check(
      !record.IsDir &&
        record.Size === size &&
        (record.ID || record.ModTime || Object.keys(record.Hashes || {}).length),
      'Remote object changed or has no usable revision.'
    )
    return JSON.stringify([record.ID, record.ModTime, record.Size, record.Hashes])
  }
  const revisions = []
  for (const source of sources) revisions.push(await version(source))
  let done = 0
  const hashes = []
  for (const source of sources) {
    const hash = crypto.createHash('sha256')
    let read = 0
    await run(['cat', source, '--retries', '1'], [], '', (bytes) => {
      hash.update(bytes)
      read += bytes.length
      done += bytes.length
      if (done % 4194304 < bytes.length)
        notify({ progress: { label: 'Comparing remote files', done, total: size * 2 } })
    })
    check(read === size, 'Incomplete comparison. Keep both files.')
    hashes.push(hash.digest('hex'))
  }
  for (const [i, source] of sources.entries())
    check(revisions[i] === (await version(source)), 'Remote version changed. Keep both files.')
  return { match: hashes[0] === hashes[1], paths, hashes, size }
}
module.exports = { compare }
