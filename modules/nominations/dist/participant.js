(async function () {
  'use strict';
  const $ = (id) => document.getElementById(id);
  const party = await PartySDK.participant();
  const send = (type, payload) => party.sendAction(type, { round: party.shared.round, ...payload });
  const update = Nominations.form($('form'), (n) => send('nominate', n), (id) => send('withdraw', { id }));

  function render() {
    const s = party.shared;
    if (!s) return;
    const open = s.phase === 'open';
    $('heading').textContent = s.title || 'Nominations';
    $('form').hidden = !open;
    $('results').hidden = !s.results;
    $('status').hidden = open || !!s.results;
    if (open) {
      const mine = party.private && party.private.round === s.round ? party.private.mine : [];
      update({ round: s.round, names: s.names, limit: s.limit, mine, locked: party.phase !== 'running' });
    } else if (s.results) {
      Nominations.renderResults($('results'), s.results);
    } else {
      $('status').textContent = 'Nominations have closed. The host may show the results.';
    }
  }

  party.onState(render);
  party.onLifecycle(render);
  render();
})();
