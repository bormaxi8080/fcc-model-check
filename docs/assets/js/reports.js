'use strict';
const el = (tag, text, cls) => {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  if (cls) node.className = cls;
  return node;
};
const allowedStatus = ['PASS','404','RATE-LIMIT','ERROR','INCONCLUSIVE','EOL','TEMPORARY','AUTH'];
const types = ['text','stream','tools'];
const tierNames = ['FABLE','OPUS','SONNET','HAIKU'];
const paths = ['direct','fcc'];
function validate(report) {
  if (!report || !Array.isArray(report.results) || !report.results.length ||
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
function showReports(reports, sample) {
  $('report').replaceChildren(detailsFor(reports[0]));
  $('file-status').textContent = sample ? tr('Synthetic example','Вымышленный пример') :
    tr('Processed locally. Exports include model names.','Обработано локально. Экспорт содержит имена моделей.');
  $('clear').disabled = $('export').disabled = false;
}
let generation = 0;
function clearReport() {
  generation++;
  $('report').replaceChildren();
  $('report-file').value = '';
  $('file-status').textContent = '';
  $('clear').disabled = $('export').disabled = true;
}
$('clear').onclick = clearReport;
$('sample').onclick = () => {
  clearReport();
  showReports([sampleReport()], true);
};
$('report-file').onchange = async event => {
  const file = event.target.files[0];
  if (!file) return;
  clearReport();
  const current = generation;
  try {
    if (file.size > 10 * 1024 * 1024 || !file.name.toLowerCase().endsWith('.json')) throw Error('file');
    const text = await file.text();
    if (generation !== current) return;
    showReports([validate(JSON.parse(text))], false);
  } catch {
    $('file-status').textContent = tr('Invalid report or size limit exceeded.', 'Неверный отчёт или превышен размер файла.');
  }
};
$('export').onclick = () => {
  // Only serialize our own elements and escaped text, without scripts or remote assets.
  const copy = $('report').cloneNode(true);
  const html = '<!doctype html><html lang="' + document.documentElement.lang +
    '"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<title>FCC Model Check</title><style>body{font:16px system-ui;color:#142c2a;padding:2rem}table{border-collapse:collapse}td,th{padding:.5rem;border-bottom:1px solid #ccc;text-align:left}.ok{color:#236543}.warn{color:#903d00}.table-scroll{overflow:auto}caption{text-align:left;font-weight:bold}</style>' +
    '<h1>FCC Model Check</h1>' + copy.outerHTML + '</html>';
  const link = el('a');
  link.href = URL.createObjectURL(new Blob([html], {type:'text/html;charset=utf-8'}));
  link.download = 'fcc-report.html';
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 5000);
};
