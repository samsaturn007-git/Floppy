document.addEventListener('dragover', (e) => {
  e.preventDefault()
  document.body.classList.add('over')
})
document.addEventListener('dragleave', () => document.body.classList.remove('over'))
document.addEventListener('drop', (e) => {
  e.preventDefault()
  document.body.classList.remove('over')
  window.dropFiles([...e.dataTransfer.files])
})
