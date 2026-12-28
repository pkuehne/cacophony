(async function () {
  'use strict';
  const GOAL = 50;
  const $ = (id) => document.getElementById(id);
  const party = await PartySDK.host();
  let taps = new Map();
  let winner = null;

  function el(tag, cls, text) {
    const e = document.createElement(tag);
    e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }

  function render() {
    if (party.phase === 'preparing') return;
    $('hint').hidden = true;
    $('title').textContent = winner ? winner.name + ' wins!' : 'First to ' + GOAL;
    $('again').hidden = !winner;
    $('lanes').replaceChildren(...party.roster.map((p) => {
      const n = taps.get(p.id) || 0;
      const li = el('li', '');
      const line = el('div', 'line');
      line.append(el('span', '', p.name), el('span', '', n));
      const track = el('div', 'track');
      const fill = el('div', 'fill');
      fill.style.width = Math.min(100, (n / GOAL) * 100) + '%';
      track.append(fill);
      li.append(line, track);
      return li;
    }));
  }

  const publish = () => party.publishSharedState({ goal: GOAL, winner });

  function begin(reset) {
    taps = new Map();
    winner = null;
    if (reset) party.roster.forEach((p) => party.publishPrivateState(p.id, { taps: 0, reset: true }));
    publish();
    party.complete(false);
    render();
  }

  party.onAction(({ participant, type, payload }) => {
    const n = payload && payload.n;
    if (type !== 'tap' || !Number.isInteger(n) || n < 1 || n > 20) throw new PartySDK.PartyError('bad_tap', 'That did not count.');
    if (winner) return;
    const total = (taps.get(participant.id) || 0) + n;
    taps.set(participant.id, total);
    party.publishPrivateState(participant.id, { taps: total });
    if (total >= GOAL) {
      winner = participant;
      publish();
      party.complete();
    }
    render();
  });
  party.onLifecycle(({ phase }) => { if (phase === 'running' && !taps.size && !winner) begin(false); });
  party.onParticipantEvent(render);
  $('again').onclick = () => begin(true);
  party.setReady(true);
})();
