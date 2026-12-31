if (location.hash === '#clean') document.body.classList.add('clean')
document.querySelector('button').onclick = () => window.close()
window.onkeydown = (e) => {
  if (e.key === 'Escape') window.close()
}
