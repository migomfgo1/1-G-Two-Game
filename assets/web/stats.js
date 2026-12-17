(() => {
  'use strict';

  const conditions = {
    time: { question: 'Do I win more in the morning?', a: 'Morning', b: 'Evening' },
    length: { question: 'Do I win more in short sessions?', a: '60 min or less', b: 'Over 60 min' },
    team: { question: 'Do I win more on a team?', a: 'On a team', b: 'Solo' },
    warmup: { question: 'Do I win more after a warm-up?', a: 'Warm-up', b: 'No warm-up' },
  };

  const outcomes = new Set(['win', 'draw', 'loss']);
  const weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  function winRate(wins, count) {
    return count ? Math.round(100 * wins / count) : null;
  }

  function summary(sessions) {
    let minutes = 0;
    let wins = 0;
    let scored = 0;
    for (const session of sessions) {
      minutes += session.minutes;
      if (outcomes.has(session.result)) scored++;
      if (session.result === 'win') wins++;
    }
    return { count: sessions.length, minutes, winRate: winRate(wins, scored) };
  }

  function week(sessions, today = new Date()) {
    const days = new Map();
    const cursor = new Date(today);
    // Keep calendar dates local even when a daylight-saving transition intervenes.
    cursor.setHours(12, 0, 0, 0);
    cursor.setDate(cursor.getDate() - 6);
    for (let i = 0; i < 7; i++) {
      const month = String(cursor.getMonth() + 1).padStart(2, '0');
      const day = String(cursor.getDate()).padStart(2, '0');
      const date = `${cursor.getFullYear()}-${month}-${day}`;
      days.set(date, { date, label: weekdays[cursor.getDay()], minutes: 0, count: 0 });
      cursor.setDate(cursor.getDate() + 1);
    }
    for (const session of sessions) {
      const day = days.get(session.date);
      if (day) {
        day.minutes += session.minutes;
        day.count++;
      }
    }
    return Array.from(days.values());
  }

  function validSession(session) {
    if (!session || !outcomes.has(session.result) ||
        typeof session.game !== 'string' || !session.game.trim() ||
        !Number.isInteger(session.minutes) || session.minutes <= 0 ||
        !/^\d{4}-\d{2}-\d{2}$/.test(session.date) ||
        !/^([01]\d|2[0-3]):[0-5]\d$/.test(session.time)) return false;
    const date = new Date(session.date);
    return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === session.date;
  }

  function groupFor(session, kind) {
    if (kind === 'time') {
      if (session.time < '12:00') return 'a';
      if (session.time >= '18:00') return 'b';
    } else if (kind === 'length') {
      return session.minutes <= 60 ? 'a' : 'b';
    } else if (kind === 'team' || kind === 'warmup') {
      if (typeof session[kind] === 'boolean') return session[kind] ? 'a' : 'b';
    }
    return null;
  }

  function experiment(sessions, config) {
    const game = config.game.trim().toLowerCase();
    const eligible = sessions.filter(session =>
      validSession(session) && session.date >= config.start &&
      (!game || session.game.trim().toLowerCase() === game)
    );
    eligible.sort((left, right) =>
      left.date.localeCompare(right.date) || left.time.localeCompare(right.time)
    );

    // Each group keeps its earliest half of the target, regardless of input order.
    const a = { count: 0, winRate: null };
    const b = { count: 0, winRate: null };
    const groups = { a, b };
    const wins = { a: 0, b: 0 };
    for (const session of eligible) {
      const key = groupFor(session, config.kind);
      if (!key || groups[key].count >= config.target / 2) continue;
      groups[key].count++;
      if (session.result === 'win') wins[key]++;
    }
    a.winRate = winRate(wins.a, a.count);
    b.winRate = winRate(wins.b, b.count);
    const total = a.count + b.count;
    const difference = a.count && b.count ? a.winRate - b.winRate : null;
    return { a, b, total, complete: total === config.target, difference };
  }

  window.DiaryStats = { summary, week, experiment, conditions };
})();
