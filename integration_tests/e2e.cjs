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
const PICK = 'io.github.pkuehne.picker';
const NOMINATE = 'io.github.pkuehne.nominations';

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

    t('picking people: count, limits, and who is told');
    s = await cmd('launch', { id: PICK });
    await host.goto(s.hostUrl);
    await host.getByText('Picking from 4 people.').waitFor();
    assert.ok(await host.getByLabel('Fewer').isDisabled());
    await host.check('#host-in');
    await host.getByText('Picking from 5 people.').waitFor();
    for (let i = 0; i < 4; i++) await host.getByLabel('More').click();
    assert.ok(await host.getByLabel('More').isDisabled(), 'cannot ask for more people than there are');
    await host.uncheck('#host-in');
    await until('too many blocks Start', async () => /Only 4 people/.test((await state()).startBlocker));
    await host.getByLabel('Fewer').click();
    await host.getByLabel('Fewer').click();
    await host.getByLabel('Fewer').click();
    await host.check('#turns');
    await until('picker ready', async () => (await state()).startBlocker === null);
    await shot(host, 'host-picker-setup');
    await cmd('start');
    const guests = { Ann: ann, '<b>Ben</b>': ben, Cat: cat, Fay: fay };
    const pickedNames = () => host.locator('#picked li').allTextContents();
    // Each guest's screen must agree with the host's list.
    const agree = async (names) => {
      for (const [name, page] of Object.entries(guests)) {
        const title = inner(page).locator('#title');
        if (names.includes(name)) await title.getByText('It’s you!').waitFor();
        else for (const n of names) await title.getByText(n).waitFor();
      }
    };
    await until('first pick', async () => (await pickedNames()).length === 2);
    const first = await pickedNames();
    await agree(first);
    await shot(host, 'host-picker');
    await shot(guests[first[0]], 'picked');
    await shot(guests[Object.keys(guests).find((n) => !first.includes(n))], 'not-picked');

    t('picking people: turns, refresh, rename, late join, pause');
    await host.click('#pick');
    await until('the other two', async () => (await pickedNames()).every((n) => !first.includes(n)));
    const second = await pickedNames();
    for (const page of Object.values(guests)) await inner(page).getByText('Pick 2', { exact: true }).waitFor();
    assert.equal(new Set([...first, ...second]).size, 4, 'everyone had a turn');
    await agree(second);
    await guests[second[0]].reload();
    await agree(second);
    await cmd('rename', { id: (await byName(second[0])).id, name: 'Zed' });
    await inner(guests[second[1]]).getByText('Along with Zed.').waitFor();
    await inner(guests[first[0]]).getByText('Zed').waitFor();
    await inner(guests[second[0]]).getByText(`Along with ${second[1]}.`).waitFor();
    await cmd('rename', { id: (await byName('Zed')).id, name: second[0] });
    const hal = await join('Hal', /./);
    for (const n of second) await inner(hal).locator('#title').getByText(n).waitFor();
    await host.getByText('Picking from 5 people.').waitFor();
    await cmd('pause', { value: true });
    await until('no picking while paused', () => host.locator('#pick').isDisabled());
    await cmd('pause', { value: false });
    const others = (await state()).participants.map((p) => p.id);
    const halSaw = sockets.get(hal).join('\n');
    for (const id of others.slice(0, 4)) assert.ok(!halSaw.includes(id), 'Hal learned another participant’s id');

    t('picking people: fair, never repeats within a pick, always fills the count');
    const stats = await host.evaluate(() => {
      const pool = ['a', 'b', 'c', 'd', 'e'];
      const seen = Object.fromEntries(pool.map((p) => [p, 0]));
      const pairs = new Set();
      let bad = 0;
      for (let i = 0; i < 20000; i++) {
        const { chosen } = Picker.choose(pool, 2, false, new Set());
        if (new Set(chosen).size !== 2) bad++;
        chosen.forEach((c) => seen[c]++);
        pairs.add(chosen.slice().sort().join(''));
      }
      let had = new Set();
      const turns = [];
      for (let i = 0; i < 500; i++) {
        const r = Picker.choose(pool, 2, true, had);
        if (new Set(r.chosen).size !== 2) bad++;
        had = r.had;
        turns.push(...r.chosen);
      }
      const counts = pool.map((p) => turns.filter((x) => x === p).length);
      return { seen: Object.values(seen), pairs: pairs.size, bad, all: Picker.choose(pool, 5, true, new Set(['a'])).chosen.length,
        spread: Math.max(...counts) - Math.min(...counts) };
    });
    assert.equal(stats.bad, 0);
    assert.equal(stats.pairs, 10, 'every pair can come up');
    for (const n of stats.seen) assert.ok(Math.abs(n - 8000) < 500, `uneven: ${stats.seen}`); // Over 7 standard deviations.
    assert.equal(stats.all, 5);
    assert.ok(stats.spread <= 1, `turns drifted apart: ${stats.spread}`);

    t('nominations: one each by default, required fields, edit and withdraw');
    s = await cmd('launch', { id: NOMINATE });
    await host.goto(s.hostUrl);
    await until('nominations ready', async () => (await state()).startBlocker === null);
    await host.fill('#title', 'Player of the season');
    assert.equal(await host.locator('#limit').textContent(), '1');
    assert.ok(await host.getByLabel('Fewer').isDisabled());
    await shot(host, 'host-nominations-setup');
    await cmd('start');
    const nominate = async (page, who, why, button = 'Nominate') => {
      await page.locator('#nominee').fill(who);
      await page.locator('#reason').fill(why);
      await page.getByRole('button', { name: button, exact: true }).click();
      await page.getByRole('heading', { name: who.trim(), exact: true }).waitFor();
    };
    await inner(ann).getByText('Player of the season').waitFor();
    const send = inner(ann).getByRole('button', { name: 'Nominate', exact: true });
    await inner(ann).getByRole('button', { name: 'Cat', exact: true }).click();
    assert.equal(await inner(ann).locator('#nominee').inputValue(), 'Cat');
    assert.ok(await send.isDisabled(), 'a reason is required');
    await inner(ann).locator('#reason').fill('   ');
    assert.ok(await send.isDisabled(), 'spaces are not a reason');
    await shot(ann, 'nominate');
    await nominate(inner(ann), 'Cat', 'Always turns up');
    assert.ok(await inner(ann).locator('#nominee').isHidden(), 'one each by default');
    await inner(ann).getByRole('button', { name: 'Edit' }).click();
    assert.equal(await inner(ann).locator('#reason').inputValue(), 'Always turns up');
    await nominate(inner(ann), 'Coach Benjamin', 'Never gives up on us', 'Save changes');
    await inner(ann).getByRole('button', { name: 'Withdraw' }).click();
    await inner(ann).locator('#nominee').waitFor();
    await host.getByText('0 of 5').waitFor();
    await nominate(inner(ann), 'Coach Benjamin', '<img src=x onerror=alert(1)>');
    await shot(ann, 'nominated');

    t('nominations: spellings, refresh, late join, pause, removal');
    await nominate(inner(ben), 'Benji', 'Great goals');
    await nominate(inner(cat), 'benji ', 'Great hair');
    await nominate(inner(fay), 'Benji', 'Myself, honestly');
    await host.getByText('4 of 5').waitFor();
    assert.ok(!(await host.locator('body').innerText()).includes('Great goals'), 'the host sees nothing until nominations close');
    await shot(host, 'host-nominating');
    await ann.reload();
    await inner(ann).getByRole('heading', { name: 'Coach Benjamin' }).waitFor();
    const ivy = await join('Ivy', /./);
    await inner(ivy).getByText('Who?').waitFor();
    await inner(hal).getByRole('button', { name: 'Ivy', exact: true }).waitFor(); // Offered as a name at once.
    await cmd('pause', { value: true });
    await until('no nominating while paused', () => inner(ivy).locator('#nominee').isDisabled());
    await cmd('pause', { value: false });
    await nominate(inner(ivy), 'Nobody', 'To be thrown away');
    await cmd('remove', { id: (await byName('Ivy')).id });
    await host.getByText('4 of 5').waitFor();

    t('nominations: results are the host’s until shown, and never say who');
    await host.click('#close');
    const listed = () => host.locator('#results > li').evaluateAll((all) => all.map((li) => [
      li.querySelector('h2').textContent, li.querySelector('.count').textContent, li.querySelectorAll('.reasons li').length]));
    assert.deepEqual(await listed(), [['Benji', '3 people', 3], ['Coach Benjamin', '1 person', 1]]);
    await inner(hal).getByText('Nominations have closed').waitFor();
    await shot(host, 'host-nominations');
    await hal.waitForTimeout(200);
    assert.ok(!sockets.get(hal).join('\n').includes('Great goals'), 'Hal received a reason before the host showed them');

    t('nominations: merge, undo, show everyone');
    await host.getByRole('button', { name: 'Merge another name with Benji' }).click();
    await host.getByText('Which name also means Benji?').waitFor();
    await shot(host, 'host-merging');
    await host.getByRole('button', { name: 'Coach Benjamin is the same as Benji' }).click();
    assert.deepEqual(await listed(), [['Benji', '4 people', 4]]);
    await host.getByText('Includes Coach Benjamin').waitFor();
    await host.getByRole('button', { name: 'Undo merging' }).click();
    assert.equal((await listed()).length, 2);
    await host.click('#show');
    await inner(hal).getByText('Great goals').waitFor();
    await inner(hal).getByText('<img src=x').waitFor();
    await host.getByText('Everyone can see').waitFor();
    await host.getByRole('button', { name: 'Merge another name with Benji' }).click();
    await host.getByRole('button', { name: 'Coach Benjamin is the same as Benji' }).click();
    await inner(hal).getByText('4 people').waitFor();
    await shot(hal, 'nomination-results');
    const halGot = sockets.get(hal).join('\n');
    for (const n of ['Ann', 'Cat', 'Fay']) {
      const id = (await byName(n)).id;
      assert.ok(!halGot.includes(id), 'Hal learned another participant’s id');
    }

    t('nominations: another round, with a higher limit and the host');
    await host.click('#next');
    await inner(hal).getByText('Great goals').waitFor(); // Still there while the host sets up.
    await host.click('#back');
    await host.click('#next');
    await host.getByLabel('More').click();
    await host.check('#host-in');
    await host.click('#open');
    await inner(ann).getByRole('heading', { name: 'Nominations' }).waitFor();
    await nominate(inner(ann), 'Dee', 'Kind');
    await inner(ann).getByText('1 of 2 nominations left').waitFor();
    await inner(ann).locator('#nominee').fill('DEE');
    await inner(ann).locator('#reason').fill('Kinder');
    await send.click();
    await inner(ann).getByText('You’ve already nominated DEE').waitFor();
    await nominate(inner(ann), 'Dee Smith', 'Funny');
    assert.ok(await inner(ann).locator('#nominee').isHidden());
    await nominate(host, 'dee', 'From the host');
    await host.getByText('2 of 6').waitFor();
    // The host page enforces the rules, whatever a guest's page sends.
    const refused = await ann.frames().find((f) => f !== ann.mainFrame() && f.url().includes('participant')).evaluate(async () => {
      const party = await PartySDK.participant();
      const round = party.shared.round;
      const attempt = (type, p) => party.sendAction(type, p).then(() => 'accepted', (e) => e.message);
      return [
        await attempt('nominate', { round, name: 'Third', reason: 'x' }),
        await attempt('nominate', { round, id: party.private.mine[0].id, name: 'x'.repeat(61), reason: 'x' }),
        await attempt('nominate', { round, id: party.private.mine[0].id, name: 'x', reason: 'x'.repeat(301) }),
        await attempt('nominate', { round: round - 1, name: 'Late', reason: 'x' }),
        await attempt('cheat', { round }),
      ];
    });
    assert.deepEqual(refused.map((m) => m.split(' ').slice(0, 2).join(' ')),
      ['You’ve used', 'Say who', 'Say why,', 'Nominations have', 'Unknown action.']);
    await host.click('#close');
    assert.deepEqual(await listed(), [['dee', '2 people', 2], ['Dee Smith', '1 person', 1]]);
    await host.getByRole('button', { name: /^Merge another name with dee$/i }).click();
    await host.getByRole('button', { name: 'Dee Smith is the same as' }).click();
    assert.deepEqual((await listed()).map((x) => x.slice(1)), [['2 people', 3]], 'one person counts once towards a name');

    t('leaving, then ending the room');
    await cmd('end');
    await fay.getByRole('heading', { name: 'You’re in, Fay' }).waitFor();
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
