/*! Cacophony module SDK v1. See docs/MODULE_GUIDE.md. */
(function () {
  'use strict';

  var PROTOCOL = 1;

  function id() {
    var b = new Uint8Array(12);
    crypto.getRandomValues(b);
    return Array.from(b, function (x) { return x.toString(16).padStart(2, '0'); }).join('');
  }

  /** Delivers events to handlers; holds them until the first handler exists. */
  function channel() {
    var handlers = [];
    var held = [];
    return {
      on: function (fn) {
        handlers.push(fn);
        held.splice(0).forEach(function (args) { fn.apply(null, args); });
        return function () { handlers = handlers.filter(function (h) { return h !== fn; }); };
      },
      emit: function () {
        var args = arguments;
        if (!handlers.length) { held.push(args); return; }
        handlers.slice().forEach(function (h) { h.apply(null, args); });
      },
    };
  }

  class PartyError extends Error {
    constructor(code, message) { super(message || code); this.name = 'PartyError'; this.code = code; }
  }

  // ───────────────────────────────── Host ─────────────────────────────────

  var hostPromise = null;

  function connectHost() {
    var base = location.pathname.split('/').slice(0, 3).join('/'); // /h/<capability>
    var url = 'ws://' + location.host + base + '/ws';
    var pageId = id();
    var roster = channel();
    var actions = channel();
    var lifecycle = channel();
    var calls = new Map();
    var outbox = [];
    var ws = null;
    var party = null;
    var ended = false;
    var retry = 0;

    return new Promise(function (resolve) {
      function raw(type, payload) {
        ws.send(JSON.stringify({
          protocolVersion: PROTOCOL, type: type, messageId: id(), payload: payload || {},
        }));
      }

      function send(type, payload) {
        if (ended) return;
        if (party && ws && ws.readyState === 1 && party.connected) raw(type, payload);
        else if (outbox.length < 1000) outbox.push([type, payload]);
      }

      function storageCall(op, extra) {
        return new Promise(function (ok, fail) {
          var callId = id();
          calls.set(callId, { ok: ok, fail: fail });
          send('host.storage', Object.assign({ callId: callId, op: op }, extra));
        });
      }

      function answer(p) {
        var actionId = p.actionId;
        Promise.resolve()
          .then(function () {
            return party._actionHandler({ participant: p.participant, type: p.type, payload: p.payload });
          })
          .then(
            function (result) { send('host.ack', { actionId: actionId, ok: true, result: result }); },
            function (e) {
              if (!(e instanceof PartyError)) console.error(e);
              send('host.ack', {
                actionId: actionId, ok: false,
                error: e instanceof PartyError ? e.message : 'The activity hit an error.',
              });
            }
          );
      }

      function setPhase(phase) {
        if (party.phase === phase) return;
        party.phase = phase;
        lifecycle.emit({ phase: phase });
      }

      function applyParticipant(event, participant) {
        var i = party.roster.findIndex(function (p) { return p.id === participant.id; });
        if (event === 'remove') { if (i >= 0) party.roster.splice(i, 1); }
        else if (i >= 0) party.roster[i] = participant;
        else party.roster.push(participant);
        roster.emit({ event: event, participant: participant });
      }

      /** After a socket drop, turns the difference in rosters into events. */
      function reconcile(next) {
        var before = new Map(party.roster.map(function (p) { return [p.id, p]; }));
        next.forEach(function (p) {
          var old = before.get(p.id);
          before.delete(p.id);
          if (!old) applyParticipant('join', p);
          else if (old.name !== p.name) applyParticipant('rename', p);
          else if (old.connected !== p.connected) applyParticipant(p.connected ? 'reconnect' : 'disconnect', p);
        });
        before.forEach(function (p) { applyParticipant('remove', p); });
      }

      function onInit(p) {
        if (party) {
          party.connected = true;
          reconcile(p.roster);
          setPhase(p.phase);
        } else {
          party = {
            module: p.module,
            roomTitle: p.roomTitle,
            phase: p.phase,
            roster: p.roster,
            hostParticipation: p.hostParticipation,
            maxParticipants: p.maxParticipants,
            connected: true,
            _actionHandler: null,

            onParticipantEvent: roster.on,
            onLifecycle: lifecycle.on,
            /** One handler. Its return value (or thrown PartyError) answers the participant. */
            onAction: function (fn) {
              var first = !party._actionHandler;
              party._actionHandler = fn;
              if (first) actions.on(answer);
            },
            sendTo: function (participantId, type, payload) {
              send('host.sendTo', { participantId: participantId, type: type, payload: payload });
            },
            broadcast: function (type, payload) { send('host.broadcast', { type: type, payload: payload }); },
            publishSharedState: function (state) { send('host.publishShared', { state: state }); },
            publishPrivateState: function (participantId, state) {
              send('host.publishPrivate', { participantId: participantId, state: state });
            },
            /** Tells the native app whether setup is complete, enabling Start. */
            setReady: function (ready, reason) { send('host.ready', { ready: !!ready, reason: reason }); },
            /** Suggests to the host that the activity is over. The host decides. */
            complete: function (done) { send('host.complete', { complete: done !== false }); },
            storage: {
              list: function (prefix) { return storageCall('list', { prefix: prefix || '' }); },
              get: function (key) { return storageCall('get', { key: key }); },
              put: function (key, value) { return storageCall('put', { key: key, value: value }); },
              delete: function (key) { return storageCall('delete', { key: key }); },
              usage: function () { return storageCall('usage'); },
            },
            assets: {
              url: function (assetId) { return base + '/~asset/' + encodeURIComponent(assetId); },
              put: function (assetId, blob) {
                return fetch(base + '/~asset/' + encodeURIComponent(assetId), {
                  method: 'PUT', headers: { 'Content-Type': blob.type }, body: blob,
                }).then(function (r) {
                  if (r.ok) return;
                  return r.text().then(function (t) { throw new PartyError('asset_rejected', t); });
                });
              },
              delete: function (assetId) { return storageCall('deleteAsset', { key: assetId }); },
              /** Lets participants of this activity load the asset. */
              expose: function (assetId, exposed) {
                send('host.expose', { assetId: assetId, exposed: exposed !== false });
              },
            },
          };
          resolve(party);
        }
        outbox.splice(0).forEach(function (m) { raw(m[0], m[1]); });
      }

      function open() {
        ws = new WebSocket(url);
        ws.onopen = function () { retry = 0; raw('host.hello', { pageId: pageId }); };
        ws.onmessage = function (e) {
          var m = JSON.parse(e.data);
          var p = m.payload;
          switch (m.type) {
            case 'host.ping': raw('host.pong'); break;
            case 'host.init': onInit(p); break;
            case 'host.refused': ended = true; break;
            case 'host.lifecycle':
              if (!party) break;
              if (p.roster) reconcile(p.roster);
              if (p.phase === 'ended') ended = true;
              setPhase(p.phase);
              break;
            case 'host.participant': if (party) applyParticipant(p.event, p.participant); break;
            case 'host.action': actions.emit(p); break;
            case 'host.storageResult': {
              var call = calls.get(p.callId);
              calls.delete(p.callId);
              if (call) p.ok ? call.ok(p.value) : call.fail(new PartyError(p.code, p.message));
              break;
            }
            case 'server.error': console.error('Cacophony: ' + p.message); break;
          }
        };
        ws.onclose = function () {
          if (party) party.connected = false;
          calls.forEach(function (c) { c.fail(new PartyError('disconnected', 'Lost contact with the app.')); });
          calls.clear();
          if (!ended) setTimeout(open, Math.min(200 * Math.pow(2, retry++), 3000));
        };
      }
      open();
    });
  }

  // ────────────────────────────── Participant ─────────────────────────────

  var participantPromise = null;

  function connectParticipant() {
    var messages = channel();
    var states = channel();
    var lifecycle = channel();
    var pending = new Map();
    var party = null;

    return new Promise(function (resolve) {
      function post(kind, data) {
        parent.postMessage(Object.assign({ party: PROTOCOL, kind: kind }, data), '*');
      }
      window.addEventListener('message', function (e) {
        if (e.source !== parent || !e.data || e.data.party !== PROTOCOL) return;
        var d = e.data;
        switch (d.kind) {
          case 'init':
            if (party) return;
            party = {
              module: d.module,
              participant: d.participant,
              phase: d.phase,
              connected: d.connected,
              shared: d.shared ? d.shared.state : null,
              private: d.private ? d.private.state : null,

              /** Resolves with the host's answer; rejects with a PartyError. */
              sendAction: function (type, payload, requestId) {
                return new Promise(function (ok, fail) {
                  var rid = requestId || id();
                  pending.set(rid, { ok: ok, fail: fail });
                  post('action', { type: type, payload: payload, requestId: rid });
                });
              },
              onMessage: messages.on,
              /** Called now if state exists, then on every change, as (shared, private). */
              onState: function (fn) {
                var off = states.on(fn);
                if (party.shared !== null || party.private !== null) fn(party.shared, party.private);
                return off;
              },
              onLifecycle: lifecycle.on,
              assetUrl: function (assetId) { return '~asset/' + encodeURIComponent(assetId); },
              getAsset: function (assetId) {
                return fetch(party.assetUrl(assetId)).then(function (r) {
                  if (!r.ok) throw new PartyError('not_found', 'That asset is not available.');
                  return r.blob();
                });
              },
            };
            resolve(party);
            break;
          case 'state':
            party[d.scope] = d.state;
            states.emit(party.shared, party.private);
            break;
          case 'message': messages.emit({ type: d.type, payload: d.payload }); break;
          case 'ack': {
            var p = pending.get(d.requestId);
            pending.delete(d.requestId);
            if (p) d.ok ? p.ok(d.result) : p.fail(new PartyError(d.error, d.error));
            break;
          }
          case 'lifecycle':
            Object.assign(party, d.change);
            lifecycle.emit({ phase: party.phase, connected: party.connected, participant: party.participant });
            break;
        }
      });
      post('hello');
    });
  }

  window.PartySDK = {
    version: 1,
    PartyError: PartyError,
    host: function () { return (hostPromise = hostPromise || connectHost()); },
    participant: function () { return (participantPromise = participantPromise || connectParticipant()); },
  };
})();
