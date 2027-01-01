// Real Electron window and scan worker, isolated from the user's home folders.
const { _electron } = require('playwright-core')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const assert = require('node:assert/strict')

async function check() {
  const root = fs.mkdtempSync(path.join(fs.realpathSync(os.tmpdir()), 'floppy-quick-'))
  let app
  try {
    const disk = path.join(root, 'Disk')
    const folders = ['desktop', 'documents', 'downloads', 'pictures', 'videos', 'music']
    for (const name of folders) {
      fs.mkdirSync(path.join(disk, name), { recursive: true })
      fs.writeFileSync(path.join(disk, name, 'fixture.txt'), name)
    }
    const count = 3200
    for (let i = 0; i < count; i++)
      fs.writeFileSync(path.join(disk, 'desktop', 'private-' + i + '.txt'), 'sample')
    const db = require('../app/state')(root)
    db.put('settings', {
      id: 'user',
      tray: false,
      scan: false,
      measure: false,
      theme: 'dark',
      exclude: [path.join(disk, 'music')],
    })
    db.close()
    app = await _electron.launch({ args: ['.'], env: { ...process.env, FLOPPY_TEST: root } })
    const view = await app.firstWindow()
    const errors = []
    view.on('pageerror', (e) => errors.push(e.message))
    const button = (name) => view.getByRole('button', { name, exact: true })
    const progress = view.locator('#scanning')
    // A small scan can finish before Playwright's two-frame click stability check.
    // Observe the first render instead of introducing a delay in the app.
    const pauseOnStart = () =>
      view.evaluate(() => {
        const watcher = new MutationObserver(() => {
          const pause = document.querySelector('#scanning [aria-label="Pause"]')
          if (pause) {
            watcher.disconnect()
            pause.click()
          }
        })
        watcher.observe(main, { childList: true, subtree: true })
      })
    await pauseOnStart()
    await button('Quick Scan').click()
    await view.locator('#scanning.paused').waitFor()
    assert.equal(await view.evaluate(() => getComputedStyle(document.body).backgroundColor), 'rgb(0, 0, 0)')
    assert.doesNotMatch(await progress.innerText(), /private-|fixture.txt/)
    await view.screenshot({ path: 'build/scan-paused.png', scale: 'css' })
    assert.equal(await view.evaluate(() => !!scanData), false)
    assert.equal(await view.evaluate(async () => (await call('profile')).filter((x) => x.local).length), 5)
    await button('Resume').click()
    await view.keyboard.press('Escape')
    await progress.waitFor({ state: 'detached' })
    assert.equal(await view.evaluate(() => !!scanData), false)
    await button('Quick Scan').click()
    await progress.waitFor()
    assert.doesNotMatch(await progress.innerText(), /private-|fixture.txt/)
    assert.equal(await view.locator('footer').isVisible(), false)
    await view.screenshot({ path: 'build/scan.png', scale: 'css' })
    await view.waitForFunction(() => !activeScan && !!scanData?.profile)
    assert.deepEqual(
      await view.evaluate(() => [scanData.roots.length, scanData.items.length, scanData.skipped]),
      [5, count + 5, 1]
    )
    await view.emulateMedia({ reducedMotion: 'reduce' })
    await pauseOnStart()
    await view.evaluate(() => {
      scanFolder(scanData.root)
    })
    await view.locator('#scanning.paused').waitFor()
    assert.equal(await progress.evaluate((el) => el.getAnimations({ subtree: true }).length), 0)
    await button('Cancel').click()
    await progress.waitFor({ state: 'detached' })
    assert.equal(await view.evaluate(() => scanData.items.length), count + 5)
    // Exercise both navigation choices with a paused scan so the test never
    // depends on filesystem speed. No native prompt is shown to the user.
    for (const abort of [false, true]) {
      await app.evaluate(({ dialog }, abort) => {
        dialog.showMessageBoxSync = (_window, options) =>
          options.buttons[1] === 'Abort and Leave' ? Number(abort) : 1
      }, abort)
      await pauseOnStart()
      await view.evaluate(() => {
        scanFolder(scanData.root)
      })
      await view.locator('#scanning.paused').waitFor()
      await view.locator('aside').getByRole('button', { name: 'Activity', exact: true }).click()
      await view.waitForFunction(() => page === 'Activity')
      if (!abort) {
        await button('Show scan').click()
        await view.locator('#scanning.paused').waitFor()
        await button('Resume').click()
        await view.waitForFunction(() => !activeScan)
      } else {
        assert.equal(await view.evaluate(() => !!activeScan), false)
      }
      assert.equal(await view.evaluate(() => scanData.items.length), count + 5)
    }
    assert.deepEqual(errors, [])
    console.log(
      'PASS Quick Scan, pause, background, abort, Escape, retry, exclusions, reduced motion and retained results'
    )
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
check().catch((error) => {
  console.error(error)
  process.exitCode = 1
})
