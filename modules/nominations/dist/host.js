(async function () {
  'use strict';
  const { button, clean, collate, el, key } = Nominations;
  const $ = (id) => document.getElementById(id);
  const HOST = 'host'; // Distinct from every participant id.
  const MAX_LIMIT = 5; // Keeps the results of a full room within the size of a snapshot.
  const party = await PartySDK.host();
  const refuse = (code, message) => { throw new PartySDK.PartyError(code, message); };

  let screen = 'setup'; // setup | collecting | closed
  let limit = 1; // As shown in setup. The round keeps its own.
  let round = null; // { number, title, limit, hostIn }
  let nominations = []; // [{ id, by, name, reason }]. Who wrote what never leaves this page.
  let lastId = 0;
  let merged = new Map(); // Name key → the key it belongs to.
  let merging = null; // The result whose other spelling is being chosen.
  let shown = false;

  const names = () => party.roster.filter((p) => p.connected).map((p) => p.name);
  const mine = (by) => nominations.filter((n) => n.by === by).map(({ id, name, reason }) => ({ id, name, reason }));
  const results = () => collate(nominations, merged, party.roster.map((p) => p.name));

  // ───────────── Rounds ─────────────

  function publish() {
    if (!round) return;
    const shared = { phase: screen === 'collecting' ? 'open' : 'closed', round: round.number, title: round.title };
    if (screen === 'collecting') Object.assign(shared, { limit: round.limit, names: names() });
    else if (shown) shared.results = results().map(({ name, count, reasons }) => ({ name, count, reasons }));
    party.publishSharedState(shared);
  }

  function open() {
    round = { number: round ? round.number + 1 : 1, title: clean($('title').value), limit, hostIn: $('host-in').checked };
    nominations = [];
    merged = new Map();
    merging = null;
    shown = false;
    show('collecting');
    publish();
  }

  function close() {
    // In the order they arrived, reasons could give away who wrote them.
    nominations = nominations.map((n) => [crypto.getRandomValues(new Uint32Array(1))[0], n])
      .sort((a, b) => a[0] - b[0]).map(([, n]) => n);
    show('closed');
    publish();
  }

  function nominate(by, payload) {
    const name = clean(payload.name || '');
    const reason = clean(payload.reason || '');
    if (!name || name.length > Nominations.MAX_NAME) refuse('invalid', 'Say who you’re nominating.');
    if (!reason || reason.length > Nominations.MAX_REASON) refuse('invalid', 'Say why, in up to ' + Nominations.MAX_REASON + ' characters.');
    const own = nominations.filter((n) => n.by === by);
    const old = own.find((n) => n.id === payload.id);
    if (own.some((n) => n !== old && key(n.name) === key(name))) refuse('duplicate', 'You’ve already nominated ' + name + '.');
    if (old) Object.assign(old, { name, reason });
    else if (own.length >= round.limit) refuse('limit', 'You’ve used all your nominations.');
    else nominations.push({ id: ++lastId, by, name, reason });
  }

  function withdraw(by, id) {
    nominations = nominations.filter((n) => n.by !== by || n.id !== id);
  }

  party.onAction(({ participant, type, payload }) => {
    if (!['nominate', 'withdraw'].includes(type) || !payload) refuse('unknown_action', 'Unknown action.');
    if (screen !== 'collecting' || payload.round !== round.number) refuse('closed', 'Nominations have closed.');
    if (type === 'nominate') nominate(participant.id, payload);
    else withdraw(participant.id, payload.id);
    party.publishPrivateState(participant.id, { round: round.number, mine: mine(participant.id) });
    renderCollecting();
  });

  // ───────────── View ─────────────

  const updateForm = Nominations.form($('host-form'),
    (n) => { nominate(HOST, n); renderCollecting(); },
    (id) => { withdraw(HOST, id); renderCollecting(); });

  function show(next) {
    screen = next;
    for (const id of ['setup', 'collecting', 'closed']) $(id).hidden = id !== next;
    window.scrollTo(0, 0);
    render();
  }

  function renderSetup() {
    const preparing = party.phase === 'preparing';
    $('limit').textContent = limit;
    $('fewer').disabled = limit <= 1;
    $('more').disabled = limit >= MAX_LIMIT;
    $('setup-hint').hidden = !preparing;
    $('open').hidden = preparing;
    $('open').disabled = party.phase !== 'running';
    $('back').hidden = !round;
    if (preparing) party.setReady(true);
  }

  function renderCollecting() {
    if (screen !== 'collecting') return;
    const done = new Set(nominations.map((n) => n.by));
    const total = party.roster.filter((p) => p.connected || done.has(p.id)).length + (round.hostIn ? 1 : 0);
    $('tally').textContent = done.size + ' of ' + total;
    $('tally-label').textContent = 'people have made a nomination. You’ll see them once you close nominations.';
    $('host-form').hidden = !round.hostIn;
    updateForm({ round: round.number, names: names(), limit: round.limit, mine: mine(HOST), locked: party.phase !== 'running' });
  }

  function renderClosed() {
    if (screen !== 'closed') return;
    const all = results();
    const target = all.find((r) => r.key === merging);
    if (!target) merging = null;
    $('visibility').textContent = !all.length ? 'Nobody was nominated.'
      : shown ? 'Everyone can see these results.' : 'Only you can see these results.';
    $('merging').hidden = !target;
    if (target) $('merging').textContent = 'Which name also means ' + target.name + '?';
    Nominations.renderResults($('results'), all, (r) => {
      const row = el('div', 'row');
      const add = (text, label, onclick) => {
        const b = button(text, '', () => { onclick(); renderClosed(); });
        b.setAttribute('aria-label', label);
        row.append(b);
      };
      if (target === r) add('Cancel', 'Cancel merging', () => { merging = null; });
      else if (target) add('Same as ' + target.name, r.name + ' is the same as ' + target.name, () => merge(r.key, target.key));
      else {
        if (all.length > 1) add('Merge', 'Merge another name with ' + r.name, () => { merging = r.key; });
        if (r.also.length) add('Undo merge', 'Undo merging names with ' + r.name, () => split(r.key));
      }
      const extra = row.children.length ? [row] : [];
      return r.also.length ? [el('p', 'muted', 'Includes ' + r.also.join(', ')), ...extra] : extra;
    });
    $('show').hidden = shown || !all.length;
  }

  function merge(from, into) {
    for (const [name, at] of merged) if (at === from) merged.set(name, into);
    merged.set(from, into);
    merging = null;
    if (shown) publish();
  }

  function split(into) {
    for (const [name, at] of [...merged]) if (at === into) merged.delete(name);
    if (shown) publish();
  }

  function render() {
    if (round) document.querySelectorAll('.heading').forEach((h) => { h.textContent = round.title || 'Nominations'; });
    renderSetup();
    renderCollecting();
    renderClosed();
  }

  $('fewer').onclick = () => { limit -= 1; renderSetup(); };
  $('more').onclick = () => { limit += 1; renderSetup(); };
  $('open').onclick = open;
  $('close').onclick = close;
  $('back').onclick = () => show('closed');
  $('show').onclick = () => { shown = true; publish(); renderClosed(); };
  // Guests keep seeing the last results until the next round opens.
  $('next').onclick = () => { $('title').value = ''; show('setup'); };

  party.onLifecycle(({ phase }) => {
    if (phase === 'running' && !round) open();
    else render();
  });
  party.onParticipantEvent(({ event, participant }) => {
    if (screen !== 'collecting') return;
    if (event === 'remove') nominations = nominations.filter((n) => n.by !== participant.id);
    publish(); // The names to choose from may have changed.
    renderCollecting();
  });
  render();
})();
