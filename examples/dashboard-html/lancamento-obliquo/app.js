// Lançamento oblíquo: tudo roda localmente, sem rede e sem bibliotecas.
// `window.lazec` só existe dentro do LasecSlideFlow; fora dele (abrindo o
// index.html no navegador) a tela funciona igual, só não guarda o estado.
'use strict';

(() => {
  const $ = id => document.getElementById(id);
  const angle = $('angulo');
  const speed = $('velocidade');
  const gravity = $('gravidade');
  const canvas = $('grafico');
  const context = canvas.getContext('2d');
  const format = (value, unit) =>
    `${value.toLocaleString('pt-BR', { maximumFractionDigits: 2 })} ${unit}`;

  let animation = 0;

  function physics() {
    const theta = (Number(angle.value) * Math.PI) / 180;
    const v0 = Number(speed.value);
    const g = Number(gravity.value);
    const vx = v0 * Math.cos(theta);
    const vy = v0 * Math.sin(theta);
    const flight = (2 * vy) / g;
    return { vx, vy, g, flight, range: vx * flight, height: (vy * vy) / (2 * g) };
  }

  function updateLabels() {
    $('angulo-valor').textContent = `${angle.value}°`;
    $('velocidade-valor').textContent = `${speed.value} m/s`;
  }

  function showResults(p) {
    $('alcance').textContent = format(p.range, 'm');
    $('altura').textContent = format(p.height, 'm');
    $('tempo').textContent = format(p.flight, 's');
  }

  function draw(p, progress) {
    const w = canvas.width;
    const h = canvas.height;
    const margin = 40;
    // Mesma escala nos dois eixos (a forma da parábola é real).
    const maxRange = Math.max(80, p.range * 1.1);
    const maxHeight = Math.max(30, p.height * 1.15);
    const scale = Math.min((w - 2 * margin) / maxRange,
                           (h - 2 * margin) / maxHeight);
    const X = x => margin + x * scale;
    const Y = y => h - margin - y * scale;
    const step = maxRange > 400 ? 100 : maxRange > 160 ? 20 : 10;

    context.clearRect(0, 0, w, h);
    context.strokeStyle = '#2d4356';
    context.lineWidth = 1;
    context.font = '12px Segoe UI, sans-serif';
    context.fillStyle = '#9fb3c3';
    for (let x = 0; X(x) <= w - margin / 2; x += step) {
      context.beginPath();
      context.moveTo(X(x), Y(0));
      context.lineTo(X(x), margin / 2);
      context.stroke();
      context.fillText(`${x} m`, X(x) - 10, h - margin + 16);
    }
    context.strokeStyle = '#9fb3c3';
    context.beginPath();
    context.moveTo(margin, Y(0));
    context.lineTo(w - margin / 2, Y(0));
    context.stroke();

    const tEnd = p.flight * progress;
    context.strokeStyle = '#4fc3f7';
    context.lineWidth = 3;
    context.beginPath();
    for (let i = 0; i <= 200; i++) {
      const t = (tEnd * i) / 200;
      const x = p.vx * t;
      const y = p.vy * t - (p.g * t * t) / 2;
      if (i === 0) context.moveTo(X(x), Y(y));
      else context.lineTo(X(x), Y(Math.max(0, y)));
    }
    context.stroke();

    const xNow = p.vx * tEnd;
    const yNow = Math.max(0, p.vy * tEnd - (p.g * tEnd * tEnd) / 2);
    context.fillStyle = '#ffb74d';
    context.beginPath();
    context.arc(X(xNow), Y(yNow), 7, 0, Math.PI * 2);
    context.fill();
  }

  function launch() {
    cancelAnimationFrame(animation);
    const p = physics();
    showResults(p);
    const duration = Math.min(2500, Math.max(800, p.flight * 300));
    const start = performance.now();
    const frame = now => {
      const progress = Math.min(1, (now - start) / duration);
      draw(p, progress);
      if (progress < 1) animation = requestAnimationFrame(frame);
    };
    animation = requestAnimationFrame(frame);
    saveState();
  }

  function saveState() {
    if (!window.lazec) return;
    window.lazec
      .setState({ angle: angle.value, speed: speed.value, gravity: gravity.value })
      .catch(() => {});
  }

  function preview() {
    updateLabels();
    const p = physics();
    showResults(p);
    draw(p, 1);
  }

  async function restoreState() {
    if (!window.lazec) return;
    try {
      const state = await window.lazec.getState();
      if (state && state.angle) angle.value = state.angle;
      if (state && state.speed) speed.value = state.speed;
      if (state && state.gravity) gravity.value = state.gravity;
    } catch (_) {
      // Sem ponte: segue com os valores padrão.
    }
  }

  angle.addEventListener('input', preview);
  speed.addEventListener('input', preview);
  gravity.addEventListener('change', preview);
  $('lancar').addEventListener('click', launch);

  restoreState().finally(() => {
    preview();
    document.body.dataset.ready = 'true';
  });
})();
