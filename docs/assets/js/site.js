'use strict';
const $ = id => document.getElementById(id);
const params = new URLSearchParams(location.search);
const ru = params.get('lang') === 'ru';
const tr = (en, russian) => ru ? russian : en;
document.documentElement.lang = tr('en', 'ru');
if (ru) {
  for (const el of document.querySelectorAll('[data-ru]')) el.textContent = el.dataset.ru;
  $('language').textContent = 'EN';
  $('language').lang = 'en';
}
function languageLink() {
  const target = new URL(location.href);
  target.searchParams.set('lang', tr('ru', 'en'));
  $('language').href = target.href;
}
languageLink();
window.addEventListener('hashchange', languageLink);

const scheme = matchMedia('(prefers-color-scheme: light)');
let preference;
try { preference = localStorage.getItem('fcc-theme'); } catch {}
function applyTheme() {
  const mode = preference || (scheme.matches ? 'light' : 'dark');
  document.body.dataset.theme = mode;
  $('system-theme').setAttribute('aria-pressed',String(!preference));
  $('theme').textContent = mode === 'dark' ? tr('Light theme', 'Светлая') : tr('Dark theme', 'Тёмная');
  document.querySelector('.os-brand img').src = 'assets/brand/mark-on-' + mode + '.svg';
}
$('theme').onclick = () => {
  preference = document.body.dataset.theme === 'dark' ? 'light' : 'dark';
  try { localStorage.setItem('fcc-theme', preference); } catch {}
  applyTheme();
};
$('system-theme').onclick = () => {
  preference = null;
  try { localStorage.removeItem('fcc-theme'); } catch {}
  applyTheme();
};
scheme.addEventListener('change', applyTheme);
applyTheme();

for (const block of document.querySelectorAll('pre')) {
  const button = document.createElement('button');
  button.type = 'button';
  button.className = 'os-button copy';
  button.textContent = tr('Copy', 'Копировать');
  button.onclick = async () => {
    try {
      await navigator.clipboard.writeText(block.querySelector('code').textContent);
      button.textContent = tr('Copied', 'Готово');
    } catch { button.textContent = tr('Copy manually', 'Скопируйте вручную'); }
    setTimeout(() => { button.textContent = tr('Copy', 'Копировать'); }, 2000);
  };
  block.before(button);
}

const form = $('command');
for (const name of ['structured','system','conversation','unicode','parallel-tools','long-context']) {
  form.elements.namedItem('probe').add(new Option(name,'--capability '+name));
}
$('setup').onchange = () => {
  Array.from($('setup-steps').children).forEach((item,i)=>item.hidden=i!==$('setup').selectedIndex);
};
$('setup').onchange();
let flagHelp = [];
function build() {
  const inputs = form.elements;
  const mode = inputs.namedItem('mode').value;
  const watch = mode==='--watch', bench=mode==='--benchmark';
  inputs.runs.disabled = !bench;
  inputs.seconds.disabled = inputs.latency.disabled = !watch;
  inputs['dry-run'].disabled = !!mode && !bench;
  if (inputs['dry-run'].disabled) inputs['dry-run'].checked=false;
  const dry = inputs['dry-run'].checked;
  const path = inputs.namedItem('path').value;
  for (const [name, disabled] of [['require-route', path === '--direct-only'], ['history', dry || (!!mode && !watch && mode!=='--explain')]]) {
    inputs[name].disabled = disabled;
    if (disabled) inputs[name].checked = false;
  }
  const data = new FormData(form);
  const tiers = data.getAll('tier');
  const args = [];
  const profile = data.get('profile');
  if (profile) args.push('--profile',profile);
  if (mode) args.push(mode);
  if (bench) args.push('--runs',data.get('runs'));
  if (watch) {
    args.push(data.get('seconds'));
    if (data.get('latency')) args.push('--max-latency',data.get('latency'));
  }
  if (ru && ['--interactive','--explain','--troubleshoot'].includes(mode)) args.push('--lang','ru');
  if ((profile && !/^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$/.test(profile)) || !form.checkValidity() ||
      (bench && !data.get('runs')) || (watch && !data.get('seconds'))) {
    $('output').textContent = '';
    form.querySelector('.copy').disabled = true;
    $('budget').textContent=tr('Check profile and numbers','Проверьте профиль и числа');
    return;
  }
  if (['--interactive','--check-keys'].includes(mode)) {
    if (mode==='--check-keys' && tiers.length===1) args.push('--tier',tiers[0]);
    $('output').textContent = ['./fcc-model-check.sh',...args].join(' ');
    $('budget').textContent = mode==='--interactive'?tr('Choose in terminal','Выбор в терминале'):
      tr('One tier, up to 16 requests. Defaults to Haiku.','Один уровень, до 16 запросов. По умолчанию Haiku.');
    form.querySelector('.copy').disabled=false;
    $('explain').textContent='';
    return;
  }
  if (tiers.length < 4) args.push('--tier', tiers.join(','));
  if (path) args.push(path);
  if (data.get('probe')) args.push(data.get('probe'));
  for (const flag of ['strict','require-route','parallel','json','dry-run']) {
    if (data.has(flag)) args.push('--' + flag);
  }
  if (data.has('history')) args.push('--history', '"$HOME/.fcc/'+(profile?'profiles/'+profile+'/':'')+'checks.jsonl"');
  const n = (bench ? Number(data.get('runs')) : 1) * tiers.length * (path ? 1 : 2) * (data.get('probe') === '--all-probes' ? 3 : 1);
  $('budget').textContent = !n ? tr('Select a tier.', 'Выберите уровень.') :
    (dry ? tr('Offline preview · ', 'Без сети · ') : '') + n + tr(' initial requests before retries', ' запросов без учёта повторов');
  $('output').textContent = n ? ['./fcc-model-check.sh', ...args].join(' ') : '';
  form.querySelector('.copy').disabled = !n;
  $('explain').textContent = flagHelp.filter(([f]) => args.includes(f))
    .map(([f,en,r]) => f + ' — ' + tr(en,r)).join(' · ');
}
form.oninput = form.onchange = build;
form.onsubmit = event => event.preventDefault();
build();

async function loadData(name) {
  const response = await fetch('data/' + name + '.json');
  if (!response.ok) throw Error(name);
  return response.json();
}
const search = $('search');
const reference = $('reference');
Promise.all(['reference','reference.ru','flags','manuals'].map(loadData)).then(([items, translations, flags, manuals]) => {
  flagHelp = flags;
  build();
  for (const [title, description, russian] of items.concat(flags)) {
    const item = document.createElement('details');
    item.id = 'ref-' + title.toLowerCase().replace(/^--/,'').replaceAll(' ', '-');
    if ($(item.id)) item.id='ref-option-'+item.id.slice(4);
    const label = document.createElement('summary');
    label.textContent = title;
    const text = document.createElement('p');
    const defaults = description.split('Default — ')[1];
    text.textContent = tr(description, russian || translations[title] +
      (defaults ? ' · По умолчанию — ' + defaults : ''));
    const link = document.createElement('a');
    link.href = '#' + item.id;
    link.textContent = tr('Link to entry', 'Ссылка на пункт');
    item.append(label, text, link);
    reference.append(item);
  }
  search.oninput = () => {
    const query = search.value.trim().toLowerCase();
    $('doc-results').replaceChildren();
    if (query) {
      for (const file of manuals) {
        const at = file.text.toLowerCase().indexOf(query);
        if (at<0) continue;
        const link=document.createElement('a');
        link.href='https://github.com/bormaxi8080/fcc-model-check/blob/main/'+file.name;
        link.textContent=file.name+' · …'+file.text.slice(Math.max(0,at-28),at+64)+'…';
        $('doc-results').append(link);
      }
      for (const entry of document.querySelectorAll('main section[id]:not(#guide):not(#viewer)')) {
        const text = entry.textContent.replace(/\\s+/g,' ');
        const i = text.toLowerCase().indexOf(query);
        if (i<0) continue;
        const a = document.createElement('a');
        a.textContent = entry.querySelector('h2')?.textContent + ' · …'+text.slice(Math.max(i-28,0),i+64)+'…';
        a.href = '#'+entry.id;
        $('doc-results').append(a);
      }
    }
    let count = $('doc-results').childElementCount;
    for (const item of reference.children) {
      item.hidden = !item.textContent.toLowerCase().includes(query);
      if (!item.hidden) count++;
    }
    $('matches').textContent = count ? tr('Entries · ', 'Найдено · ') + count : tr('No matches', 'Совпадений нет');
  };
  function openEntry() {
    const entry = $(location.hash.slice(1));
    if (entry?.parentElement === reference) {
      search.value = '';
      search.oninput();
      entry.open = true;
      entry.scrollIntoView();
    }
  }
  search.oninput();
  openEntry();
  window.addEventListener('hashchange', openEntry);
}).catch(() => { $('matches').textContent = tr('See README on GitHub.', 'Смотрите README на GitHub.'); });

loadData('releases').then(entries => {
  $('version').textContent = 'v' + entries[0].version;
  for (const entry of entries) {
    const details = document.createElement('details');
    const summary = document.createElement('summary');
    summary.textContent = 'v' + entry.version + ' · ' + entry.date;
    const notes = document.createElement('p');
    notes.textContent = entry.notes.replace(/^### /gm, '').replace(/^- /gm, '• ').replaceAll(String.fromCharCode(96), '');
    notes.lang = 'en';
    const permalink=document.createElement('a');
    details.id = 'v'+entry.version;
    permalink.href = '?lang='+(ru?'ru':'en')+'&view=releases#'+details.id;
    permalink.textContent=tr('Permanent link','Постоянная ссылка');
    details.append(summary, notes, permalink);
    details.open = entry === entries[0];
    $('releases').append(details);
    if ('#'+details.id===location.hash) {
      details.open=true;
      details.scrollIntoView();
    }
  }
}).catch(() => { $('releases').textContent = tr('See GitHub.', 'Смотрите GitHub.'); });

loadData('advice').then(items => {
  const fixes = {AUTH:'--direct-only --check-config','FCC-AUTH':'--fcc-only --doctor',
    'RATE-LIMIT':'--dry-run',EOL:'--list-models','404':'--list-models',MISMATCH:'--fcc-only --doctor',
    UNVERIFIED:'--doctor --require-route',INCONCLUSIVE:'--dry-run',SLOW:'--stats 24h'};
  items.SLOW = ['Compare P95 and retries before repeating a live check.','Сравните P95 и повторы перед новым запросом.'];
  const symptoms = {SLOW:tr('Slow requests','Медленные ответы'),TEMPORARY:tr('No response','Нет ответа'),
    INCONCLUSIVE:tr('Empty or unexpected answer','Пустой или неожиданный ответ')};
  for (const [code,labels] of Object.entries(items)) {
    const line = document.createElement('p');
    line.id = 'diag-' + code;
    line.textContent = code + ' · ' + tr(...labels);
    if (code!=='PASS') $('symptom').add(new Option(symptoms[code]||code,code));
    $('diagnostic-list').append(line);
    if (code!=='PASS') $('symptom').lastElementChild.dataset.fix=fixes[code]||'--doctor';
    if (location.hash === '#' + line.id) {
      $('symptom').value=code;
      line.scrollIntoView();
    }
  }
  showSolution();

});

function showSolution(){
  const code = $('symptom').value;
  if (!code) return;
  $('solution').textContent = $('diag-'+code).textContent;
  $('remedy').textContent = './fcc-model-check.sh '+($('symptom').selectedOptions[0].dataset.fix||'--doctor');
}
$('symptom').onchange = showSolution;

$('all-releases').href='?lang='+(ru?'ru':'en')+'&view=releases';
if (params.get('view')==='releases') {
  document.body.classList.add('archive-view');
  const heading = document.createElement('h1');
  heading.textContent='FCC Model Check';
  $('changes').prepend(heading);
  for (const a of document.querySelectorAll('header nav a')) a.href='?lang='+(ru?'ru':'en')+a.hash;
  $('all-releases').href='?lang='+(ru?'ru':'en');
  $('all-releases').textContent=tr('Home','На главную');
}
if ('serviceWorker' in navigator && location.protocol==='https:') {
  navigator.serviceWorker.register('./sw.js').catch(()=>console.warn('Offline mode unavailable'));
}
