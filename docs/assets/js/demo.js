const scenario = document.querySelector('#scenario');
const result = document.querySelector('#result');

function render(example) {
  const table = document.createElement('table');
  const header = table.createTHead().insertRow();
  for (const label of ['Tier', 'NIM', 'FCC', 'Route']) {
    const th = document.createElement('th');
    th.textContent = label;
    header.append(th);
  }
  const body = table.createTBody();
  for (const tier of ['FABLE', 'OPUS', 'SONNET', 'HAIKU']) {
    const row = body.insertRow();
    row.insertCell().textContent = tier;
    const values = example.all || tier === 'SONNET'
      ? [example.direct, example.fcc, example.route] : ['PASS', 'PASS', 'VERIFIED'];
    for (const value of values) {
      const cell = row.insertCell();
      cell.textContent = value;
      cell.className = ['PASS', 'VERIFIED'].includes(value) ? 'ok' : 'warn';
    }
  }
  const note = document.createElement('p');
  note.textContent = 'Exit ' + example.exit + ' · ' + example.hint;
  result.replaceChildren(table, note);
}

fetch('data/scenarios.json').then(response => response.json()).then(examples => {
  examples.forEach((example, i) => scenario.add(new Option(example.name, i)));
  scenario.onchange = () => render(examples[scenario.selectedIndex]);
  scenario.disabled = false;
  render(examples[0]);
}).catch(() => { result.textContent = 'Examples unavailable. See the troubleshooting guide below.'; });
