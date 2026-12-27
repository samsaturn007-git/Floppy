'use strict'
const guides = document.getElementById('guides')
const search = document.getElementById('filter')
const chapters = floppyGuides.map(({id,title,text})=>{
  const row = document.createElement('details')
  row.id = id
  const heading = document.createElement('summary')
  heading.textContent = title
  const description = document.createElement('p')
  description.textContent = text
  row.append(heading,description)
  guides.appendChild(row)
  return row
})
function filterGuides() {
  const words = search.value.toLowerCase().split(/\s+/).filter(Boolean)
  let count = 0
  for(const chapter of chapters) {
    chapter.hidden = !words.every(word=>chapter.textContent.toLowerCase().includes(word))
    chapter.open = !!words.length && !chapter.hidden
    if(!chapter.hidden) count++
  }
  document.getElementById('count').textContent = count ? count+' of '+chapters.length+' guides':'No matching guides. Try a shorter phrase.'
}
function showGuide() {
  const section = chapters.find(chapter=>'#'+chapter.id===location.hash)
  if(!section) return
  search.value = ''
  filterGuides()
  section.open = true
  section.scrollIntoView()
}
search.addEventListener('input',filterGuides)
window.addEventListener('hashchange',showGuide)
filterGuides()
showGuide()
document.getElementById('mail').addEventListener('submit',e=>{
  e.preventDefault()
  const subject = document.getElementById('subject').value
  const body = document.getElementById('message').value
  location.href = 'mailto:samsaturn007@gmail.com?subject='+encodeURIComponent('[Floppy] '+subject)+'&body='+encodeURIComponent(body)
})
