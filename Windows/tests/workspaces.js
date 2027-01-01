// Run the real renderer and workers with disposable data, including first launch.
const { _electron } = require('playwright-core')
const fs = require('fs'),
  os = require('os'),
  p = require('path'),
  assert = require('assert/strict')
const base = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-ui-'))
const root = p.join(base, 'Profile'),
  out = p.join(base, 'Outputs'),
  input = p.join(base, 'Input')
for (const dir of [root, out, input, p.join(root, 'Disk')]) fs.mkdirSync(dir, { recursive: true })
for (const [file, name] of [
  ['sample.pdf', 'A.pdf'],
  ['sample.pdf', 'B.pdf'],
  ['sample.png', 'Screenshot.png'],
])
  fs.copyFileSync('tests/' + file, p.join(input, name))
async function run() {
  const app = await _electron.launch({ args: ['.'], env: { ...process.env, FLOPPY_TEST: root } })
  const errors = []
  try {
    const page = await app.firstWindow()
    page.on('pageerror', (e) => errors.push(e.message))
    page.setDefaultTimeout(8000)
    const click = (name) => page.getByRole('button', { name, exact: true }).first().click()
    const go = async (name) => {
      if (await page.locator('.compactMenu').isVisible()) {
        await click('Menu')
        await page.locator('dialog').getByRole('button', { name, exact: true }).click()
        await page.waitForFunction(
          (x) => document.querySelector('aside .currentPage')?.textContent === x,
          name
        )
      } else await page.locator('aside').getByRole('button', { name, exact: true }).click()
      await page.waitForFunction((x) => document.querySelector('aside .selected')?.textContent === x, name)
    }
    await page.getByText('Where should Floppy look?').waitFor()
    await click('Maybe later')
    await app.evaluate(({ dialog }, folder) => {
      dialog.showOpenDialog = async () => ({ filePaths: [folder] })
    }, out)
    await go('Files')
    await page.evaluate((path) => scanFolder(path), input)
    await page.locator('tr[data-index]').first().click()
    await page.keyboard.press('Control+Shift+n')
    await page.fill('#newFolderName', 'Keyboard test')
    await click('Create folder')
    await page.getByText('Folder created', { exact: true }).waitFor()
    await page.keyboard.press('Escape')
    assert(fs.statSync(p.join(input, 'Keyboard test')).isDirectory())
    if (process.platform !== 'win32') {
      await page.locator('tr[data-index]').first().click()
      await page.keyboard.press('Control+c')
      await page.getByText(/Press Ctrl\+V to review/).waitFor()
      await page.keyboard.press('Control+v')
      await page.getByRole('button', { name: 'Copy here', exact: true }).waitFor()
      await page.keyboard.press('Escape')
      assert.equal(fs.readdirSync(input).length, 4)
    }
    await page.keyboard.press('Escape')
    await page.waitForFunction(() => selected.size === 0)
    await click('Library')
    await page.locator('#rememberOCR').check()
    await click('Index text, OCR and sources')
    await page.waitForFunction(() => scanData.items.every((x) => x.origin === 'unknown'))
    await page.evaluate((path) => scanFolder(path), input)
    assert.equal(await page.evaluate(async () => (await call('searchText', { query: 'invoice' })).count), 3)
    await page.locator('[title="Grid view"]').click()
    assert.equal(await page.locator('table.fileGrid tr[data-index]').count(), 3)
    await page.locator('[title="List view"]').click()
    await page.fill('#search', 'invoice')
    assert.equal(await page.locator('tr[data-index]').count(), 3)
    await page.fill('#search', 'PDFs from unknown')
    assert.equal(await page.locator('tr[data-index]').count(), 2)
    await click('Select All')
    await page.locator('#fileActions').getByRole('button', { name: 'Studio' }).click()
    await page.getByText('Document studio').waitFor()
    await page.getByRole('button', { name: 'Up', exact: true }).last().click()
    await click('Save a copy…')
    await page.getByText(/2 pages/).waitFor()
    await click('Done')
    assert.ok(fs.readdirSync(out).some((x) => x.endsWith('.pdf')))
    await page.evaluate(() => studio([scanData.items.find((x) => x.ext === 'pdf')]))
    await click('Protect PDF…')
    await page.fill('#pdfKey', 'test-passphrase')
    await page.fill('#pdfRepeat', 'test-passphrase')
    await click('Save a copy…')
    await page.getByText('Saved separately').waitFor()
    await click('Done')
    const encrypted = fs.readdirSync(out).find((x) => x.endsWith('Protect PDF.pdf'))
    assert(encrypted)
    await page.evaluate(
      async (path) => studio(await call('files', { paths: [path] })),
      p.join(out, encrypted)
    )
    await page.fill('#pdfKey', 'test-passphrase')
    await click('Save a copy…')
    await page.getByText('Saved separately').waitFor()
    await click('Done')
    assert(fs.readdirSync(out).some((x) => x.endsWith('Unlock PDF.pdf')))
    await page.keyboard.press('Control+Shift+p')
    await page.fill('#commands', 'Review plan')
    await page.keyboard.press('Enter')
    await page.getByText(/Make room on/).waitFor()
    await page.keyboard.press('Escape')
    await page.fill('#search', 'Screenshot')
    await page.locator('tr[data-index]').first().click()
    await click('Quick Actions')
    await page.locator('dialog').getByRole('button', { name: 'Studio', exact: true }).click()
    await click('Edit image')
    await page.locator('dialog select').first().selectOption({ label: 'Form portrait' })
    await page.fill('#deskew', '2')
    await page.selectOption('#background', { label: 'Guided cutout' })
    await page.fill('#guideX', '100')
    await page.fill('#guideY', '100')
    await click('Add point')
    await page.selectOption('#guideMode', { label: 'Remove' })
    await page.locator('#editCanvas').click({ position: { x: 10, y: 10 } })
    await page.getByText('1 keep · 1 remove').waitFor()
    await click('Clear points')
    await page.selectOption('#background', { label: 'Paper cleanup' })
    await click('Suggest masks')
    await page.getByText(/text lines ·/).waitFor()
    await click('Check output')
    await page.getByText(/200 × 230/).waitFor()
    await click('Save a copy…')
    await page.getByText('Saved separately').waitFor()
    await click('Done')
    await go('Space Map')
    for (const view of ['Ring', 'Bars', 'List', 'Treemap', 'Bubbles']) {
      await page.selectOption('#mapMode', view)
      await page.waitForFunction((v) => document.querySelector('#mapMode')?.value === v, view)
    }
    for (const [w, h] of [
      [1280, 800],
      [820, 610],
      [520, 560],
      [820, 610],
    ]) {
      await app.evaluate(
        ({ BrowserWindow }, [w, h]) => BrowserWindow.getAllWindows()[0].setSize(w, h),
        [w, h]
      )
      await page.waitForFunction(
        (width) =>
          window.outerWidth === width && window.matchMedia('(max-width: 760px)').matches === width <= 760,
        w
      )
      for (const name of ['Overview', 'Studio', 'PC care', 'Starter', 'Files', 'Space Map', 'Settings']) {
        await go(name)
        const overflow = await page.evaluate(
          () => document.querySelector('main').scrollWidth - document.querySelector('main').clientWidth
        )
        assert.ok(overflow <= 1, name + ' has ' + overflow + 'px of horizontal overflow')
        await page.screenshot({ path: 'build/workspace-' + name + '-' + w + '.png', scale: 'css' })
      }
    }
    // Use a synthetic parent so an accidental broad refresh stays in the fixture.
    await go('Files')
    const refreshed = await page.evaluate(
      async ({ input, base }) => {
        sys.home = base
        await scanProfileRoots([input])
        await scanFolder(scanData.root)
        return { roots: scanData.roots, count: scanData.items.length }
      },
      { input, base }
    )
    assert.deepEqual(refreshed, { roots: [input], count: 3 })
    await go('Settings')
    await click('Preview offers and seats')
    await click('$19 · 2 Windows devices')
    await page.getByText(/0 of 2 devices/).waitFor()
    await click('Local trial counts…')
    await click('Start local counts')
    await page.getByText('Completed moves', { exact: true }).waitFor()
    await click('Stop and clear')
    await page.getByText('Start local counts', { exact: true }).waitFor()
    await page.locator('dialog').getByRole('button', { name: 'Done', exact: true }).click()
    await go('PC care')
    const popup = app.waitForEvent('window')
    await click('Status widget')
    const widget = await popup
    await widget.waitForFunction(() => document.querySelector('#ram')?.textContent.includes('B'))
    assert.equal(
      await widget.evaluate(
        () =>
          document.documentElement.scrollWidth <= innerWidth &&
          document.documentElement.scrollHeight <= innerHeight
      ),
      true
    )
    await widget.screenshot({ path: 'build/widget4.png' })
    const closed = widget.waitForEvent('close')
    await widget.keyboard.down('Escape').catch((e) => {
      if (!widget.isClosed()) throw e
    })
    await closed
    await page.waitForFunction(() => document.querySelector('main'))
    await page.evaluate(() => searchNames())
    await page.fill('#cloudQuery', 'Example')
    await page.keyboard.press('Enter')
    await page.getByText('0 matches', { exact: true }).waitFor()
    await page.keyboard.press('Escape')
    await go('Studio')
    await click('Invoice templates')
    await page.fill('#seller', 'Example design')
    await page.fill('#buyer', 'Sample client')
    await page.fill('#item0', 'Consultation')
    await page.fill('#price0', '150.50')
    await click('Add item')
    await page.fill('#item1', 'Follow up')
    await click('Save editable draft…')
    await page.getByText('Saved separately').waitFor()
    await click('Done')
    const savedDraft = fs.readdirSync(out).find((name) => name.endsWith('.floppyinvoice'))
    assert(savedDraft)
    await app.evaluate(
      ({ dialog }, file) => {
        dialog.showOpenDialog = async () => ({ filePaths: [file] })
      },
      p.join(out, savedDraft)
    )
    await click('Open invoice draft…')
    await page.locator('#item1').waitFor()
    assert.equal(await page.inputValue('#price0'), '150.50')
    assert.equal(await page.inputValue('#item1'), 'Follow up')
    await app.evaluate(({ dialog }, dir) => {
      dialog.showOpenDialog = async () => ({ filePaths: [dir] })
    }, out)
    await click('Save PDF…')
    await page.getByText('Saved separately').waitFor()
    await click('Done')
    assert(fs.readdirSync(out).some((name) => name === 'Floppy Invoice.pdf'))
    console.log('PASS desktop invoice draft save, reopen and verified PDF export')
    assert.deepEqual(errors, [])
    console.log(
      'PASS first launch, OCR, search, PDF merge, command palette, disk plan, portrait export, layouts, offers, local counts, status widget and saved name search'
    )
  } catch (e) {
    const pg = app.windows()[0]
    console.error(
      errors,
      await pg
        .locator('body')
        .innerText()
        .then((x) => x.slice(-1100))
    )
    throw e
  } finally {
    await app.close()
  }
}
run()
  .catch((e) => {
    console.error(e)
    process.exitCode = 1
  })
  .finally(() => fs.rmSync(base, { recursive: true, force: true }))
