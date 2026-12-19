const { _electron: electron } = require('playwright-core'),
  fs = require('fs'),
  os = require('os'),
  p = require('path'),
  assert = require('assert/strict')
const root = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-layout-'))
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
db.put('settings', { id: 'user', last: src, tray: false })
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
  .finally(() => fs.rmSync(root, { recursive: true, force: true }))
