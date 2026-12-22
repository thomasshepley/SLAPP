// Downloads onPC the normal way: MA's page, the file's link, "Accept and download".
const { chromium } = require('playwright');
const FILE = 'grandMA3_onPC_win_v2.5.1.1.zip';
(async () => {
  const out = process.argv[2];
  const b = await chromium.launch({ channel: 'chrome' });
  const p = await (await b.newContext({ acceptDownloads: true })).newPage();
  await p.goto('https://www.malighting.com/downloads/products/grandma3/', { waitUntil: 'domcontentloaded', timeout: 90000 });
  await p.waitForTimeout(4000);
  for (const t of ['Save', 'Reject', 'Deny', 'Decline', 'Only necessary', 'Necessary only']) {
    const x = p.getByRole('button', { name: t }).first();
    if (await x.count() && await x.isVisible()) { await x.click(); break; }
  }
  await p.locator(`a[title="${FILE}"]`).first().evaluate(e => e.click());
  await p.waitForTimeout(4000);
  const [d] = await Promise.all([
    p.waitForEvent('download', { timeout: 60000 }),
    p.locator('.js-download-popup-accept').first().click(),
  ]);
  await d.saveAs(`${out}/${FILE}`);
  if (await d.failure()) throw new Error(await d.failure());
  console.log('saved', d.suggestedFilename());
  await b.close();
})().catch(e => { console.log('ERR', e.message.slice(0, 500)); process.exit(1); });
