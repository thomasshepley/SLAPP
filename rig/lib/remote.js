// The web remote kept open, told what to do line by line on stdin: "shot name", "click x y", "key Enter", "end".
const { chromium } = require('playwright');
const OUT = 'C:/rig/out/web/';
require('fs').mkdirSync(OUT, { recursive: true });
(async () => {
  const b = await chromium.launch({ args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader'] });
  const p = await (await b.newContext({ viewport: { width: 1366, height: 900 } })).newPage();
  await p.goto('http://127.0.0.1:8080/?user=Remote&password=', { waitUntil: 'load', timeout: 30000 });
  await p.waitForTimeout(6000);
  console.log('ready');
  for await (const l of require('readline').createInterface({ input: process.stdin })) {
    const [w, a, c] = l.trim().split(' ');
    if (w === 'shot') await p.screenshot({ path: OUT + a + '.png' });
    if (w === 'click') await p.mouse.click(+a, +c, { delay: 80 });
    if (w === 'key') await p.keyboard.press(a);
    if (w === 'end') break;
    console.log('done ' + w);
  }
  await b.close();
})().catch(e => { console.log('ERR ' + e.message.slice(0, 400)); process.exit(1); });
