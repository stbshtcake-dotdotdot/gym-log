export function calcMonthlyProgress(logs, visits, yearMonth, goal = 8) {
  const days = new Set();
  for (const row of logs || []) {
    const d = String(row.date || '').slice(0, 10);
    if (d.startsWith(yearMonth)) days.add(d);
  }
  for (const row of visits || []) {
    const d = String(row.date || '').slice(0, 10);
    if (d.startsWith(yearMonth)) days.add(d);
  }
  const count = days.size;
  const safeGoal = Number(goal || 8);
  const remaining = Math.max(0, safeGoal - count);
  const percent = safeGoal > 0 ? Math.min(100, Math.round((count / safeGoal) * 100)) : 100;
  return { count, goal: safeGoal, remaining, percent, dates: Array.from(days).sort() };
}

export function calcTotalDays(logs, offsetDays = 0) {
  const uniqueDates = new Set(
    (logs || []).map((r) => String(r.date || '').slice(0, 10)).filter(Boolean)
  );
  return Number(offsetDays || 0) + uniqueDates.size;
}

export function recommendNextPattern(routines, logs) {
  const patternIds = Array.from(new Set((routines || []).map((r) => r.pattern_id).filter(Boolean)));
  if (patternIds.length === 0) return null;

  const sortedLogs = [...(logs || [])]
    .filter((l) => l.pattern_id && patternIds.includes(l.pattern_id))
    .sort((a, b) => String(b.date || '').localeCompare(String(a.date || '')));

  if (sortedLogs.length === 0) return patternIds[0];

  const lastPatternId = sortedLogs[0].pattern_id;
  const currentIdx = patternIds.indexOf(lastPatternId);
  return patternIds[(currentIdx + 1) % patternIds.length];
}

export function getLatestExerciseSession(logs, exerciseName) {
  const matched = (logs || []).filter((l) => l.exercise === exerciseName);
  if (matched.length === 0) return null;

  const latestDate = matched.reduce(
    (max, cur) => (String(cur.date || '') > String(max || '') ? cur.date : max),
    matched[0].date
  );
  const sets = matched
    .filter((l) => l.date === latestDate)
    .sort((a, b) => Number(a.set_no) - Number(b.set_no))
    .map((l) => ({
      set_no: Number(l.set_no),
      weight: Number(l.weight),
      reps: Number(l.reps),
      is_limit: Number(l.is_limit || 0) === 1,
    }));

  return { date: latestDate, sets };
}

export function evaluateProgression(latestSession, masterItem, isPlateau = false) {
  if (!latestSession || latestSession.sets.length === 0) {
    return {
      type: 'first',
      badge: '初回',
      message: 'フォーム確認しつつ限界の1回手前まで',
      prefillSets: null,
    };
  }

  const minReps = Number(masterItem?.min_reps || 8);
  const maxReps = Number(masterItem?.max_reps || 12);
  const stepKg = Number(masterItem?.step_kg || 4.5);
  const isAssistDown = String(masterItem?.direction || 'UP').toUpperCase() === 'DOWN';
  const isCore = String(masterItem?.priority || 'SUB').toUpperCase() === 'CORE';

  const sets = latestSession.sets;
  const baseWeight = isAssistDown
    ? Math.min(...sets.map((s) => s.weight))
    : Math.max(...sets.map((s) => s.weight));

  const allCleared = sets.every((s) => s.reps >= maxReps);

  if (allCleared) {
    const nextWeight = isAssistDown
      ? Math.max(0, Number((baseWeight - stepKg).toFixed(1)))
      : Number((baseWeight + stepKg).toFixed(1));

    const prefillSets = sets.map((s) => ({
      set_no: s.set_no,
      weight: nextWeight,
      reps: minReps,
      is_limit: false,
      done: false,
    }));

    return {
      type: 'level_up',
      nextWeight,
      badge: isAssistDown ? `アシスト減 ${nextWeight}kg` : `負荷UP ${nextWeight}kg`,
      message: isAssistDown
        ? `前回${maxReps}回達成! 補助を${nextWeight}kgに減らして自重負荷UP`
        : `前回${maxReps}回達成! 今日は${nextWeight}kg（${minReps}回〜）へ自動ステップUP`,
      prefillSets,
    };
  }

  if (isPlateau && isCore && !isAssistDown) {
    const frontierWeight = Number((baseWeight + stepKg).toFixed(1));
    const prefillSets = sets.map((s, idx) => ({
      set_no: s.set_no,
      weight: idx === 0 ? frontierWeight : s.weight,
      reps: idx === 0 ? 6 : s.reps,
      is_limit: false,
      done: false,
    }));

    return {
      type: 'frontier',
      nextWeight: frontierWeight,
      badge: `1セット目開拓 ${frontierWeight}kg`,
      message: `停滞打破! 1セット目だけ${frontierWeight}kg(5〜6回)に挑戦し、2〜3セット目は${baseWeight}kgで追い込む`,
      prefillSets,
    };
  }

  const prefillSets = sets.map((s, idx) => ({
    set_no: s.set_no,
    weight: s.weight,
    reps: idx === sets.length - 1 ? s.reps + 1 : s.reps,
    is_limit: false,
    done: false,
  }));

  return {
    type: 'plus_one',
    nextWeight: baseWeight,
    badge: `${baseWeight}kg / 合計+1回狙い`,
    message: 'キリのいい回数で止めず、最後のセットを前回+1回まで押し切る',
    prefillSets,
  };
}

export function calcExerciseGrowth(logs, exerciseName, direction = 'UP') {
  const matched = (logs || []).filter((l) => l.exercise === exerciseName);
  if (matched.length === 0) {
    return {
      hasHistory: false,
      sessionsCount: 0,
      volumeGrowthPct: null,
      maxWeightGrowthPct: null,
      stagnantStreak: 0,
      isPlateau: false,
    };
  }

  const isAssistDown = String(direction).toUpperCase() === 'DOWN';
  const byDate = new Map();
  for (const row of matched) {
    const d = String(row.date || '').slice(0, 10);
    if (!d) continue;
    if (!byDate.has(d)) byDate.set(d, { date: d, volume: 0, peakWeight: isAssistDown ? Infinity : 0 });
    const entry = byDate.get(d);
    const w = Number(row.weight) || 0;
    const r = Number(row.reps) || 0;
    entry.volume += w * r;
    entry.peakWeight = isAssistDown ? Math.min(entry.peakWeight, w) : Math.max(entry.peakWeight, w);
  }

  const sessions = Array.from(byDate.values()).sort((a, b) => a.date.localeCompare(b.date));
  const baseline = sessions[0];
  const latest = sessions[sessions.length - 1];

  if (sessions.length < 2) {
    return {
      hasHistory: false,
      sessionsCount: 1,
      baseline,
      latest,
      volumeGrowthPct: 0,
      maxWeightGrowthPct: 0,
      stagnantStreak: 0,
      isPlateau: false,
    };
  }

  const volumeGrowthPct = baseline.volume > 0
    ? Math.round((((isAssistDown ? baseline.volume - latest.volume : latest.volume - baseline.volume)) / baseline.volume) * 1000) / 10
    : null;
  const maxWeightGrowthPct = baseline.peakWeight > 0 && Number.isFinite(baseline.peakWeight) && Number.isFinite(latest.peakWeight)
    ? Math.round((((isAssistDown ? baseline.peakWeight - latest.peakWeight : latest.peakWeight - baseline.peakWeight)) / baseline.peakWeight) * 1000) / 10
    : null;

  let stagnantStreak = 0;
  for (let i = sessions.length - 1; i >= 1; i--) {
    const noProgress = isAssistDown
      ? sessions[i].volume >= sessions[i - 1].volume
      : sessions[i].volume <= sessions[i - 1].volume;
    if (noProgress) {
      stagnantStreak++;
    } else {
      break;
    }
  }

  return {
    hasHistory: true,
    sessionsCount: sessions.length,
    baseline,
    latest,
    volumeGrowthPct,
    maxWeightGrowthPct,
    stagnantStreak,
    isPlateau: stagnantStreak >= 2,
  };
}

export function buildPatternWorkout(patternId, routines, logs, master) {
  const masterMap = new Map((master || []).map((m) => [m.exercise, m]));
  const items = (routines || [])
    .filter((r) => r.pattern_id === patternId)
    .sort((a, b) => Number(a.order) - Number(b.order));

  return items.map((item) => {
    const latest = getLatestExerciseSession(logs, item.exercise);
    const masterItem = masterMap.get(item.exercise) || null;
    const growth = calcExerciseGrowth(logs, item.exercise, masterItem?.direction || 'UP');
    const suggestion = evaluateProgression(latest, masterItem, growth.isPlateau);
    const defaultSets = Number(item.default_sets || 3);

    const sets = suggestion.prefillSets
      ? suggestion.prefillSets
      : Array.from({ length: defaultSets }, (_, idx) => ({
          set_no: idx + 1,
          weight: 0,
          reps: Number(masterItem?.min_reps || 10),
          is_limit: false,
          done: false,
        }));

    return {
      exercise: item.exercise,
      part: masterItem?.part || '',
      priority: masterItem?.priority || 'SUB',
      stepKg: Number(masterItem?.step_kg || 4.5),
      lastDate: latest?.date || null,
      suggestion,
      sets,
    };
  });
}
