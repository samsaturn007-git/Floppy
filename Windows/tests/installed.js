// Exercise the shipped application through its normal renderer and preload API.
// Never point the QA process at an existing Floppy database.
const { _electron: electron } = require('playwright-core')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const assert = require('node:assert/strict')
const { randomBytes, randomUUID } = require('node:crypto')
const { setTimeout: delay } = require('node:timers/promises')
const packaged = process.argv[2]
const windows = process.platform === 'win32'
if (packaged) assert.ok(windows && fs.existsSync(path.join(packaged, 'Floppy.exe')))
const root = fs.mkdtempSync(path.join(fs.realpathSync(os.tmpdir()), 'Floppy QA '))
const local = path.join(root, 'Local')
const data = path.join(local, 'Floppy')
const inbox = path.join(root, 'Inbox')
const backup = path.join(root, 'Verified copies')
const sync = path.join(root, 'Remote')
const out = path.resolve('build', 'QA')
for (const dir of [inbox, backup, sync, out, path.join(data, 'Disk')]) fs.mkdirSync(dir, { recursive: true })
const fixture = path.join(inbox, 'Résumé — ' + randomUUID() + '.txt')
const bytes = Buffer.from('New invoice for December\nTest data only\n')
fs.writeFileSync(fixture, bytes)
fs.writeFileSync(path.join(inbox, 'another.txt'), bytes)
const db = require('../app/state')(data)
db.put('settings', {
  id: 'user',
  scan: true,
  last: inbox,
  tray: false,
  theme: 'light',
  measure: false,
  letter: 'X',
})
db.close()
let app,
  page,
  failed = 0
const call = (action, args = {}) =>
  page.evaluate(({ action, args }) => window.floppy.call(action, args), { action, args })
const state = () => call('state')
const cloud = (method, args = {}) => call('cloud', { method, ...args })
async function exercise(label, run) {
  try {
    await run()
    console.log('PASS', label)
  } catch (e) {
    failed++
    console.error('FAIL', label, e.message)
    await page
      ?.screenshot({ path: path.join(out, 'failure-' + failed + '.png'), timeout: 3000 })
      .catch(() => {})
  }
}
async function launch() {
  const env = { ...process.env, LOCALAPPDATA: local, APPDATA: path.join(root, 'Roaming'), FLOPPY_TEST: data }
  delete env.ELECTRON_RUN_AS_NODE
  app = await electron.launch({
    ...(packaged
      ? {
          executablePath: path.resolve(packaged, 'Floppy.exe'),
          args: ['--user-data-dir=' + path.join(root, 'Profile')],
        }
      : { args: ['.'] }),
    env,
    timeout: 30000,
  })
  app.process().stderr.on('data', (buffer) => {
    if (/uncaught|unhandled|fatal/i.test(buffer.toString())) console.error(buffer.toString().slice(0, 800))
  })
  page = await app.firstWindow({ timeout: 25000 })
  page.setDefaultTimeout(12000)
  page.on('pageerror', (err) => {
    failed++
    console.error('Renderer error:', err.message)
  })
  await page.locator('aside nav').waitFor()
  const initial = await state()
  assert.equal(initial.settings.last, inbox, 'Expected an isolated user profile')
  console.log(
    'Platform',
    os.type(),
    os.release(),
    os.arch(),
    'packaged',
    await app.evaluate(({ app }) => app.isPackaged)
  )
  if (packaged) assert.ok(await app.evaluate(({ app }) => app.isPackaged))
}
async function close() {
  if (!app) return
  await call('settings', { tray: false, edge: false }).catch(() => {})
  // Allow the launch scan to finish before quitting so the interruption
  // confirmation does not block this unattended relaunch check.
  await page?.waitForFunction(() => !scanning, null, { timeout: 12000 }).catch(() => {})
  await app.close({ timeout: 12000 }).catch(() => app.process().kill())
  app = null
}
async function run() {
  await launch()
  const names = [
    'Overview',
    'Space Map',
    'Free Up Space',
    'Organize',
    'Sharing',
    'Cloud Drive',
    'Activity',
    'Recently Deleted',
    'Applications',
    'Automations',
    'Agents',
    'Settings',
  ]
  const go = async (name) => {
    await page.locator('aside button').filter({ hasText: name }).first().click()
    await page.waitForFunction(
      (name) => document.querySelector('aside .selected')?.textContent.trim() === name,
      name
    )
    await page.locator('main > *').first().waitFor()
  }
  await exercise('All workspaces, scan and keyboard search', async () => {
    for (const name of names) {
      await go(name)
      if (name === 'Free Up Space') {
        await page.locator('tbody tr').first().waitFor()
        await page.keyboard.press('Control+f')
        await page.keyboard.type('another')
        await page.waitForFunction(() => document.querySelectorAll('tbody tr').length === 1)
        await page.locator('#search').fill('')
      }
      await page.screenshot({ path: path.join(out, name + '.png') })
    }
    await go('Overview')
  })
  await exercise('Volume statistics and storage categories', async () => {
    const s = await call('system')
    assert.ok(s.total > 0 && s.free > 0)
    const measure = page.getByRole('button', { name: 'Measure now' })
    assert.notEqual(await measure.evaluate((b) => getComputedStyle(b).backgroundColor), 'rgba(0, 0, 0, 0)')
    const disk = await call('disk', { path: inbox })
    assert.equal(
      disk.total,
      Object.values(disk.groups).reduce((a, b) => a + b, 0)
    )
    assert.ok(disk.total >= bytes.length * 2)
  })
  await exercise('Compact window, dark mode, duplicate review and suggested names', async () => {
    await go('Settings')
    await page.locator('select').first().selectOption({ label: 'Dark Mode' })
    await page.waitForFunction(() => document.documentElement.dataset.theme === 'dark')
    await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].setSize(820, 610))
    await go('Overview')
    assert.equal(
      await page.locator('body').evaluate((b) => getComputedStyle(b).backgroundColor),
      'rgb(0, 0, 0)'
    )
    await page.screenshot({ path: path.join(out, 'Compact dark.png') })
    await go('Free Up Space')
    await page.getByRole('button', { name: 'Find Duplicates' }).click()
    const panel = page.locator('dialog')
    await panel.getByRole('button', { name: 'Find Duplicates' }).click()
    await panel.getByRole('button', { name: 'Review Pair' }).first().click()
    await panel.getByText('Matching SHA-256').waitFor()
    await page.keyboard.press('Escape')
    await go('Organize')
    await page.locator('tbody tr').first().click()
    await page.getByRole('button', { name: 'Preview Changes' }).click()
    await panel.getByRole('button', { name: 'Suggest Names' }).click()
    await page.waitForFunction(() => document.querySelector('#n0')?.value === 'New invoice for December.txt')
    assert.equal(await panel.locator('#f0').inputValue(), 'Invoices')
    await panel.locator('#include0').uncheck()
    assert.ok(await panel.locator('.buttons .primary').isDisabled())
    await panel.locator('#include0').check()
    assert.ok(await panel.locator('.buttons .primary').isEnabled())
    await page.keyboard.press('Escape')
    await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].setSize(1120, 810))
    await call('settings', { theme: 'light' })
    await go('Overview')
  })
  await exercise('Local OCR and PDF headings, folder suggestions and numbered conflicts', async () => {
    const paths = ['sample.pdf', 'sample.png'].map((n) => path.join(root, n))
    for (const file of paths) fs.copyFileSync(path.resolve('tests', path.basename(file)), file)
    const files = await call('files', { paths })
    const result = await call('suggest', { files })
    for (const [i, ext] of ['pdf', 'png'].entries()) {
      assert.deepEqual(result[i], { name: 'Invoice September 2026.' + ext, folder: 'Invoices' })
    }
    const target = path.join(root, 'Invoices', result[0].name)
    fs.mkdirSync(path.dirname(target))
    fs.writeFileSync(target, 'Keep me')
    const [job] = await call('organize', { changes: [{ ...files[0], ...result[0] }] })
    assert.equal(path.basename(job.target), 'Invoice September 2026 (2).pdf')
    assert.equal(fs.readFileSync(target, 'utf8'), 'Keep me')
    await call('undo', job)
    assert.ok(fs.existsSync(paths[0]))
  })
  await exercise('Drop a local file for review and cancel without copying', async () => {
    const cdp = await page.context().newCDPSession(page)
    try {
      for (const type of ['dragEnter', 'dragOver', 'drop'])
        await cdp.send('Input.dispatchDragEvent', {
          type,
          x: 300,
          y: 160,
          data: { items: [], files: [fixture], dragOperationsMask: 1 },
        })
      await page.locator('dialog').getByText('Review Copy', { exact: true }).first().waitFor()
      assert.ok((await page.locator('dialog').innerText()).includes(path.basename(fixture)))
    } finally {
      await cdp.detach()
      await page.keyboard.press('Escape')
    }
  })
  await exercise('Movie playback, trim, save and decode output', async () => {
    // Only the native file chooser and Explorer reveal are substituted.
    const file = path.resolve('tests/video.webm')
    const dest = path.join(root, 'Clips')
    fs.mkdirSync(dest)
    await app.evaluate(
      ({ dialog, shell }, { file, dest }) => {
        globalThis.restoreChooser = () => {}
        const open = dialog.showOpenDialog,
          show = shell.showItemInFolder
        globalThis.restoreChooser = () => {
          dialog.showOpenDialog = open
          shell.showItemInFolder = show
        }
        dialog.showOpenDialog = async (_, opts) => ({
          filePaths: [opts.properties.includes('openFile') ? file : dest],
        })
        shell.showItemInFolder = () => {}
      },
      { file, dest }
    )
    try {
      await page.evaluate(() => editMovie(''))
      await page.waitForFunction(() => Number(document.getElementById('endTime')?.value) > 2)
      await page.fill('#startTime', '0.3')
      await page.fill('#endTime', '1.7')
      await page.getByRole('button', { name: 'Save Clip…' }).click()
      await page.locator('dialog').waitFor({ state: 'hidden' })
      const clip = path.join(dest, 'Floppy Clip.webm')
      assert.ok(fs.statSync(clip).size > 1000)
      const src = require('node:url').pathToFileURL(clip).href
      const width = await page.evaluate(
        (src) =>
          new Promise((resolve, reject) => {
            const video = document.createElement('video')
            video.onloadeddata = () => resolve(video.videoWidth)
            video.onerror = () => reject(Error('Undecodable clip'))
            video.src = src
          }),
        src
      )
      assert.equal(width, 320)
    } finally {
      await page.keyboard.press('Escape')
      await app.evaluate(() => globalThis.restoreChooser())
    }
  })
  let receipt, resumeFixture
  await exercise('Verified copy, collision-safe restore, duplicate grouping', async () => {
    const { items } = await call('scan', { path: inbox })
    assert.equal((await call('duplicates', { files: items }))[0].length, 2)
    ;[receipt] = await call('copy', { paths: [fixture], folder: backup })
    await call('verify', { id: receipt.id })
    const restored = await call('restore', { id: receipt.id, folder: inbox })
    assert.notEqual(restored.target, fixture)
    assert.deepEqual(fs.readFileSync(restored.target), bytes)
  })
  await exercise('Organize and undo', async () => {
    const [j] = await call('organize', {
      changes: [{ path: fixture, name: 'Invoice.txt', folder: 'Receipts' }],
    })
    assert.ok(!fs.existsSync(fixture))
    await go('Activity')
    await page.keyboard.press('Control+Alt+z')
    await page.locator('dialog').getByRole('button', { name: 'Undo', exact: true }).click()
    await page.waitForFunction((id) => state.activity.find((x) => x.id === id)?.undone, j.id)
    assert.deepEqual(fs.readFileSync(fixture), bytes)
  })
  await exercise('Write, lock and recover private vault', async () => {
    const vault = path.join(root, 'Vault'),
      kit = path.join(root, 'Recovery.floppykit')
    await call('connect', { path: vault, type: 'New Vault', kit })
    await call('copy', { paths: [fixture], folder: vault })
    const [item] = await call('vault', { path: vault })
    await call('lock', { path: vault })
    await assert.rejects(call('vault', { path: vault }))
    await call('unlock', { path: vault, kit })
    const preview = await call('vaultPreview', { path: vault, id: item.id })
    assert.equal(preview.text, bytes.toString())
    await call('vaultAction', { path: vault, ids: [item.id], action: 'verify' })
    await call('vaultAction', { path: vault, ids: [item.id], action: 'delete' })
    await go('Recently Deleted')
    const restore = page.getByRole('button', { name: 'Put Back', exact: true })
    await restore.click()
    await restore.waitFor({ state: 'detached' })
    assert.equal((await state()).vaultDeleted.length, 0)
    assert.equal((await call('vaultPreview', { path: vault, id: item.id })).text, bytes.toString())
  })
  await exercise('Encrypted share and incorrect key rejection', async () => {
    const share = await call('send', { path: fixture, folder: backup })
    await assert.rejects(
      call('receive', { path: share.target, code: randomBytes(32).toString('base64'), folder: backup })
    )
    const saved = await call('receive', { path: share.target, code: share.code, folder: backup })
    assert.deepEqual(fs.readFileSync(saved), bytes)
  })
  await exercise('Offline snapshot verification', async () => {
    const [j] = await call('offline', { paths: [fixture] })
    assert.deepEqual(fs.readFileSync(j.target), bytes)
    if (windows) {
      await call('removeOffline', j)
      assert.ok(!fs.existsSync(j.target))
      const removed = (await state()).activity.find((x) => x.offline === j.id)
      await call('putBack', removed)
      assert.deepEqual(fs.readFileSync(j.target), bytes)
    }
  })
  if (windows) {
    await exercise('Windows installed app inventory', async () => {
      const list = await call('apps')
      assert.ok(Array.isArray(list) && list.length > 0)
      console.log('Registered apps', list.length)
    })
    if (process.env.RUNNER_ENVIRONMENT === 'github-hosted') {
      await exercise('Explorer Send to shortcut, second launch and explicit selection', async () => {
        const [link, profile] = await app.evaluate(({ app }) => [
          app.getPath('appData'),
          app.getPath('userData'),
        ])
        const shortcut = path.join(link, 'Microsoft', 'Windows', 'SendTo', 'Organize with Floppy.lnk')
        assert.ok(!fs.existsSync(shortcut))
        try {
          await call('settings', { sendTo: true })
          const { target, args } = await app.evaluate(
            ({ shell }, link) => shell.readShortcutLink(link),
            shortcut
          )
          assert.equal(args, '--floppy-organize')
          const proc = require('node:child_process').spawn(
            target,
            ['--user-data-dir=' + profile, args, fixture],
            {
              env: { ...process.env, LOCALAPPDATA: local, APPDATA: path.join(root, 'Roaming') },
              stdio: 'ignore',
            }
          )
          const panel = page.locator('dialog')
          await panel.locator('#n0').waitFor()
          assert.equal(await panel.locator('#n0').inputValue(), path.basename(fixture))
          assert.equal(await panel.locator('#n1').count(), 0)
          await page.keyboard.press('Escape')
          assert.deepEqual(fs.readFileSync(fixture), bytes)
          assert.ok(proc.pid)
        } finally {
          await page.keyboard.press('Escape')
          await call('settings', { sendTo: false })
        }
        assert.ok(!fs.existsSync(shortcut))
      })
      await exercise('Classic Explorer command round trip', async () => {
        const key = 'HKCU\\Software\\Classes\\*\\shell\\Floppy.QuickActions\\command'
        const query = () =>
          require('node:child_process').execFileSync(
            path.join(process.env.SystemRoot, 'System32', 'reg.exe'),
            ['query', key, '/ve'],
            { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }
          )
        assert.throws(query)
        try {
          await call('settings', { explorerCommand: true })
          assert.ok(query().includes('--floppy-actions "%1"'))
        } finally {
          await call('settings', { explorerCommand: false })
        }
        assert.throws(query)
      })
      await exercise('Launch at login registration and removal', async () => {
        const registered = () =>
          app.evaluate(({ app }) => app.getLoginItemSettings({ path: process.execPath }).openAtLogin)
        assert.equal(await registered(), false)
        try {
          await call('settings', { login: true })
          assert.equal(await registered(), true)
        } finally {
          await call('settings', { login: false })
        }
        assert.equal(await registered(), false)
      })
    }
    await exercise('Edge tray creation and shutdown', async () => {
      const count = () => app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows().length)
      await call('settings', { edge: true })
      assert.equal(await count(), 2)
      await call('settings', { edge: false })
      assert.equal(await count(), 1)
    })
    await exercise('Packaged agent, approving a proposal, undo and revocation', async () => {
      const dir = path.join(root, 'Agent test')
      fs.mkdirSync(dir)
      const file = path.join(dir, 'Sample.txt')
      fs.writeFileSync(file, bytes)
      const cfg = JSON.parse(await call('grant', { path: dir, names: false })).mcpServers.floppy
      const proc = require('node:child_process').spawn(cfg.command, [], {
        windowsHide: true,
        env: { ...process.env, ...cfg.env, LOCALAPPDATA: local },
      })
      const lines = require('node:readline').createInterface({ input: proc.stdout })[Symbol.asyncIterator]()
      let sequence = 0
      async function invoke(name, id) {
        proc.stdin.write(
          JSON.stringify({
            id: ++sequence,
            jsonrpc: '2.0',
            method: 'tools/call',
            params: { name, arguments: { id } },
          }) + '\n'
        )
        const { value } = await lines.next()
        assert.ok(value, 'No JSON-RPC response')
        const message = JSON.parse(value)
        if (message.error) throw Error(message.error.message)
        return JSON.parse(message.result.content[0].text)
      }
      const timeout = setTimeout(() => proc.stdin.end(), 20000)
      try {
        const [candidate] = await invoke('scan')
        assert.deepEqual(Object.keys(candidate).sort(), ['bytes', 'id'])
        const { proposal } = await invoke('propose_organization', candidate.id)
        assert.ok(fs.existsSync(file))
        await call('approve', { id: proposal, folder: 'Reviewed' })
        assert.deepEqual(fs.readFileSync(path.join(dir, 'Reviewed', 'Sample.txt')), bytes)
        await assert.rejects(call('approve', { id: proposal, folder: 'Reviewed' }))
        const undo = await invoke('request_undo', proposal)
        await call('approve', { id: undo.proposal })
        assert.deepEqual(fs.readFileSync(file), bytes)
        await call(
          'revoke',
          (await state()).grants.find((g) => g.path === dir)
        )
        await assert.rejects(invoke('scan'), /denied/)
      } finally {
        clearTimeout(timeout)
        proc.stdin.end()
      }
    })
    await exercise('Local and portable desktop plugin exports', async () => {
      for (const portable of [false, true]) {
        const result = await call('plugin', { path: inbox, names: false, output: backup, portable })
        const dest = path.join(backup, 'Floppy Local Plugin')
        if (portable) {
          assert.ok(result.endsWith('.zip') && fs.statSync(result).size > 1000000)
          const extracted = path.join(root, 'Plugin')
          const exec = require('node:child_process').execFileSync
          exec('tar.exe', ['-xf', result, '-C', fs.mkdirSync(extracted, { recursive: true })])
          const tools = JSON.parse(
            exec(path.join(extracted, 'floppy-agent.exe'), ['--desktop-plugin'], {
              input: JSON.stringify({ id: 1, method: 'tools/list' }) + '\n',
              env: { ...process.env, LOCALAPPDATA: local },
            })
          )
          assert.equal(tools.result.tools.length, 6)
        } else {
          const config = JSON.parse(fs.readFileSync(path.join(dest, 'plugins', 'floppy', '.mcp.json')))
          assert.ok(fs.existsSync(config.mcpServers.floppy.command))
          assert.ok(!config.mcpServers.floppy.env)
        }
      }
      await call('revoke', { id: 'desktop' })
    })
    await exercise('Windows shortcut', async () => {
      await call('shortcut', { id: receipt.id, folder: backup })
      const shortcut = path.join(backup, path.basename(fixture) + '.lnk')
      assert.equal(
        fs.realpathSync.native(
          await app.evaluate(({ shell }, file) => shell.readShortcutLink(file).target, shortcut)
        ),
        fs.realpathSync.native(receipt.target)
      )
    })
    await exercise('Archive and verified extraction', async () => {
      fs.mkdirSync(path.join(inbox, 'Nested', 'Empty'), { recursive: true })
      fs.writeFileSync(path.join(inbox, 'Nested', 'empty.txt'), '')
      await call('archive', { path: inbox, folder: backup })
      const archive = (await state()).activity.find((j) => j.type === 'Archive')
      await call('extract', { id: archive.id, folder: backup })
      assert.ok(fs.statSync(path.join(backup, 'Inbox restored', 'Nested', 'Empty')).isDirectory())
      assert.equal(fs.statSync(path.join(backup, 'Inbox restored', 'Nested', 'empty.txt')).size, 0)
      assert.deepEqual(fs.readFileSync(path.join(backup, 'Inbox restored', path.basename(fixture))), bytes)
    })
    await exercise('Recycle Bin and Put Back', async () => {
      await app.evaluate(({ dialog }, file) => {
        const original = dialog.showMessageBox
        dialog.showMessageBox = async (_parent, opts) => {
          dialog.showMessageBox = original
          return { response: opts.buttons[1] === 'Recycle' && opts.detail.split('\n')[0] === file ? 1 : 0 }
        }
      }, fixture)
      await call('trash', { items: await call('files', { paths: [fixture] }) })
      assert.ok(!fs.existsSync(fixture))
      const j = (await state()).activity.find((j) => j.type === 'Recycle')
      await call('putBack', j)
      assert.deepEqual(fs.readFileSync(fixture), bytes)
    })
    await exercise('Tray close and reopen', async () => {
      await call('settings', { tray: true })
      const hidden = await app.evaluate(({ BrowserWindow }) => {
        const w = BrowserWindow.getAllWindows()[0]
        w.close()
        const hidden = !w.isVisible()
        w.show()
        return hidden
      })
      assert.ok(hidden)
      await call('settings', { tray: false })
    })
    await exercise('DPAPI configuration and local account round trip', async () => {
      await cloud('add', { provider: 'Local folder', name: 'Test Drive', path: sync })
      const [account] = (await state()).accounts
      const source = receipt.target
      const name = await cloud('upload', { id: account.id, path: source })
      const copy = await cloud('download', { id: account.id, path: name, folder: backup })
      assert.deepEqual(fs.readFileSync(copy), bytes)
    })
    await exercise('Stop a real transfer after a verified checkpoint', async () => {
      const [account] = (await state()).accounts
      const name = 'Large transfer.dat'
      const source = path.join(sync, name)
      fs.writeFileSync(source, randomBytes(17 * 1024 * 1024))
      await call('settings', { speed: 2 })
      // Issue Stop from the renderer when the second range begins.
      await page.evaluate(() => {
        let stopped = false
        window.floppy.on((m) => {
          if (!stopped && m.progress?.label === 'Downloading' && m.progress.done > 0) {
            stopped = true
            window.floppy.call('cancel')
          }
        })
      })
      try {
        await assert.rejects(cloud('download', { id: account.id, path: name, folder: backup }))
        const j = (await state()).transfers.find((j) => j.path === name)
        assert.equal(j.offset, 8 * 1024 * 1024)
        assert.ok(!fs.existsSync(j.target))
        assert.equal(fs.statSync(j.tmp).size, j.offset)
        resumeFixture = { source, id: j.id }
      } finally {
        await call('settings', { speed: 0 })
      }
    })
    await exercise('Verified offload, shortcut, undo and retained remote copy', async () => {
      const file = path.join(inbox, 'Offload.txt')
      fs.writeFileSync(file, bytes, { flag: 'wx' })
      const [account] = (await state()).accounts
      await call('cloudMove', { id: account.id, items: await call('files', { paths: [file] }) })
      assert.ok(!fs.existsSync(file))
      const receipt = (await state()).activity.find((j) => j.source === file && j.cloudTarget)
      const remote = path.join(sync, path.basename(receipt.cloudTarget))
      assert.deepEqual(fs.readFileSync(remote), bytes)
      assert.ok(fs.existsSync(receipt.shortcut))
      await call('putBack', receipt)
      assert.deepEqual(fs.readFileSync(file), bytes)
      assert.ok(!fs.existsSync(receipt.shortcut))
      assert.deepEqual(fs.readFileSync(remote), bytes)
    })
  }
  await close()
  await launch()
  await exercise('Activity persisted after relaunch, vault relocked', async () => {
    const current = await state()
    assert.deepEqual(current.unlocked, [])
    assert.ok(current.activity.some((j) => j.id === receipt.id))
    await call('verify', { id: receipt.id })
  })
  if (windows)
    await exercise('Resume the interrupted download after relaunch and compare bytes', async () => {
      assert.ok(resumeFixture)
      const result = await cloud('resume', { id: resumeFixture.id })
      assert.deepEqual(fs.readFileSync(result), fs.readFileSync(resumeFixture.source))
      assert.equal((await state()).transfers.length, 0)
    })
  if (windows && process.env.FLOPPY_MOUNT_TEST === '1') {
    await exercise('WinFsp mount, write, independent readback, eject, remount', async () => {
      const second = path.join(root, 'Second')
      fs.mkdirSync(second)
      fs.writeFileSync(path.join(second, 'other.txt'), bytes)
      await cloud('add', { provider: 'Local folder', name: 'Second', path: second })
      const mounted = path.join('X:\\', 'Test Drive', 'saved.txt')
      const target = path.join(sync, 'saved.txt')
      assert.ok(!fs.existsSync('X:\\'))
      try {
        await cloud('connect')
        assert.deepEqual(fs.readFileSync(path.join('X:\\', 'Second', 'other.txt')), bytes)
        const remoteScan = await call('scan', { path: 'X:\\', drive: true })
        assert.ok(remoteScan.items.some((x) => x.name === 'other.txt'))
        assert.ok(remoteScan.items.some((x) => x.name === 'Large transfer.dat'))
        fs.writeFileSync(mounted, 'first')
        for (let i = 0; i < 60 && !fs.existsSync(target); i++) await delay(500)
        assert.equal(fs.readFileSync(target, 'utf8'), 'first')
        fs.writeFileSync(mounted, 'changed version')
        for (let i = 0; i < 60 && fs.readFileSync(target, 'utf8') !== 'changed version'; i++) await delay(500)
        assert.equal(fs.readFileSync(target, 'utf8'), 'changed version')
        const renamed = path.join(path.dirname(mounted), 'renamed.txt')
        fs.renameSync(mounted, renamed)
        assert.equal(fs.readFileSync(renamed, 'utf8'), 'changed version')
        fs.renameSync(renamed, mounted)
        await cloud('eject')
        assert.ok(!fs.existsSync('X:\\'))
        await cloud('connect')
        assert.equal(fs.readFileSync(mounted, 'utf8'), 'changed version')
      } finally {
        await cloud('eject')
      }
    })
  }
  await close()
  assert.equal(failed, 0, 'Some installed-app checks failed')
}
run()
  .catch((e) => {
    console.error(e)
    process.exitCode = 1
  })
  .finally(async () => {
    await close()
    if (!failed) fs.rmSync(root, { recursive: true, force: true, maxRetries: 5 })
  })
