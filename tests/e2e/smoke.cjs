// End-to-end smoke test on a simulated low-cost Android phone: slow CPU and slow
// mobile data. Checks the core journey and saves screenshots.
//
//   node tests/e2e/smoke.cjs http://127.0.0.1:4322 ./screenshots
//
// Uses the Playwright that is installed on the machine (require('playwright')).
const { chromium, devices } = require('playwright');
const fs = require('node:fs');
const path = require('node:path');

const base = process.argv[2] ?? 'http://127.0.0.1:4322';
const outDir = process.argv[3] ?? 'screenshots';
fs.mkdirSync(outDir, { recursive: true });

const failures = [];
function check(condition, message) {
  console.log(`${condition ? 'PASS' : 'FAIL'}  ${message}`);
  if (!condition) failures.push(message);
}

async function phone(browser) {
  const context = await browser.newContext({ ...devices['Moto G4'] });
  const page = await context.newPage();
  const cdp = await context.newCDPSession(page);
  await cdp.send('Emulation.setCPUThrottlingRate', { rate: 4 });
  await cdp.send('Network.enable');
  // Roughly a weak 3G connection: 400 kbit/s down, 300 ms latency.
  await cdp.send('Network.emulateNetworkConditions', {
    offline: false,
    latency: 300,
    downloadThroughput: (400 * 1024) / 8,
    uploadThroughput: (200 * 1024) / 8,
  });
  let bytes = 0;
  cdp.on('Network.loadingFinished', (e) => (bytes += e.encodedDataLength));
  return { context, page, bytes: () => bytes, resetBytes: () => (bytes = 0) };
}

(async () => {
  const browser = await chromium.launch();
  const { context, page, bytes, resetBytes } = await phone(browser);

  // Home page.
  let start = Date.now();
  await page.goto(`${base}/`, { waitUntil: 'load' });
  const homeMs = Date.now() - start;
  const cards = await page.locator('.q-card').count();
  check(cards >= 10, `home lists the ranked questions (${cards})`);
  check(bytes() < 60 * 1024, `home downloads under 60 KB on first visit (${Math.round(bytes() / 1024)} KB)`);
  check(homeMs < 4000, `home loads in under 4 s on slow 3G with a slow CPU (${homeMs} ms)`);
  await page.screenshot({ path: path.join(outDir, '1-home.png'), fullPage: false });
  await page.screenshot({ path: path.join(outDir, '1-home-full.png'), fullPage: true });

  // Question page: open, add a name in one tap, share.
  resetBytes();
  start = Date.now();
  await page.goto(`${base}/q/2`, { waitUntil: 'load' });
  const questionMs = Date.now() - start;
  check(questionMs < 4000, `question page loads in under 4 s (${questionMs} ms)`);
  const title = await page.locator('meta[property="og:title"]').getAttribute('content');
  check(Boolean(title && title.includes('price of food')), 'question page has a link-preview title');
  const whatsapp = await page.locator('a.btn-whatsapp').getAttribute('href');
  check(
    whatsapp.startsWith('https://wa.me/?text=') && decodeURIComponent(whatsapp).includes('/q/2'),
    'WhatsApp share link carries the question and its address',
  );
  await page.screenshot({ path: path.join(outDir, '2-question.png'), fullPage: false });

  const countBefore = Number((await page.locator('[data-count-for="2"]').first().textContent()).replace(/,/g, ''));
  await page.locator('[data-asking-button]').click();
  await page.locator('[data-asking-button]', { hasText: "You're asking this" }).waitFor({ timeout: 15000 });
  const countAfter = Number((await page.locator('[data-count-for="2"]').first().textContent()).replace(/,/g, ''));
  check(countAfter === countBefore + 1, `one tap adds a name and the count goes up (${countBefore} to ${countAfter})`);
  await page.screenshot({ path: path.join(outDir, '3-question-after-tap.png'), fullPage: false });

  await page.reload({ waitUntil: 'load' });
  const stillBacked = await page.locator('[data-asking-button]').textContent();
  check(stillBacked.includes("You're asking this"), 'after a reload the page remembers you already asked');
  await page.screenshot({ path: path.join(outDir, '3b-question-full.png'), fullPage: true });

  // The link-preview card: right tags, a real PNG, 1200 x 630, small enough for WhatsApp.
  const ogImage = await page.locator('meta[property="og:image"]').getAttribute('content');
  check(Boolean(ogImage && ogImage.endsWith('/og/q/2.png')), 'question page points its preview at its own card');
  const cardUrl = `${base}/og/q/2.png`;
  const cardRes = await page.request.get(cardUrl);
  const card = await cardRes.body();
  const isPng = card.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]));
  const [w, h] = [card.readUInt32BE(16), card.readUInt32BE(20)];
  check(cardRes.status() === 200 && isPng, 'the card is a PNG');
  check(w === 1200 && h === 630, `the card is 1200 x 630 (${w} x ${h})`);
  check(card.length < 300 * 1024, `the card is under WhatsApp's 300 KB limit (${Math.round(card.length / 1024)} KB)`);
  fs.writeFileSync(path.join(outDir, '7-card.png'), card);
  check((await page.request.get(`${base}/og/q/36.png`)).status() === 404, 'no card for a question still in review');
  const homeOg = await (await page.request.get(`${base}/`)).text();
  check(homeOg.includes('/og/home.png'), 'home page has a preview card too');

  // A frozen question with an integrity note, and a demoted one.
  await page.goto(`${base}/q/8`, { waitUntil: 'load' });
  check((await page.locator('.note').count()) >= 1, 'frozen question shows its integrity note');
  check((await page.locator('[data-asking-button]').count()) === 0, 'frozen question has no add-name button');
  await page.screenshot({ path: path.join(outDir, '4-frozen.png'), fullPage: true });

  await page.goto(`${base}/q/32`, { waitUntil: 'load' });
  check((await page.locator('.notice-warn').count()) === 1, 'demoted question shows why it was moved');

  // Ask page: similar questions appear while typing.
  await page.goto(`${base}/ask`, { waitUntil: 'load' });
  await page.locator('textarea').fill('How will you fix the electricity supply in my area?');
  await page.locator('[data-similar]:not([hidden])').waitFor({ timeout: 15000 });
  const suggestions = await page.locator('[data-similar-list] li').count();
  check(suggestions >= 1, `ask page suggests similar questions while typing (${suggestions})`);
  await page.screenshot({ path: path.join(outDir, '5-ask.png'), fullPage: false });

  await page.goto(`${base}/rules`, { waitUntil: 'load' });
  await page.screenshot({ path: path.join(outDir, '6-rules.png'), fullPage: false });

  await context.close();
  await browser.close();
  console.log(failures.length ? `\n${failures.length} failed` : '\nAll passed');
  process.exit(failures.length ? 1 : 0);
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
