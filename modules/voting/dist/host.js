(async function () {
  'use strict';
  const { el } = Voting;
  const $ = (id) => document.getElementById(id);
  const HOST = 'host'; // The host's own ballot, distinct from every participant id.
  const MAX_OPTIONS = 10;
  const party = await PartySDK.host();

  let screen = 'setup'; // setup | voting | closed
  let round = 0;
  let vote = null; // { question, options, allowChange, hostVotes }
  let ballots = new Map(); // voter id → option id. Never leaves this page.
  let results = null;

  // ───────────── Setup ─────────────

  function addField(text) {
    const row = el('div', 'row');
    const input = el('input', 'grow');
    input.type = 'text';
    input.maxLength = 80;
    input.value = text || '';
    input.autocomplete = 'off';
    input.oninput = checkSetup;
    const remove = el('button', 'icon', '×');
    remove.type = 'button';
    remove.onclick = () => { row.remove(); relabel(); };
    row.append(input, remove);
    $('fields').append(row);
    relabel();
    return input;
  }

  function relabel() {
    const rows = [...$('fields').children];
    rows.forEach((row, i) => {
      row.children[0].placeholder = 'Option ' + (i + 1);
      row.children[0].setAttribute('aria-label', 'Option ' + (i + 1));
      row.children[1].setAttribute('aria-label', 'Remove option ' + (i + 1));
      row.children[1].disabled = rows.length <= 2;
    });
    $('add').hidden = rows.length >= MAX_OPTIONS;
    checkSetup();
  }

  function readSetup() {
    const texts = [...$('fields').children].map((r) => r.children[0].value.trim()).filter(Boolean);
    return {
      question: $('question').value.trim(),
      options: texts.map((text, i) => ({ id: 'o' + i, text })),
      allowChange: $('allow-change').checked,
      hostVotes: $('host-votes').checked,
    };
  }

  function problem(v) {
    if (!v.question) return 'Write a question.';
    if (v.options.length < 2) return 'Add at least two options.';
    if (new Set(v.options.map((o) => o.text.toLowerCase())).size < v.options.length) return 'Two options are the same.';
    return '';
  }

  function checkSetup() {
    if (screen !== 'setup') return;
    const p = problem(readSetup());
    $('open').disabled = !!p;
    $('save').disabled = !!p;
    $('setup-hint').textContent = p || (party.phase === 'preparing' ? 'Ready. Press Start when everyone is here.' : '');
    if (party.phase === 'preparing') party.setReady(!p, p);
  }

  function fill(v) {
    $('question').value = v.question || '';
    $('fields').replaceChildren();
    const texts = (v.options || []).map((o) => o.text);
    while (texts.length < 2) texts.push('');
    texts.slice(0, MAX_OPTIONS).forEach(addField);
    $('allow-change').checked = v.allowChange !== false;
    $('host-votes').checked = !!v.hostVotes;
    checkSetup();
  }

  // ───────────── Saved questions ─────────────

  async function listPresets() {
    let presets;
    try {
      const entries = await party.storage.list('preset:');
      presets = (await Promise.all(entries.map(async (e) => {
        try { return { key: e.key, ...(await party.storage.get(e.key)).value }; } catch (_) { return null; }
      }))).filter(Boolean);
    } catch (e) {
      $('save-status').textContent = e.message;
      return;
    }
    $('presets').replaceChildren(...presets.map((p) => {
      const row = el('div', 'row');
      const load = el('button', 'load', p.question);
      load.type = 'button';
      load.onclick = () => { fill(p); window.scrollTo(0, 0); };
      const remove = el('button', 'icon', '×');
      remove.type = 'button';
      remove.setAttribute('aria-label', 'Delete saved question: ' + p.question);
      remove.onclick = async () => { await party.storage.delete(p.key); listPresets(); };
      row.append(load, remove);
      return row;
    }));
    if (!presets.length) $('presets').append(el('p', 'muted', 'None yet. Save a question to reuse it next time.'));
  }

  $('save').onclick = async () => {
    const v = readSetup();
    if (problem(v)) return;
    try {
      // Saving the same question again updates it.
      const entries = await party.storage.list('preset:');
      let key = 'preset:' + Date.now();
      for (const e of entries) {
        if ((await party.storage.get(e.key)).value.question === v.question) key = e.key;
      }
      await party.storage.put(key, v);
      $('save-status').textContent = 'Saved.';
      await listPresets();
    } catch (e) {
      $('save-status').textContent = 'Not saved. ' + e.message;
    }
  };

  // ───────────── Rounds ─────────────

  const electorate = () => {
    const ids = party.roster.filter((p) => p.connected || ballots.has(p.id)).map((p) => p.id);
    return vote.hostVotes ? [...ids, HOST] : ids;
  };

  function publish() {
    if (screen === 'setup') return party.publishSharedState({ phase: 'setup' });
    const shared = { phase: screen === 'voting' ? 'open' : 'closed', round, question: vote.question, options: vote.options, allowChange: vote.allowChange };
    if (screen === 'closed') shared.results = results;
    party.publishSharedState(shared);
  }

  function openRound(v) {
    vote = v;
    round += 1;
    ballots = new Map();
    results = null;
    show('voting');
    publish();
  }

  function closeRound() {
    results = vote.options.map((o) => ({ id: o.id, text: o.text, votes: [...ballots.values()].filter((b) => b === o.id).length }));
    show('closed');
    publish();
  }

  function cast(voterId, optionId) {
    if (ballots.has(voterId) && !vote.allowChange) throw new PartySDK.PartyError('already_voted', 'You have already voted.');
    ballots.set(voterId, optionId);
    renderVoting();
  }

  party.onAction(({ participant, type, payload }) => {
    if (type !== 'castVote' || !payload) throw new PartySDK.PartyError('unknown_action', 'Unknown action.');
    if (screen !== 'voting' || payload.round !== round) throw new PartySDK.PartyError('closed', 'Voting has closed.');
    if (!vote.options.some((o) => o.id === payload.optionId)) throw new PartySDK.PartyError('bad_option', 'That is not an option.');
    cast(participant.id, payload.optionId);
    party.publishPrivateState(participant.id, { round, choice: payload.optionId });
  });

  // ───────────── View ─────────────

  function show(next) {
    screen = next;
    for (const id of ['setup', 'voting', 'closed']) $(id).hidden = id !== next;
    window.scrollTo(0, 0);
    render();
  }

  function renderVoting() {
    if (screen !== 'voting') return;
    const total = electorate().length;
    $('tally').textContent = ballots.size + ' of ' + total;
    $('tally-label').textContent = ballots.size >= total && total ? 'Everyone has voted.' : 'votes in so far. Choices stay hidden.';
    $('host-ballot').hidden = !vote.hostVotes;
    if (vote.hostVotes) {
      const mine = ballots.get(HOST) || null;
      Voting.renderOptions($('host-options'), vote.options, mine,
        party.phase !== 'running' || (mine !== null && !vote.allowChange), (id) => cast(HOST, id));
    }
  }

  function render() {
    if (vote) document.querySelectorAll('.q').forEach((q) => { q.textContent = vote.question; });
    $('open').hidden = party.phase === 'preparing';
    if (screen === 'setup') checkSetup();
    renderVoting();
    if (screen === 'closed') {
      $('outcome').textContent = Voting.outcome(results);
      Voting.renderResults($('results'), results);
    }
  }

  $('question').oninput = checkSetup;
  $('add').onclick = () => addField().focus();
  $('open').onclick = () => { const v = readSetup(); if (!problem(v)) openRound(v); };
  $('close').onclick = closeRound;
  $('again').onclick = () => openRound(vote);
  $('next').onclick = () => { fill({ allowChange: vote.allowChange, hostVotes: vote.hostVotes }); show('setup'); publish(); };

  party.onLifecycle(({ phase }) => {
    if (phase === 'running' && !vote) openRound(readSetup());
    else render();
  });
  party.onParticipantEvent(({ event, participant }) => {
    if (event === 'remove' && screen === 'voting') ballots.delete(participant.id);
    renderVoting();
  });

  fill({});
  listPresets();
})();
