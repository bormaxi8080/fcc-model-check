const theme = document.querySelector('#theme');
function setTheme(mode) {
  document.body.dataset.theme = mode;
  theme.textContent = mode === 'dark' ? 'Light theme' : 'Dark theme';
  document.querySelector('.os-brand img').src = 'assets/brand/mark-on-' + mode + '.svg';
}
theme.onclick = () => {
  const mode = document.body.dataset.theme === 'dark' ? 'light' : 'dark';
  setTheme(mode);
  try { localStorage.setItem('fcc-theme', mode); } catch {}
};
try { if (localStorage.getItem('fcc-theme') === 'light') setTheme('light'); } catch {}
