// No installed extension or live browser profile. Run with --browser for a fresh
// Chrome for Testing profile. Only synthetic pages and extension UI are opened.
const fs = require('node:fs')
const assert = require('node:assert/strict')
const vm = require('node:vm')
const path = require('node:path')
const os = require('node:os')
const dir = path.resolve(process.argv[3] || 'Companion/Floppy-Tabs')
const source = fs.readFileSync(path.join(dir, 'popup.js'), 'utf8')
const manifest = JSON.parse(fs.readFileSync(path.join(dir, 'manifest.json')))
assert.deepEqual(manifest.permissions, ['activeTab', 'scripting'])
assert.deepEqual(manifest.optional_permissions, ['tabs'])
assert.equal(manifest.incognito, 'not_allowed')
assert(!manifest.host_permissions && !manifest.background && !manifest.content_scripts)
assert(!/tabs\.(remove|discard|reload)|innerHTML|localStorage|fetch\(|XMLHttpRequest/.test(source))
// Only the popup's own view selector may read a value. Page fields stay private.
assert(!/\.value\b/.test(source.replace("const view = element('view').value", '')))
async function simulated() {
  const elements = new Map()
  const make = () => ({children: [], setAttribute() {}, append(...nodes) { this.children.push(...nodes) },
    replaceChildren() { this.children = [] }})
  const element = id => {
    if (!elements.has(id)) elements.set(id, make())
    return elements.get(id)
  }
  const tab = {id: 5, active: true, index: 0, title: '<i>Sample</i>', status: 'complete', pinned: false,
    url: 'https://example.test/edit'}
  const others = [{id: 7, incognito: true, url: tab.url}]
  element('view').value = 'all'
  let granted = false, approve = false, editing = true, deny = false
  const event = {addListener() {}}
  const chrome = {
    permissions: {contains: () => granted, request: () => granted = approve,
      remove: () => { granted = false }, onRemoved: event},
    tabs: {query: () => [{...tab}, ...others], onActivated: event, onUpdated: event, onRemoved: event, onCreated: event,
      update(id, fields) { assert.equal(id, 5); Object.assign(tab, fields) }},
    scripting: {executeScript: ({func, target}) => {
      if (deny) throw Error()
      assert.deepEqual({...target}, {tabId: 5})
      return [{result: func()}]
    }}
  }
  const document = {querySelector: () => editing, createElement: make, getElementById: element}
  vm.runInNewContext(source, {chrome, document})
  await new Promise(resolve => setImmediate(resolve))
  const rows = () => element('tabs').children
  const check = () => element('check').onclick()
  assert.equal(rows().length, 1)
  assert.equal(rows()[0].children[0].textContent, 'Tab 1')
  await check()
  assert.match(element('risk').textContent, /Possible unsaved/)
  editing = false
  await check()
  assert.match(element('risk').textContent, /still possible/)
  deny = true
  await check()
  assert.match(element('risk').textContent, /Unknown/)
  await element('access').onclick()
  assert.match(element('status').textContent, /declined/)
  approve = true
  await element('access').onclick()
  assert.equal(rows()[0].children[0].textContent, tab.title)
  others.push({id: 8, index: 1, url: tab.url}, {id: 9, index: 2, url: tab.url + '?v=2'})
  element('view').value = 'duplicates'
  await element('view').onchange()
  assert.equal(rows().length, 2)
  assert.equal(rows()[0].children[0].textContent, '2 matches · ' + tab.title)
  await element('access').onclick()
  assert.equal(rows().length, 0)
  element('view').value = 'all'
  await element('view').onchange()
  assert.equal(rows()[0].children[0].textContent, 'Tab 1')
  await rows()[0].children[1].onclick()
  assert(tab.pinned)
  await check()
  assert.match(element('risk').textContent, /Pinned/)
  console.log('PASS scope, optional title denial and revocation, editing and unknown states, pin and no automatic close')
}
async function browser() {
  const {chromium} = require('playwright-core')
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'Floppy-Tabs-'))
  let context
  try {
    context = await chromium.launchPersistentContext(profile, {
      channel: 'chromium', executablePath: process.env.FLOPPY_TEST_CHROME || undefined, headless: true,
      args: ['--disable-extensions-except=' + dir, '--load-extension=' + dir, '--no-first-run',
        '--disable-background-networking', '--disable-sync', '--host-resolver-rules=MAP * ~NOTFOUND']
    })
    context.setDefaultTimeout(6000)
    const main = context.pages()[0]
    await main.goto('chrome://extensions')
    const ext = main.locator('extensions-item').filter({hasText: 'Floppy Tabs'}).first()
    const id = await ext.getAttribute('id')
    assert.match(id, /^[a-p]{32}$/)
    const editor = await context.newPage()
    await context.route('https://example.test/**', route => route.fulfill({
      contentType: 'text/html', body: '<title>Fixture</title><textarea>Unsaved fixture</textarea>'
    }))
    await editor.goto('https://example.test/edit')
    await main.goto('chrome-extension://' + id + '/popup.html')
    const buttons = main.locator('#tabs li').first().getByRole('button')
    await buttons.nth(1).click()
    await main.getByRole('button', {name: 'Unpin', exact: true}).first().click()
    await buttons.nth(2).click()
    await main.getByRole('button', {name: 'Unmute', exact: true}).first().click()
    await main.locator('#check').click()
    assert.match(await main.locator('#risk').textContent(), /Unknown|Possible unsaved/)
    const hasEditing = await editor.evaluate('(' + source.slice(source.indexOf('function editingSurface'), source.indexOf('const element')) + ')()')
    assert.equal(hasEditing, true)
    await editor.setContent('<main>Read only</main>')
    assert.equal(await editor.evaluate('(' + source.slice(source.indexOf('function editingSurface'), source.indexOf('const element')) + ')()'), false)
    await buttons.first().click()
    assert.equal(context.pages().length, 2)
    console.log('PASS unpacked companion loaded in isolated Chrome, tab list, pin/unpin, mute/unmute, restricted access, editor detection and tab switch')
  } finally {
    await context?.close()
    fs.rmSync(profile, {recursive:true, force:true})
  }
}
simulated().then(() => process.argv[2] === '--browser' && browser()).catch(error => {
  console.error(error)
  process.exitCode = 1
})
