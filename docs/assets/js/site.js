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

for (const block of document.querySelectorAll('pre')) {
  const button = document.createElement('button');
  button.className = 'os-button';
  button.textContent = 'Copy';
  button.onclick = async () => {
    try {
      await navigator.clipboard.writeText(block.querySelector('code').textContent);
      button.textContent = 'Copied';
    } catch { button.textContent = 'Select and copy manually'; }
    setTimeout(() => { button.textContent = 'Copy'; }, 2500);
  };
  block.before(button);
}
const search = document.querySelector('#search');
const matches = document.querySelector('#matches');
fetch('data/reference.json').then(response => response.json()).then(items => {
  const reference = document.querySelector('#reference');
  for (const [title, description] of items) {
    const item = document.createElement('details');
    const label = document.createElement('summary');
    label.textContent = title;
    const text = document.createElement('p');
    text.textContent = description;
    item.append(label, text);
    reference.append(item);
  }
  search.oninput = () => {
    const query = search.value.trim().toLowerCase();
    let count = 0;
    for (const item of reference.children) {
      item.hidden = !item.textContent.toLowerCase().includes(query);
      if (!item.hidden) count++;
    }
    matches.textContent = count ? count + ' entries' : 'No matches. Try a shorter search.';
  };
  search.oninput();
}).catch(() => { matches.textContent = 'Reference unavailable. Use the GitHub link below.'; });

fetch('data/releases.json').then(response => response.json()).then(entries => {
  document.querySelector('#version').textContent = 'v' + entries[0].version;
  const releases = document.querySelector('#releases');
  for (const entry of entries) {
    const details = document.createElement('details');
    const summary = document.createElement('summary');
    summary.textContent = 'v' + entry.version + ' · ' + entry.date;
    const notes = document.createElement('p');
    notes.textContent = entry.notes.replace(/^### /gm, '').replace(/^- /gm, '• ').replaceAll(String.fromCharCode(96), '');
    details.append(summary, notes);
    details.open = entry === entries[0];
    releases.append(details);
  }
}).catch(() => { document.querySelector('#releases').textContent = 'See the full history on GitHub.'; });
