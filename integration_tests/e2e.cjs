// Browser end-to-end test: real Dart core, real shell, real modules.
//   (cd host_app && dart run tool/bundle.dart) && node integration_tests/e2e.cjs [screenshotDir]
const { chromium } = require('playwright');
const { spawn } = require('node:child_process');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');

const app = path.join(__dirname, '..', 'host_app');
const shots = process.argv[2];
const port = 8791;
const api = `http://127.0.0.1:${port}`;
const data = fs.mkdtempSync(path.join(os.tmpdir(), 'cacophony_e2e_'));
const VOTE = 'io.github.pkuehne.voting';
const RACE = 'io.github.pkuehne.taprace';

const state = async () => (await fetch(`${api}/state`)).json();
async function cmd(name, body = {}) {
  const r = await fetch(`${api}/${name}`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
  });
  const json = await r.json();
  if (!r.ok) throw new Error(`${name}: ${json.error}`);
  return json;
}
async function until(what, fn, ms = 10000) {
  const end = Date.now() + ms;
  for (;;) {
    if (await fn()) return;
    if (Date.now() > end) throw new Error(`Timed out waiting for ${what}`);
    await new Promise((r) => setTimeout(r, 40));
  }
}

(async () => {
  let output = '';
  const server = spawn('dart', ['run', 'tool/dev_server.dart', `--port=${port}`, `--data=${data}`], { cwd: app, detached: true });
  server.stdout.on('data', (d) => (output += d));
  server.stderr.on('data', (d) => (output += d));
  const browser = await chromium.launch();
  const problems = [];
  const sockets = new Map();
  let step = '';
  const t = (name) => { step = name; console.log('•', name); };
  try {
    await until('dev server', () => output.includes('Module console'), 60000);

    const newPage = async (viewport = { width: 390, height: 780 }) => {
      const ctx = await browser.newContext({ viewport, hasTouch: true });
      const page = await ctx.newPage();
      page.on('pageerror', (e) => problems.push(`${step}: ${e.message}`));
      page.on('console', (m) => { if (/Content Security Policy|Refused/.test(m.text())) problems.push(`${step}: ${m.text()}`); });
      const frames = [];
      page.on('websocket', (ws) => ws.on('framereceived', (f) => frames.push(String(f.payload))));
      sockets.set(page, frames);
      return page;
    };
    const join = async (name, shown = /You’re in/) => {
      const page = await newPage();
      await page.goto((await state()).joinUrl);
      await page.fill('#name', name);
      await page.click('#join-button');
      await page.getByRole('heading', { name: shown }).waitFor();
      return page;
    };
    const shot = async (page, name) => { if (shots) await page.screenshot({ path: path.join(shots, `${name}.png`) }); };
    const inner = (page) => page.frameLocator('#stage iframe');

    t('join, duplicate name, secret leaves the address bar');
    const ann = await newPage();
    await ann.goto((await state()).joinUrl);
    assert.equal(new URL(ann.url()).hash, '');
    await shot(ann, 'join');
    await ann.fill('#name', '  Ann  ');
    await ann.click('#join-button');
    await ann.getByRole('heading', { name: 'You’re in, Ann' }).waitFor();
    await shot(ann, 'lobby');
    const ben = await newPage();
    await ben.goto((await state()).joinUrl);
    await ben.fill('#name', 'ANN');
    await ben.click('#join-button');
    await ben.getByText('already called ANN').waitFor();
    await ben.fill('#name', '<b>Ben</b>');
    await ben.click('#join-button');
    await ben.getByRole('heading', { name: 'You’re in, <b>Ben</b>' }).waitFor();

    t('approval, including a reload while waiting');
    await cmd('approval', { value: true });
    const cat = await join('Cat', /Hang on, Cat/);
    await shot(cat, 'pending');
    await cat.reload();
    await cat.getByRole('heading', { name: 'Hang on, Cat' }).waitFor();
    const firstId = (await state()).pending[0]?.id;
    await until('request renewed', async () => {
      const p = (await state()).pending;
      return p.length === 1 && p[0].name === 'Cat';
    });
    await cat.waitForTimeout(150);
    const pending = (await state()).pending;
    assert.equal(pending.length, 1, `stale request left behind (${firstId})`);
    await cmd('approve', { id: pending[0].id });
    await cat.getByRole('heading', { name: 'You’re in, Cat' }).waitFor();
    const dan = await join('Dan', /Hang on, Dan/);
    await cmd('reject', { id: (await state()).pending[0].id });
    await dan.getByText('didn’t let you in').waitFor();
    await cmd('approval', { value: false });

    t('voting: configure, save a preset, start');
    let s = await cmd('launch', { id: VOTE });
    const host = await newPage();
    await host.goto(s.hostUrl);
    await host.getByText('None yet.').waitFor();
    assert.match((await state()).startBlocker, /question/);
    await assert.rejects(cmd('start'));
    await host.fill('#question', 'Where should we eat?');
    await host.getByLabel('Option 1', { exact: true }).fill('Noodle bar');
    await host.getByLabel('Option 2', { exact: true }).fill('Pizza');
    await host.click('#add');
    await host.getByLabel('Option 3', { exact: true }).fill('Tacos');
    await host.check('#host-votes');
    await host.click('#save');
    await host.getByText('Saved.', { exact: true }).waitFor();
    await shot(host, 'host-setup');
    await until('ready', async () => (await state()).startBlocker === null);
    await ann.getByRole('heading', { name: 'You’re in, Ann' }).waitFor(); // Still in the lobby.
    await cmd('start');

    t('voting: cast, change, reconnect, refresh');
    await inner(ann).getByRole('button', { name: 'Pizza' }).click();
    await inner(ann).getByText('Vote counted').waitFor();
    await shot(ann, 'vote');
    await inner(ben).getByRole('button', { name: 'Tacos' }).click();
    await inner(ben).getByText('Vote counted').waitFor();
    await inner(ben).getByRole('button', { name: 'Pizza' }).click();
    await until('ben changed', async () =>
      (await inner(ben).getByRole('button', { name: 'Pizza' }).getAttribute('aria-pressed')) === 'true');
    await host.getByText('2 of 4').waitFor();
    const idsBefore = (await state()).participants.map((p) => p.id);
    await cmd('dropConnections');
    await until('all reconnected', async () => (await state()).participants.every((p) => p.connected));
    await ann.reload();
    await inner(ann).getByText('Vote counted').waitFor();
    assert.equal(await inner(ann).getByRole('button', { name: 'Pizza' }).getAttribute('aria-pressed'), 'true');
    assert.deepEqual((await state()).participants.map((p) => p.id), idsBefore);
    await host.locator('#host-options').getByRole('button', { name: 'Noodle bar' }).click();
    await host.getByText('3 of 4').waitFor();
    await shot(host, 'host-voting');

    t('voting: late join, pause, rename and removal while running');
    const eve = await join('Eve', /./);
    await inner(eve).getByText('Pick one').waitFor();
    await cmd('pause', { value: true });
    await eve.getByText('Paused by the host').waitFor();
    assert.ok(await inner(eve).getByRole('button', { name: 'Pizza' }).isDisabled());
    await cmd('pause', { value: false });
    await until('resumed', () => inner(eve).getByRole('button', { name: 'Pizza' }).isEnabled());
    const byName = async (n) => (await state()).participants.find((p) => p.name === n);
    await cmd('rename', { id: (await byName('Eve')).id, name: 'Evelyn' });
    await cmd('remove', { id: (await byName('Evelyn')).id });
    await eve.getByText('The host removed you').waitFor();
    await eve.reload();
    await eve.getByRole('heading', { name: 'Join the room' }).waitFor();

    t('voting: privacy of what participants received');
    await host.click('#close');
    await inner(cat).getByText('Pizza wins').waitFor();
    await shot(cat, 'results');
    await shot(host, 'host-results');
    const catSaw = sockets.get(cat).join('\n');
    for (const id of idsBefore.slice(0, 2)) assert.ok(!catSaw.includes(id), 'Cat learned another participant’s id');
    assert.ok(!catSaw.includes('"private":{'), 'Cat never voted, so has no private state');

    t('switch to the second module without rejoining; no late join there');
    s = await cmd('launch', { id: RACE });
    await ann.getByRole('heading', { name: 'You’re in, Ann' }).waitFor();
    await host.goto(s.hostUrl);
    await until('race ready', async () => (await state()).startBlocker === null);
    await cmd('start');
    const fay = await join('Fay');
    await fay.getByText('Tap Race has already started').waitFor();
    await inner(ann).getByText('First to 50!').waitFor();
    await shot(ann, 'race');
    for (let i = 0; i < 50; i++) await inner(ann).locator('#tap').dispatchEvent('pointerdown').catch(() => {});
    await inner(ann).getByText('You won!').waitFor();
    await inner(ben).getByText('Ann won').waitFor();
    await shot(host, 'host-race');
    assert.equal((await state()).activity.completed, true);

    t('host page failure pauses, restart gives a clean instance');
    await host.reload();
    await until('failure reported', async () => (await state()).activity.failure);
    await ann.getByText('Paused by the host').waitFor();
    s = await cmd('restart');
    assert.equal(s.activity.phase, 'preparing');
    await fay.getByRole('heading', { name: 'You’re in, Fay' }).waitFor();

    t('locked room, rotated invitation');
    const oldUrl = (await state()).joinUrl;
    await cmd('lock', { value: true });
    const gus = await newPage();
    await gus.goto(oldUrl);
    await gus.fill('#name', 'Gus');
    await gus.click('#join-button');
    await gus.getByText('The room is locked').waitFor();
    await cmd('lock', { value: false });
    await cmd('rotate');
    await gus.click('#action');
    await gus.click('#join-button');
    await gus.getByText('This invitation has expired').waitFor();

    t('leaving, then ending the room');
    await fay.click('#leave');
    await fay.getByText('You left the room').waitFor();
    await until('fay gone', async () => !(await byName('Fay')));
    await cmd('newRoom');
    await ann.getByText('That’s a wrap').waitFor();
    assert.deepEqual((await state()).participants, []);

    t('saved question survives into a new room');
    s = await cmd('launch', { id: VOTE });
    await host.goto(s.hostUrl);
    await host.getByRole('button', { name: 'Where should we eat?', exact: true }).click();
    assert.equal(await host.getByLabel('Option 3', { exact: true }).inputValue(), 'Tacos');

    assert.deepEqual(problems, []);
    console.log('All browser checks passed.');
  } catch (e) {
    console.error(`FAILED during: ${step}\n`, e, '\npage problems:', problems, '\n--- server ---\n' + output.slice(-3000));
    process.exitCode = 1;
  } finally {
    await browser.close();
    try { process.kill(-server.pid); } catch (_) { /* Already gone. */ }
    fs.rmSync(data, { recursive: true, force: true });
  }
})();
