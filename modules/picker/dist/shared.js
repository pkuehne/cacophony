(function () {
  'use strict';
  window.Picker = {
    /** ['Ann', 'Ben', 'Cat'] → 'Ann, Ben and Cat' */
    list: function (names) {
      return names.length < 2 ? names.join('') : names.slice(0, -1).join(', ') + ' and ' + names[names.length - 1];
    },

    /**
     * Chooses `count` of `pool`, each equally likely. With `turns`, people not in
     * `had` go first. Returns the chosen and who has now had a turn.
     */
    choose: function (pool, count, turns, had) {
      const fresh = shuffle(turns ? pool.filter((id) => !had.has(id)) : pool);
      const chosen = fresh.slice(0, count);
      if (chosen.length === count) return { chosen, had: new Set([...had, ...chosen]) };
      // Everyone has had a turn, so a new round begins with whoever fills the gap.
      const extra = shuffle(pool.filter((id) => !chosen.includes(id))).slice(0, count - chosen.length);
      return { chosen: chosen.concat(extra), had: new Set(extra) };
    },
  };

  function shuffle(items) {
    const a = items.slice();
    for (let i = a.length - 1; i > 0; i--) {
      const j = below(i + 1);
      [a[i], a[j]] = [a[j], a[i]];
    }
    return a;
  }

  /** A fair whole number from 0 to n - 1. */
  function below(n) {
    const limit = Math.floor(4294967296 / n) * n; // Beyond this, some results would be likelier.
    const v = new Uint32Array(1);
    do crypto.getRandomValues(v); while (v[0] >= limit);
    return v[0] % n;
  }
})();
