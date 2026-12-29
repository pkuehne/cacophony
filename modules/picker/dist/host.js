(async function () {
  'use strict';
  const $ = (id) => document.getElementById(id);
  const HOST = 'host'; // Distinct from every participant id.
  const party = await PartySDK.host();
  let count = 1;
  let round = 0;
  let picked = []; // [{ id, name }]
  let had = new Set();

  const pool = () => {
    const ids = party.roster.filter((p) => p.connected).map((p) => p.id);
    return $('host-in').checked ? [...ids, HOST] : ids;
  };

  function publish() {
    party.publishSharedState({ round, names: picked.map((p) => (p.id === HOST ? 'The host' : p.name)) });
  }

  function pick() {
    const ids = pool();
    if (party.phase !== 'running' || count > ids.length) return;
    const result = Picker.choose(ids, count, $('turns').checked, had);
    had = result.had;
    round += 1;
    picked = result.chosen.map((id) => ({ id, name: id === HOST ? 'You' : party.roster.find((p) => p.id === id).name }));
    // Private first: "It's you!" must be there by the time the names appear.
    picked.forEach((p, at) => { if (p.id !== HOST) party.publishPrivateState(p.id, { round, at }); });
    publish();
    party.complete();
    render();
    window.scrollTo(0, 0);
  }

  function render() {
    const size = pool().length;
    const preparing = party.phase === 'preparing';
    const problem = size < 1 ? 'Nobody is here to pick.'
      : count > size ? 'Only ' + size + (size === 1 ? ' person' : ' people') + ' to pick from.' : '';
    $('count').textContent = count;
    $('fewer').disabled = count <= 1;
    $('more').disabled = count >= size;
    $('hint').textContent = problem || 'Picking from ' + size + (size === 1 ? ' person.' : ' people.');
    $('pick').hidden = preparing;
    $('pick').disabled = !!problem || party.phase !== 'running';
    $('result').hidden = !picked.length;
    $('round').textContent = 'Pick ' + round;
    $('picked').replaceChildren(...picked.map((p) => {
      const li = document.createElement('li');
      li.textContent = p.name;
      return li;
    }));
    if (preparing) party.setReady(!problem, problem);
  }

  $('fewer').onclick = () => { count -= 1; render(); };
  $('more').onclick = () => { count += 1; render(); };
  $('host-in').onchange = render;
  $('turns').onchange = () => { had = new Set(); render(); };
  $('pick').onclick = pick;

  party.onLifecycle(({ phase }) => {
    if (phase === 'running' && !round) pick();
    // Someone may have left between Start being offered and pressed.
    if (phase === 'running' && !round) publish();
    render();
  });
  party.onParticipantEvent(({ event, participant }) => {
    const p = picked.find((x) => x.id === participant.id);
    if (event === 'rename' && p) { p.name = participant.name; publish(); }
    render();
  });
  render();
})();
