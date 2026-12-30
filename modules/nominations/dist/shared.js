/* Used by both the host and participant pages. */
(function () {
  'use strict';
  const MAX_NAME = 60;
  const MAX_REASON = 300;

  function el(tag, cls, text) {
    const e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }
  function button(text, cls, onclick) {
    const b = el('button', cls, text);
    b.type = 'button';
    b.onclick = onclick;
    return b;
  }

  /** One line of text, without stray spaces. */
  const clean = (text) => String(text).normalize('NFKC').replace(/[\s\p{Cc}]+/gu, ' ').trim();

  /** What two spellings of the same name have in common. */
  const key = (name) => clean(name).toLowerCase();

  /**
   * Groups nominations by name, most nominated first.
   *
   * nominations: [{ by, name, reason }]
   * merged: Map of name key → the key it belongs to
   * names: spellings to prefer, such as the names of people in the room
   *
   * A person counts once towards a name, even if a merge brings two of theirs together.
   */
  function collate(nominations, merged, names) {
    const groups = new Map();
    for (const n of nominations) {
      const own = key(n.name);
      const at = merged.get(own) || own;
      if (!groups.has(at)) groups.set(at, { key: at, by: new Set(), reasons: [], spellings: new Map() });
      const g = groups.get(at);
      g.by.add(n.by);
      g.reasons.push(n.reason);
      if (!g.spellings.has(own)) g.spellings.set(own, []);
      g.spellings.get(own).push(clean(n.name));
    }
    const best = (own, typed) => names.find((n) => key(n) === own) || mostCommon(typed);
    return [...groups.values()].map((g) => ({
      key: g.key,
      name: best(g.key, g.spellings.get(g.key)),
      count: g.by.size,
      reasons: g.reasons,
      also: [...g.spellings].filter(([own]) => own !== g.key).map(([own, typed]) => best(own, typed)),
    })).sort((a, b) => b.count - a.count || a.name.localeCompare(b.name));
  }

  function mostCommon(typed) {
    const times = (t) => typed.filter((x) => x === t).length;
    return typed.slice().sort((a, b) => times(b) - times(a) || a.localeCompare(b))[0];
  }

  /** actions(result) may return more elements for a name. */
  function renderResults(list, results, actions) {
    const top = results.length ? results[0].count : 0;
    list.replaceChildren(...results.map((r) => {
      const li = el('li', r.count === top ? 'top' : '');
      const line = el('div', 'line');
      line.append(el('h2', '', r.name), el('span', 'count', r.count + (r.count === 1 ? ' person' : ' people')));
      const reasons = el('ul', 'reasons');
      reasons.append(...r.reasons.map((text) => el('li', '', text)));
      li.append(line, reasons, ...(actions ? actions(r) : []));
      return li;
    }));
  }

  /**
   * The form for making, editing and withdrawing nominations.
   * send(nomination) and withdraw(id) may be asynchronous, and throw to refuse.
   * Returns update({ round, names, limit, mine, locked }).
   */
  function form(root, send, withdraw) {
    let s = { round: 0, names: [], limit: 1, mine: [], locked: true };
    let editing = null; // The id of the nomination being edited.
    let busy = false;
    let chips = '';

    const mine = el('ul', 'mine');
    const fields = el('div', 'stack');
    const suggestions = el('div', 'chips');
    suggestions.setAttribute('role', 'group');
    suggestions.setAttribute('aria-label', 'People in the room');
    const name = el('input');
    name.type = 'text';
    name.id = 'nominee';
    name.maxLength = MAX_NAME;
    name.autocomplete = 'off';
    name.placeholder = 'Tap a name, or type anyone’s';
    const nameLabel = el('label', '', 'Who?');
    nameLabel.htmlFor = name.id;
    const reason = el('textarea');
    reason.id = 'reason';
    reason.maxLength = MAX_REASON;
    reason.rows = 4;
    const reasonLabel = el('label', '', 'Why?');
    reasonLabel.htmlFor = reason.id;
    const submit = button('', 'primary', save);
    const cancel = button('Cancel', '', () => { clear(); render(); });
    const note = el('p', 'muted');
    const error = el('p', 'error');
    error.setAttribute('role', 'alert');
    fields.append(nameLabel, suggestions, name, reasonLabel, reason, submit, cancel);
    root.append(mine, fields, error, note);
    name.oninput = reason.oninput = render;

    function clear() {
      editing = null;
      name.value = reason.value = error.textContent = '';
    }

    async function run(action) {
      if (busy) return;
      busy = true;
      error.textContent = '';
      render();
      const round = s.round;
      try {
        await action();
        if (s.round === round) clear();
      } catch (e) {
        if (s.round === round) {
          error.textContent = e.code === 'paused' ? 'Nominations are paused. Try again in a moment.'
            : FAILURES.includes(e.code) ? 'That didn’t go through. Try again.' : e.message;
        }
      }
      busy = false;
      render();
    }

    function save() {
      const nomination = { name: clean(name.value), reason: clean(reason.value) };
      if (editing !== null) nomination.id = editing;
      run(() => send(nomination));
    }

    function edit(n) {
      editing = n.id;
      name.value = n.name;
      reason.value = n.reason;
      error.textContent = '';
      render();
      reason.focus();
    }

    function render() {
      const off = s.locked || busy;
      mine.hidden = !s.mine.length;
      mine.replaceChildren(...s.mine.filter((n) => n.id !== editing).map((n) => {
        const li = el('li');
        const row = el('div', 'row');
        const change = button('Edit', '', () => edit(n));
        const remove = button('Withdraw', '', () => run(() => withdraw(n.id)));
        change.setAttribute('aria-label', 'Edit your nomination of ' + n.name);
        remove.setAttribute('aria-label', 'Withdraw your nomination of ' + n.name);
        change.disabled = remove.disabled = off || editing !== null;
        row.append(change, remove);
        li.append(el('p', 'muted', 'You nominated'), el('h2', '', n.name), el('p', '', n.reason), row);
        return li;
      }));

      const left = s.limit - s.mine.length;
      fields.hidden = editing === null && left < 1;
      if (chips !== JSON.stringify(s.names)) {
        chips = JSON.stringify(s.names);
        suggestions.replaceChildren(...s.names.map((n) => button(n, 'chip', () => { name.value = n; render(); })));
      }
      for (const chip of suggestions.children) {
        chip.setAttribute('aria-pressed', String(key(chip.textContent) === key(name.value)));
        chip.disabled = off;
      }
      suggestions.hidden = !s.names.length;
      name.disabled = reason.disabled = cancel.disabled = off;
      submit.disabled = off || !clean(name.value) || !clean(reason.value);
      submit.textContent = editing !== null ? 'Save changes' : 'Nominate';
      cancel.hidden = editing === null;
      note.textContent = (fields.hidden ? 'You can change this until nominations close.'
        : s.limit === 1 ? '' : left + ' of ' + s.limit + ' nominations left.')
        + ' The host may show everyone what you write, but nobody is told who wrote it, not even the host.';
    }

    return function update(next) {
      if (next.round !== s.round) clear();
      s = next;
      // Withdrawn from another tab, for instance.
      if (editing !== null && !s.mine.some((n) => n.id === editing)) clear();
      render();
    };
  }

  /** The platform's own error codes. Any other error is one of ours, with a message to show. */
  const FAILURES = ['unavailable', 'stale_activity', 'not_eligible', 'busy'];

  window.Nominations = { MAX_NAME, MAX_REASON, button, clean, collate, el, form, key, renderResults };
})();
