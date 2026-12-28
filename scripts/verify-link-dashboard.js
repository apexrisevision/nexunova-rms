/**
 * THE LINK DASHBOARD AND ITS 3D DOOR (26-Dec-2026).
 * Awami's real payload is read through the real function inside a rolled-back transaction (a temporary
 * link, nothing kept); every other call is a stand-in. Checks: no name form when signed in, the floor
 * reserve rows, the menu behind the name, the 3D frame built from the payload, and a unit chosen in 3D
 * opening its sheet on the link.
 *
 *   node scripts/verify-link-dashboard.js
 */
const fs = require('fs'), path = require('path'), http = require('http'), puppeteer = require('puppeteer-core');
const { q } = require('./_sbq.js');
const ROOT = path.resolve(__dirname, '..'), PORT = 4232, BASE = 'http://127.0.0.1:' + PORT, LINK = 'zzdashverifytoken01';
const MIME = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.png': 'image/png', '.svg': 'image/svg+xml', '.json': 'application/json', '.jpg': 'image/jpeg' };
const BROWSERS = ['C:/Program Files/Google/Chrome/Application/chrome.exe', 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe'];
const sleep = ms => new Promise(r => setTimeout(r, ms));
let FAILED = false, DONE = false;
process.on('uncaughtException', e => { if (!DONE) throw e; });
const check = (c, m) => { console.log((c ? '  \u2705 ' : '  \u274C ') + m); if (!c) FAILED = true; };

(async () => {
  const r = await q(`BEGIN; insert into public.availability_links (company_id, project_id, label, token_hash)
    values ('96d210e7-e63b-4ef0-b1d0-74e622eac7ce','59ded55b-9bc2-45b2-a372-49fc31807fa9','zz verify dashboard', public._availability_token_hash('${LINK}'));
    select public.get_public_availability('${LINK}') p; ROLLBACK;`);
  const payload = r[0].p, all = payload.floors.flatMap(f => f.units);
  const TOT = all.length.toLocaleString('en-US'), FREE = all.filter(u => u.s === 'available').length;
  const srv = http.createServer((req, res) => {
    const u = decodeURIComponent(req.url.split('?')[0]), p = u.startsWith('/a/') ? path.join(ROOT, 'availability.html') : path.join(ROOT, u);
    if (!p.startsWith(ROOT) || !fs.existsSync(p) || fs.statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
    res.writeHead(200, { 'Content-Type': MIME[path.extname(p)] || 'application/octet-stream' }); fs.createReadStream(p).pipe(res);
  }).listen(PORT, '127.0.0.1');
  const br = await puppeteer.launch({ executablePath: BROWSERS.find(b => fs.existsSync(b)), headless: 'new', args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader'] });
  const page = await br.newPage(), errs = []; page.on('pageerror', e => errs.push(e.message));
  await page.setViewport({ width: 1280, height: 800 });
  await page.setRequestInterception(true);
  page.on('request', req => {
    const m = req.url().match(/supabase\.co\/rest\/v1\/rpc\/([a-z_]+)/);
    if (m) {
      if (req.method() === 'OPTIONS') return req.respond({ status: 200, headers: { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*' } });
      const fn = m[1], out = fn === 'link_auth_state'
        ? { success: true, mode: 'required', company: 'Awami Market', signed_in: true, status: 'approved', name: 'Test Approver', phone: '03001112233', approver: true, pending: 0 }
        : fn === 'get_public_availability' ? payload : { success: false, error: 'stub' };
      return req.respond({ status: 200, contentType: 'application/json', headers: { 'Access-Control-Allow-Origin': '*' }, body: JSON.stringify(out) });
    }
    if (/fonts\.(googleapis|gstatic)/.test(req.url())) return req.respond({ status: 200, body: '' });
    return req.continue();
  });
  await page.goto(BASE + '/availability.html', { waitUntil: 'domcontentloaded' });
  await page.evaluate(() => { try { localStorage.setItem('avail.sess', 'zz-session'); } catch (e) {} });
  await page.goto(BASE + '/a/' + LINK, { waitUntil: 'networkidle2' }); await sleep(3000);

  console.log('\n\u2500\u2500 screen one');
  check(await page.$eval('#dh-3d', e => !e.hidden), 'View in 3D shown on Awami');
  check(await page.$eval('#name-ask', e => e.hidden), 'no name and mobile form when signed in');
  /* reserve first (26-Dec-2026): every floor row has its Reserve button, and the rows' free counts add up */
  const rows = await page.evaluate(() => [...document.querySelectorAll('#floors button[data-f]')].map(b => ({ go: !!b.querySelector('.fgo'), n: +(b.querySelector('.fv.num') || { textContent: 0 }).textContent || 0 })));
  const fr = rows.reduce((s, r) => s + r.n, 0);
  check(rows.length > 0 && rows.every(r => r.go), 'every floor row has its Reserve button (' + rows.length + ' floors)');
  check(fr === FREE, 'floor rows: ' + fr + ' free for ' + FREE + ' free units');
  check(await page.$eval('.dh-rt b', e => e.offsetHeight > 0 && e.textContent) === 'Reserve your unit', 'the floors say Reserve your unit');
  check(await page.$eval('.dh-n b', e => e.textContent.replace(/,/g, '')) === String(FREE), 'the photo states the free count');

  console.log('\n\u2500\u2500 the menu behind the name');
  await page.click('#dh-me'); await sleep(300);
  check(await page.$eval('#dh-menu', e => !e.hidden), 'menu opens');
  check(await page.$eval('#lk-me', e => !e.hidden && e.textContent === 'Log out'), 'Log out inside it');
  check(await page.$eval('#lk-acc-open', e => !e.hidden), 'Access inside it for the approver');
  await page.click('#dh-me'); await sleep(200);

  console.log('\n\u2500\u2500 the 3D building');
  await page.click('#dh-3d'); await sleep(1500);
  check(await page.$('#d3 iframe') !== null, '3D frame opened');
  const f3 = page.frames().find(f => f.url().includes('link3d.html') && !f.url().includes('#holo'));
  check(!!f3, '3D page loaded');
  let n = '';
  for (let i = 0; i < 40 && f3; i++) { n = await f3.evaluate(() => document.getElementById('i-units').textContent); if (n === TOT) break; await sleep(1000); }
  check(n === TOT, '3D page built from the payload: ' + n + ' units');
  const free3 = f3 ? await f3.evaluate(() => document.getElementById('i-free').textContent.replace(/,/g, '')) : '';
  check(free3 === String(FREE), '3D free count matches the link: ' + free3);
  const pick = all.find(u => u.s === 'available').n;
  if (f3) await f3.evaluate(u => window.parent.postMessage({ type: 'awami3d-open', unit: u }, location.origin), pick);
  await sleep(2500);
  check(await page.$('#d3') === null, '3D frame closed after a unit was chosen');
  check(await page.$eval('#sheet', e => e.classList.contains('on')), pick + ' opened its sheet on the link');

  check(!errs.length, 'no page errors' + (errs.length ? ': ' + errs.join(' | ') : ''));
  DONE = true; console.log(FAILED ? '\nFAILED' : '\nALL PASSED');
  await br.close(); srv.close(); process.exit(FAILED ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
