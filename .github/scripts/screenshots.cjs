// Runs inside the emulator action. Hosts a room in the release APK, lets real guests join from
// outside the phone by reading the code off its screen, and photographs both sides.
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const net = require('node:net');
const { chromium } = require('playwright');
const jsQR = require('jsqr');
const { PNG } = require('pngjs');

const APP = 'io.github.pkuehne.cacophony';
const PHONE = '10.0.2.15';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const adb = (...args) => execFileSync('adb', args, { maxBuffer: 1 << 26 });
const sh = (cmd) => adb('shell', cmd).toString();
const screen = () => adb('exec-out', 'screencap', '-p');
const save = (name, png) => { fs.writeFileSync(`shots/${name}.png`, png); console.log(`Saved ${name}`); };

function nodes() {
  try { sh('uiautomator dump /sdcard/ui.xml'); } catch (_) { return []; }
  return sh('cat /sdcard/ui.xml').split('<node ').slice(1).map((n) => {
    const a = (k) => (n.match(new RegExp(`(?:^| )${k}="([^"]*)"`)) || [])[1] || '';
    const [x1, y1, x2, y2] = a('bounds').match(/\d+/g).map(Number);
    return { label: a('text') || a('content-desc') || a('hint'), field: a('class').endsWith('EditText'), x: (x1 + x2) >> 1, y: (y1 + y2) >> 1 };
  });
}
async function find(what) {
  for (const end = Date.now() + 40000; Date.now() < end; await sleep(500)) {
    // A number means the nth text field: Android doesn't give those a label.
    const hit = typeof what === 'number' ? nodes().filter((n) => n.field)[what] : nodes().find((n) => what.test(n.label));
    if (hit) return hit;
  }
  throw new Error(`Not on the phone's screen: ${what}. There is: ${nodes().map((n) => (n.field ? '[field] ' : '') + n.label).filter(Boolean).join(' / ')}`);
}
async function tap(what, settle = 700) {
  const n = await find(what);
  sh(`input tap ${n.x} ${n.y}`);
  await sleep(settle);
}
async function type(what, text) {
  await tap(what);
  sh(`input text '${text.replace(/ /g, '%s')}'`);
  await sleep(500);
}
const scroll = async (up) => { sh(`input swipe 540 ${up ? '700 540 1800' : '1700 540 700'} 300`); await sleep(1000); };

(async () => {
  fs.mkdirSync('shots', { recursive: true });
  adb('install', 'apk/cacophony.apk');
  sh('settings put global hide_error_dialogs 1'); // The emulator's own launcher often freezes.
  sh('am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS');
  sh('svc wifi disable');
  sh('settings put secure show_ime_with_hard_keyboard 0');
  adb('emu', 'redir', 'add', 'tcp:18080:8787');
  net.createServer((a) => {
    const b = net.connect(18080, '127.0.0.1');
    a.pipe(b).pipe(a);
    for (const s of [a, b]) s.on('error', () => { a.destroy(); b.destroy(); });
  }).listen(8787, PHONE);
  // A calm status bar.
  sh('settings put global sysui_demo_allowed 1');
  for (const c of ['enter', 'clock -e hhmm 2000', 'battery -e level 100 -e plugged false', 'notifications -e visible false',
    'network -e wifi show -e level 4 -e fully true -e mobile hide']) {
    sh(`am broadcast -a com.android.systemui.demo -e command ${c}`);
  }

  // Guests' pages use the phone's own font, which on Android is Roboto.
  const roboto = (family) => `<match target="pattern"><test name="family"><string>${family}</string></test>
    <edit name="family" mode="prepend" binding="strong"><string>Roboto</string></edit></match>`;
  fs.writeFileSync('/tmp/fonts.conf', `<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd"><fontconfig>
    <include>/etc/fonts/fonts.conf</include>${['sans', 'sans-serif', 'system-ui'].map(roboto).join('')}</fontconfig>`);
  const browser = await chromium.launch({ env: { ...process.env, FONTCONFIG_FILE: '/tmp/fonts.conf' } });
  const guests = {};
  try {
    sh(`monkey -p ${APP} -c android.intent.category.LAUNCHER 1`);
    await tap(/^Create a room/);
    await type(0, 'Friday night');
    await tap(/^Open the room/, 3000);
    await find(/Scan to join/);
    const png = PNG.sync.read(screen());
    const code = jsQR(new Uint8ClampedArray(png.data), png.width, png.height);
    if (!code) { save('unreadable-code', screen()); throw new Error('The code on the screen can’t be read'); }
    for (const name of ['Maya', 'Leo', 'Priya', 'Sam', 'Noor', 'Ben']) {
      const context = await browser.newContext({ viewport: { width: 360, height: 800 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true });
      const page = guests[name] = await context.newPage();
      await page.goto(code.data);
      await page.fill('#name', name);
      await page.click('#join-button');
      await page.getByRole('heading', { name: 'You’re in' }).waitFor();
    }
    await sleep(1500);
    save('1-room', screen());
    const inside = (page) => page.frameLocator('#stage iframe');

    await scroll();
    await tap(/^Group Vote/, 2500);
    await type(0, 'Where should we eat?');
    await type(1, 'Noodle bar');
    await type(2, 'Pizza');
    await tap(/^Add an option/);
    await type(3, 'Tacos');
    await tap(/^Start$/, 1500);
    const votes = { Maya: 'Noodle bar', Leo: 'Tacos', Priya: 'Noodle bar', Sam: 'Pizza', Noor: 'Noodle bar', Ben: 'Tacos' };
    for (const [name, choice] of Object.entries(votes)) {
      await inside(guests[name]).getByRole('button', { name: choice }).click();
      await inside(guests[name]).getByText('Vote counted').waitFor();
    }
    save('7-guest-vote', await guests.Maya.screenshot());
    for (let i = 0; i < 3 && !nodes().some((n) => /^Close voting/.test(n.label)); i++) await scroll();
    await tap(/^Close voting/, 1500);
    save('2-vote', screen());

    await tap(/^Back to lobby|^End$/, 1500);
    if (nodes().some((n) => /^End activity/.test(n.label))) await tap(/^End activity/, 1500);
    await scroll();
    await tap(/^Nominations/, 2500);
    await type(0, 'Legend of the year');
    await tap(/^Start$/, 1500);
    const nominations = {
      Maya: ['Leo', 'Drove everyone home after the storm.'], Leo: ['Priya', 'Never forgets a birthday.'],
      Priya: ['Leo', 'Fixed my bike twice and wouldn’t take a penny.'], Sam: ['Grandma Rose', 'Best Sunday dinners in town.'],
      Noor: ['Leo', 'Always first to help.'], Ben: ['Priya', 'Organised the whole trip.'],
    };
    for (const [name, [who, why]] of Object.entries(nominations)) {
      const page = inside(guests[name]);
      await page.locator('#nominee').fill(who);
      await page.locator('#reason').fill(why);
      if (name === 'Priya') save('6-guest-nominate', await guests[name].screenshot());
      await page.getByRole('button', { name: 'Nominate', exact: true }).click();
      await page.getByText('You nominated').waitFor();
    }
    await tap(/^Close nominations/, 1500);
    save('3-nominations', screen());

    await tap(/^Back to lobby|^End$/, 1500);
    if (nodes().some((n) => /^End activity/.test(n.label))) await tap(/^End activity/, 1500);
    await scroll();
    await tap(/^Pick People/, 2500);
    await tap(/^More$/);
    await tap(/^Start$/, 2000);
    save('4-pick', screen());
    for (const page of Object.values(guests)) {
      if (await inside(page).getByText('It’s you!').isVisible()) { save('5-guest-picked', await page.screenshot()); break; }
    }

    await tap(/^Back to lobby|^End$/, 1500);
    if (nodes().some((n) => /^End activity/.test(n.label))) await tap(/^End activity/, 1500);
    await scroll();
    await tap(/^Tap Race/, 2500);
    await tap(/^Start$/, 1500);
    for (const [name, taps] of Object.entries({ Maya: 41, Leo: 36, Priya: 47, Sam: 22, Noor: 31, Ben: 27 })) {
      for (let i = 0; i < taps; i++) await inside(guests[name]).locator('#tap').dispatchEvent('pointerdown');
    }
    await sleep(2500);
    save('8-race', screen());
  } catch (e) {
    console.error(`::error::${e.message}`);
    save('failed', screen());
    process.exitCode = 1;
  } finally {
    await browser.close();
  }
  process.exit();
})();
