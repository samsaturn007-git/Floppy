const { _electron: electron } = require('playwright-core'),
  fs = require('fs'),
  os = require('os'),
  p = require('path'),
  assert = require('assert/strict')
const root = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-layout-'))
const photos = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-photos-'))
for (const [i, name] of [
  'Windows',
  'Users',
  'AppData',
  'Program Files',
  'Packages',
  'Developer',
  'Temp',
  'Pictures',
  '$Recycle.Bin',
].entries()) {
  const dir = p.join(root, 'Disk', name)
  fs.mkdirSync(dir, { recursive: true })
  fs.writeFileSync(p.join(dir, 'test.dat'), Buffer.alloc((10 - i) * 4096))
}
const src = p.join(root, 'Inbox'),
  dest = p.join(root, 'Backup')
fs.cpSync('../Samples/Inbox', src, { recursive: true })
fs.mkdirSync(dest)
const db = require('../app/state')(root)
db.put('settings', { id: 'user', last: src, tray: false, measure: true })
db.close()
async function check() {
  const app = await electron.launch({
    args: ['.'],
    env: { ...process.env, FLOPPY_TEST: root },
    timeout: 15000,
  })
  try {
    const page = await app.firstWindow(),
      errors = []
    page.on('pageerror', (e) => {
      errors.push(e.message)
      console.error(e)
    })
    page.on('console', (m) => {
      if (m.type() === 'error') console.log(m.text())
    })
    page.setDefaultTimeout(4000)
    const go = async (label) => {
      await page.locator('aside button').filter({ hasText: label }).first().click()
      await page.waitForTimeout(100)
    }
    const snap = async (name) => page.screenshot({ path: 'build/' + name + '.png' })
    await page.waitForTimeout(700)
    // Render a scaled-down disk with real measured allocations.
    await page.evaluate(() => {
      sys.free = 50000
      sys.total = measurement.total + 80000
      chart.at(-1).size = 30000
      render()
    })
    console.log((await page.locator('body').innerText()).slice(0, 620))
    await snap('overview')
    await go('Space Map')
    await snap('map')
    for (const label of [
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
    ]) {
      await go(label)
      console.log(label, (await page.locator('main').innerText()).slice(0, 39))
      if (['Cloud Drive', 'Free Up Space', 'Settings'].includes(label)) await snap(label)
    }
    await go('Free Up Space')
    await page.evaluate(() => {
      const x = {
        name: 'Coast.mov',
        path: 'D:\\Exports\\Coast.mov',
        size: 2e9,
        allocated: 2e9,
        access: 1,
        modified: 1,
        kind: 'Video',
      }
      scanData.items.push(x)
      scanData.volume = { name: 'D:', free: 9e9, total: 256e9 }
      render()
    })
    await page.locator('.cloud-suggestion button').click()
    await page.getByText('Move to cloud', { exact: true }).waitFor()
    await page.getByText(/Connect a cloud account to compare/).waitFor()
    await page.keyboard.press('Escape')
    await page.evaluate(() => {
      state.accounts = [
        { name: 'Personal', id: 'a', owner: 'Personal' },
        { name: 'Studio', id: 'b', owner: 'Personal' },
        { name: 'Travel', id: 'c', owner: 'Personal' },
      ]
      let checks = 0
      quickActions(scanData.items.at(-1), async () => ({
        pending: checks++ === 0 ? 1 : 0,
        space: {
          a: { free: 12e9, checked: Date.now() },
          b: { free: 720e6, checked: Date.now() },
          c: { free: 99e9, stale: true, checked: Date.now() },
        },
      }))
    })
    await page.getByRole('button', { name: 'Compare space' }).click()
    await page.getByText(/Wait for pending saves/).waitFor()
    assert.equal(await page.locator('.fit-option button').count(), 0)
    await page.getByRole('button', { name: 'Recheck' }).click()
    await page.getByText('Most room').waitFor()
    assert.equal(await page.locator('.fit-option button').count(), 1)
    await page.locator('dialog').screenshot({ path: 'build/quick-actions.png', scale: 'css' })
    await page.locator('.fit-option button').click()
    await page.getByText('Move to Personal?').waitFor()
    await page.keyboard.press('Escape')
    await page.evaluate(async () => {
      await refresh()
      scanData.items.pop()
      delete scanData.volume
      render()
    })
    await page.locator('tbody tr').first().click()
    await page.getByRole('button', { name: 'Quick Actions' }).click()
    await page.locator('dialog').getByRole('button', { name: 'Review copy' }).click()
    await page.getByRole('heading', { name: 'Review Copy' }).waitFor()
    await page.keyboard.press('Escape')
    const photo = p.join(photos, 'Aurora.jpg')
    fs.copyFileSync('../Sources/Floppy/Resources/Aurora.jpg', photo)
    await page.evaluate(async (path) => {
      const [x] = await window.floppy.call('files', { paths: [path] })
      quickActions(x)
    }, photo)
    await page.getByRole('button', { name: 'Fit image' }).click()
    await page.locator('#fitPreview img').waitFor()
    await page.locator('dialog').screenshot({ path: 'build/image-export.png', scale: 'css' })
    await page.locator('#fitEdge').selectOption({ label: '1024 px' })
    await page.locator('#fitKB').selectOption({ label: '100 KB' })
    await page.locator('#fitPreview img').waitFor()
    await page.getByRole('button', { name: 'Save a copy' }).click()
    await page.getByText('Saved Aurora - Fitted.jpg').waitFor()
    const jpeg = fs.readFileSync(p.join(photos, 'Aurora - Fitted.jpg'))
    assert.ok(jpeg.length <= 100000 && jpeg.readUInt16BE() === 0xffd8)
    assert.deepEqual(fs.readFileSync(photo), fs.readFileSync('../Sources/Floppy/Resources/Aurora.jpg'))
    await page.keyboard.press('Escape')
    await go('Settings')
    await page.locator('select').first().selectOption({ label: 'Dark Mode' })
    await go('Overview')
    await snap('dark')
    assert.equal(
      await page.locator('body').evaluate((b) => getComputedStyle(b).backgroundColor),
      'rgb(0, 0, 0)'
    )
    await go('Free Up Space')
    await page.getByRole('button', { name: 'Find Duplicates' }).click()
    await page.locator('dialog').getByRole('button', { name: 'Find Duplicates' }).click()
    await page.locator('dialog').getByRole('button', { name: 'Review Pair' }).first().click()
    await page.locator('dialog').getByText('Matching SHA-256').waitFor()
    await page.keyboard.press('Escape')
    await go('Organize')
    await page.locator('tbody tr').first().click()
    await page.getByRole('button', { name: 'Preview Changes' }).click()
    await page.locator('dialog').getByRole('button', { name: 'Suggest Names' }).click()
    await page.locator('dialog #n0').waitFor()
    await page.keyboard.press('Escape')
    await go('Free Up Space')
    await page.locator('tbody tr').first().click()
    await page.getByText('Review Copy', { exact: true }).click()
    await snap('copy')
    await page.keyboard.press('Escape')
    const result = await page.evaluate(
      async ({ src, dest }) => {
        const api = window.floppy
        const { items } = await api.call('scan', { path: src })
        const [receipt] = await api.call('copy', { paths: [items[0].path], folder: dest })
        await api.call('verify', { id: receipt.id })
        return receipt
      },
      { src, dest }
    )
    assert.deepEqual(fs.readFileSync(result.source), fs.readFileSync(result.target))
    await go('Activity')
    await snap('receipt')
    await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].setSize(820, 610))
    await go('Overview')
    await snap('compact')
    await page.evaluate(() =>
      remoteFolder(
        { id: 'fixture', name: 'Synthetic', direct: true },
        '',
        undefined,
        [],
        async (_action, { cursor }) => ({
          rows: Array.from({ length: cursor ? 5 : 100 }, (_, i) => ({
            Name: 'entry-' + (i + (cursor ? 101 : 1)) + '.txt',
            Size: 42,
          })),
          next: cursor ? null : 'second',
        })
      )
    )
    const browse = page.locator('dialog')
    await browse.getByText('entry-100.txt', { exact: true }).waitFor()
    await browse.getByRole('button', { name: 'Next', exact: true }).click()
    await browse.getByText('entry-105.txt', { exact: true }).waitFor()
    assert(await browse.getByRole('button', { name: 'Next', exact: true }).isDisabled())
    await browse.getByRole('button', { name: 'Previous', exact: true }).click()
    await browse.getByText('entry-1.txt', { exact: true }).waitFor()
    await page.keyboard.press('Escape')
    console.log('PASS cloud page forward and back')
    await page.evaluate(() =>
      showShellSelection({
        files: [
          { path: 'C:/a/note.txt', name: 'note.txt', kind: 'Text', ext: 'txt', size: 200 },
          { path: 'C:/b/movie.mp4', name: 'movie.mp4', kind: 'Video', ext: 'mp4', size: 500 },
        ],
      })
    )
    assert.equal(await browse.locator('.action-wheel button').count(), 6)
    assert.equal(await browse.getByRole('button', { name: 'Studio' }).count(), 0)
    await browse.getByText(/Studio needs compatible/).waitFor()
    await browse.getByRole('button', { name: 'All actions…' }).click()
    await page.fill('#recipeQuery', 'review files')
    await page.keyboard.press('Enter')
    await browse.getByRole('heading', { name: 'Review 2 files' }).waitFor()
    await page.keyboard.press('Escape')
    await page.evaluate(() => showShellSelection({ directory: { path: 'C:/folder' } }))
    await browse.getByRole('button', { name: 'Open in Files' }).waitFor()
    await browse.locator('.action-wheel strong').focus()
    await page.keyboard.press('Enter')
    await browse.waitFor({ state: 'hidden' })
    console.log('PASS mixed and folder Quick Actions, search and keyboard dismissal')
    await page.evaluate(() => invoiceEditor())
    await page.fill('#item0', 'Design')
    await page.fill('#qty0', '2')
    await browse.getByRole('button', { name: 'Add item', exact: true }).click()
    await page.fill('#item1', 'Hosting')
    await page.locator('#invoiceSplit').selectOption({ label: 'CGST + SGST' })
    await page.waitForFunction(() =>
      document
        .getElementById('invoiceTotals')
        ?.textContent.includes('CGST 27.00 · SGST 27.00 · Total INR 354.00')
    )
    await browse.getByRole('button', { name: 'Remove item 1' }).click()
    assert.equal(await page.inputValue('#item0'), 'Hosting')
    assert.match(await page.textContent('#invoiceTotals'), /INR 118.00/)
    await page.keyboard.press('Escape')
    console.log('PASS editable multi-item invoice and exact tax preview')
    await page.evaluate(() => showShellSelection({ files: [] }))
    assert.equal(await browse.locator('.action-wheel button').count(), 6)
    await browse.getByRole('button', { name: 'Invoice', exact: true }).click()
    await browse.locator('#invoiceEditor').waitFor()
    await page.keyboard.press('Escape')
    await page.evaluate(() =>
      packagePanel([
        { manager: 'pnpm global', name: '@tools/test' },
        { manager: 'Volta Node', name: 'v20' },
      ])
    )
    await page.fill('#packageFilter', '@tools')
    assert.equal(await page.textContent('#packageTotal'), '1 of 2 folders')
    await page.keyboard.press('Escape')
    await page.evaluate(() =>
      inboxReview({
        account: 'Demo',
        token: 'fixture',
        folders: ['Archive'],
        undo: [],
        rows: Array.from({ length: 25 }, (_, i) => ({
          uid: i + 1,
          subject: 'Mail ' + i,
          sender: 'local@example.invalid',
          read: i % 2 === 0,
          flagged: i === 0,
          time: Date.now() - 864e5 * i * 10,
          size: i * 1e6,
        })),
      })
    )
    await browse.locator('summary').first().click()
    await browse.getByRole('checkbox', { name: 'Mail 0', exact: true }).check()
    assert.match(await page.textContent('#mailCount'), /^1 of 20/)
    await page.locator('#mailStatus').selectOption({ label: 'Unread' })
    assert.match(await page.textContent('#mailCount'), /^0 of 20/)
    await page.locator('#mailAge').selectOption({ label: 'Over 90 days' })
    await page.locator('#mailSize').selectOption({ label: '10 MB or more' })
    assert.equal(await page.textContent('#mailMatches'), '7 matching messages')
    await page.fill('#mailFilter', 'Mail 23')
    assert.equal(await page.textContent('#mailMatches'), '1 matching message')
    await page.keyboard.press('Escape')
    console.log('PASS empty selection wheel, scoped package search and mailbox selection filters')
    await page.emulateMedia({ forcedColors: 'active', reducedMotion: 'reduce' })
    await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].setSize(1100, 810))
    for (const zoom of [1.25, 1.5, 2]) {
      await app.evaluate(
        ({ BrowserWindow }, z) => BrowserWindow.getAllWindows()[0].webContents.setZoomFactor(z),
        zoom
      )
      await page.waitForFunction((z) => Math.abs(innerWidth - 1100 / z) < 8, zoom)
      const button = page.locator(zoom === 1.25 ? 'aside nav button' : '.compactMenu').first()
      await button.focus()
      await page.keyboard.press('Tab')
      assert(
        await page.evaluate(
          () =>
            matchMedia('(forced-colors: active)').matches &&
            matchMedia('(prefers-reduced-motion: reduce)').matches &&
            document.activeElement.matches(':focus-visible') &&
            document.documentElement.scrollWidth <= innerWidth + 1
        )
      )
    }
    await page.locator('.compactMenu').focus()
    await page.keyboard.press('Enter')
    await browse.getByRole('button', { name: 'Settings', exact: true }).focus()
    await page.keyboard.press('Enter')
    await page.waitForFunction(() => document.querySelector('.currentPage').textContent === 'Settings')
    await page.evaluate(() => {
      cloud = {
        native: {
          enabled: true,
          connected: true,
          folder: 'C:/Floppy/Cloud',
          edits: [],
          files: Array.from({ length: 76 }, (_, i) => ({
            id: String(i),
            name: 'Shared/2026/Report ' + i + '.txt',
            clean: i !== 75,
            bytes: 0,
            size: 2048,
          })),
          trees: [
            { id: 'dir', dir: 'Shared', phase: 'Complete', checked: 76, added: 76, skipped: 0, issues: [] },
          ],
        },
      }
      const second = { ...cloud.native, account: 'mock' }
      cloud.native = { enabled: true, connected: false, account: 'first' }
      cloud.nativeRoots = [cloud.native, second]
      if (nativeFor('first').connected || nativeFor('other') || nativeFor('mock') !== second)
        throw Error('Cloud Files panel selected the wrong account')
      return nativePanel({ name: 'Local fixture', id: 'mock' })
    })
    await browse.getByRole('button', { name: 'Next', exact: true }).click()
    await browse.getByText('Shared/2026/Report 75.txt', { exact: true }).waitFor()
    await browse.getByRole('button', { name: 'Save version…', exact: true }).click()
    await browse.getByText(/previous cloud file is kept/).waitFor()
    assert(await browse.evaluate((x) => x.scrollWidth <= x.clientWidth + 2))
    await page.keyboard.press('Escape')
    console.log(
      'PASS forced colors, keyboard navigation, reduced motion, 125–200% zoom and native version review'
    )
    assert.deepEqual(errors, [])
  } finally {
    await app.close()
  }
}
check()
  .catch((e) => {
    console.error(e)
    process.exitCode = 1
  })
  .finally(() => {
    for (const path of [root, photos]) fs.rmSync(path, { recursive: true, force: true })
  })
