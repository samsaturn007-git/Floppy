document.addEventListener('dragover', (e) => {
  e.preventDefault()
  const count = [...e.dataTransfer.items].filter((x) => x.kind === 'file').length
  document.querySelector('span').textContent =
    count > 20
      ? 'Choose up to 20 files'
      : count
        ? 'Review ' + count + (count === 1 ? ' item' : ' items')
        : 'Drop for Quick Actions'
  document.body.classList.add('over')
})
document.addEventListener('dragleave', () => {
  document.body.classList.remove('over')
  document.querySelector('span').textContent = 'Drop for Quick Actions'
})
document.addEventListener('drop', (e) => {
  e.preventDefault()
  document.body.classList.remove('over')
  document.querySelector('span').textContent = 'Drop for Quick Actions'
  window.dropFiles([...e.dataTransfer.files])
})
