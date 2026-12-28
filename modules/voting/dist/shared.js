/* Rendering used by both the host and participant pages. */
(function () {
  'use strict';
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }

  window.Voting = {
    el: el,

    outcome: function (results) {
      var top = Math.max.apply(null, results.map(function (r) { return r.votes; }));
      if (!top) return 'Nobody voted';
      var winners = results.filter(function (r) { return r.votes === top; });
      return winners.length === 1 ? winners[0].text + ' wins' : 'It’s a tie';
    },

    renderResults: function (list, results) {
      var total = results.reduce(function (n, r) { return n + r.votes; }, 0);
      var top = Math.max.apply(null, results.map(function (r) { return r.votes; }));
      list.replaceChildren.apply(list, results.slice().sort(function (a, b) { return b.votes - a.votes; }).map(function (r) {
        var li = el('li', r.votes && r.votes === top ? 'win' : '');
        var line = el('div', 'line');
        line.append(el('span', '', r.text), el('span', 'count', r.votes + (r.votes === 1 ? ' vote' : ' votes')));
        var track = el('div', 'track');
        var fill = el('div', 'fill');
        fill.style.width = (total ? (r.votes / total) * 100 : 0) + '%';
        track.append(fill);
        li.append(line, track);
        return li;
      }));
    },

    renderOptions: function (box, options, chosen, locked, onPick) {
      box.replaceChildren.apply(box, options.map(function (o) {
        var b = el('button', 'option', o.text);
        b.type = 'button';
        b.setAttribute('aria-pressed', String(o.id === chosen));
        b.disabled = locked;
        b.onclick = function () { onPick(o.id); };
        return b;
      }));
    },
  };
})();
