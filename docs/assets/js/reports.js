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
  const codes = new Set(report.results.flatMap(r=>{
    if (r.path==='direct' && r.status==='TEMPORARY' && r.http_status===400) return ['DEGRADED'];
    return [r.route,r.status==='AUTH' && r.path==='fcc'?'FCC-AUTH':r.status];
  }));
  for (const code of codes) {
    const info = $('diag-'+code);
    if (info && code!=='PASS') panel.append(el('p',info.textContent));
  }
  const chains = report.results.filter(r=>r.path==='fcc');
  if (chains.length) {
    const diagram = el('div',undefined,'routes');
    diagram.append(el('h3',tr('Observed routing','Наблюдаемые маршруты')));
    for (const r of chains) {
      const line = el('p');
      line.append(el('b',r.tier+' · '+(r.probe??report.probe)), ' → FCC → ',
        el('span',r.actual_route??tr('Unknown','Нет данных')), ' · '+(r.latency_ms??'—')+' ms',
        el('strong',' '+(r.route??'—'),r.route==='VERIFIED'?'ok':'warn'));
      if (r.route!=='VERIFIED') line.append(el('br'),tr('Expected ','Ожидалось ')+r.model,
        typeof r.route_reason==='string'?' · '+r.route_reason:'');
      diagram.append(line);
    }
    panel.append(diagram);
  }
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
const dashboard = params.get('view') === 'dashboard';
$('dashboard-link').href = '?lang=' + (ru?'ru':'en') + (dashboard?'#viewer':'&view=dashboard');
if (dashboard) {
  document.body.classList.add('dashboard');
  $('dashboard-link').textContent = tr('Back to guide','К руководству');
  document.title = tr('Analytics','Аналитика')+' · FCC Model Check';
  $('viewer').prepend(el('h1',document.title));
  for (const a of document.querySelectorAll('header nav a, #viewer a[href^="#"]')) {
    a.href = '?lang='+(ru?'ru':'en')+a.hash;
  }
}
const percentile = (rows,key,p) => {
  const values = rows.map(r=>r[key]).filter(Number.isFinite).sort((a,b)=>a-b);
  if (p===.5 && values.length && values.length%2===0) return (values[values.length/2-1]+values[values.length/2])/2;
  return values[Math.ceil(values.length*p)-1] ?? null;
};
function measure(rows) {
  const name = $('measure').value;
  if (name === 'ttft') return percentile(rows,'ttft_ms',.5);
  if (name === 'p99') return percentile(rows,'latency_ms',.99);
  if (name === 'rate') return parseFloat(numbers(rows).pass);
  return numbers(rows)[name];
}
function heatmap(reports) {
  const cells = Array.from({length:7},()=>Array.from({length:24},()=>[0,0]));
  for (const run of reports) {
    const date = new Date(run.timestamp);
    const slot = cells[(date.getUTCDay()+6)%7][date.getUTCHours()];
    slot[0] += run.results.filter(r=>r.status!=='PASS').length;
    slot[1] += run.results.length;
  }
  const days = tr('Mon Tue Wed Thu Fri Sat Sun','Пн Вт Ср Чт Пт Сб Вс').split(' ');
  const grid = makeTable(tr('Non-PASS / samples by hour · UTC','Без PASS / всего по часам · UTC'),
    ['UTC',...Array.from({length:24},(_,i)=>i)],cells.map((row,i)=>[days[i],...row.map(([bad,n])=>n?bad+'/'+n:null)]));
  grid.querySelectorAll('tbody tr').forEach((row,i)=>cells[i].forEach(([bad,n],j)=>{
    if (n) row.cells[j+1].className = bad?'hot':'cool';
  }));
  return grid;
}
function timeline(reports) {
  const label = $('measure').selectedOptions[0].text;
  const chart = el('div',undefined,'chart');
  const times = reports.map(r => Date.parse(r.timestamp));
  const start = times[0], end = times[times.length-1];
  const bins = splitBy(reports, r => Math.floor(23*(Date.parse(r.timestamp)-start)/Math.max(1,end-start)));
  const samples = bins.map(([slot,batch]) => ({slot, mean:measure(batch.flatMap(r => r.results)),
    time:new Date(batch[0].timestamp).toISOString().slice(0,19).replace('T',' ')}));
  const maximum = Math.max(1,...samples.map(s => s.mean || 0));
  for (const sample of samples) {
    if (sample.mean == null) continue;
    const bar = el('div',undefined,'bar-value');
    bar.style.gridRow = '1';
    bar.style.gridColumn = String(sample.slot+1);
    bar.dataset.slot = sample.slot;
    bar.style.height = Math.max(2,100*sample.mean/maximum)+'%';
    bar.title = sample.time+' UTC · '+sample.mean+' '+label;
    chart.append(bar);
  }
  chart.setAttribute('role','img');
  chart.setAttribute('aria-label',label);
  const panel = el('div');
  panel.append(el('h3',label), chart);
  const labels = el('div',undefined,'scale');
  labels.append(el('span',samples[0].time),el('span',tr('Scale · ','Шкала · ')+'0 – '+maximum),el('span',samples[samples.length-1].time+' UTC'));
  const values = el('details');
  values.append(el('summary',tr('Show data','Показать значения')),
    makeTable(label, ['UTC',label], samples.map(s=>[s.time,s.mean])));
  panel.append(labels, values);
  return panel;
}

let historyRuns = [];
function refreshHistory() {
  const hours = Number($('period').value);
  const cutoff = Math.max(hours ? Date.now()-hours*3600000 : -Infinity, $('from').value ? Date.parse($('from').value) : -Infinity);
  const end = $('through').value ? Date.parse($('through').value)+86400000 : Infinity;
  const matches = (id,v) => !$(id).value || $(id).value===v;
  const reports = historyRuns.filter(r => Date.parse(r.timestamp)>=cutoff && Date.parse(r.timestamp)<end)
    .map(r => ({...r,results:r.results.filter(row => matches('tier-filter',row.tier) &&
      matches('probe-filter',row.probe??r.probe) && matches('status-filter',row.status) && (!$('model').value || row.model === $('model').value)
      && (!$('path-filter').value || row.path === $('path-filter').value))})).filter(r => r.results.length);
  const panel = $('report');
  panel.replaceChildren();
  $('export').disabled = !reports.length;
  $('report-actions').hidden = !reports.length;
  $('svg').disabled = $('png').disabled = reports.length<2;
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
  if (reports.length>1) panel.append(timeline(reports),heatmap(reports));
  panel.append(makeTable(tr('Route performance','Показатели маршрутов'),
    [tr('Path','Путь'),'N','PASS','P50','P95','P99','TTFT P50',tr('Retries','Повторы'),'MISMATCH'],
    splitBy(rows,r=>r.path).map(([path,group])=>{
      const n = numbers(group);
      return [path,n.count,n.pass,n.median,n.p95,percentile(group,'latency_ms',.99),percentile(group,'ttft_ms',.5),
        group.reduce((sum,r)=>sum+Math.max(0,(r.attempts??1)-1),0),group.filter(r=>r.route==='MISMATCH').length];
    })));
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
  for (const [key,values] of [['tier',tierNames],['probe',types],['status',allowedStatus]]) {
    $(key+'-filter').replaceChildren(new Option(tr('All','Все'),''),...values.map(x=>new Option(x,x)));
  }
  $('from').value = $('through').value = '';
  $('period').value = $('path-filter').value = '';
  $('filters').hidden = $('baseline-box').hidden = false;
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
  $('report-actions').hidden = true;
  $('filters').hidden = $('baseline-box').hidden = true;
  $('baseline').value = '';
  $('comparison').replaceChildren();
  baselineGeneration++;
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
async function parseFile(file) {
  if (file.size > 10 * 1024 * 1024 || !/[.]jsonl?$/i.test(file.name)) throw Error('file');
  const text = await file.text();
  const lines = /[.]jsonl$/i.test(file.name) ? text.trim().split(/\r?\n/).filter(line => line.trim()) : [text];
  if (!lines.length || lines.length > 10000) throw Error('size');
  return lines.map(line => validate(JSON.parse(line)));
}
function comparison(before, after) {
  const summarize = runs => {
    const rows = runs.flatMap(r=>r.results);
    const n = numbers(rows);
    return [rows.length,parseFloat(n.pass),n.p95,percentile(rows,'ttft_ms',.5),
      rows.filter(r=>r.route==='MISMATCH').length];
  };
  const old = summarize(before), current = summarize(after);
  const labels = ['N','PASS %','P95 ms','TTFT P50 ms','MISMATCH'];
  const table = makeTable(tr('All probes · check sample sizes','Все проверки · учитывайте размер выборки'),
    [tr('Metric','Метрика'),tr('Before','Было'),tr('Now','Стало'),'Δ'],
    labels.map((name,i)=>{
      const a=old[i], b=current[i];
      const d = a==null || b==null ? null : +(b-a).toFixed(2);
      return [name,a,b,d==null?null:(d>0?'+':'')+d+(i===1?tr(' pp',' п.п.'):'')];
    }));
  table.querySelectorAll('tbody tr').forEach((row,i)=>{
    if (!i || old[i]==null || current[i]==null || old[i]===current[i]) return;
    const better = (current[i]>old[i]) === (i===1);
    row.cells[3].className = better?'ok':'warn';
    row.cells[3].append(better?' ✓':' ⚠');
  });
  return table;
}
let baselineGeneration=0;
$('baseline').onchange = async event=>{
  const id = ++baselineGeneration;
  const panel = $('comparison');
  panel.replaceChildren();
  try {
    const before = await parseFile(event.target.files[0]);
    if (id===baselineGeneration) panel.append(comparison(before,historyRuns));
  } catch {
    if (id===baselineGeneration) panel.textContent=tr('Invalid baseline','Ошибка чтения предыдущего файла');
  }
};
$('report-file').onchange = async event => {
  const file = event.target.files[0];
  if (!file) return;
  clearReport();
  const current = generation;
  try {
    const runs = await parseFile(file);
    if (generation !== current) return;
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

const dropZone = $('viewer').querySelector('.filebox');
dropZone.ondragover = e=>{e.preventDefault();dropZone.classList.add('dragging');};
dropZone.ondragleave = ()=>dropZone.classList.remove('dragging');
dropZone.ondrop = e=>{
  e.preventDefault();
  dropZone.classList.remove('dragging');
  $('report-file').onchange({target:e.dataTransfer});
};
$('print').onclick = ()=>window.print();
$('expand').onclick = async ()=>{
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await $('viewer').requestFullscreen();
  } catch { $('viewer').classList.toggle('expanded'); }
};
function downloadChart(blob,format) {
  if (!blob) return;
  const link=el('a');
  link.href=URL.createObjectURL(blob);
  link.download='fcc-chart.'+format;
  link.click();
  setTimeout(()=>URL.revokeObjectURL(link.href),5000);
}
async function saveChart(format) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg','svg');
  function add(tag,attrs,value) {
    const element = document.createElementNS(svg.namespaceURI,tag);
    for(const [key,v] of Object.entries(attrs)) element.setAttribute(key,v);
    if (value) element.textContent=value;
    svg.append(element);
  }
  svg.setAttribute('width',1000);
  svg.setAttribute('height',400);
  add('rect',{width:1000,height:400,fill:'#142C2A'});
  const label = (y,value)=>add('text',{x:28,y,fill:'#F0F5F3','font-size':18,'font-family':'sans-serif'},value);
  label(35,'FCC Model Check · '+$('measure').selectedOptions[0].text);
  for(const bar of document.querySelectorAll('#report .bar-value')) {
    const height=parseFloat(bar.style.height)*2.7;
    add('rect',{x:28+Number(bar.dataset.slot)*39,y:330-height,width:32,height,fill:'#C1F583'});
  }
  label(372,Array.from(document.querySelectorAll('#report .scale span'),s=>s.textContent).join('     ·     '));
  const blob = new Blob([new XMLSerializer().serializeToString(svg)],{type:'image/svg+xml'});
  if(format==='svg') return downloadChart(blob,format);
  const image=new Image();
  image.src=URL.createObjectURL(blob);
  try {
    await image.decode();
    const canvas=el('canvas');
    canvas.width=2000;
    canvas.height=800;
    canvas.getContext('2d').drawImage(image,0,0,2000,800);
    canvas.toBlob(data=>downloadChart(data,format));
  } finally { URL.revokeObjectURL(image.src); }
}
for (const format of ['svg','png']) $(format).onclick=()=>saveChart(format);
