// Drives MA3's web remote in a browser and records what the page does: resources, message shapes, sizes.
const { chromium } = require('playwright');
const fs = require('fs');
const OUT = 'C:/rig/out/web/';
fs.mkdirSync(OUT, { recursive: true });
const log = (...a) => console.log(...a.map(x => typeof x === 'string' ? x : JSON.stringify(x)));
const wait = ms => new Promise(r => setTimeout(r, ms));

// The shape of a message, never its content: key names and types, sizes, first bytes of binary frames.
function shape(v, d = 0) {
  if (v === null) return 'null';
  if (Array.isArray(v)) return v.length ? [shape(v[0], d + 1), 'x' + v.length] : [];
  if (typeof v === 'object') return d > 3 ? '{}' : Object.fromEntries(Object.entries(v).slice(0, 30).map(([k, x]) => [k, shape(x, d + 1)]));
  if (typeof v === 'string') return v.length < 24 && /^[\w .:/-]*$/.test(v) ? `"${v}"` : `string(${v.length})`;
  return `${typeof v} ${v}`;
}
function describe(p) {
  if (typeof p !== 'string') return `binary first bytes ${Buffer.from(p).subarray(0, 16).toString('hex')}`;
  try { return JSON.stringify(shape(JSON.parse(p))); } catch { return 'text ' + JSON.stringify(p.slice(0, 80)); }
}
function watch(p, tag) {
  const w = { t0: Date.now(), n: {}, bytes: {}, seen: [], order: [] };
  p.on('websocket', ws => {
    log(tag, 'websocket', ws.url());
    for (const [dir, ev] of [['in', 'framereceived'], ['out', 'framesent']]) ws.on(ev, f => {
      const d = f.payload, bin = typeof d !== 'string';
      let kind = bin ? 'binary' : 'text';
      if (!bin) try { const j = JSON.parse(d); kind = j.requestType || j.responseType || j.type || j.cmd || Object.keys(j).slice(0, 3).join('+'); } catch { }
      const k = dir + ' ' + kind;
      w.n[k] = (w.n[k] || 0) + 1; w.bytes[k] = (w.bytes[k] || 0) + d.length;
      if (w.n[k] <= 3) w.seen.push(`${Date.now() - w.t0} ms ${k} ${d.length} B ${describe(d)}`);
    });
    ws.on('close', () => log(tag, 'websocket closed'));
  });
  p.on('console', m => log(tag, 'console', m.type(), m.text().slice(0, 200)));
  p.on('pageerror', e => log(tag, 'pageerror', e.message.slice(0, 200)));
  return w;
}
const sizes = p => p.evaluate(() => ({
  inner: [innerWidth, innerHeight, devicePixelRatio],
  canvases: [...document.querySelectorAll('canvas,video,img')].map(c => [c.tagName, c.id, c.width || c.videoWidth, c.height || c.videoHeight, Math.round(c.getBoundingClientRect().width), Math.round(c.getBoundingClientRect().height)]),
  inputs: [...document.querySelectorAll('input,button,select')].map(c => [c.tagName, c.id, c.name, c.type, c.placeholder || '', (c.innerText || '').slice(0, 30)]),
}));
(async () => {
  const b = await chromium.launch({ args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader'] });
  const base = 'http://127.0.0.1:8080/';
  // 1. the plain page
  let c = await b.newContext({ viewport: { width: 1366, height: 900 } });
  let p = await c.newPage();
  const w1 = watch(p, 'plain');
  const res = [];
  p.on('response', r => res.push([r.status(), r.request().resourceType(), r.headers()['content-type'] || '', r.headers()['content-length'] || '', r.url().replace(base, '/')]));
  await p.goto(base, { waitUntil: 'load', timeout: 30000 });
  await wait(6000);
  log('title', await p.title(), 'url', p.url());
  log('resources', res);
  log('sizes', await sizes(p));
  await p.screenshot({ path: OUT + '1-plain.png' });
  log('messages', w1.n, w1.bytes); w1.seen.forEach(s => log('  ', s));
  // log in by hand if it shows a form
  const pw = p.locator('input[type=password]');
  if (await pw.count() && await pw.first().isVisible()) {
    const u = p.locator('input:not([type=password])').first();
    if (await u.count()) await u.fill('Remote').catch(() => { });
    await pw.first().fill('remote');
    await p.keyboard.press('Enter');
    await wait(5000);
    await p.screenshot({ path: OUT + '2-after-login.png' });
    log('after login form', await sizes(p));
  }
  await c.close();
  // 2. the link that carries the login, two sizes
  const pass = process.argv[2] ?? '';
  for (const [wd, h] of [[1366, 900], [820, 1100]]) {
    c = await b.newContext({ viewport: { width: wd, height: h } });
    p = await c.newPage();
    const tag = `${wd}x${h}`, w = watch(p, tag);
    await p.goto(`${base}?user=Remote&password=${pass}`, { waitUntil: 'load', timeout: 30000 });
    await wait(7000);
    log(tag, 'sizes', await sizes(p));
    await p.screenshot({ path: OUT + `3-link-${tag}.png` });
    log(tag, 'messages', w.n, w.bytes); w.seen.forEach(s => log('  ', s));
    if (wd === 1366) {
      fs.writeFileSync('C:/rig/state/web_ready', '1');
      // 3. the keyboard
      const before = { ...w.n };
      await p.mouse.move(400, 300);
      await p.keyboard.type('Fixture 1 Thru 5', { delay: 60 });
      await wait(1200);
      await p.screenshot({ path: OUT + '4-typed.png' });
      fs.writeFileSync('C:/rig/state/web_typed', '1'); await wait(2500);
      await p.keyboard.press('Enter');
      await wait(1500);
      await p.screenshot({ path: OUT + '5-entered.png' });
      fs.writeFileSync('C:/rig/state/web_entered', '1'); await wait(2500);
      log('new messages while typing', Object.fromEntries(Object.entries(w.n).map(([k, v]) => [k, v - (before[k] || 0)])));
      w.seen.slice(-8).forEach(s => log('  ', s));
    }
    const nw = wd === 1366 ? [1000, 700] : [1100, 820];
    await p.setViewportSize({ width: nw[0], height: nw[1] });
    await wait(4000);
    log(tag, 'after resize to', nw, await sizes(p));
    await p.screenshot({ path: OUT + `6-resized-${nw.join('x')}.png` });
    const n0 = { ...w.n }, b0 = { ...w.bytes };
    await wait(5000);
    log(tag, 'per second, idle:', Object.fromEntries(Object.entries(w.n).map(([k, v]) => [k, [(v - (n0[k] || 0)) / 5, Math.round((w.bytes[k] - (b0[k] || 0)) / 5) + ' B']])));
    await c.close();
  }
  await b.close();
})().catch(e => { log('ERR', e.message.slice(0, 600)); process.exit(1); });
