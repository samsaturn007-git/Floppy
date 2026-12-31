// A transfer may commit independently, including after a process restart.
// Only entries which never crossed the dispatch boundary may be re-planned.
const { check } = require('./files')
function start(db, review) {
  const { token, source, folder, folderId, dest, account, move, files, previous } = review
  return db.atomic(() => {
    if (previous) {
      const old = db.get('placements', previous)
      check(
        old &&
          files.length > 0 &&
          old.volume === source.id &&
          old.folder === folder &&
          old.folderId === folderId &&
          old.account === account?.id &&
          old.grant === account?.grant &&
          old.name === account?.name &&
          !move,
        'This batch was already reviewed.'
      )
      for (const item of files) {
        const prior = old.files.find(
          (x) =>
            !x.started &&
            !x.next &&
            x.path === item.path &&
            x.identity === item.identity &&
            x.parent === item.parent
        )
        check(prior, 'This batch was already reviewed.')
        prior.next = token
      }
      db.put('placements', old)
    }
    return db.put('placements', {
      schema: 1,
      id: token,
      time: Date.now(),
      volume: source.id,
      folder,
      folderId,
      dest: dest?.id,
      account: account?.id,
      grant: account?.grant,
      name: account?.name,
      move: !!move,
      files: files.map(({ key, path, size, identity, output, to, parent }) => ({
        parent,
        key,
        path,
        size,
        identity,
        output,
        to,
      })),
    })
  })
}
function mark(db, batch, index, phase) {
  batch.files[index][phase] = Date.now()
  db.put('placements', batch)
}
function status(db, activity, uploads) {
  const keyed = (list) =>
    new Map(list.filter((j) => j.batch && j.entry).map((j) => [j.batch + '/' + j.entry, j]))
  const copies = keyed(activity.filter((j) => ['Copy', 'Verified upload'].includes(j.type)))
  const moves = keyed(activity.filter((j) => j.type === 'Recycle'))
  const queue = keyed(uploads)
  return db.list('placements').map((b) => ({
    ...b,
    files: b.files.map((x) => {
      const k = b.id + '/' + x.key,
        receipt = copies.get(k),
        bin = moves.get(k)
      const state = x.next
        ? 'Replanned'
        : !x.started
          ? 'Not started'
          : bin
            ? bin.undone
              ? 'Restored'
              : bin.recoverable
                ? 'Moved · bin verified'
                : 'Check Recycle Bin'
            : receipt?.pending
              ? 'Resume local copy'
              : queue.has(k)
                ? 'Check transfer queue'
                : receipt || x.copied
                  ? b.move
                    ? 'Copy verified · check original'
                    : 'Copy verified'
                  : 'Interrupted · inspect both locations'
      return { ...x, state }
    }),
  }))
}
function remaining(db, id) {
  const b = db.get('placements', id)
  check(b, 'Batch no longer available.')
  const files = b.files.filter((x) => !x.started && !x.next)
  check(files.length, 'No unstarted items remain.')
  if (b.account) {
    const account = db.get('accounts', b.account)
    check(
      account && account.grant === b.grant && account.name === b.name,
      'Account changed. Start a fresh plan.'
    )
  }
  return {
    items: files,
    outputs: files.map((x) => x.output),
    id: b.account,
    volume: b.volume,
    folder: b.folder,
    previous: id,
  }
}
module.exports = { start, mark, status, remaining }
