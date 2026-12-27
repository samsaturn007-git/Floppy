'use strict'
const samples = [
  ['Glacier.mov','Movies','Video',840,'Keep one'],
  ['Glacier copy.mov','Downloads','Video',840],
  ['Studio Installer.dmg','Downloads','Installer',380],
  ['Screen Recording.mov','Desktop','Video',216],
  ['Screenshot 14.26.png','Desktop','Image',12],
  ['Map of Kyoto.pdf','Downloads','Document',6],
  ['Palette.app','Applications','App',350],
  ['Palette settings','Preferences','App',2],
  ['Palette','App Support','App',25,'Name only'],
  ['Finder.app','System','App',42,'Protected'],
  ['Studio render cache','Caches','Cache',970],
  ['Browser images','Caches','Cache',285],
  ['Mail previews','Caches','Cache',60,'App open'],
  ['Archive/node_modules','Projects','Dependencies',440,'Idle 45 days'],
  ['Studio/node_modules','Projects','Dependencies',220,'Active']
].map(([name,folder,type,size,note],id)=>({
  id,name,folder,type,size,note,locked:['Keep one','Protected','App open','Active'].includes(note),
  section:type==='App'?1:['Cache','Dependencies'].includes(type)?2:0
}))
const $ = id => document.getElementById(id)
const add = (parent,tag,text) => {
  const child = document.createElement(tag)
  child.textContent = text
  parent.append(child)
  return child
}
const format = mb => mb >= 1000 ? (mb/1000).toFixed(2)+' GB' : mb+' MB'
const total = items => items.reduce((sum,row)=>sum+row.size,0)
const chosen = new Set(), trash = new Set(), deleted = new Set()
const tabs = ['Files','Apps','Caches','Trash']
const tips = [
  'One matching movie stays safe. Choose the extra copy or an installer to get started.',
  'Removing an app can also remove its settings. Check items matched only by name separately.',
  'Apps must be closed. Only idle projects with a matching npm lockfile qualify. Review these folders on their own to try skipping Trash.',
  'Items here still use space. Restore them or empty the sample Trash to see available space change.'
]
let tab = 0, group = '', by = 'type', dragging = null, pending = null
const active = item => !deleted.has(item) && !trash.has(item)
function choice(parent,title,on,action) {
  const button = add(parent,'button',title)
  button.setAttribute('aria-pressed',String(on))
  button.onclick = action
  return button
}
function navigate(index,filter='') {
  tab = index
  group = filter
  $('search').value = ''
  draw()
}
function summary() {
  const free = 4000 + total([...deleted])
  $('free').textContent = format(free)
  const groups = new Map()
  for (const item of samples.filter(active)) groups.set(item[by],(groups.get(item[by])||0)+item.size)
  const colors = ['#159879','#6680db','#cf9143','#b674ba','#70b7c5','#c27164','#678b48','#877bcd','#aaaa84']
  const stops = []
  let start = 0
  const capacity = total(samples)+4000
  $('breakdown').replaceChildren()
  const rows = [...groups].sort((a,b)=>b[1]-a[1])
  if (trash.size) rows.push(['Trash',total([...trash])])
  rows.forEach(([label,size],i)=>{
    const color = label==='Trash' ? '#a49281' : colors[i%colors.length]
    const end = start + size/capacity*100
    stops.push(color+' '+start+'% '+end+'%')
    start = end
    const b = choice($('breakdown'),label,label===group||label==='Trash'&&tab===3,()=>{
      if (label==='Trash') navigate(3)
      else navigate(0,label===group?'':label)
      $('heading').focus()
    })
    add(b,'small',format(size))
    const bar = add(b,'i','')
    bar.style.width = Math.max(1,size/Math.max(...rows.map(r=>r[1]))*100)+'%'
    bar.style.background = color
  })
  stops.push('var(--line) '+start+'% 100%')
  $('ring').style.background = 'conic-gradient('+stops.join(',')+')'
  for (const key of ['type','folder']) $(key).setAttribute('aria-pressed',String(key===by))
}
function selection() {
  const count = chosen.size
  $('status').textContent = tab===3 ? format(total([...trash]))+' in Trash' :
    count+' selected across all lists · '+format(total([...chosen]))
  $('primary').textContent = tab===3 ? 'Empty Sample Trash' : 'Review selection'
  $('primary').disabled = tab===3 ? !trash.size : !count
}
function draw() {
  $('tabs').replaceChildren()
  tabs.forEach((name,i)=>choice($('tabs'),i===3?name+' ('+trash.size+')':name,
    !group&&tab===i,()=>{navigate(i);$('tabs').children[i].focus()}))
  $('heading').textContent = group || ['Personal files','App and related data','Caches and dependencies','Sample Trash'][tab]
  $('tip').textContent = group ? 'Showing matching items across all lists. Choose Files to return.' : tips[tab]
  const q = $('search').value.toLowerCase().trim()
  const rows = samples.filter(item=>{
    const visible = tab===3 ? trash.has(item) : active(item) && (group ? item[by]===group : item.section===tab)
    return visible && (item.name+' '+item.folder+' '+item.type).toLowerCase().includes(q)
  })
  const list = $('items')
  list.replaceChildren()
  if (!rows.length) add(list,'p',q?'No matches. Try another search.':tab===3?'Sample Trash is empty.':'All clear in this list.')
  for (const row of rows) {
    const line = add(list,'div','')
    line.className = 'sample'
    if (tab!==3) {
      const box = add(line,'input','')
      box.type = 'checkbox'
      box.id = 'sample-'+row.id
      box.checked = chosen.has(row)
      box.disabled = row.locked
      box.onchange = ()=>{box.checked ? chosen.add(row) : chosen.delete(row); selection()}
      line.draggable = true
      line.ondragstart = e=>{dragging = row; e.dataTransfer.setData('text/plain',row.name)}
      line.ondragend = ()=>{dragging = null; $('bird').classList.remove('over')}
    }
    const label = add(line,'label','')
    label.htmlFor = 'sample-'+row.id
    add(label,'strong',row.name)
    add(label,'small',row.folder+' / '+row.type)
    if (row.note) add(line,'b',row.note)
    add(line,'span',format(row.size))
    if (tab===3) {
      const button = add(line,'button','Put Back')
      button.onclick = ()=>{trash.delete(row); draw(); $('hint').textContent = row.name+' returned to '+row.folder+'.'; $('heading').focus()}
    }
  }
  summary()
  selection()
}
function suggest(row) {
  if (!row) { $('hint').textContent = 'All available samples are selected or in Trash.'; return }
  if (row.locked) { $('hint').textContent = row.note+' · This one stays in place.'; return }
  chosen.add(row)
  navigate(row.section)
  $('hint').textContent = 'Added '+row.name+' to your review.'
  if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
    $('bird').animate([{transform:'rotate(0)'},{transform:'rotate(-12deg) scale(1.15)'},{transform:'rotate(0)'}],300)
  }
}
$('bird').onclick = ()=>suggest(samples.find(item=>active(item)&&!item.locked&&!chosen.has(item)&&!item.note))
$('bird').ondragover = e=>{ if(dragging){e.preventDefault();$('bird').classList.add('over')} }
$('bird').ondragleave = ()=>$('bird').classList.remove('over')
$('bird').ondrop = e=>{e.preventDefault();if (dragging) suggest(dragging); dragging = null}
for (const event of ['drop','dragover']) window.addEventListener(event,e=>e.preventDefault())
$('reset').onclick = ()=>{
  chosen.clear(); trash.clear(); deleted.clear(); by='type'
  $('hint').textContent = 'Tap Floppy for a suggestion or drag a sample item here.'
  navigate(0)
}
$('type').onclick = $('folder').onclick = e=>{by=e.currentTarget.id;navigate(0)}
$('search').oninput = draw
const dialog = document.querySelector('dialog')
const skipTrash = ()=>tab!==3 && $('permanent').checked && pending.every(row=>row.section===2 && !row.locked)
function reviewMode() {
  const skip = skipTrash()
  $('explain').textContent = tab===3 ? 'This includes hidden sample items. You can reset the demo to get them back.' :
    skip ? 'These sample folders will bypass Trash. Put Back won’t be available. In the app, this action is permanent.' :
    'Inspect every path, including selections from other lists. You can put these samples back later.'
  $('confirm').textContent = tab===3?'Empty Sample Trash':skip?'Delete Sample Folders':'Move to Sample Trash'
}
$('permanent').onchange = reviewMode
$('primary').onclick = ()=>{
  const empty = tab===3
  pending = [...(empty?trash:chosen)]
  $('question').textContent = empty?'Empty all sample Trash?':'Review '+format(total(pending))
  $('permanent').checked = false
  $('mode').hidden = empty || !pending.every(row=>row.section===2)
  reviewMode()
  $('paths').replaceChildren()
  for(const item of pending) add($('paths'),'li',item.folder+'/'+item.name+' · '+format(item.size))
  dialog.returnValue = 'cancel'
  dialog.showModal()
}
dialog.onclose = ()=>{
  if(dialog.returnValue!=='confirm'||!pending) {pending=null;return}
  const skip = skipTrash()
  for (const item of pending) {
    if(item.locked) continue
    if(tab===3 || skip) {trash.delete(item);chosen.delete(item);deleted.add(item)}
    else {trash.add(item);chosen.delete(item)}
  }
  $('hint').textContent = tab===3 || skip ? format(total(pending))+' recovered on the sample disk.' : 'Your samples are in Trash. Available space hasn’t changed yet.'
  pending = null
  navigate(skip ? 2 : 3)
  $('heading').focus()
}
draw()
