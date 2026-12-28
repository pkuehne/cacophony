(async function () {
  'use strict';
  const $ = (id) => document.getElementById(id);
  const party = await PartySDK.participant();
  let taps = party.private ? party.private.taps : 0;
  let unsent = 0;
  let sending = false;

  function render() {
    const race = party.shared;
    const over = race && race.winner;
    $('count').textContent = taps;
    $('tap').disabled = !race || !!over || party.phase !== 'running';
    $('title').textContent = !race ? 'Get ready…'
      : over ? (race.winner.id === party.participant.id ? 'You won!' : race.winner.name + ' won')
      : 'First to ' + race.goal + '!';
  }

  // Batches taps so that fast fingers stay well inside the platform's rate limit.
  async function flush() {
    if (sending || !unsent) return;
    sending = true;
    const n = Math.min(unsent, 20); // The most the host accepts at once.
    unsent -= n;
    try {
      await party.sendAction('tap', { n });
    } catch (_) { taps -= n; render(); }
    setTimeout(() => { sending = false; flush(); }, 120);
  }

  $('tap').addEventListener('pointerdown', () => {
    if ($('tap').disabled) return;
    taps += 1;
    unsent += 1;
    render();
    flush();
  });
  $('tap').addEventListener('keydown', (e) => {
    if ((e.key === 'Enter' || e.key === ' ') && !e.repeat) $('tap').dispatchEvent(new Event('pointerdown'));
  });
  party.onState((_, mine) => {
    if (mine && mine.reset) taps = unsent = 0;
    else if (mine && !sending && !unsent) taps = mine.taps;
    render();
  });
  party.onLifecycle(render);
  render();
})();
