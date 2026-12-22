(() => {
  'use strict';

  const { summary, week, experiment, conditions } = window.DiaryStats;
  const photos = window.DiaryPhotos;
  const key = 'apex.diary.v1';
  const page = document.getElementById('page');
  const overlay = document.getElementById('overlay');
  const sheet = document.getElementById('sheet');
  const app = document.getElementById('app');
  const actions = document.getElementById('actions');
  const nav = app.querySelector('nav');
  const tablet = matchMedia('(min-width: 700px) and (min-height: 540px)');
  const masthead = document.createElement('header');
  const tabs = {
    home: ['My stats', 'session', 'Add session'],
    journal: ['Journal', 'session', 'Add session'],
    lab: ['Lab', 'experiment', 'New hypothesis'],
    rules: ['Rules', 'rule', 'Add rule'],
  };
  const outcomes = { win: 'Win', loss: 'Loss', draw: 'Draw', none: 'No score' };
  const symbols = {
    plus: '<path d="M12 4v16M4 12h16"/>',
    close: '<path d="m5 5 14 14m0-14L5 19"/>',
    filter: '<path d="M2 7h3m6 0h11M2 17h11m6 0h3"/><circle cx="8" cy="7" r="3"/><circle cx="16" cy="17" r="3"/>',
    info: '<circle cx="12" cy="12" r="10"/><path d="M12 16v-5m0-4h.01"/>',
    sun: '<circle cx="12" cy="12" r="5"/><path d="M12 1v2m0 18v2M1 12h2m18 0h2M4 4l1.5 1.5m13 13L20 20M4 20l1.5-1.5m13-13L20 4"/>',
    moon: '<path d="M21 14A9 9 0 0 1 10 3a9 9 0 1 0 11 11Z"/>',
    arrow: '<path d="m9 6 6 6-6 6"/>',
    edit: '<path d="m4 15 13-13 5 5L9 20l-7 2Z M14 5l5 5"/>',
    check: '<path d="m4 12 5 5L20 6"/>',
    book: '<path d="M4 5a2 2 0 0 1 2-2h13v18H6a2 2 0 0 1-2-2Zm0 14a2 2 0 0 1 2-2h13M9 7h6"/>',
    bookmark: '<path d="M5 4a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v17l-7-5-7 5Z"/>',
  };
  const icon = name => `<svg aria-hidden="true" viewBox="0 0 24 24">${symbols[name]}</svg>`;
  const safe = value => String(value ?? '').replace(/[&<>"']/g, ch =>
    ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[ch]);
  const pad = number => String(number).padStart(2, '0');
  const localDay = (date = new Date()) => `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
  const dayName = date => new Date(date + 'T12:00:00').toLocaleDateString('en-US', {
    day: 'numeric', month: 'long', year: date.slice(0, 4) === localDay().slice(0, 4) ? undefined : 'numeric',
  });
  const percent = rate => rate === null ? '—' : rate + '%';
  const duration = minutes => minutes < 60 ? minutes + ' min' :
    Math.floor(minutes / 60) + ' hr' + (minutes % 60 ? ' ' + minutes % 60 + ' min' : '');
  const match = (a, b) => a.toLowerCase() === b.toLowerCase();
  const uniqueGames = items => Array.from(new Map(items.map(item => [item.game.toLowerCase(), item.game])).values())
    .sort((a, b) => a.localeCompare(b, 'en'));

  let tab = 'home';
  let filter = '';
  let chart = 'minutes';
  const kinds = Object.keys(conditions);
  let lab = {
    defaultKind: 'time',
    defaultTarget: 20,
    targetOptions: [10, 20, 40, 60, 100],
    questions: Object.fromEntries(kinds.map(kind => [kind, conditions[kind].question])),
  };
  let suggestions = [];
  let selectedIdea;
  const currentIdea = () => selectedIdea ?? lab.defaultKind;
  const descriptions = {
    time: 'Compare your win rate before noon and from 6 PM onward.',
    length: 'Compare sessions of an hour or less with longer sessions.',
    team: 'Compare your win rate on a team and solo.',
    warmup: 'Compare sessions with and without a warm-up.',
  };
  let storageError = false;
  let previousFocus;
  let data = { sessions: [], experiments: [], rules: [] };
  try {
    const saved = localStorage.getItem(key);
    if (saved !== null) {
      const loaded = JSON.parse(saved);
      if (!Object.keys(data).every(list => Array.isArray(loaded[list]))) throw Error('Invalid diary');
      data = loaded;
    }
  } catch {
    storageError = true;
  }

  const brand = `<div class="brand">${safe(document.title)}<i></i><i></i></div>`;

  // Move the existing controls when a window crosses the tablet breakpoint.
  // The dialog lives outside #app, so a resize never discards an open draft.
  function layout() {
    app.classList.toggle('tablet', tablet.matches);
    if (tablet.matches) {
      masthead.innerHTML = brand;
      masthead.append(nav, actions);
      app.prepend(masthead);
    } else {
      masthead.remove();
      app.append(actions, nav);
    }
    render();
  }

  function header() {
    const filterable = tab === 'home' || tab === 'journal';
    const defaultLabel = filterable ? 'All games' : 'How it works';
    const label = filterable && filter ? filter : tablet.matches ? defaultLabel : '';
    const tool = `<button class="tool" data-action="${filterable ? 'filter' : 'help'}"
        aria-label="${filterable ? 'Filter by game' : 'Help'}">
        ${label ? `<span>${safe(label)}</span>` : ''}${icon(filterable ? 'filter' : 'info')}
      </button>`;
    return `${tablet.matches ? '' : `<header>${brand}${tool}</header>`}
      <div class="hero">
        <b aria-hidden="true">07</b>
        <div class="art"><img src="cars.jpg" alt="" draggable="false"></div>
        <h1>${tabs[tab][0]}</h1>
        ${tablet.matches ? tool : ''}
      </div>`;
  }

  function overview(items) {
    const stats = summary(items);
    const days = week(items);
    const max = Math.max(...days.map(day => day[chart]));
    const isTime = chart === 'minutes';
    const step = Math.ceil((max || (isTime ? 60 : 4)) / 4);
    const hours = stats.minutes >= 60;
    const time = hours ? (stats.minutes / 60).toLocaleString('en-US', { maximumFractionDigits: 1 }) : stats.minutes;
    return `<section class="metrics" aria-label="All time">
        <div><strong>${stats.count}</strong>Sessions</div>
        <div><strong>${time} <small>${hours ? 'hr' : 'min'}</small></strong>Play time</div>
        <div><strong>${percent(stats.winRate)}</strong>Win rate</div>
      </section>
      <section class="activity">
        <div class="line"><h2>Activity</h2><span>Last 7 days</span></div>
        <div class="plot">
          <div class="grid" aria-hidden="true">${[4,3,2,1,0].map(n => `<div><span>${n * step}</span></div>`).join('')}</div>
          <div class="bars">
            ${days.map(day => `<button data-action="day" data-date="${day.date}" aria-label="${dayName(day.date)}, ${duration(day.minutes)}">
              <i style="height:${day[chart] / (step * 4) * 100}%"></i><span>${day.label}</span>
            </button>`).join('')}
          </div>
          ${max ? '' : '<p class="chart-hint">Log a session to see<br>your weekly activity</p>'}
        </div>
        <div class="segments" aria-label="Chart metric">
          ${['minutes', 'count'].map((type, i) => `<button data-action="chart" data-type="${type}"
            aria-pressed="${chart === type}">${i ? 'Sessions' : 'Minutes'}</button>`).join('')}
        </div>
      </section>${tablet.matches && items.length ? `
      <section class="recent">
        <div class="line"><h2>Recent sessions</h2>
          <button data-action="view-journal">View all${icon('arrow')}</button>
        </div>
        ${sessionRows(items.slice(0, 4), true)}
      </section>` : ''}`;
  }

  function empty(iconName, title, text) {
    return `<div class="empty">${icon(iconName)}<h2>${title}</h2><p>${text}</p></div>`;
  }

  function photoStrip(item) {
    return item.photos?.length
      ? `<div class="photo-strip" data-photos="${safe(JSON.stringify(item.photos))}"></div>`
      : '';
  }

  function sessionRows(items, showDate = false) {
    return items.map(s => `<div class="entry">
      ${photoStrip(s)}
      <button class="entry-open" data-action="edit-session" data-id="${safe(s.id)}">
        ${s.photos?.length ? '' : `<span class="game-mark">${safe(Array.from(s.game)[0].toUpperCase())}</span>`}
        <span class="entry-game"><strong>${safe(s.game)}</strong><small>${showDate ? safe(dayName(s.date)) + ' · ' : ''}${safe(s.time)}${s.role ? ' · ' + safe(s.role) : ''}</small></span>
        <span class="entry-result"><em class="${safe(s.result)}">${outcomes[s.result]}</em><small>${duration(s.minutes)}</small></span>
        ${icon('arrow')}
      </button></div>`).join('');
  }

  function journal(items) {
    if (!items.length) return empty('book', 'Log your first session', 'Track your game, character, play time and result. Choose “No score” for casual play.');
    const groups = new Map();
    const yesterday = new Date();
    yesterday.setDate(yesterday.getDate() - 1);
    for (const item of items) {
      if (!groups.has(item.date)) groups.set(item.date, []);
      groups.get(item.date).push(item);
    }
    const list = `<div class="list">${Array.from(groups, ([date, rows]) => {
      const label = date === localDay() ? 'Today' : date === localDay(yesterday) ? 'Yesterday' : dayName(date);
      return `<section><div class="line"><h2>${label}</h2>
        <span>${duration(summary(rows).minutes)}</span></div>${sessionRows(rows)}</section>`;
    }).join('')}</div>`;
    if (!tablet.matches) return list;
    const totals = new Map();
    for (const {game, minutes} of data.sessions) {
      const name = game.toLowerCase();
      const row = totals.get(name) || {game, minutes: 0};
      row.minutes += minutes;
      totals.set(name, row);
    }
    const games = Array.from(totals.values()).sort((a, b) => b.minutes - a.minutes);
    return `<div class="columns">${list}<aside class="breakdown">
      <div class="line"><h2>Play time by game</h2></div>
      ${games.map(row => `<button class="game-time" data-action="filter-game" data-game="${safe(row.game)}"
        aria-pressed="${match(row.game, filter)}">
        <span>${safe(row.game)}</span><strong>${duration(row.minutes)}</strong>
        <span class="track"><i style="width:${100 * row.minutes / games[0].minutes}%"></i></span>
      </button>`).join('')}
    </aside></div>`;
  }

  function comparison(config) {
    const condition = conditions[config.kind];
    const draft = !config.id;
    const sample = experiment(draft ? [] : data.sessions, config);
    const lead = sample.difference > 0 ? condition.a : condition.b;
    const gap = Math.abs(sample.difference);
    const finding = gap === 0 ? 'Both groups have the same win rate.' :
      `Win rate was ${gap} percentage ${gap === 1 ? 'point' : 'points'} higher for “${lead}”.`;
    return `<article class="comparison">
      <div class="eyebrow">${draft ? 'Try a hypothesis' : sample.complete ? 'Test complete' : 'Hypothesis'}
        ${draft ? '' : `<button class="tool" aria-label="Edit hypothesis" data-action="edit-experiment" data-id="${safe(config.id)}">${icon('edit')}</button>`}
      </div>
      <h2>${safe(lab.questions[config.kind])}</h2>
      <p>${draft ? descriptions[config.kind] : `${safe(config.game || 'All games')} · since ${dayName(config.start)}`}</p>
      ${['a', 'b'].map((k, i) => `<div class="group">
        ${config.kind === 'time' ? icon(i ? 'moon' : 'sun') : `<b>${i ? 'B' : 'A'}</b>`}
        <span>${condition[k]}${draft ? '' : `<small>${sample[k].count} of ${config.target / 2}</small>`}</span>
        <div class="track"><i style="width:${sample[k].winRate || 0}%"></i></div>
        <strong>${percent(sample[k].winRate)}</strong>
      </div>`).join('')}
      ${draft ? `<button class="secondary" data-action="idea">Another idea</button>` :
        `<p>${sample.complete ? finding : `${sample.total} of ${config.target} sessions logged`}</p>
        <div class="track progress"><i style="width:${sample.total / config.target * 100}%"></i></div>
        <div class="comparison-actions">
          ${photoStrip(config)}
          <button class="secondary" data-action="derive" data-id="${safe(config.id)}">Create rule</button>
        </div>`}
    </article>`;
  }

  function laboratory() {
    if (tablet.matches && !data.experiments.length) {
      const topics = { time: 'Time of day', length: 'Session length', team: 'Team play', warmup: 'Warm-up' };
      const first = currentIdea();
      const ideas = [first, ...kinds.filter(kind => kind !== first)];
      return `<div class="experiments">${ideas.map(kind => `
        <article class="comparison idea">
          <div class="eyebrow">${topics[kind]}</div>
          <h2>${safe(lab.questions[kind])}</h2>
          <p>${descriptions[kind]}</p>
          <button class="secondary" data-action="add-experiment" data-kind="${kind}">
            ${icon('plus')}Test this idea
          </button>
        </article>`).join('')}</div>`;
    }
    const cards = data.experiments.length ? data.experiments.map(comparison).join('') :
      comparison({ kind: currentIdea(), game: '', start: localDay(), target: lab.defaultTarget });
    return tablet.matches ? `<div class="experiments">${cards}</div>` : cards;
  }

  // Earlier versions stored a generated question followed by an optional game name.
  const legacyQuestions = {
    time: 'Утром я чаще побеждаю?',
    length: 'В коротких сессиях я чаще побеждаю?',
    team: 'В команде я чаще побеждаю?',
    warmup: 'После разминки я чаще побеждаю?',
  };

  function sourceLabel(source) {
    for (const [kind, question] of Object.entries(legacyQuestions)) {
      if (source === question || source.startsWith(question + ' · ')) {
        return lab.questions[kind] + source.slice(question.length);
      }
    }
    return source;
  }

  function playbook() {
    const list = !data.rules.length
      ? empty('bookmark', 'Build your playbook', 'Write down what helps you play better or turn a hypothesis from the Lab into a rule.')
      : `<div class="list"><div class="line"><h2>My rules</h2><span>Active · ${data.rules.filter(r => r.active).length}</span></div>
      ${data.rules.map(rule => `<div class="rule">
        <button class="toggle" data-action="toggle" data-id="${safe(rule.id)}" aria-label="${safe(rule.text)}" aria-pressed="${rule.active}">${icon('check')}</button>
        <button data-action="edit-rule" data-id="${safe(rule.id)}">
          <span>${safe(rule.text)}${rule.source ? `<small>${safe(sourceLabel(rule.source))}</small>` : ''}</span>${icon('edit')}
        </button>
      </div>`).join('')}</div>`;
    if (!tablet.matches || !suggestions.length) return list;
    return `<div class="columns">${list}<aside class="suggested">
      <div class="line"><h2>Suggestions</h2></div>
      ${suggestions.map(text => `<button class="choice" data-action="draft-rule"
        data-text="${safe(text)}">${safe(text)}${icon('plus')}</button>`).join('')}
    </aside></div>`;
  }

  function sessions() {
    return data.sessions.filter(s => !filter || match(s.game, filter))
      .sort((a,b) => b.date.localeCompare(a.date) || b.time.localeCompare(a.time));
  }

  function render(reset = false) {
    if (filter && !data.sessions.some(s => match(s.game, filter))) filter = '';
    const [, type, caption] = tabs[tab];
    const scroll = reset ? 0 : page.scrollTop;
    page.className = tab;
    const views = { home: () => overview(sessions()), journal: () => journal(sessions()), lab: laboratory, rules: playbook };
    const warning = storageError ? '<p class="error">Your journal couldn’t load. Saving is disabled to protect your entries.</p>' : '';
    page.innerHTML = header() + warning + views[tab]();
    photos.populate(page);
    page.scrollTop = scroll;
    actions.innerHTML = `<button class="primary" data-action="add-${type}">${icon('plus')}${caption}</button>`;
    document.querySelectorAll('nav button').forEach(button => {
      if (button.dataset.tab === tab) button.setAttribute('aria-current', 'page');
      else button.removeAttribute('aria-current');
    });
  }

  function show(title, content) {
    if (overlay.hidden) previousFocus = document.activeElement;
    app.setAttribute('inert', '');
    app.setAttribute('aria-hidden', 'true');
    sheet.innerHTML = `<div class="line"><h2 id="modal-heading">${safe(title)}</h2>
        <button class="tool" aria-label="Close" data-action="close">${icon('close')}</button></div>
      ${content}<p role="alert" class="error"></p>`;
    overlay.hidden = false;
    photos.populate(sheet);
    sheet.scrollTop = 0;
    sheet.focus({ preventScroll: true });
  }

  function close() {
    if (sheet.hasAttribute('aria-busy')) return;
    overlay.hidden = true;
    sheet.replaceChildren();
    app.removeAttribute('aria-hidden');
    app.removeAttribute('inert');
    previousFocus?.focus({ preventScroll: true });
  }

  function options(values, selected) {
    return Object.entries(values).map(([value, name]) =>
      `<option value="${safe(value)}" ${String(selected) === value ? 'selected' : ''}>${safe(name)}</option>`).join('');
  }

  function gameField(value, required) {
    const games = uniqueGames(data.sessions);
    return `<label>Game<input name="game" maxlength="80" list="games" placeholder="${required ? 'Game title' : 'All games'}"
      value="${safe(value)}" ${required ? 'required' : ''}></label>
      <datalist id="games">${games.map(game => `<option value="${safe(game)}"></option>`).join('')}</datalist>`;
  }

  // Keep the iOS picker, but use English month names in the journal even when
  // the system region formats date controls in another language.
  function dateField(label, name, value) {
    return `<label>${label}<span class="date-field">
      <span aria-hidden="true"></span>
      <input type="date" name="${name}" max="${localDay()}" required value="${safe(value ?? localDay())}">
    </span></label>`;
  }

  function bindFormFields(form) {
    for (const input of form.querySelectorAll('input[type=date]')) {
      const update = () => {
        input.previousElementSibling.textContent = input.value
          ? new Date(input.value + 'T12:00:00').toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })
          : 'Select date';
      };
      input.addEventListener('input', update);
      input.addEventListener('change', update);
      update();
    }
    const messages = {
      game: 'Enter a game title.',
      minutes: 'Enter a whole number of minutes from 1 to 1,440.',
      date: 'Select today or an earlier date.',
      start: 'Select today or an earlier start date.',
      time: 'Choose a start time.',
      text: 'Write a rule.',
    };
    form.addEventListener('invalid', event => {
      event.preventDefault();
      if (event.target !== form.querySelector(':invalid')) return;
      event.target.focus();
      warn(messages[event.target.name] || 'Check this field.');
    }, true);
  }

  function sessionFields(s) {
    const now = new Date();
    return `${gameField(s.game ?? filter, true)}
      <label>Character or role<input name="role" maxlength="80" value="${safe(s.role)}" placeholder="Optional"></label>
      <div class="pair">
        <label>Minutes<input type="number" inputmode="numeric" name="minutes" min="1" max="1440" required placeholder="30" value="${safe(s.minutes)}"></label>
        <label>Result<select name="result">${options(outcomes, s.result ?? 'none')}</select></label>
      </div>
      <div class="pair">
        ${dateField('Date', 'date', s.date)}
        <label>Start time<input type="time" name="time" required value="${safe(s.time ?? `${pad(now.getHours())}:${pad(now.getMinutes())}`)}"></label>
      </div>
      <div class="pair switches">
        <label><input type="checkbox" name="team" ${s.team ? 'checked' : ''}>On a team</label>
        <label><input type="checkbox" name="warmup" ${s.warmup ? 'checked' : ''}>Warm-up</label>
      </div>
      <label>Notes<textarea name="note" maxlength="1500" rows="2" placeholder="What worked this time?">${safe(s.note)}</textarea></label>`;
  }

  function experimentFields(e) {
    const targets = Object.fromEntries(lab.targetOptions.map(n => [n, n]));
    // Keep an existing hypothesis editable even when its target is no longer offered.
    if (e.target != null) targets[e.target] = e.target;
    return `<label>Question<select name="kind">${options(lab.questions, e.kind ?? currentIdea())}</select></label>
      <p id="groups"></p>${gameField(e.game ?? filter, false)}
      <div class="pair">
        ${dateField('Start date', 'start', e.start)}
        <label>Target sessions<select name="target">${options(targets, e.target ?? lab.defaultTarget)}</select></label>
      </div>
      <p>Each group needs half the target number of sessions. Only wins, losses and draws count.</p>`;
  }

  function ruleFields(r) {
    const choices = !r.id && suggestions.length ? `<div class="rule-suggestions">
      <div class="eyebrow">Suggestions</div>
      ${suggestions.map(text => `<button type="button" class="choice" data-action="suggest-rule">${safe(text)}</button>`).join('')}
    </div>` : '';
    return `${r.source ? `<p>Based on “${safe(sourceLabel(r.source))}”</p>` : ''}
      <label>My rule<textarea name="text" required maxlength="500" rows="4" placeholder="I warm up for 5 minutes before playing.">${safe(r.text)}</textarea></label>${choices}`;
  }

  const types = {
    session: { list: 'sessions', fields: sessionFields, title: 'Session', remove: 'Delete session' },
    experiment: { list: 'experiments', fields: experimentFields, title: 'Hypothesis', remove: 'Delete hypothesis' },
    rule: { list: 'rules', fields: ruleFields, title: 'Rule', remove: 'Delete rule' },
  };

  function editor(type, id, preset = {}) {
    const { list, fields, title, remove } = types[type];
    const item = id ? data[list].find(row => row.id === id) : preset;
    show(title, `<form id="${type}-form" autocomplete="off">
      ${fields(item)}
      ${type === 'rule' ? '' : '<div class="photo-editor"></div>'}
      <button class="primary" type="submit">Save</button>
      ${id ? `<button class="danger" type="button" data-action="delete">${remove}</button>` : ''}
    </form>`);
    const form = sheet.querySelector('form');
    bindFormFields(form);
    const attachments = type === 'rule' ? null : photos.attach(form, item.photos);
    if (type === 'experiment') {
      const select = form.elements.kind;
      const describe = () => {
        const c = conditions[select.value];
        form.querySelector('#groups').textContent = select.value === 'time'
          ? 'Morning sessions start before noon. Evening sessions start at 6 PM or later. Afternoon sessions don’t count.'
          : `${c.a} / ${c.b}`;
      };
      select.addEventListener('change', describe);
      describe();
    }
    form.querySelector('.danger')?.addEventListener('click', () => {
      show(remove + '?', `<p>${item.photos?.length ? 'Attached photos will also be deleted. ' : ''}This action can’t be undone.</p>
        <button class="primary" data-action="confirm">Delete</button><button class="secondary" data-action="close">Cancel</button>`);
      sheet.querySelector('[data-action="confirm"]').onclick = () => {
        commit(list, data[list].filter(row => row.id !== id), { removed: item.photos });
      };
    });
    form.onsubmit = event => {
      event.preventDefault();
      if (form.querySelector('[type=submit]').disabled || sheet.hasAttribute('aria-busy')) return;
      const f = new FormData(form);
      const value = name => String(f.get(name) || '').trim();
      const record = { id: id || Date.now().toString(36) + Math.random().toString(36).slice(2, 8) };
      if (type === 'session') {
        if (!value('game')) return warn('Enter a game title.');
        Object.assign(record, {
          game: value('game'), role: value('role'), minutes: Number(value('minutes')), result: value('result'),
          date: value('date'), time: value('time'), team: f.has('team'), warmup: f.has('warmup'), note: value('note'),
        });
      } else if (type === 'experiment') {
        Object.assign(record, { kind: value('kind'), target: Number(value('target')), game: value('game'), start: value('start') });
      } else {
        if (!value('text')) return warn('Write a rule.');
        Object.assign(record, { text: value('text'), source: item.source, active: item.active ?? true });
      }
      if (attachments) record.photos = [...attachments.ids];
      const updated = id ? data[list].map(row => row.id === id ? record : row) : [record, ...data[list]];
      commit(list, updated, {
        reset: !id,
        drafts: attachments?.drafts,
        removed: item.photos?.filter(photo => !record.photos.includes(photo)),
        afterSave() {
          if (type === 'session' && filter && !match(record.game, filter)) filter = '';
          if (type === 'rule') tab = 'rules';
        },
      });
    };
  }

  function warn(message) {
    if (overlay.hidden) show('Journal', '');
    sheet.querySelector('[role="alert"]').textContent = message;
    sheet.querySelector('[role="alert"]').scrollIntoView({ block: 'nearest' });
  }

  async function commit(list, rows, { afterSave, reset = false, drafts, removed } = {}) {
    if (storageError) return warn('Your journal is unavailable. Close and reopen the app.');
    const next = { ...data, [list]: rows };
    // Publish IDs only after new images are durable. Keep old images until the
    // journal write succeeds so a failed save can be retried without data loss.
    let stored = false;
    try {
      if (drafts?.size) {
        sheet.setAttribute('aria-busy', 'true');
        sheet.setAttribute('inert', '');
        await photos.storeImages(drafts);
        stored = true;
      }
      localStorage.setItem(key, JSON.stringify(next));
    } catch {
      if (stored) await photos.removeImages(drafts.keys()).catch(console.error);
      return warn('Couldn’t save this entry. Check the available storage on your device.');
    } finally {
      sheet.removeAttribute('aria-busy');
      sheet.removeAttribute('inert');
    }
    data = next;
    if (removed?.length) photos.removeImages(removed).catch(console.error);
    afterSave?.();
    if (!overlay.hidden) close();
    render(reset);
  }

  function showFilter() {
    const games = uniqueGames(data.sessions);
    show('Filter by game', `<p>This filter applies to Overview and Journal.</p>
      ${['', ...games].map(g => `<button class="choice" data-action="choose" data-game="${safe(g)}">
        ${safe(g || 'All games')}${match(g, filter) ? icon('check') : ''}</button>`).join('')}
      ${games.length ? '' : '<p>Games you log will appear here.</p>'}`);
  }

  function showHelp() {
    if (tab === 'lab') {
      show('How to test a hypothesis', `<p>Choose a question, a game and a start date. The Lab compares the first scored sessions in two equal groups.</p>
        <p>Your win rate is the percentage of scored sessions you won. The difference in percentage points shows how much your win rate varied between groups.</p>
        <p>Opponents, maps and other factors can affect the outcome. Use your observations to write a rule.</p>`);
    } else {
      show('How to use rules', `<p>List your pre-game habits here. Check the rules you currently follow.</p>
        <p>To keep track of the hypothesis behind a rule, open it in the Lab and tap “Create rule”.</p>`);
    }
  }

  document.addEventListener('click', event => {
    if (event.target === overlay) return close();
    const button = event.target.closest('button');
    if (!button) return;
    const { action, id, date } = button.dataset;
    if (button.dataset.tab || action === 'view-journal') {
      tab = button.dataset.tab || 'journal';
      render(true);
    } else if (action === 'filter-game') {
      filter = match(filter, button.dataset.game) ? '' : button.dataset.game;
      render(true);
    } else if (action === 'draft-rule') {
      editor('rule', null, { text: button.dataset.text });
    } else if (/^(add|edit)-/.test(action)) {
      editor(action.split('-')[1], id, { date, kind: button.dataset.kind });
    } else if (action === 'close') close();
    else if (action === 'filter') showFilter();
    else if (action === 'help') showHelp();
    else if (action === 'idea') {
      selectedIdea = kinds[(kinds.indexOf(currentIdea()) + 1) % kinds.length];
      render();
    } else if (action === 'choose') {
      filter = button.dataset.game;
      close();
      render(true);
    } else if (action === 'chart') {
      chart = button.dataset.type;
      render();
    } else if (action === 'day') {
      const rows = sessions().filter(row => row.date === date);
      show(dayName(date), `<p>${safe(filter || 'All games')} · ${duration(summary(rows).minutes)}</p>
        ${sessionRows(rows)}<button class="primary" data-action="add-session" data-date="${date}">${icon('plus')}Add session</button>`);
    } else if (action === 'derive') {
      const source = data.experiments.find(e => e.id === id);
      editor('rule', null, { source: lab.questions[source.kind] + (source.game ? ' · ' + source.game : '') });
    } else if (action === 'suggest-rule') {
      button.form.elements.namedItem('text').value = button.textContent;
    } else if (action === 'toggle') {
      commit('rules', data.rules.map(rule => rule.id === id ? { ...rule, active: !rule.active } : rule));
    }
  });

  document.addEventListener('keydown', event => {
    if (event.key === 'Escape' && !overlay.hidden) close();
  });
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && overlay.hidden) render();
  });
  // Flutter passes validated settings as data. Leave any open editor and its draft intact.
  window.applyDiaryConfig = config => {
    lab = config.lab;
    suggestions = config.rules.suggestions;
    if (tab === 'lab' || (tablet.matches && tab === 'rules')) render();
    document.documentElement.dataset.configVersion = String(config.version);
    return true;
  };
  tablet.addEventListener('change', layout);
  layout();
  document.documentElement.dataset.ready = 'true';
})();
