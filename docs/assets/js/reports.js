'use strict';
const el = (tag, text, cls) => {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  if (cls) node.className = cls;
  return node;
};
const allowedStatus = ['PASS','404','RATE-LIMIT','ERROR','INCONCLUSIVE','EOL','TEMPORARY','AUTH'];
const types = ['text', 'stream', 'tools', 'structured', 'unicode', 'system', 'conversation', 'parallel-tools', 'long-context'];
const tierNames = ['FABLE','OPUS','SONNET','HAIKU'];
const paths = ['direct','fcc'];
function validate(report) {
  if (!report || (report.schema_version !== undefined && report.schema_version !== "1.0") || !Array.isArray(report.results) || !report.results.length ||
      report.results.length > 24 || ![0,1,2].includes(report.exit_code) ||
      typeof report.timestamp !== 'string' || !Number.isFinite(Date.parse(report.timestamp)) ||
      typeof report.version !== 'string' || !/^\d+\.\d+\.\d+$/.test(report.version) ||
      ![...types,'all'].includes(report.probe)) throw Error('report');
  for (const row of report.results) {
    if (!row || !tierNames.includes(row.tier) || !paths.includes(row.path) ||
        !allowedStatus.includes(row.status) || !types.includes(row.probe ?? report.probe) ||
        ![null, 'VERIFIED','UNVERIFIED','MISMATCH'].includes(row.route) ||
        typeof row.model !== 'string' || row.model.length > 512 ||
        (row.actual_route != null && (typeof row.actual_route !== 'string' || row.actual_route.length > 512)) ||
        ['latency_ms','total_ms','ttft_ms','attempts'].some(k =>
          row[k] != null && (!Number.isSafeInteger(row[k]) || row[k] < 0))) throw Error('row');
  }
  return report;
}
function makeTable(title, labels, values) {
  const wrap = el('div', undefined, 'table-scroll');
  wrap.tabIndex = 0;
  wrap.setAttribute('role','region');
  wrap.setAttribute('aria-label',title);
  const table = el('table');
  table.createCaption().textContent = title;
  const head = table.createTHead().insertRow();
  labels.forEach(label => head.append(el('th', label)));
  const body = table.createTBody();
  for (const cells of values) {
    const row = body.insertRow();
    cells.forEach(value => {
      const cell = row.insertCell();
      cell.textContent = value ?? '—';
      if (['PASS','VERIFIED'].includes(value)) cell.className = 'ok';
      else if (allowedStatus.includes(value) || ['MISMATCH','UNVERIFIED'].includes(value)) cell.className = 'warn';
    });
  }
  wrap.append(table);
  return wrap;
}
function detailsFor(report) {
  const panel = el('div');
  panel.append(el('h3', tr('Exit ', 'Код ') + report.exit_code + ' · v' + report.version),
    el('p', new Date(report.timestamp).toISOString()));
  panel.append(makeTable(tr('Probe results · ms','Результаты · мс'), [
    tr('Tier','Уровень'),tr('Path','Путь'),tr('Probe','Тип'),tr('Status','Статус'),tr('Route','Маршрут'),
    tr('Last','Последний'),tr('Total','Всего'),'TTFT',tr('Attempts','Попытки'),tr('Expected','Ожидалось'),tr('Actual','Фактически')
  ], report.results.map(r => [r.tier,r.path,r.probe ?? report.probe,r.status,r.route,
    r.latency_ms,r.total_ms,r.ttft_ms,r.attempts,r.model,r.actual_route])));
  return panel;
}
function sampleReport(time = Date.now()) {
  const results = tierNames.flatMap((tier,i) => paths.map((path,j) => {
    const mismatch = i === 2 && j === 1;
    const model = 'nvidia_nim/example/' + tier.toLowerCase();
    return {tier, path, model, probe:'text', status:mismatch?'ERROR':'PASS',
      route:j ? (mismatch?'MISMATCH':'VERIFIED') : null,
      actual_route:j ? (mismatch?'nvidia_nim/example/fallback':model) : null,
      attempts:1, latency_ms:820-i*170+j*100, total_ms:850-i*170+j*100};
  }));
  return {version:'1.7.0',timestamp:new Date(time).toISOString(),probe:'text',exit_code:1,results};
}
function numbers(rows) {
  const times = rows.map(r => r.latency_ms).filter(Number.isFinite).sort((a,b) => a-b);
  const n = times.length;
  const pct = count => (100 * count / rows.length).toFixed(1) + '%';
  const pass = rows.filter(r => r.status === 'PASS').length;
  return {pass:pct(pass), count:rows.length,
    mean:n ? Math.round(times.reduce((a,b) => a+b, 0)/n) : null,
    median:n ? (times[Math.floor((n-1)/2)] + times[Math.floor(n/2)])/2 : null,
    p95:n ? times[Math.ceil(n*0.95)-1] : null};
}
function splitBy(rows, key) {
  const groups = new Map();
  for (const row of rows) {
    const id = key(row);
    if (!groups.has(id)) groups.set(id, []);
    groups.get(id).push(row);
  }
  return Array.from(groups.entries());
}
function timeline(reports) {
  const chart = el('div',undefined,'chart');
  const times = reports.map(r => Date.parse(r.timestamp));
  const start = times[0], end = times[times.length-1];
  const bins = splitBy(reports, r => Math.floor(23*(Date.parse(r.timestamp)-start)/Math.max(1,end-start)));
  const samples = bins.map(([slot,batch]) => ({slot, mean:numbers(batch.flatMap(r => r.results)).mean,
    time:new Date(batch[0].timestamp).toISOString().slice(0,19).replace('T',' ')}));
  const maximum = Math.max(1,...samples.map(s => s.mean || 0));
  for (const sample of samples) {
    if (sample.mean == null) continue;
    const bar = el('div',undefined,'bar-value');
    bar.style.gridRow = '1';
    bar.style.gridColumn = String(sample.slot+1);
    bar.style.height = Math.max(2,100*sample.mean/maximum)+'%';
    bar.title = sample.time+' UTC · '+sample.mean+' ms';
    chart.append(bar);
  }
  chart.setAttribute('role','img');
  chart.setAttribute('aria-label',tr('Average latency per time interval','Средняя задержка за интервал'));
  const panel = el('div');
  panel.append(el('h3',tr('Latency over time · ms','Задержка по времени · мс')), chart);
  const labels = el('div',undefined,'scale');
  labels.append(el('span',samples[0].time),el('span',tr('Scale · ','Шкала · ')+'0 – '+maximum+' ms'),el('span',samples[samples.length-1].time+' UTC'));
  const values = el('details');
  values.append(el('summary',tr('Show data','Показать значения')),
    makeTable(tr('Average of final attempts','Среднее по последним попыткам'), ['UTC','ms'], samples.map(s=>[s.time,s.mean])));
  panel.append(labels, values);
  return panel;
}

let historyRuns = [];
function refreshHistory() {
  const hours = Number($('period').value);
  const cutoff = hours ? Date.now() - hours*3600000 : -Infinity;
  const reports = historyRuns.filter(r => Date.parse(r.timestamp)>=cutoff)
    .map(r => ({...r,results:r.results.filter(row => (!$('model').value || row.model === $('model').value)
      && (!$('path-filter').value || row.path === $('path-filter').value))})).filter(r => r.results.length);
  const panel = $('report');
  panel.replaceChildren();
  $('export').disabled = !reports.length;
  if (!reports.length) {
    panel.append(el('p',tr('No results for these filters.', 'По этим фильтрам нет данных.')));
    return;
  }
  const rows = reports.flatMap(r => r.results.map(row => ({...row, probe:row.probe ?? r.probe})));
  const stat = numbers(rows);
  const cards = el('div',undefined,'metrics');
  for (const [name,value] of [[tr('Probes','Проверки'),stat.count],[tr('Pass rate','Успешно'),stat.pass],
    [tr('Mean · ms','Среднее · мс'),stat.mean],['P50 · ms',stat.median],['P95 · ms',stat.p95]]) {
    const card = el('div');
    card.append(el('span',name),el('strong',value ?? '—'));
    cards.append(card);
  }
  panel.append(cards,el('p',tr('Pass rate is the share of sampled probes that passed. Timings use the last attempt.',
    'Доступность показана как доля успешных проверок. Время относится к последней попытке.')));
  if (reports.length>1) panel.append(timeline(reports));
  const grouped = splitBy(rows, r => JSON.stringify([r.model,r.tier,r.path,r.probe]));
  panel.append(makeTable(tr('Model comparison','Сравнение моделей'),
    [tr('Model','Модель'),tr('Tier','Уровень'),tr('Path','Путь'),tr('Probe','Тип'),'N','PASS','AVG (ms)','P50','P95','AUTH','429','MISMATCH'],
    grouped.map(([id, group]) => {
      const m = numbers(group);
      return [...JSON.parse(id),m.count,m.pass,m.mean,m.median,m.p95,
        group.filter(r=>r.status==='AUTH').length, group.filter(r=>r.status==='RATE-LIMIT').length,
        group.filter(r=>r.route==='MISMATCH').length];
    })));
  const dist = el('div',undefined,'os-cards');
  for (const [key, title] of [['status',tr('Status distribution','Распределение статусов')],['route',tr('FCC routes','Маршруты FCC')]]) {
    const group = key === 'route' ? rows.filter(r=>r.path==='fcc') : rows;
    if (!group.length) continue;
    dist.append(makeTable(title,[tr('Result','Результат'),'N','%'],
      splitBy(group,r=>r[key] ?? '—').map(([k,v])=>[k,v.length,(v.length*100/group.length).toFixed(1)])));
  }
  panel.append(dist,el('h3',tr('Latest matching run','Последний подходящий запуск')),detailsFor(reports[reports.length-1]));
}
function showReports(reports,sample) {
  historyRuns = reports.sort((a,b)=>Date.parse(a.timestamp)-Date.parse(b.timestamp));
  const models = [...new Set(reports.flatMap(r=>r.results.map(row=>row.model)))];
  $('model').replaceChildren(new Option(tr('All models','Все модели'),''), ...models.filter(Boolean).map(m=>new Option(m,m)));
  $('period').value = $('path-filter').value = '';
  $('filters').hidden = false;
  $('clear').disabled = false;
  $('file-status').textContent = (sample ? tr('Example','Пример') : tr('Local file','Локальный файл')) +
    ' · ' + reports.length + tr(' runs. Export includes model names.', ' запусков. Экспорт содержит имена моделей.');
  refreshHistory();
}
$('filters').onchange = refreshHistory;
let generation = 0;
function clearReport() {
  generation++;
  historyRuns = [];
  $('filters').hidden = true;
  $('model').replaceChildren();
  $('report').replaceChildren();
  $('report-file').value = '';
  $('file-status').textContent = '';
  $('clear').disabled = $('export').disabled = true;
}
$('clear').onclick = clearReport;
$('sample').onclick = () => {
  clearReport();
  const examples = Array.from({length: 24}, (_, i) => {
    const report = sampleReport(Date.now() - (23-i)*3*3600000);
    for (const row of report.results) {
      const delta = Math.round(90*Math.sin(i*0.75)) + (i === 17 ? 500 : 0);
      row.latency_ms += delta;
      row.total_ms += delta;
      if (i % 6 !== 5 && row.route === 'MISMATCH') {
        row.route = 'VERIFIED';
        row.actual_route = row.model;
        row.status = 'PASS';
        report.exit_code = 0;
      }
    }
    return report;
  });
  showReports(examples, true);
};
$('report-file').onchange = async event => {
  const file = event.target.files[0];
  if (!file) return;
  clearReport();
  const current = generation;
  try {
    if (file.size > 10 * 1024 * 1024 || !/[.]jsonl?$/i.test(file.name)) throw Error('file');
    const text = await file.text();
    if (generation !== current) return;
    const lines = /[.]jsonl$/i.test(file.name) ? text.trim().split(/\r?\n/).filter(line => line.trim()) : [text];
    if (!lines.length || lines.length > 10000) throw Error('size');
    const runs = lines.map(line => validate(JSON.parse(line)));
    showReports(runs, false);
  } catch {
    $('file-status').textContent = tr('Invalid report or size limit exceeded.', 'Неверный отчёт или превышен размер файла.');
  }
};
$('export').onclick = () => {
  // Only serialize our own elements and escaped text, without scripts or remote assets.
  const copy = $('report').cloneNode(true);
  copy.prepend(el('p', $('file-status').textContent + ' · ' + Array.from($('filters').querySelectorAll('select'), field => field.selectedOptions[0].text).join(' · ')));
  const html = '<!doctype html><html lang="' + document.documentElement.lang +
    '"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<title>FCC Model Check</title><style>body{font:16px system-ui;color:#142c2a;padding:2rem}table{border-collapse:collapse}td,th{padding:.5rem;border-bottom:1px solid #ccc;text-align:left}.ok{color:#236543}.warn{color:#903d00}.chart{display:grid;grid-template-columns:repeat(24,1fr);height:160px;align-items:end;gap:3px}.bar-value{background:#236543}.metrics,.scale{display:flex;justify-content:space-between;flex-wrap:wrap}.metrics strong{display:block}.table-scroll{overflow:auto}caption{text-align:left;font-weight:bold}</style>' +
    '<h1>FCC Model Check</h1>' + copy.outerHTML + '</html>';
  const link = el('a');
  link.href = URL.createObjectURL(new Blob([html], {type:'text/html;charset=utf-8'}));
  link.download = 'fcc-report.html';
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 5000);
};
