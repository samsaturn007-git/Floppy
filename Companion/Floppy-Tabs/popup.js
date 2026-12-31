'use strict'
// Runs in Chrome's isolated world. Return one flag, never text, field values or URLs.
function editingSurface() {
  return document.designMode === 'on' || Boolean(document.querySelector(
    'input:not([type=hidden]),textarea,select,[contenteditable],[role=textbox],iframe,frame,object,embed,canvas,audio,video'
  ))
}

const element = id => document.getElementById(id)
const titles = {permissions: ['tabs']}
const query = () => chrome.tabs.query({currentWindow: true, windowType: 'normal'})
const unknown = 'Unknown. Check this tab in Chrome and save your work.'
let current
let generation = 0
function action(fn) {
  return async () => {
    element('status').textContent = ''
    try { await fn() } catch {
      element('status').textContent = 'Permission unavailable or tabs changed. Reopen the companion to try again.'
    }
  }
}
function button(label, fn) {
  const item = document.createElement('button')
  item.textContent = label
  item.onclick = action(fn)
  return item
}
async function refresh() {
  const version = ++generation
  element('tabs').replaceChildren()
  const granted = await chrome.permissions.contains(titles)
  const tabs = (await query()).filter(tab => !tab.incognito && Number.isInteger(tab.id))
  if (version !== generation) return
  element('access').textContent = granted ? 'Revoke title access' : 'Show titles…'
  element('access').onclick = action(async () => {
    if (granted) await chrome.permissions.remove(titles)
    else if (!await chrome.permissions.request(titles)) element('status').textContent = 'Title access declined.'
    await refresh()
  })
  const active = tabs.find(tab => tab.active)
  if (current !== undefined && current !== active?.id) element('risk').textContent = unknown
  current = active?.id
  element('count').textContent = 'This window · ' + tabs.length
  const view = element('view').value
  const counts = new Map()
  if (granted) for (const tab of tabs) {
    if (/^https?:\/\//i.test(tab.url)) counts.set(tab.url, (counts.get(tab.url) || 0) + 1)
  }
  const repeated = tab => granted && counts.get(tab.url) > 1
  const shown = tabs.filter(tab => view === 'duplicates' ? repeated(tab) :
    view === 'audio' ? tab.audible : view === 'pinned' ? tab.pinned : true)
  element('summary').textContent = view === 'duplicates' && !granted
    ? 'Select Show titles to allow local comparison.'
    : shown.length + ' shown · ' + (view === 'duplicates' ? 'Matching addresses can have different edits.' : 'Select a tab to inspect it.')
  for (const tab of shown) {
    const row = document.createElement('li')
    if (tab.active) row.setAttribute('aria-current', 'true')
    const change = async values => {
      const before = (await query()).find(t => t.id === tab.id && !t.incognito)
      if (!before || before.pinned !== tab.pinned || before.mutedInfo?.muted !== tab.mutedInfo?.muted) {
        await refresh()
        throw new Error()
      }
      await chrome.tabs.update(tab.id, values)
      await refresh()
    }
    const name = granted && tab.title ? tab.title : 'Tab ' + (tab.index + 1)
    row.append(button((repeated(tab) ? counts.get(tab.url) + ' matches · ' : '') + name, () => change({active: true})),
      button(tab.pinned ? 'Unpin' : 'Pin', () => change({pinned: !tab.pinned})),
      button(tab.mutedInfo?.muted ? 'Unmute' : 'Mute', () => change({muted: !tab.mutedInfo?.muted})))
    element('tabs').append(row)
  }
}
element('check').onclick = action(async () => {
  element('risk').textContent = unknown
  const id = current
  const before = (await query()).find(t => t.active && !t.incognito && t.id === id)
  if (!before || before.discarded || before.status !== 'complete') return
  if (before.audible || before.pinned) {
    element('risk').textContent = 'Pinned or playing audio. Keep this tab open until reviewed.'
    return
  }
  const [reply] = await chrome.scripting.executeScript({target: {tabId: id}, func: editingSurface})
  if (!reply || typeof reply.result !== 'boolean' || current !== id ||
      !(await query()).some(t => t.active && t.id === id && t.status === 'complete')) return
  element('risk').textContent = reply.result
    ? 'Possible unsaved work, embedded content or media. Review before closing.'
    : 'No common editing controls found. Unsaved work is still possible.'
})
for (const [id, page] of Object.entries({cookies: 'settings/content/all', history: 'history', logins: 'password-manager/passwords'})) {
  element(id).onclick = action(() => chrome.tabs.create({url: 'chrome://' + page}))
}
element('view').onchange = action(refresh)
chrome.tabs.onRemoved.addListener(() => action(refresh)())
chrome.tabs.onCreated.addListener(() => action(refresh)())
chrome.permissions.onRemoved.addListener(() => action(refresh)())
chrome.tabs.onActivated.addListener(() => action(refresh)())
chrome.tabs.onUpdated.addListener((id, changes) => {
  if (['url', 'title', 'pinned', 'mutedInfo', 'audible'].some(key => key in changes)) action(refresh)()
  if (id === current && changes.status === 'loading') element('risk').textContent = unknown
})
action(refresh)()
