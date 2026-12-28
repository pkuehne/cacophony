(async function () {
  'use strict';
  const $ = (id) => document.getElementById(id);
  const party = await PartySDK.participant();
  let sending = null;
  let error = '';

  function render() {
    const vote = party.shared;
    if (!vote || vote.phase === 'setup') {
      $('question').textContent = 'Next question coming up';
      $('options').hidden = $('results').hidden = true;
      $('status').textContent = 'The host is setting it up.';
      return;
    }
    $('question').textContent = vote.question;
    const closed = vote.phase === 'closed';
    $('options').hidden = closed;
    $('results').hidden = !closed;
    if (closed) {
      Voting.renderResults($('results'), vote.results);
      $('status').textContent = Voting.outcome(vote.results) + '.';
      return;
    }
    const mine = party.private && party.private.round === vote.round ? party.private.choice : null;
    const locked = !!sending || party.phase !== 'running' || (mine !== null && !vote.allowChange);
    Voting.renderOptions($('options'), vote.options, sending || mine, locked, pick);
    $('status').textContent =
      error ||
      (sending ? 'Sending your vote…'
        : mine === null ? 'Pick one. Nobody else sees your choice.'
        : vote.allowChange ? 'Vote counted. You can change it until voting closes.'
        : 'Vote counted. Waiting for everyone else.');
  }

  async function pick(optionId) {
    error = '';
    sending = optionId;
    render();
    try {
      await party.sendAction('castVote', { round: party.shared.round, optionId });
    } catch (e) {
      error = e.code === 'paused' ? 'The vote is paused. Try again in a moment.' : 'Your vote didn’t go through. Try again.';
    }
    sending = null;
    render();
  }

  party.onState(render);
  party.onLifecycle(render);
  render();
})();
