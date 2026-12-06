'use strict';

// Compensação de temperatura e pressão de vazão de gás/vapor (placa de orifício):
//   P = P0 + αP·sP/100        (pressão absoluta, sP em % do transmissor)
//   T = T0 + αT·sT/100        (temperatura absoluta, sT em %)
//   K = Tp/Pp · (A·Pp + B·Tp + C)   (condições de projeto, absolutas)
//   Qc = Q · √( P/T · K/(A·P + B·T + C) )
// Gás ideal: A = 0, B = 0, C = 1.

const KELVIN = 273.15;
const $ = (id) => document.getElementById(id);
const $$ = (sel) => Array.from(document.querySelectorAll(sel));

const fmt = (value, digits) => Number.isFinite(value)
  ? value.toLocaleString('pt-BR', { minimumFractionDigits: digits, maximumFractionDigits: digits })
  : '—';
const fmtSmart = (value) => { // poucos dígitos significativos, como nas fórmulas do slide
  if (!Number.isFinite(value)) return '—';
  const abs = Math.abs(value);
  const digits = abs === 0 ? 0 : abs >= 100 ? 2 : abs >= 10 ? 2 : abs >= 1 ? 3 : 4;
  return value.toLocaleString('pt-BR', { maximumFractionDigits: digits });
};
const num = (id) => { const v = parseFloat($(id).value); return Number.isFinite(v) ? v : 0; };
const setAll = (cls, text) => $$('.' + cls).forEach((el) => { el.textContent = text; });

let sP = 89;
let sT = 80;

function state() {
  const s = {
    q: num('q'), qp: num('qp'), tp: num('tp'), pp: num('pp'),
    pb: num('pb'), pmin: num('pmin'), ap: num('ap'), tmin: num('tmin'), at: num('at'),
    A: num('za'), B: num('zb'), C: num('zc'), sP, sT,
  };
  s.p0 = s.pmin + s.pb;
  s.t0 = s.tmin + KELVIN;
  s.ppAbs = s.pp + s.pb;
  s.tpAbs = s.tp + KELVIN;
  s.z = (p, t) => s.A * p + s.B * t + s.C;
  s.zp = s.z(s.ppAbs, s.tpAbs);
  s.k = s.ppAbs > 0 ? (s.tpAbs / s.ppAbs) * s.zp : NaN;
  s.pAt = (sig) => s.p0 + s.ap * sig / 100;
  s.tAt = (sig) => s.t0 + s.at * sig / 100;
  s.factorAt = (pSig, tSig) => {
    const p = s.pAt(pSig), t = s.tAt(tSig), z = s.z(p, t);
    const r = (p / t) * (s.k / z);
    return t > 0 && z > 0 && r >= 0 ? Math.sqrt(r) : NaN;
  };
  s.p = s.pAt(sP);
  s.t = s.tAt(sT);
  s.zNow = s.z(s.p, s.t);
  s.f = s.factorAt(sP, sT);
  s.qc = s.q * s.f;
  return s;
}

function render() {
  const s = state();

  // Etapa 1: projeto e pressão absoluta
  setAll('k-v', fmtSmart(s.k));
  $('k-val').textContent = fmt(s.k, 2);
  $('tpa').textContent = fmt(s.tpAbs, 2);
  $('ppa').textContent = fmt(s.ppAbs, 3);
  setAll('pmin-v', fmtSmart(s.pmin));
  setAll('pb-v', fmtSmart(s.pb));
  setAll('p0-v', fmtSmart(s.p0));
  setAll('ap-v', fmtSmart(s.ap));
  setAll('kp-v', fmtSmart(s.ap / 100));
  setAll('sp-v', fmt(sP, sP % 1 ? 1 : 0));
  setAll('p-v', fmt(s.p, 2));
  $('lcd').textContent = fmt(s.p - s.pb, 2);

  // Etapa 2: temperatura absoluta e compensação
  setAll('tmin-v', fmtSmart(s.tmin));
  setAll('t0-v', fmt(s.t0, 2));
  setAll('at-v', fmtSmart(s.at));
  setAll('kt-v', fmtSmart(s.at / 100));
  setAll('st-v', fmt(sT, sT % 1 ? 1 : 0));
  setAll('t-v', fmt(s.t, 2));
  setAll('tc-v', fmt(s.t - KELVIN, 1));

  // Forma final: com A = B = 0 o Z vira a constante C e entra no numerador.
  const ideal = s.A === 0 && s.B === 0 && s.C !== 0;
  const scale = ideal ? s.k / s.C : s.k;
  $('a-eq').textContent = fmtSmart(scale * s.p0);
  $('b-eq').textContent = fmtSmart(scale * s.ap / 100);
  $('zterm').textContent = ideal ? '' : ' · 1/(A·P + B·T + C)';

  const f = fmt(s.f, 3);
  $('fator').textContent = f;
  $('fator2').textContent = f;
  $('explica').innerHTML = `A vazão compensada é<br>${f} vezes a vazão lida.`;
  $('qc').textContent = `${fmt(s.q, 1)} × ${f} = ${fmt(s.qc, 1)} ton/h`;
  $('q-read').textContent = fmt(s.q, 1);
  $('qc-read').textContent = fmt(s.qc, 1);
  $('z-read').textContent = `Z = ${fmt(s.zNow, 3)} (projeto ${fmt(s.zp, 3)})`;

  // Instrumentos
  $$('.sp').forEach((el) => { if (+el.value !== sP) el.value = sP; });
  $$('.st').forEach((el) => { if (+el.value !== sT) el.value = sT; });
  setAll('sp-out', `${fmt(sP, sP % 1 ? 1 : 0)} %`);
  setAll('st-out', `${fmt(sT, sT % 1 ? 1 : 0)} %`);
  $('needle').setAttribute('transform', `rotate(${-120 + 2.4 * sP} 50 54)`);
  const h = 6 + 0.44 * sT; // coluna do termômetro
  const merc = $('mercury');
  merc.setAttribute('y', String(72 - h));
  merc.setAttribute('height', String(h + 2));

  drawChart($('chart-p'), {
    f: s.pAt, x: sP, unit: 'kgf/cm²(a)', color: '#1e5bb8', digits: 1,
  });
  drawChart($('chart-t'), {
    f: s.tAt, x: sT, unit: 'K', color: '#1e5bb8', digits: 0,
  });
  drawSpark(s);
}

function niceStep(range) {
  const raw = range / 5;
  const mag = 10 ** Math.floor(Math.log10(raw || 1));
  const n = raw / mag;
  return (n <= 1 ? 1 : n <= 2 ? 2 : n <= 5 ? 5 : 10) * mag;
}

function drawChart(canvas, { f, x, unit, color, digits }) {
  const ctx = canvas.getContext('2d');
  const W = canvas.width, H = canvas.height;
  ctx.clearRect(0, 0, W, H);
  const pad = { l: 70, r: 26, t: 34, b: 46 };
  const y0 = f(0), y1 = f(100);
  let lo = Math.min(y0, y1), hi = Math.max(y0, y1);
  if (!Number.isFinite(lo) || !Number.isFinite(hi)) return;
  if (hi - lo < 1e-9) { hi += 1; lo -= 1; }
  const step = niceStep(hi - lo);
  lo = Math.floor(lo / step) * step;
  hi = Math.ceil(hi / step) * step;
  const X = (v) => pad.l + (v / 100) * (W - pad.l - pad.r);
  const Y = (v) => H - pad.b - ((v - lo) / (hi - lo)) * (H - pad.t - pad.b);

  ctx.font = '600 20px "Segoe UI", Arial';
  ctx.fillStyle = '#14306f';
  ctx.strokeStyle = '#d5e0f2';
  ctx.lineWidth = 1.5;
  ctx.textAlign = 'right';
  ctx.textBaseline = 'middle';
  for (let v = lo; v <= hi + step / 2; v += step) {
    ctx.beginPath(); ctx.moveTo(pad.l, Y(v)); ctx.lineTo(W - pad.r, Y(v)); ctx.stroke();
    ctx.fillText(fmt(v, step < 1 ? 1 : 0), pad.l - 8, Y(v));
  }
  ctx.textAlign = 'center';
  ctx.textBaseline = 'top';
  for (let v = 0; v <= 100; v += 20) ctx.fillText(v === 100 ? '100 %' : String(v), X(v), H - pad.b + 8);
  ctx.textAlign = 'left';
  ctx.textBaseline = 'alphabetic';
  ctx.fillText(unit, 6, 22);

  ctx.strokeStyle = '#14306f';
  ctx.lineWidth = 2;
  ctx.beginPath(); ctx.moveTo(pad.l, pad.t - 6); ctx.lineTo(pad.l, H - pad.b); ctx.lineTo(W - pad.r + 6, H - pad.b); ctx.stroke();

  ctx.strokeStyle = color;
  ctx.lineWidth = 3;
  ctx.beginPath(); ctx.moveTo(X(0), Y(f(0))); ctx.lineTo(X(100), Y(f(100))); ctx.stroke();
  ctx.fillStyle = color;
  for (let v = 0; v <= 100; v += 20) { ctx.beginPath(); ctx.arc(X(v), Y(f(v)), 6, 0, 2 * Math.PI); ctx.fill(); }

  // ponto atual
  const yNow = f(x);
  ctx.setLineDash([6, 5]);
  ctx.strokeStyle = '#0d7a3f';
  ctx.lineWidth = 2;
  ctx.beginPath(); ctx.moveTo(X(x), H - pad.b); ctx.lineTo(X(x), Y(yNow)); ctx.lineTo(pad.l, Y(yNow)); ctx.stroke();
  ctx.setLineDash([]);
  ctx.fillStyle = '#0d7a3f';
  ctx.beginPath(); ctx.arc(X(x), Y(yNow), 9, 0, 2 * Math.PI); ctx.fill();
  ctx.fillStyle = '#fff';
  ctx.beginPath(); ctx.arc(X(x), Y(yNow), 4, 0, 2 * Math.PI); ctx.fill();
  ctx.font = '700 21px "Segoe UI", Arial';
  ctx.fillStyle = '#0d7a3f';
  ctx.textAlign = X(x) > W * 0.6 ? 'right' : 'left';
  ctx.fillText(fmt(yNow, digits), X(x) + (X(x) > W * 0.6 ? -14 : 14), Y(yNow) - 14);
}

function drawSpark(s) {
  const pts = [];
  let lo = Infinity, hi = -Infinity;
  for (let v = 0; v <= 100; v += 5) {
    const y = s.factorAt(sP, v);
    pts.push([v, y]);
    if (Number.isFinite(y)) { lo = Math.min(lo, y); hi = Math.max(hi, y); }
  }
  if (!Number.isFinite(lo)) { $('spark').setAttribute('points', ''); return; }
  if (hi - lo < 1e-9) { hi += 0.01; lo -= 0.01; }
  const X = (v) => 20 + v * 2.64;
  const Y = (y) => 140 - ((y - lo) / (hi - lo)) * 96;
  $('spark').setAttribute('points',
    pts.filter((p) => Number.isFinite(p[1])).map((p) => `${X(p[0]).toFixed(1)},${Y(p[1]).toFixed(1)}`).join(' '));
  const dot = $('spark-dot');
  dot.setAttribute('cx', X(sT).toFixed(1));
  dot.setAttribute('cy', Number.isFinite(s.f) ? Y(s.f).toFixed(1) : '-20');
}

// Etapas
function showPage(n) {
  $('page1').hidden = n !== 1;
  $('page2').hidden = n !== 2;
}
$$('.step').forEach((b) => b.addEventListener('click', () => showPage(+b.dataset.page)));
document.addEventListener('keydown', (e) => {
  if (e.target instanceof HTMLInputElement) return;
  if (e.key === 'ArrowRight' || e.key === 'PageDown') showPage(2);
  if (e.key === 'ArrowLeft' || e.key === 'PageUp') showPage(1);
});

$$('.sp').forEach((el) => el.addEventListener('input', () => { sP = +el.value; render(); }));
$$('.st').forEach((el) => el.addEventListener('input', () => { sT = +el.value; render(); }));
$$('input[type=number]').forEach((el) => el.addEventListener('input', render));

// Escala o palco 1280x720 para a área disponível (o slide).
// A WebView do slide pode mudar de tamanho sem disparar "resize"; por isso
// a área visível é observada diretamente.
function fit() {
  const root = document.documentElement;
  const w = root.clientWidth || window.innerWidth;
  const h = root.clientHeight || window.innerHeight;
  if (!w || !h) return;
  const stage = $('stage');
  const k = Math.min(w / 1280, h / 720);
  stage.style.transform = `scale(${k})`;
  stage.style.left = `${(w - 1280 * k) / 2}px`;
  stage.style.top = `${(h - 720 * k) / 2}px`;
}
window.addEventListener('resize', fit);
window.addEventListener('load', fit);
if ('ResizeObserver' in window) new ResizeObserver(fit).observe(document.documentElement);
fit();
render();
if (location.hash === '#2') showPage(2);
