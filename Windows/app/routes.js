// Trial a new WinFsp letter with one writer. Keep the previous setting until
// every expected namespace opens and the clean trial has ejected.
const fs = require('node:fs'),
  p = require('node:path')
const { check, safe, free, uid } = require('./files')
const retirement = require('./retirement')
function routes({
  db,
  drive,
  shell,
  root,
  run,
  settings,
  occupied = (path) => fs.existsSync(path),
  probe = (path) => fs.promises.stat(path),
}) {
  let review
  const letter = () => settings().letter || 'F'
  const accounts = () =>
    db
      .list('accounts')
      .filter((a) => !a.direct && !a.recoveryOnly)
      .map(({ id, name, grant, identity }) => ({ id, name, grant, identity }))
      .sort((a, b) => a.id.localeCompare(b.id))
  function ready(to, expected = null) {
    check(
      /^[D-Z]$/.test(to) &&
        to !== letter() &&
        !drive.active() &&
        !drive.nativeRoot?.enabled() &&
        (expected
          ? drive.mounted() &&
            drive.mountedLetter() === expected.letter &&
            drive.mountId() === expected.instance
          : !drive.mounted()) &&
        (expected?.letter === to + ':' || !occupied(to + ':\\')),
      'Check the mounted drive and choose an unused drive letter.'
    )
    const s = drive.status()
    check(
      !s.pending &&
        !s.unavailable &&
        !s.retrying &&
        !s.uploading &&
        !db.list('uploads').length &&
        !db.list('transfers').length &&
        !db.list('activity').some((x) => x.pending) &&
        !db.list('intents').length,
      'Finish outstanding saves, transfers and interrupted moves first.'
    )
  }
  function snapshot() {
    return db
      .list('activity')
      .filter((x) => x.type === 'Recycle' && !x.undone && x.shortcut && !x.nativeFile)
      .map(
        ({ id, shortcut, shortcutIdentity, cloudTarget, volume, account, grant, remote, hash, version }) => ({
          id,
          shortcut,
          shortcutIdentity,
          cloudTarget,
          volume,
          account,
          grant,
          remote,
          hash,
          version,
        })
      )
      .sort((a, b) => a.id.localeCompare(b.id))
  }
  function plan({ to }) {
    const active = drive.mounted() ? { letter: drive.mountedLetter(), instance: drive.mountId() } : null
    check(!active || active.letter === letter() + ':', 'Check the current mounted letter.')
    ready(to, active)
    review = {
      active,
      id: uid(),
      from: letter(),
      to,
      time: Date.now(),
      accounts: accounts(),
      links: snapshot(),
    }
    return review
  }
  async function apply({ id }, cancelled) {
    const j = review
    review = undefined
    check(j && j.id === id && Date.now() - j.time < 120000, 'Review the drive change again.')
    const validate = (expected = null) => {
      ready(j.to, expected)
      check(
        !cancelled() &&
          letter() === j.from &&
          JSON.stringify(j.accounts) === JSON.stringify(accounts()) &&
          JSON.stringify(j.links) === JSON.stringify(snapshot()),
        'Drive, links or accounts changed. Previous setting retained.'
      )
    }
    validate(j.active)
    const save = (phase) => db.put('routes', { ...j, phase })
    save('Checking')
    let trial = null,
      paused = false
    try {
      if (j.active) {
        check(j.accounts.length, 'No mountable accounts.')
        await drive.eject()
        paused = true
        validate()
      }
      if (j.accounts.length) {
        await drive.connect(j.to)
        const instance = drive.mountId()
        trial = { letter: j.to + ':', instance }
        for (const a of j.accounts) {
          check(!cancelled() && drive.mountedLetter() === j.to + ':' && drive.mountId() === instance)
          const path = p.win32.join(j.to + ':\\', safe(a.name))
          check((await probe(path)).isDirectory(), 'An account folder could not be opened.')
        }
        check(drive.mountedLetter() === j.to + ':' && drive.mountId() === instance)
        if (!j.active) await drive.eject()
      }
      validate(j.active ? trial : null)
      db.atomic(() => {
        db.put('settings', { ...settings(), id: 'user', letter: j.to })
        save('Applied')
      })
    } catch (error) {
      if (drive.mountedLetter() === j.to + ':' && (!trial || trial.instance === drive.mountId()))
        await drive.eject().catch(() => {})
      if (drive.mounted() && drive.mountedLetter() !== j.from + ':') {
        save('Needs safe eject')
        throw Error(
          'The trial drive may have pending saves. Keep Floppy open and eject when ready. The previous letter remains configured.'
        )
      }
      if (
        paused &&
        !drive.mounted() &&
        letter() === j.from &&
        !cancelled() &&
        JSON.stringify(j.accounts) === JSON.stringify(accounts())
      ) {
        try {
          await drive.connect(j.from)
        } catch {
          save('Previous letter retained')
          throw Error('Previous drive letter retained. Check Activity before reconnecting.')
        }
      }
      save('Previous letter retained')
      throw error
    }
  }
  function latest() {
    const list = db.list('routes')
    return { last: list[0], rollback: list.find((x) => x.phase === 'Applied' && x.to === letter())?.from }
  }
  async function reopen({ id }, cancelled) {
    const j = db.get('activity', id)
    const a = j?.account && db.get('accounts', j.account)
    if (j?.nativeFile && drive.nativeRoot?.enabled(j.account)) {
      const receipt = db.get('activity', j.upload)
      const validNative = () => {
        const current = db.get('activity', id)
        check(
          !cancelled() &&
            j.type === 'Recycle' &&
            !current?.undone &&
            current?.hash === j.hash &&
            current?.nativeFile === j.nativeFile &&
            receipt?.type === 'Verified upload' &&
            receipt.account === a?.id &&
            receipt.grant === j.grant &&
            receipt.remote === j.remote &&
            receipt.hash === j.hash &&
            receipt.size === j.size &&
            receipt.version === j.version,
          'Review this Cloud Files receipt again.'
        )
      }
      validNative()
      await drive.recheck({ id: j.upload })
      validNative()
      await drive.nativeRoot.verifyShortcut(j)
      validNative()
      db.put('activity', { ...db.get('activity', id), reopened: Date.now() })
      return j.cloudTarget
    }
    const mounted = drive.mountedLetter(),
      instance = drive.mountId()
    const valid = () =>
      check(
        !cancelled() &&
          mounted === letter() + ':' &&
          mounted === drive.mountedLetter() &&
          drive.mountId() === instance &&
          !drive.status().unavailable &&
          a &&
          !a.recoveryOnly &&
          !a.direct &&
          !a.path &&
          j.grant &&
          j.grant === a.grant &&
          db.get('accounts', a.id)?.grant === a.grant &&
          ['Recycle', 'Verified upload'].includes(j.type) &&
          j.hash &&
          j.remote,
        'Mount the original account first.'
      )
    valid()
    const target = p.win32.join(mounted + '\\', safe(a.name), ...j.remote.split('/').map(safe))
    const result = await run('trashCheck', { path: target, expected: j.hash })
    check(result.hash === j.hash && result.size === j.size, 'The mounted file differs from the receipt.')
    valid()
    const latest = db.get('activity', id)
    check(latest?.hash === j.hash)
    db.put('activity', { ...latest, reopened: Date.now() })
    return target
  }
  // Create a separate, numbered shortcut. Never edit or remove the old one.
  async function companion({ id }, cancelled) {
    const j = db.get('activity', id)
    const a = j?.account && db.get('accounts', j.account)
    const mounted = drive.mountedLetter(),
      instance = drive.mountId()
    const valid = () => {
      check(
        !cancelled() &&
          mounted === letter() + ':' &&
          mounted === drive.mountedLetter() &&
          drive.mountId() === instance &&
          !drive.status().unavailable,
        'Mount the configured drive first.'
      )
      const current = db.get('activity', id)
      check(
        a &&
          j.grant &&
          a.grant === j.grant &&
          db.get('accounts', a.id)?.grant === a.grant &&
          !a.recoveryOnly &&
          j.type === 'Recycle' &&
          !j.nativeFile &&
          !current?.undone &&
          current?.hash === j.hash &&
          j.hash &&
          j.volume &&
          require('./native').volume(p.dirname(j.source)) === j.volume &&
          retirement.ownedLink(shell, j),
        'Original disk, shortcut or account changed.'
      )
      require('./scope').protect(j.shortcut, db, root)
    }
    valid()
    const target = p.win32.join(mounted + '\\', safe(a.name), ...j.remote.split('/').map(safe))
    check(
      target !== j.cloudTarget &&
        !(j.companions || []).some((x) => x.cloudTarget === target && retirement.ownedLink(shell, x)),
      'A shortcut already exists for this letter.'
    )
    const receipt = await run('trashCheck', { path: target, expected: j.hash })
    check(receipt.hash === j.hash && receipt.size === j.size)
    valid()
    const shortcut = free(j.shortcut.slice(0, -4) + ' (' + letter() + ').lnk')
    const link = { shortcut, cloudTarget: target }
    link.shortcutIdentity = retirement.link(shell, { ...link, source: j.source })
    db.put('activity', { ...db.get('activity', id), companions: [...(j.companions || []), link] })
    return shortcut
  }
  return { plan, apply, latest, companion, reopen }
}
module.exports = routes
