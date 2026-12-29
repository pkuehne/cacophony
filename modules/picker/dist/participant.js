(async function () {
  'use strict';
  const $ = (id) => document.getElementById(id);
  const party = await PartySDK.participant();

  party.onState((shared, mine) => {
    if (!shared || !shared.round) return;
    const you = !!mine && mine.round === shared.round;
    // The same people can come up twice running; the number shows it's a new pick.
    $('round').textContent = 'Pick ' + shared.round;
    $('card').classList.toggle('you', you);
    if (you) {
      const others = shared.names.filter((_, i) => i !== mine.at);
      $('title').textContent = 'It’s you!';
      $('detail').textContent = others.length ? 'Along with ' + Picker.list(others) + '.' : '';
    } else {
      $('title').textContent = Picker.list(shared.names);
      $('detail').textContent = shared.names.length === 1 ? 'has been picked.' : 'have been picked.';
    }
  });
})();
