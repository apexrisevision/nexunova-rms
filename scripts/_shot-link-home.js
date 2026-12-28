/**
 * Screenshots of the link's screen one (desktop + phone, full page), with Awami's real payload read inside a
 * rolled-back transaction and every other call stubbed. For design work only; checks nothing.
 *
 *   SHOTS=<folder> [TAG=name] node scripts/_shot-link-home.js
 */
const fs = require('fs'), path = require('path'), http = require('http'), puppeteer = require('puppeteer-core');
const { q } = require('./_sbq.js');
const ROOT = path.resolve(__dirname, '..'), PORT = 4234, BASE = 'http://127.0.0.1:' + PORT, LINK = 'zzshothometoken01';
const MIME = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.png': 'image/png', '.svg': 'image/svg+xml', '.json': 'application/json', '.jpg': 'image/jpeg', '.mp4': 'video/mp4' };
const BROWSERS = ['C:/Program Files/Google/Chrome/Application/chrome.exe', 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe'];
const SHOTS = process.env.SHOTS, TAG = process.env.TAG || 'home';
/* sample posts for the screenshots only (UPD=1); never written anywhere */
const D = n => new Date(Date.now() + n * 86400000).toISOString();
const UPD_SAMPLE = { success: true, can_post: true, unread: 2, items: [
  { id: 's1', kind: 'event', title: 'Dealer meet at the site', body: 'Lunch, a walk through the fifth floor and the new payment plans.', event_at: new Date(new Date(Date.now() + 6 * 86400000).setHours(13, 0, 0, 0)).toISOString(), place: 'Site office, Karkhano', pinned: true, created_at: D(-0.1), by: 'Rashid Manzoor', new: true },
  { id: 's2', kind: 'news', title: 'Fifth floor flats now open for booking', body: 'Studio to 3 bed.', created_at: D(-0.08), by: 'Rashid Manzoor', new: true },
  { id: 's3', kind: 'notice', title: 'Office closed on 1 January', body: '', created_at: D(-1.2), by: 'Rashid Manzoor', new: false },
  { id: 's4', kind: 'news', title: 'New renders of the market atrium', body: '', created_at: D(-4), by: 'Rashid Manzoor', new: false } ] };
const sleep = ms => new Promise(r => setTimeout(r, ms));

(async () => {
  const r = await q(`BEGIN; insert into public.availability_links (company_id, project_id, label, token_hash)
    values ('96d210e7-e63b-4ef0-b1d0-74e622eac7ce','59ded55b-9bc2-45b2-a372-49fc31807fa9','zz shot home', public._availability_token_hash('${LINK}'));
    select public.get_public_availability('${LINK}') p; ROLLBACK;`);
  const payload = r[0].p;
  const srv = http.createServer((req, res) => {
    const u = decodeURIComponent(req.url.split('?')[0]), p = u.startsWith('/a/') ? path.join(ROOT, 'availability.html') : path.join(ROOT, u);
    if (!p.startsWith(ROOT) || !fs.existsSync(p) || fs.statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
    res.writeHead(200, { 'Content-Type': MIME[path.extname(p)] || 'application/octet-stream' }); fs.createReadStream(p).pipe(res);
  }).listen(PORT, '127.0.0.1');
  const br = await puppeteer.launch({ executablePath: BROWSERS.find(b => fs.existsSync(b)), headless: 'new' });
  for (const [tag, W, H] of [['desktop', 1440, 900], ['phone', 390, 844]]) {
    const page = await br.newPage(), errs = []; page.on('pageerror', e => errs.push(e.message));
    await page.setViewport({ width: W, height: H });
    await page.setRequestInterception(true);
    page.on('request', req => {
      const m = req.url().match(/supabase\.co\/rest\/v1\/rpc\/([a-z_]+)/);
      if (m) {
        if (req.method() === 'OPTIONS') return req.respond({ status: 200, headers: { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*' } });
        const fn = m[1], out = fn === 'link_auth_state'
          ? { success: true, mode: 'required', company: 'Awami Market', signed_in: true, status: 'approved', name: 'Test Approver', phone: '03001112233', approver: true, pending: 0 }
          : fn === 'get_public_availability' ? payload
          : fn === 'link_updates_list' && process.env.UPD ? UPD_SAMPLE
          : fn === 'link_updates_seen' ? { success: true, unread: 0 } : { success: false, error: 'stub' };
        return req.respond({ status: 200, contentType: 'application/json', headers: { 'Access-Control-Allow-Origin': '*' }, body: JSON.stringify(out) });
      }
      return req.continue();
    });
    await page.goto(BASE + '/availability.html', { waitUntil: 'domcontentloaded' });
    await page.evaluate(() => { try { localStorage.setItem('avail.sess', 'zz-session'); } catch (e) {} });
    await page.goto(BASE + '/a/' + LINK, { waitUntil: 'networkidle2' }); await sleep(4000);
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-top.png') });
    await page.evaluate(() => document.querySelectorAll('.tlr').forEach(e => e.classList.add('tl-in'))); await sleep(1000);
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-full.png'), fullPage: true });
    await page.evaluate(() => document.querySelector('.dh-rh').scrollIntoView()); await sleep(800);
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-floors.png') });
    const w = await page.evaluate(() => [...document.querySelectorAll('body *')].filter(e => { const c = getComputedStyle(e); if (c.position !== 'fixed') return false; const r = e.getBoundingClientRect(); return r.width > 200 && r.height > 40 && c.display !== 'none' && c.visibility !== 'hidden'; }).map(e => e.id || e.className).slice(0, 10));
    if (process.env.UPD) { await page.evaluate(() => document.querySelector('#nws').scrollIntoView({ block: 'start' })); await page.evaluate(() => scrollBy(0, -40)); await sleep(900);
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-news.png') });
      await page.evaluate(() => scrollTo(0, 0)); await sleep(300); await page.click('#lk-bell'); await sleep(900);
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-sheet.png') });
      await page.click('#upd-post'); await sleep(300); await page.click('.upd-seg [data-k=event]'); await sleep(300);
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-form.png') }); }
    console.log(tag, 'fixed:', JSON.stringify(w));
    console.log(tag, errs.length ? errs : 'no errors');
    await page.close();
  }
  await br.close(); srv.close(); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
