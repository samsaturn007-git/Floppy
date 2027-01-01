// Isolated profile. Exercise the actual IPC boundary, accessible UI and popup windows.
const { _electron } = require('playwright-core')
const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os'),
  assert = require('node:assert/strict')
async function run() {
  const root = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'Floppy parity-'))
  const disk = p.join(root, 'Disk'),
    dir = p.join(disk, 'downloads')
  fs.mkdirSync(dir, { recursive: true })
  for (const n of ['a', 'b']) fs.writeFileSync(p.join(dir, n + '.txt'), 'sample')
  const db = require('../app/state')(root)
  db.put('settings', {
    id: 'user',
    tray: false,
    scan: true,
    last: dir,
    measure: true,
    compareLocal: true,
    theme: 'light',
  })
  db.put('activity', { id: 'old', source: 'docs', type: 'Copy', size: 1234, time: Date.now() - 10 * 864e5 })
  db.put('activity', { id: 'new', source: 'docs', type: 'Copy', size: 2000, time: Date.now() })
  db.put('activity', {
    id: 'work',
    source: 'unfinished',
    type: 'Copy',
    pending: true,
    size: 4000,
    time: Date.now() - 35 * 864e5,
  })
  db.close()
  let app
  try {
    app = await _electron.launch({ args: ['.'], env: { ...process.env, FLOPPY_TEST: root } })
    const errors = []
    const page = await app.firstWindow()
    page.setDefaultTimeout(8000)
    page.on('pageerror', (err) => {
      console.error(err)
      errors.push(err.message)
    })
    const button = (name, scope = page) => scope.getByRole('button', { name, exact: true })
    const go = (n) => button(n, page.locator('aside')).click()
    const shot = (view, name) => view.screenshot({ path: 'build/' + name + '.png', scale: 'css' })
    await page.waitForFunction(
      () => scanData?.token && scanData.matches?.length === 1 && measurement && !measuring
    )
    await page.locator('.donut').focus()
    await page.keyboard.press('ArrowRight')
    assert.match(await page.locator('.donut').getAttribute('aria-label'), /%/)
    await page.keyboard.press('Control+Shift+k')
    await page.fill('#guideQuery', 'theme')
    await page.keyboard.press('Enter')
    await page.locator('#appearanceMode').waitFor()
    assert.equal(await page.evaluate(() => document.documentElement.dataset.palette), 'Retro Beige')
    assert.equal(await page.locator('.themeGrid button').count(), 8)
    await page.locator('.themeGrid button').nth(1).click()
    await page.waitForFunction(() => state.settings.lightTheme === 'Ocean')
    await button('Edit dark theme').click()
    await page.locator('.themeGrid button').nth(3).click()
    await page.waitForFunction(() => state.settings.darkTheme === 'Iris')
    assert.equal(await page.evaluate(() => document.documentElement.dataset.palette), 'Ocean')
    await page.selectOption('#appearanceMode', { label: 'Dark Mode' })
    await page.waitForFunction(() => document.documentElement.dataset.palette === 'Iris')
    await shot(page, 'palette')
    await page.keyboard.press('Control+[')
    await page.locator('.donut').waitFor()
    console.log('PASS theme editing, keyboard guide, ring and settings return')
    await go('Activity')
    await button('7 days').click()
    await page.getByText('1 completed · 2 KB copied').waitFor()
    await page.getByText('unfinished', { exact: false }).first().waitFor()
    await go('Settings')
    await button('Storage', page.locator('main')).click()
    await button('Free space history').click()
    await page.locator('#readingText').waitFor()
    for (const name of ['1 hr', '7 days', '30 days']) {
      await button(name, page.locator('dialog')).click()
      await page.locator('dialog .historyPlot').waitFor()
    }
    await page.keyboard.press('Escape')
    console.log('PASS activity period, unfinished work and free-space history')
    await go('Cloud Drive')
    await page.waitForFunction(() => !!cloud)
    await page.evaluate(() => {
      state.accounts = [{ name: 'Fixture', id: 'fixture', provider: 'Google Drive' }]
      render()
    })
    for (const name of ['Explorer & search', 'Workspaces', 'Local storage', 'Accounts'])
      await button(name).click()
    await button('Add Account…').click()
    await button('Sign in with Google Drive').click()
    await page.getByText(/full Drive access/).waitFor()
    await page.keyboard.press('Escape')
    console.log('PASS cloud navigation and consent explanation')
    const popup = async (name) => {
      const event = app.waitForEvent('window', { timeout: 8000 })
      await page.evaluate((name) => call(name), name)
      const w = await event
      w.setDefaultTimeout(5000)
      w.on('pageerror', (e) => errors.push(e.message))
      return w
    }
    const ring = await popup('ring')
    await ring.locator('.orbit').waitFor()
    await ring.keyboard.press('Tab')
    await ring.keyboard.press('ArrowRight')
    await ring.waitForFunction(() => document.activeElement.textContent.includes('Clipboard'))
    await shot(ring, 'ring')
    await ring.keyboard.down('6').catch((e) => {
      if (!ring.isClosed()) throw e
    })
    await page.waitForFunction(() => page === 'Space Map')
    const tray = await popup('openTray')
    await button('Activity', tray).click()
    await button('All Activity', tray).waitFor()
    await button('This PC', tray).click()
    await tray.getByText('Memory free').waitFor()
    await button('Pause', tray).click()
    await shot(tray, 'tray')
    await button('Resume', tray).click()
    await button('Shortcuts', tray).click()
    await shot(tray, 'shortcuts')
    await button('Free Up Space', tray)
      .click()
      .catch((e) => {
        if (!tray.isClosed()) throw e
      })
    await page.waitForFunction(() => page === 'Free Up Space')
    console.log('PASS Action Ring, both banks, numbers, tray tabs, live status and pause')
    fs.writeFileSync(p.join(dir, 'later.txt'), 'added after snapshot')
    await page.reload()
    await page.waitForFunction(() => scanData?.savedAt && measurement?.savedAt)
    assert.deepEqual(
      await page.evaluate(() => [
        scanData.items.length,
        scanData.matches?.length,
        document.documentElement.dataset.palette,
      ]),
      [2, 1, 'Iris']
    )
    await page.keyboard.press('Control+Shift+i')
    await page.waitForFunction(() => document.querySelector('#spoken').textContent.includes('Saved scan'))
    await button('Refresh scans').click()
    await page.waitForFunction(
      () => !activeScan && !measuring && scanData?.items.length === 3 && !!scanData.token && !comparison
    )
    await page.keyboard.press('Control+,')
    await button('Files', page.locator('main')).click()
    await button('Clear Saved Scans').click()
    await button('Clear', page.locator('dialog')).click()
    await page.waitForFunction(() =>
      document.querySelector('footer').textContent.includes('Saved scans cleared')
    )
    assert.deepEqual(
      await page.evaluate(() =>
        call('restoreScans', { last: sys.downloads, volume: sys.volume, personal: [] })
      ),
      {}
    )
    assert.deepEqual(errors, [])
    console.log('PASS saved files, comparisons, disk, refresh, announcements and clearing')
  } finally {
    if (app) {
      await app.evaluate(({ dialog }) => {
        dialog.showMessageBoxSync = () => 1
      })
      await app.close()
    }
    fs.rmSync(root, { recursive: true, force: true })
  }
}
run().catch((e) => {
  console.error(e)
  process.exitCode = 1
})
