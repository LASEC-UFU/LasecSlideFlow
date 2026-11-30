/* global Office, PowerPoint */
(() => {
  const $ = (id) => document.getElementById(id);
  const QUIZ_OPTION = /^quiz_([a-z0-9_.-]+)\s*=\s*(.*)$/i;
  let localUrl = localStorage.getItem('lasec.localService') || 'http://localhost:8080';
  let capabilities = { features: {} };
  let activeSlideId = null;
  let slideShapes = [];

  const notify = (message) => {
    const el = $('notice');
    el.textContent = message;
    el.classList.add('show');
    setTimeout(() => el.classList.remove('show'), 3200);
  };

  const setConnection = (ok, message) => {
    $('connectionDot').className = `dot ${ok ? 'ok' : 'error'}`;
    $('connectionText').textContent = message;
  };

  const api = async (path, options = {}) => {
    const response = await fetch(`${localUrl.replace(/\/$/, '')}${path}`, {
      ...options,
      headers: { 'Content-Type': 'application/json', ...(options.headers || {}) },
    });
    if (!response.ok) throw new Error(`Serviço local respondeu ${response.status}`);
    return response.json();
  };

  function parseMarker(description) {
    const lines = String(description || '').split(/\r?\n/);
    const markerIndex = lines.findIndex((line) => /^\s*\{QUIZ(?:\s*[:;|][^{}]*)?\}\s*$/i.test(line));
    if (markerIndex < 0) return null;
    const values = {};
    for (const line of lines.slice(markerIndex + 1)) {
      const option = line.match(QUIZ_OPTION);
      if (option) values[option[1].toLowerCase().replace(/[.-]/g, '_')] = option[2].trim();
    }
    return values;
  }

  function withoutMarker(description) {
    const lines = String(description || '').split(/\r?\n/);
    if (!parseMarker(description)) return lines.join('\n').trim();
    return lines.filter((line) => !/^\s*\{QUIZ(?:\s*[:;|][^{}]*)?\}\s*$/i.test(line) && !QUIZ_OPTION.test(line)).join('\n').trim();
  }

  function decodeQuiz(description) {
    const marker = parseMarker(description);
    const encoded = marker?.data;
    if (!encoded) return null;
    try {
      const base64 = encoded.replace(/-/g, '+').replace(/_/g, '/');
      const binary = atob(base64.padEnd(Math.ceil(base64.length / 4) * 4, '='));
      const bytes = Uint8Array.from(binary, (character) => character.charCodeAt(0));
      const value = JSON.parse(new TextDecoder().decode(bytes));
      if (value.schemaVersion !== 1) return null;
      return value;
    } catch (_) { return null; }
  }

  function encodeQuiz(value, originalDescription) {
    const bytes = new TextEncoder().encode(JSON.stringify(value));
    let binary = '';
    bytes.forEach((byte) => { binary += String.fromCharCode(byte); });
    const encoded = btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
    const marker = `{QUIZ}\nquiz_data=${encoded}`;
    const accessibleText = withoutMarker(originalDescription);
    return accessibleText ? `${accessibleText}\n${marker}` : marker;
  }

  function showShapeConfiguration(shapeId) {
    const shape = slideShapes.find((item) => item.id === shapeId);
    if (!shape) return;
    const marker = parseMarker(shape.altTextDescription);
    const quiz = decodeQuiz(shape.altTextDescription) || {};
    $('quizEnabled').checked = marker !== null;
    $('quizBadge').textContent = marker ? 'Configurado neste objeto' : 'Não configurado';
    $('question').value = quiz.question || '';
    ['A', 'B', 'C', 'D'].forEach((key, index) => { $(`choice${key}`).value = quiz.choices?.[index] || ''; });
    $('answer').value = Number.isInteger(quiz.correctIndex) ? String(quiz.correctIndex) : '0';
    $('score').value = quiz.points ?? 1;
    $('showFeedback').checked = quiz.showFeedback !== false;
    $('quizDuration').value = quiz.durationSeconds ?? 30;
    $('developerMode').checked = quiz.developerMode === true;
    $('startOnFirstResponse').checked = quiz.startOnFirstResponse === true;
  }

  async function readSelectedSlide(context) {
    const slides = context.presentation.slides;
    slides.load('items/id');
    const selectedSlides = context.presentation.getSelectedSlides();
    selectedSlides.load('items/id');
    await context.sync();
    activeSlideId = selectedSlides.items[0]?.id || slides.items[0]?.id || null;
    $('presentationContext').textContent = `${slides.items.length} slides · ${activeSlideId ? 'slide atual identificado' : 'nenhum slide selecionado'}`;

    slideShapes = [];
    const select = $('quizObject');
    select.replaceChildren();
    if (activeSlideId) {
      const slide = slides.getItem(activeSlideId);
      const shapes = slide.shapes;
      shapes.load('items/id,items/name,items/type,items/altTextDescription');
      const selectedShapes = context.presentation.getSelectedShapes();
      selectedShapes.load('items/id');
      await context.sync();
      slideShapes = shapes.items.map((shape) => ({
        id: shape.id,
        name: shape.name || shape.type,
        altTextDescription: shape.altTextDescription || '',
      }));
      const selectedId = selectedShapes.items[0]?.id;
      for (const shape of slideShapes) {
        const option = document.createElement('option');
        option.value = shape.id;
        option.textContent = shape.name;
        select.appendChild(option);
      }
      if (slideShapes.length) {
        select.value = slideShapes.some((shape) => shape.id === selectedId) ? selectedId : slideShapes[0].id;
      } else {
        const option = document.createElement('option');
        option.value = '';
        option.textContent = 'Este slide não contém objetos';
        select.appendChild(option);
        $('quizBadge').textContent = 'Sem objeto';
      }
    }

    if (select.value) showShapeConfiguration(select.value);
  }

  async function refreshContext() {
    try {
      await PowerPoint.run(readSelectedSlide);
    } catch (error) {
      $('presentationContext').textContent = `Não foi possível ler a apresentação: ${error.message}`;
    }
  }

  async function connect() {
    localUrl = $('serverUrl').value.trim().replace(/\/$/, '');
    localStorage.setItem('lasec.localService', localUrl);
    try {
      const health = await api('/api/health');
      capabilities = await api('/api/capabilities');
      setConnection(true, `${health.service} conectado`);
      const enabled = Object.entries(capabilities.features || {}).filter(([, value]) => value).map(([name]) => name);
      $('connectionHint').textContent = `API ${health.apiVersion} · recursos ativos: ${enabled.join(', ') || 'nenhum'}`;
      $('resetQuiz').disabled = !capabilities.features?.reset;
      await refreshSession();
    } catch (error) {
      capabilities = { features: {} };
      setConnection(false, 'Serviço local indisponível');
      $('connectionHint').textContent = `${error.message}. Abra o LasecSlideFlow Desktop no modo presencial e tente novamente.`;
      $('sessionState').textContent = 'Sem conexão com a sessão.';
    }
  }

  async function saveQuiz() {
    const shape = slideShapes.find((item) => item.id === $('quizObject').value);
    if (!shape) return notify('Selecione um objeto neste slide ou insira uma forma no PowerPoint.');
    if (!$('quizEnabled').checked) return notify('Ative a opção “Este objeto abre um Quiz” para salvar.');
    const choices = ['A', 'B', 'C', 'D'].map((key) => $(`choice${key}`).value.trim());
    if (!$('question').value.trim()) return notify('Escreva o enunciado do Quiz.');
    if (choices.filter(Boolean).length < 2) return notify('Preencha ao menos duas alternativas.');
    const quiz = {
      schemaVersion: 1,
      type: 'multichoice',
      question: $('question').value.trim(),
      choices,
      correctIndex: Number($('answer').value) || 0,
      points: Math.max(0, Number($('score').value) || 0),
      showFeedback: $('showFeedback').checked,
      durationSeconds: Math.max(0, Number($('quizDuration').value) || 0),
      developerMode: $('developerMode').checked,
      startOnFirstResponse: $('startOnFirstResponse').checked,
    };
    const description = encodeQuiz(quiz, shape.altTextDescription);
    await PowerPoint.run(async (context) => {
      const selectedSlide = context.presentation.slides.getItem(activeSlideId);
      const selectedShape = selectedSlide.shapes.getItem(shape.id);
      selectedShape.altTextDescription = description;
      await context.sync();
    });
    shape.altTextDescription = description;
    $('quizBadge').textContent = 'Configurado neste objeto';
    notify('Quiz completo salvo dentro do PPTX; o marcador não aparece no slide.');
  }

  async function removeQuiz() {
    const shape = slideShapes.find((item) => item.id === $('quizObject').value);
    if (!shape || !parseMarker(shape.altTextDescription)) return notify('O objeto selecionado não tem configuração de Quiz.');
    const description = withoutMarker(shape.altTextDescription);
    await PowerPoint.run(async (context) => {
      context.presentation.slides.getItem(activeSlideId).shapes.getItem(shape.id).altTextDescription = description;
      await context.sync();
    });
    shape.altTextDescription = description;
    $('quizEnabled').checked = false;
    $('quizBadge').textContent = 'Não configurado';
    $('question').value = '';
    ['A', 'B', 'C', 'D'].forEach((key) => { $(`choice${key}`).value = ''; });
    notify('Configuração de Quiz removida deste objeto.');
  }

  const escapeHtml = (value) => String(value).replace(/[&<>"']/g, (char) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]);

  async function refreshSession() {
    try {
      capabilities = await api('/api/capabilities');
      $('resetQuiz').disabled = !capabilities.features?.reset;
    } catch (_) {
      return;
    }
    if (!capabilities.features?.participants) return;
    try {
      const [state, students, scores] = await Promise.all([api('/api/state'), api('/api/students'), api('/api/scores')]);
      $('sessionState').textContent = `Quiz: ${state.quizTitle || 'Sessão local'} · questão ${Number(state.currentPage || 0) + 1} · status: ${state.status || 'indisponível'}`;
      $('participantsList').innerHTML = (students.students || []).map((name) => `<li>${escapeHtml(name)}</li>`).join('') || '<li class="muted">Ninguém conectado ainda.</li>';
      $('scoresList').innerHTML = (scores.scores || []).map((score) => `<li>${escapeHtml(score.studentName || 'Participante')}: ${Number(score.score || 0)} pontos</li>`).join('') || '<li class="muted">Sem respostas registradas.</li>';
    } catch (error) {
      $('sessionState').textContent = error.message;
    }
  }

  async function resetSession() {
    if (!capabilities.features?.reset) return notify('Reinício de sessão indisponível.');
    if (!confirm('Reiniciar a sessão e limpar o estado atual do Quiz?')) return;
    await api('/api/reset', { method: 'POST', body: '{}' });
    notify('Sessão reiniciada.');
    await refreshSession();
  }

  function openParticipants() {
    window.open(`${localUrl.replace(/\/$/, '')}/`, '_blank', 'noopener,noreferrer');
    notify('Página dos participantes aberta no navegador.');
  }

  Office.onReady(async (info) => {
    if (info.host !== Office.HostType.PowerPoint) {
      $('presentationContext').textContent = 'Este painel deve ser aberto no PowerPoint.';
      return;
    }
    $('serverUrl').value = localUrl;
    $('quizObject').addEventListener('change', () => showShapeConfiguration($('quizObject').value));
    document.querySelectorAll('.tab').forEach((button) => button.addEventListener('click', () => {
      document.querySelectorAll('.tab').forEach((item) => item.classList.toggle('active', item === button));
      document.querySelectorAll('.panel').forEach((panel) => panel.classList.toggle('hidden', panel.id !== button.dataset.panel));
    }));
    $('connectButton').onclick = connect;
    $('refreshContext').onclick = refreshContext;
    $('saveQuiz').onclick = () => saveQuiz().catch((error) => notify(error.message));
    $('removeQuiz').onclick = () => removeQuiz().catch((error) => notify(error.message));
    $('refreshSession').onclick = refreshSession;
    $('resetQuiz').onclick = () => resetSession().catch((error) => notify(error.message));
    $('openParticipants').onclick = openParticipants;
    setConnection(false, 'Clique em Conectar para iniciar');
    $('connectionHint').textContent = 'Abra o LasecSlideFlow Desktop. Na primeira conexão, permita o acesso do painel ao serviço local.';
    await refreshContext();
    setInterval(refreshSession, 5000);
  });
})();
