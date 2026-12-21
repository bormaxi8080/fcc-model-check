'use strict';
const scenario = $('scenario');
function render(example) {
  const table = document.createElement('table');
  table.setAttribute('aria-label', tr('Simulated checks', 'Примеры проверок'));
  const header = table.createTHead().insertRow();
  for (const label of [tr('Tier','Уровень'), 'NIM', 'FCC', tr('Route','Путь')]) {
    const th = document.createElement('th');
    th.textContent = label;
    header.append(th);
  }
  const body = table.createTBody();
  const good = value => ['PASS','VERIFIED'].includes(value);
  for (const tier of ['FABLE','OPUS','SONNET','HAIKU']) {
    const row = body.insertRow();
    row.insertCell().textContent = tier;
    const values = example.all || tier === 'SONNET'
      ? [example.direct, example.fcc, example.route] : ['PASS','PASS','VERIFIED'];
    for (const value of values) {
      const cell = row.insertCell();
      cell.textContent = value;
      cell.className = good(value) ? 'ok' : 'warn';
    }
  }
  const note = document.createElement('p');
  note.textContent = tr('Exit ', 'Код ') + example.exit + ' · ' + tr(example.hint, example.hintRu);
  $('result').replaceChildren(table, note);
  $('demo-flags').textContent = example.flag ? ' ' + example.flag : '';
  for (const key of ['direct','fcc','route']) {
    const item = $(key + '-state');
    item.textContent = example[key];
    item.className = good(example[key]) ? 'ok' : 'warn';
  }
  $('advice').textContent = note.textContent;
  const link = new URL(location.href);
  link.searchParams.set('demo', example.id);
  link.hash = 'terminal';
  $('share').href = link.href;
}
loadData('scenarios').then(examples => {
  examples.forEach(e => scenario.add(new Option(tr(e.name, e.nameRu), e.id)));
  scenario.onchange = () => render(examples[scenario.selectedIndex]);
  scenario.selectedIndex = Math.max(0, examples.findIndex(e => e.id === params.get('demo')));
  scenario.disabled = false;
  scenario.onchange();
}).catch(() => { $('result').textContent = tr('Examples unavailable.', 'Примеры недоступны.'); });
