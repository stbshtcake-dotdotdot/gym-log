import {
  calcMonthlyProgress,
  calcTotalDays,
  recommendNextPattern,
  buildPatternWorkout,
  calcExerciseGrowth,
} from './logic.js';

const STORAGE_URL_KEY = 'gym_log_gas_url';
const STORAGE_TOKEN_KEY = 'gym_log_api_token';

const state = {
  config: { monthly_goal: 8, offset_days: 60 },
  master: [],
  routines: [],
  logs: [],
  visits: [],
  activePatternId: null,
  sessionItems: [],
};

const $ = (id) => document.getElementById(id);

function showToast(msg) {
  const el = $('toast');
  el.textContent = msg;
  el.classList.remove('hidden');
  clearTimeout(showToast._timer);
  showToast._timer = setTimeout(() => el.classList.add('hidden'), 2200);
}

function getTodayStr() {
  const now = new Date();
  return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
}

function getEndpointConfig() {
  return {
    url: localStorage.getItem(STORAGE_URL_KEY) || '',
    token: localStorage.getItem(STORAGE_TOKEN_KEY) || '',
  };
}

async function fetchInitialData() {
  const { url, token } = getEndpointConfig();
  if (!url || !token) {
    renderAll();
    return;
  }
  try {
    const res = await fetch(`${url}?action=init&token=${encodeURIComponent(token)}`);
    const data = await res.json();
    if (!data.ok) throw new Error(data.error || 'auth_failed');
    state.config = { ...state.config, ...(data.config || {}) };
    state.master = data.master || [];
    state.routines = data.routines || [];
    state.logs = data.logs || [];
    state.visits = data.visits || [];
    renderAll();
  } catch (err) {
    showToast(`読込エラー: ${err.message}`);
  }
}

async function postAction(payload) {
  const { url, token } = getEndpointConfig();
  if (!url || !token) {
    showToast('先に設定タブでURLと合言葉を入力してください');
    return null;
  }
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'text/plain;charset=utf-8' },
    body: JSON.stringify({ ...payload, token }),
  });
  const data = await res.json();
  if (!data.ok) throw new Error(data.error || 'request_failed');
  return data;
}

async function sendVisit(type) {
  try {
    const data = await postAction({ action: 'visit', type, source: 'pwa' });
    if (data) {
      showToast(type === 'IN' ? `入室記録 (${data.in_time})` : `退出記録 (${data.out_time})`);
      await fetchInitialData();
    }
  } catch (err) {
    showToast(`入退室エラー: ${err.message}`);
  }
}

function startPattern(patternId) {
  state.activePatternId = patternId;
  state.sessionItems = buildPatternWorkout(patternId, state.routines, state.logs, state.master);
  $('save-bar').classList.remove('hidden');
  renderTodaySession();
  $('today-session-container').scrollIntoView({ behavior: 'smooth' });
}

function addSingleExercise(exerciseName) {
  const singleWorkout = buildPatternWorkout(
    '__SINGLE__',
    [{ pattern_id: '__SINGLE__', order: 1, exercise: exerciseName, default_sets: 3 }],
    state.logs,
    state.master
  );
  if (singleWorkout.length > 0) {
    state.sessionItems.push(singleWorkout[0]);
    if (!state.activePatternId) state.activePatternId = 'SINGLE';
    $('save-bar').classList.remove('hidden');
    renderTodaySession();
    showToast(`${exerciseName} を追加しました`);
  }
}

async function saveCurrentWorkout() {
  if (state.sessionItems.length === 0) return;
  const date = getTodayStr();
  const payloadItems = [];
  for (const block of state.sessionItems) {
    for (const s of block.sets) {
      payloadItems.push({
        date,
        exercise: block.exercise,
        set_no: s.set_no,
        weight: s.weight,
        reps: s.reps,
        pattern_id: state.activePatternId || 'CUSTOM',
        memo: '',
        is_limit: s.is_limit ? 1 : 0,
      });
    }
  }

  try {
    const data = await postAction({
      action: 'save_logs',
      date,
      pattern_id: state.activePatternId || 'CUSTOM',
      items: payloadItems,
    });
    if (data) {
      showToast(`${payloadItems.length}セットを保存しました`);
      await fetchInitialData();
    }
  } catch (err) {
    showToast(`保存エラー: ${err.message}`);
  }
}

function renderGoalAndCalendar() {
  const ym = getTodayStr().slice(0, 7);
  const goal = Number(state.config.monthly_goal || 8);
  const progress = calcMonthlyProgress(state.logs, state.visits, ym, goal);
  const totalDays = calcTotalDays(state.logs, state.config.offset_days);

  $('goal-count').textContent = `${progress.count} / ${progress.goal} 回`;
  $('goal-bar').style.width = `${progress.percent}%`;
  $('goal-remaining').textContent = progress.remaining === 0 ? '月間目標達成!' : `あと${progress.remaining}回`;
  $('total-days').textContent = `累計 ${totalDays} 日`;
  $('month-label').textContent = ym;

  const [y, m] = ym.split('-').map(Number);
  const daysInMonth = new Date(y, m, 0).getDate();
  const trainedSet = new Set(progress.dates);

  const calEl = $('calendar-grid');
  calEl.innerHTML = '';
  for (let day = 1; day <= daysInMonth; day++) {
    const dateStr = `${ym}-${String(day).padStart(2, '0')}`;
    const div = document.createElement('div');
    div.className = `cal-day${trainedSet.has(dateStr) ? ' trained' : ''}`;
    div.textContent = String(day);
    calEl.appendChild(div);
  }
}

function renderProposalAndPatterns() {
  const nextPid = recommendNextPattern(state.routines, state.logs);
  const uniquePatterns = [];
  const seen = new Set();
  for (const r of state.routines) {
    if (!seen.has(r.pattern_id)) {
      seen.add(r.pattern_id);
      uniquePatterns.push({ id: r.pattern_id, name: r.pattern_name || `${r.pattern_id}セット` });
    }
  }

  $('recommended-pattern-label').textContent = nextPid ? `推奨: ${nextPid}` : '';
  $('proposal-text').textContent =
    'エネルギーの8割を大筋群（CORE）に集中! キリのいい回数で止めず、最後の1〜2回を押し切りましょう。';

  const btnArea = $('pattern-buttons');
  btnArea.innerHTML = '';
  for (const p of uniquePatterns) {
    const btn = document.createElement('button');
    btn.className = p.id === nextPid ? 'btn-yellow' : 'btn-ghost';
    btn.textContent = `${p.name}`;
    btn.addEventListener('click', () => startPattern(p.id));
    btnArea.appendChild(btn);
  }
}

function renderTodaySession() {
  const container = $('today-session-container');
  container.innerHTML = '';
  if (state.sessionItems.length === 0) return;

  const masterMap = new Map(state.master.map((m) => [m.exercise, m]));

  state.sessionItems.forEach((block, exIdx) => {
    const mInfo = masterMap.get(block.exercise);
    const growth = calcExerciseGrowth(state.logs, block.exercise, mInfo?.direction || 'UP');
    const growthText = growth.hasHistory && growth.volumeGrowthPct !== null
      ? `初回比 ${growth.volumeGrowthPct >= 0 ? '+' : ''}${growth.volumeGrowthPct}%`
      : '初回/比較前';
    const coreBadge = block.priority === 'CORE'
      ? '<span class="badge-yellow" style="margin-right:6px;">必須大筋群</span>'
      : '<span class="growth-pill" style="margin-right:6px;">余力枠</span>';

    const card = document.createElement('div');
    card.className = 'ex-card';

    const header = document.createElement('div');
    header.className = 'ex-header';
    header.innerHTML = `
      <div>
        <div class="ex-title">${coreBadge}${block.exercise}</div>
        <div class="small-muted mt-4">${block.suggestion.badge} — ${block.suggestion.message}</div>
      </div>
      <span class="growth-pill">${growthText}</span>
    `;
    card.appendChild(header);

    block.sets.forEach((s, setIdx) => {
      const row = document.createElement('div');
      row.className = 'set-row';
      row.innerHTML = `
        <span class="small-muted">${s.set_no}</span>
        <div class="stepper">
          <button type="button" data-act="w-minus">-</button>
          <span>${s.weight}kg</span>
          <button type="button" data-act="w-plus">+</button>
        </div>
        <div class="stepper">
          <button type="button" data-act="r-minus">-</button>
          <span>${s.reps}回</span>
          <button type="button" data-act="r-plus">+</button>
        </div>
        <button type="button" class="check-btn${s.is_limit ? ' done' : ''}" title="限界まで追い込んだ">🔥</button>
        <button type="button" class="check-btn${s.done ? ' done' : ''}" title="セット完了">✓</button>
      `;

      row.querySelector('[data-act="w-minus"]').addEventListener('click', () => {
        s.weight = Math.max(0, Number((s.weight - block.stepKg).toFixed(1)));
        renderTodaySession();
      });
      row.querySelector('[data-act="w-plus"]').addEventListener('click', () => {
        s.weight = Number((s.weight + block.stepKg).toFixed(1));
        renderTodaySession();
      });
      row.querySelector('[data-act="r-minus"]').addEventListener('click', () => {
        s.reps = Math.max(1, s.reps - 1);
        renderTodaySession();
      });
      row.querySelector('[data-act="r-plus"]').addEventListener('click', () => {
        s.reps += 1;
        renderTodaySession();
      });
      row.querySelector('[title="限界まで追い込んだ"]').addEventListener('click', () => {
        state.sessionItems[exIdx].sets[setIdx].is_limit = !s.is_limit;
        state.sessionItems[exIdx].sets[setIdx].done = true;
        renderTodaySession();
      });
      row.querySelector('[title="セット完了"]').addEventListener('click', () => {
        state.sessionItems[exIdx].sets[setIdx].done = !s.done;
        renderTodaySession();
      });

      card.appendChild(row);
    });

    container.appendChild(card);
  });
}

function renderGrowthTab() {
  const listEl = $('growth-list');
  const masterMap = new Map(state.master.map((m) => [m.exercise, m]));
  const names = Array.from(new Set([
    ...state.master.map((m) => m.exercise),
    ...state.logs.map((l) => l.exercise),
  ])).filter(Boolean);

  const items = names
    .map((name) => {
      const m = masterMap.get(name);
      return { name, m, growth: calcExerciseGrowth(state.logs, name, m?.direction || 'UP') };
    })
    .filter((x) => x.growth.sessionsCount > 0)
    .sort((a, b) => (b.growth.volumeGrowthPct ?? -999) - (a.growth.volumeGrowthPct ?? -999));

  listEl.innerHTML = '';
  for (const { name, m, growth } of items) {
    const pct = growth.volumeGrowthPct ?? 0;
    const card = document.createElement('div');
    card.className = 'ex-card';
    card.innerHTML = `
      <div class="ex-header">
        <div>
          <div class="ex-title">${name}</div>
          <div class="small-muted">記録回数: ${growth.sessionsCount}日 / ${m?.direction === 'DOWN' ? 'アシスト減量変化' : '最大重量変化'}: ${growth.maxWeightGrowthPct >= 0 ? '+' : ''}${growth.maxWeightGrowthPct}%</div>
        </div>
        <span class="growth-pill">${pct >= 0 ? '+' : ''}${pct}%</span>
      </div>
      ${growth.isPlateau ? `<div class="plateau-note">停滞中（${growth.stagnantStreak + 1}回連続更新なし）→ 次回自動ステップ提案</div>` : ''}
    `;
    listEl.appendChild(card);
  }
}

function populateSingleSelect() {
  const sel = $('single-exercise-select');
  const names = Array.from(new Set([
    ...state.master.map((m) => m.exercise),
    ...state.logs.map((l) => l.exercise),
  ])).filter(Boolean);
  sel.innerHTML = names.map((n) => `<option value="${n}">${n}</option>`).join('');
}

function renderAll() {
  renderGoalAndCalendar();
  renderProposalAndPatterns();
  renderTodaySession();
  renderGrowthTab();
  populateSingleSelect();
}

document.querySelectorAll('.nav-btn').forEach((btn) => {
  btn.addEventListener('click', () => {
    document.querySelectorAll('.nav-btn').forEach((b) => b.classList.remove('active'));
    document.querySelectorAll('.tab-panel').forEach((p) => p.classList.remove('active'));
    btn.classList.add('active');
    $(btn.dataset.tab).classList.add('active');
  });
});

$('btn-check-in').addEventListener('click', () => sendVisit('IN'));
$('btn-check-out').addEventListener('click', () => sendVisit('OUT'));
$('btn-save-workout').addEventListener('click', saveCurrentWorkout);

$('btn-open-single').addEventListener('click', () => {
  populateSingleSelect();
  $('add-exercise-dialog').showModal();
});

$('btn-confirm-add-exercise').addEventListener('click', () => {
  const chosen = $('single-exercise-select').value;
  if (chosen) addSingleExercise(chosen);
  $('add-exercise-dialog').close();
});

$('btn-save-cfg').addEventListener('click', () => {
  localStorage.setItem(STORAGE_URL_KEY, $('cfg-url').value.trim());
  localStorage.setItem(STORAGE_TOKEN_KEY, $('cfg-token').value.trim());
  showToast('設定を保存しました');
  fetchInitialData();
});

const savedCfg = getEndpointConfig();
$('cfg-url').value = savedCfg.url;
$('cfg-token').value = savedCfg.token;
renderAll();
fetchInitialData();
