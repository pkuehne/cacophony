/* Cacophony participant shell: joining, reconnecting and following the host.
   It knows nothing about any particular activity. */
(function () {
  'use strict';

  var PROTOCOL = 1;
  var $ = function (id) { return document.getElementById(id); };

  // sessionStorage lasts for this tab only: a refresh resumes, a new tab joins.
  var store = {
    get: function (k) { try { return sessionStorage.getItem('cacophony.' + k); } catch (e) { return memory[k] || null; } },
    set: function (k, v) {
      memory[k] = v;
      try {
        if (v === null) sessionStorage.removeItem('cacophony.' + k);
        else sessionStorage.setItem('cacophony.' + k, v);
      } catch (e) { /* Private mode: memory only. */ }
    },
  };
  var memory = {};

  var hash = new URLSearchParams(location.hash.slice(1));
  if (hash.get('i')) {
    store.set('invite', hash.get('i'));
    history.replaceState(null, '', '/'); // Keep the secret out of the address bar.
  }

  // Lets the host recognise a repeated join from this tab, for example when the
  // phone slept while waiting and the answer never arrived.
  var joinKey = store.get('joinKey') || uid();
  store.set('joinKey', joinKey);

  var ws = null;
  var intent = null; // 'join' | 'resume' | null: what to do on (re)connect.
  var stopped = false;
  var online = false;
  var attempts = 0;
  var retryTimer = null;
  var lastHeard = 0;
  var sessionId = null;
  var me = null;
  var roomTitle = '';
  var activity = null; // { id, module, phase, shared, private, frame, ready, buffer }
  var outstanding = new Map(); // requestId → action, resent after a reconnect.

  function uid() {
    var b = new Uint8Array(12);
    crypto.getRandomValues(b);
    return Array.from(b, function (x) { return x.toString(16).padStart(2, '0'); }).join('');
  }

  // ────────────────────────────── Screens ──────────────────────────────

  /** Shows a full-page platform screen. All text is set as text, never HTML. */
  function show(o) {
    $('stage').hidden = true;
    $('screen').hidden = false;
    document.body.className = o.live ? 'live' : '';
    $('heading').textContent = o.heading;
    $('detail').textContent = o.detail || '';
    $('join').hidden = !o.form;
    $('leave').hidden = !o.leave;
    $('action').hidden = !o.action;
    if (o.action) { $('action').textContent = o.action; $('action').onclick = o.run; }
  }

  function banner(text) {
    $('banner').textContent = text || '';
    $('banner').hidden = !text;
  }

  function showJoin(error) {
    show({ heading: 'Join the room', form: true });
    $('name').value = $('name').value || store.get('name') || '';
    $('join-button').disabled = false;
    $('join-button').textContent = 'Join';
    $('join-error').textContent = error || '';
  }

  function showLobby(waitingFor) {
    show({
      heading: 'You’re in, ' + me.name,
      detail: waitingFor
        ? waitingFor + ' has already started. You’ll join in when the host starts the next activity.'
        : (roomTitle ? roomTitle + '. ' : '') + 'Keep this page open. The host will start something soon.',
      live: true,
      leave: true,
    });
  }

  var endings = {
    bad_invite: ['This invitation has expired', 'Scan the QR code on the host’s screen again.'],
    locked: ['The room is locked', 'Ask the host to unlock it, then try again.', 'Try again'],
    full: ['The room is full', 'Ask the host to make space, then try again.', 'Try again'],
    rejected: ['The host didn’t let you in', 'If that was a mistake, ask them and try again.', 'Ask again'],
    removed: ['The host removed you', 'You can ask to join again.', 'Join again'],
    bad_credential: ['Your place in the room is gone', 'Join again to continue.', 'Join again'],
    replaced: ['You’re playing in another tab', 'This room is open somewhere else on your device.', 'Use this tab'],
    ended: ['That’s a wrap', 'The host ended the room. You can close this page.'],
  };

  function finish(code) {
    stopped = true;
    store.set('waiting', null);
    var retryJoin = code !== 'replaced';
    if (retryJoin) { store.set('credential', null); outstanding.clear(); }
    if (code === 'ended' || code === 'bad_invite') store.set('invite', null);
    unmount();
    banner('');
    var e = endings[code] || ['Disconnected', 'Scan the QR code again to rejoin.'];
    show({
      heading: e[0], detail: e[1], action: e[2],
      run: function () {
        stopped = false;
        if (!retryJoin) { intent = 'resume'; connect(); } else showJoin();
      },
    });
  }

  // ───────────────────────────── Connection ────────────────────────────

  function send(type, payload, instanceId) {
    if (!ws || ws.readyState !== 1) return false;
    ws.send(JSON.stringify({
      protocolVersion: PROTOCOL, sessionId: sessionId, activityInstanceId: instanceId || null,
      type: type, messageId: uid(), payload: payload || {},
    }));
    return true;
  }

  function connect() {
    clearTimeout(retryTimer);
    if (stopped || !intent) return;
    if (ws) { ws.onclose = null; ws.close(); }
    var socket = ws = new WebSocket('ws://' + location.host + '/ws');
    lastHeard = Date.now();
    socket.onopen = function () {
      if (intent === 'resume') send('client.resume', { credential: store.get('credential') });
      else send('client.join', {
        invite: store.get('invite') || '', name: store.get('name'), joinKey: joinKey,
      });
    };
    socket.onmessage = function (e) {
      lastHeard = Date.now();
      receive(JSON.parse(e.data));
    };
    socket.onclose = function () {
      if (ws !== socket) return;
      ws = null;
      setOnline(false);
      if (stopped || !intent) return;
      attempts++;
      if (me || attempts > 1) {
        var text = 'Connection lost. Reconnecting…';
        if (attempts > 4) text = 'Can’t reach the host. Check you’re on the same Wi-Fi and that the host’s app is open.';
        banner(text);
      }
      var delay = Math.min(400 * Math.pow(1.7, attempts - 1), 4000);
      retryTimer = setTimeout(connect, delay * (0.8 + Math.random() * 0.4));
    };
  }

  function setOnline(value) {
    if (online === value) return;
    online = value;
    if (value) { attempts = 0; banner(''); }
    toModule('lifecycle', { change: { connected: value } });
  }

  setInterval(function () {
    if (!ws || ws.readyState > 1) return;
    if (Date.now() - lastHeard > 12000) {
      // Half-open after sleep or a Wi-Fi change; the browser may never notice.
      var dead = ws;
      var closed = dead.onclose;
      dead.onclose = null;
      dead.close();
      closed();
    } else send('client.ping');
  }, 4000);

  function nudge() {
    if (document.visibilityState !== 'visible' || stopped || !intent) return;
    if (!ws || ws.readyState > 1) { attempts = Math.min(attempts, 1); connect(); }
    else { lastHeard = Math.min(lastHeard, Date.now() - 7000); send('client.ping'); }
  }
  document.addEventListener('visibilitychange', nudge);
  window.addEventListener('pageshow', nudge);
  window.addEventListener('online', nudge);

  // ───────────────────────────── Messages ──────────────────────────────

  function receive(m) {
    var p = m.payload;
    // Anything about an activity we are no longer in is stale.
    if (m.activityInstanceId && m.type !== 'activity.start' && m.type !== 'module.ack' &&
        (!activity || activity.id !== m.activityInstanceId)) return;
    switch (m.type) {
      case 'session.pending':
        sessionId = m.sessionId;
        attempts = 0;
        store.set('waiting', '1');
        banner('');
        show({ heading: 'Hang on, ' + p.name, detail: 'The host needs to let you in.', live: true, leave: true });
        break;
      case 'session.admitted':
        sessionId = m.sessionId;
        me = { id: p.participantId, name: p.name };
        roomTitle = p.title || '';
        document.title = roomTitle || 'Cacophony';
        if (p.credential) store.set('credential', p.credential);
        store.set('name', p.name);
        store.set('waiting', null);
        intent = 'resume';
        setOnline(true);
        break;
      case 'session.renamed':
        me.name = p.name;
        store.set('name', p.name);
        if (activity) toModule('lifecycle', { change: { participant: me } });
        else showLobby();
        break;
      case 'session.lobby': unmount(); showLobby(p.waitingFor); break;
      case 'session.denied': finish(p.code); break;
      case 'activity.start': startActivity(m.activityInstanceId, p); break;
      case 'activity.phase':
        activity.phase = p.phase;
        banner(p.phase === 'paused' ? 'Paused by the host' : '');
        toModule('lifecycle', { change: { phase: p.phase } });
        break;
      case 'activity.end': unmount(); banner(''); showLobby(); break;
      case 'module.state':
        activity[p.scope] = { revision: p.revision, state: p.state };
        toModule('state', { scope: p.scope, state: p.state });
        break;
      case 'module.message': toModule('message', { type: p.type, payload: p.payload }); break;
      case 'module.ack':
        outstanding.delete(p.requestId);
        toModule('ack', { requestId: p.requestId, ok: p.ok, result: p.result, error: p.error });
        break;
      case 'server.error':
        if (p.code === 'invalid_name' || p.code === 'name_taken') {
          intent = null;
          ws.close();
          banner('');
          showJoin(p.message);
        }
        break;
    }
  }

  // ───────────────────────────── Activities ────────────────────────────

  function startActivity(id, p) {
    banner(p.phase === 'paused' ? 'Paused by the host' : '');
    if (activity && activity.id === id) {
      // Reconnected to the activity already on screen: refresh its state.
      activity.phase = p.phase;
      toModule('lifecycle', { change: { phase: p.phase, connected: true } });
      ['shared', 'private'].forEach(function (scope) {
        var next = p[scope], old = activity[scope];
        if (!next || (old && old.revision >= next.revision)) return;
        activity[scope] = next;
        toModule('state', { scope: scope, state: next.state });
      });
      outstanding.forEach(function (a) { send('module.action', a, id); });
      return;
    }
    unmount();
    outstanding.clear();
    var frame = document.createElement('iframe');
    // Opaque origin: activity code cannot read this page's credential.
    frame.setAttribute('sandbox', 'allow-scripts allow-forms');
    frame.setAttribute('allow', 'autoplay; fullscreen');
    frame.title = p.module.name;
    activity = { id: id, module: p.module, phase: p.phase, shared: p.shared, private: p.private, frame: frame, ready: false, buffer: [] };
    frame.src = p.url;
    $('stage').appendChild(frame);
    $('screen').hidden = true;
    $('stage').hidden = false;
  }

  function unmount() {
    if (activity) activity.frame.remove();
    activity = null;
  }

  function toModule(kind, data) {
    if (!activity) return;
    var message = Object.assign({ party: PROTOCOL, kind: kind }, data);
    if (activity.ready) activity.frame.contentWindow.postMessage(message, '*');
    // Snapshots are part of init, so only one-off messages need holding.
    else if (kind === 'message' && activity.buffer.length < 200) activity.buffer.push(message);
  }

  window.addEventListener('message', function (e) {
    if (!activity || e.source !== activity.frame.contentWindow || !e.data || e.data.party !== PROTOCOL) return;
    var d = e.data;
    if (d.kind === 'hello') {
      activity.ready = true;
      toModule('init', {
        module: activity.module, participant: me, phase: activity.phase, connected: online,
        shared: activity.shared, private: activity.private,
      });
      activity.buffer.splice(0).forEach(function (m) { activity.frame.contentWindow.postMessage(m, '*'); });
    } else if (d.kind === 'action') {
      var action = { type: d.type, payload: d.payload, requestId: d.requestId };
      if (outstanding.size >= 100) {
        toModule('ack', { requestId: d.requestId, ok: false, error: 'busy' });
        return;
      }
      outstanding.set(d.requestId, action);
      send('module.action', action, activity.id);
    }
  });

  // ─────────────────────────────── Start ───────────────────────────────

  $('join').addEventListener('submit', function (e) {
    e.preventDefault();
    var name = $('name').value.trim();
    if (!name) {
      $('join-error').textContent = 'Enter a name so the others know who you are.';
      $('name').focus();
      return;
    }
    store.set('name', name);
    $('join-error').textContent = '';
    $('join-button').disabled = true;
    $('join-button').textContent = 'Joining…';
    intent = 'join';
    stopped = false;
    attempts = 0;
    connect();
  });

  $('leave').addEventListener('click', function () {
    send('client.leave');
    stopped = true;
    me = null;
    store.set('credential', null);
    store.set('waiting', null);
    if (ws) { ws.onmessage = null; ws.close(); }
    unmount();
    show({
      heading: 'You left the room', action: 'Join again',
      run: function () { stopped = false; intent = null; showJoin(); },
    });
  });

  if (store.get('credential')) { intent = 'resume'; show({ heading: 'Welcome back', detail: 'Reconnecting…', live: true }); connect(); }
  else if (store.get('invite') && store.get('waiting')) { intent = 'join'; show({ heading: 'Hang on, ' + store.get('name'), detail: 'The host needs to let you in.', live: true, leave: true }); connect(); }
  else if (store.get('invite')) showJoin();
  else show({ heading: 'Scan to join', detail: 'Scan the QR code on the host’s screen with your camera.' });
})();
