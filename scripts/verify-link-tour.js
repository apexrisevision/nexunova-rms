/**
 * THE TOUR ON THE LINK (28-Dec-2026).
 * Awami's real payload is read through the real function inside a rolled-back transaction (a temporary link,
 * nothing kept); every other call is a stand-in. Checks: "Take the tour" is on screen one, the tour frame opens
 * and is built from the payload (the same totals as the link, floor by floor), each floor opens as the page
 * scrolls, Reserve in the film opens that floor on the link, and Close comes back to screen one.
 *
 *   node scripts/verify-link-tour.js            (SHOTS=<folder> also saves screenshots)
 */
const fs = require('fs'), path = require('path'), http = require('http'), puppeteer = require('puppeteer-core');
const { q } = require('./_sbq.js');
const ROOT = path.resolve(__dirname, '..'), PORT = 4233, BASE = 'http://127.0.0.1:' + PORT, LINK = 'zztourverifytoken01';
const MIME = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.png': 'image/png', '.svg': 'image/svg+xml', '.json': 'application/json', '.jpg': 'image/jpeg', '.mp4': 'video/mp4' };
const BROWSERS = ['C:/Program Files/Google/Chrome/Application/chrome.exe', 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe'];
const SHOTS = process.env.SHOTS || '';
const sleep = ms => new Promise(r => setTimeout(r, ms));
let FAILED = false, DONE = false;
process.on('uncaughtException', e => { if (!DONE) throw e; });
const check = (c, m) => { console.log((c ? '  \u2705 ' : '  \u274C ') + m); if (!c) FAILED = true; };

(async () => {
  const r = await q(`BEGIN; insert into public.availability_links (company_id, project_id, label, token_hash)
    values ('96d210e7-e63b-4ef0-b1d0-74e622eac7ce','59ded55b-9bc2-45b2-a372-49fc31807fa9','zz verify tour', public._availability_token_hash('${LINK}'));
    select public.get_public_availability('${LINK}') p; ROLLBACK;`);
  const payload = r[0].p, all = payload.floors.flatMap(f => f.units);
  const TOT = all.length, FREE = all.filter(u => u.s === 'available').length;
  const srv = http.createServer((req, res) => {
    const u = decodeURIComponent(req.url.split('?')[0]), p = u.startsWith('/a/') ? path.join(ROOT, 'availability.html') : path.join(ROOT, u);
    if (!p.startsWith(ROOT) || !fs.existsSync(p) || fs.statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
    res.writeHead(200, { 'Content-Type': MIME[path.extname(p)] || 'application/octet-stream' }); fs.createReadStream(p).pipe(res);
  }).listen(PORT, '127.0.0.1');
  const br = await puppeteer.launch({ executablePath: BROWSERS.find(b => fs.existsSync(b)), headless: 'new' });

  for (const [tag, W, H] of [['desktop', 1440, 860], ['phone', 390, 800]]) {
    console.log('\n\u2500\u2500 ' + tag);
    const page = await br.newPage(), errs = []; page.on('pageerror', e => errs.push(e.message));
    await page.setViewport({ width: W, height: H });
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
      return req.continue();
    });
    await page.goto(BASE + '/availability.html', { waitUntil: 'domcontentloaded' });
    await page.evaluate(() => { try { localStorage.setItem('avail.sess', 'zz-session'); } catch (e) {} });
    await page.goto(BASE + '/a/' + LINK, { waitUntil: 'networkidle2' }); await sleep(3000);
    const shot = async (p, n) => { if (SHOTS) await p.screenshot({ path: path.join(SHOTS, tag + '-' + n + '.png') }); };
    await shot(page, '0-dashboard');

    check(await page.$eval('#dh-tour', e => !e.hidden && e.offsetHeight > 0), 'Take the tour is on screen one');
    await page.evaluate(() => document.getElementById('dh-tour').click()); await sleep(1500);
    check(await page.$('#tour iframe') !== null, 'the tour frame opened');
    let ft = null;
    for (let i = 0; i < 20 && !ft; i++) { ft = page.frames().find(f => f.url().includes('/tour.html')); if (!ft) await sleep(300); }
    check(!!ft, 'tour page loaded');
    let tu = '';
    for (let i = 0; i < 20; i++) { tu = await ft.evaluate(() => document.getElementById('tu').textContent); if (tu) break; await sleep(300); }
    check(tu.replace(/,/g, '') === String(TOT), 'tour built from the payload: ' + tu + ' units (link: ' + TOT + ')');
    const tf = await ft.evaluate(() => document.getElementById('tf').textContent.replace(/,/g, ''));
    check(tf === String(FREE), 'tour free count matches the link: ' + tf);
    await sleep(2500); await shot(page, '1-arrival');

    /* every floor opens as the film scrolls, and says the link's own count for it */
    const n = payload.floors.length;
    for (let k = 0; k < n; k++) {
      await ft.evaluate((k, n) => { const s = document.getElementById('s2'), span = s.offsetHeight - innerHeight; scrollTo(0, s.offsetTop + span * (k + 0.5) / n); }, k, n);
      await sleep(k === 0 ? 1800 : 2400);
      const got = await ft.evaluate(() => ({ fn: document.getElementById('fn').textContent, fb: document.getElementById('fb').textContent, dots: document.querySelectorAll('#dots i').length, free: document.querySelectorAll('#dots i.f').length }));
      const f = payload.floors[k], fa = f.units.filter(u => u.s === 'available').length;
      check(got.fn === f.floor_label && got.fb === String(fa) && got.dots === f.units.length && got.free === fa,
        'floor ' + f.floor_label + ': ' + got.fb + ' free, map ' + got.free + '/' + got.dots + ' (link: ' + fa + '/' + f.units.length + ')');
      if (k === 0 || k === 4 || k === n - 1) await shot(page, '2-floor-' + k);
    }
    /* the moment a floor opens: the slit */
    await ft.evaluate((n) => { const s = document.getElementById('s2'), span = s.offsetHeight - innerHeight; scrollTo(0, s.offsetTop + span * 2.5 / n); }, n);
    await sleep(560); await shot(page, '3-opening');
    await sleep(2000);

    for (const [id, nm] of [['sloc', '4-address'], ['sfac', '5-facilities']]) {
      await ft.evaluate(id => { const s = document.getElementById(id); scrollTo(0, s.offsetTop + (s.offsetHeight - innerHeight) * 0.5); }, id); await sleep(1800); await shot(page, nm);
    }
    await ft.evaluate(() => document.getElementById('ssite').scrollIntoView()); await sleep(2200); await shot(page, '6-site');
    await ft.evaluate(() => scrollTo(0, document.body.scrollHeight)); await sleep(1200); await shot(page, '7-reserve');
    const rows = await ft.evaluate(() => document.querySelectorAll('#rows .row').length);
    check(rows === n, 'the reserve list has every floor (' + rows + ')');

    /* Reserve on the second floor of the list opens that floor on the link */
    const target = await ft.evaluate(() => { const b = document.querySelectorAll('#rows [data-res]')[1]; b.click(); return Number(b.dataset.res); });
    await sleep(1500);
    check(await page.$('#tour') === null, 'the tour closed after Reserve');
    const fl = await page.evaluate(() => ({ shown: !document.getElementById('floor').hidden, home: !document.getElementById('home').hidden }));
    check(fl.shown && !fl.home, 'Reserve opened ' + payload.floors[target].floor_label + ' on the link');
    await shot(page, '8-floor-opened');

    /* back home, open again, Close returns to screen one */
    await page.goto(BASE + '/a/' + LINK, { waitUntil: 'networkidle2' }); await sleep(2500);
    await page.evaluate(() => document.getElementById('dh-tour').click()); await sleep(1500);
    ft = page.frames().find(f => f.url().includes('/tour.html'));
    await ft.evaluate(() => document.getElementById('close').click()); await sleep(800);
    check(await page.$('#tour') === null && await page.$eval('#home', e => !e.hidden), 'Close comes back to screen one');

    check(!errs.length, 'no page errors' + (errs.length ? ': ' + errs.join(' | ') : ''));
    await page.close();
  }
  DONE = true; console.log(FAILED ? '\nFAILED' : '\nALL PASSED');
  await br.close(); srv.close(); process.exit(FAILED ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
