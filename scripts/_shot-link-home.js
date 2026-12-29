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
  { id: 's1', kind: 'event', title: 'New Year\'s Eve at Awami Market: Fireworks at Midnight', body: 'Fireworks at midnight.', event_at: new Date(new Date(Date.now() + 6 * 86400000).setHours(13, 0, 0, 0)).toISOString(), place: 'Site office, Karkhano', pinned: true, created_at: D(-0.1), by: 'Rashid Manzoor', new: true },
  { id: 's2', kind: 'news', title: 'Fifth floor flats now open for booking', body: 'Studio to 3 bed.', created_at: D(-0.08), by: 'Rashid Manzoor', new: true },
  { id: 's3', kind: 'notice', title: 'Office closed on 1 January', body: '', created_at: D(-1.2), by: 'Rashid Manzoor', new: false },
  { id: 's4', kind: 'news', title: 'New renders of the market atrium', body: '', created_at: D(-4), by: 'Rashid Manzoor', new: false } ] };
const H = n => new Date(Date.now() - n * 3600000).toISOString();
const NF_SAMPLE = { success: true, unread: 4, items: [
  { type: 'request', id: 'r1', at: H(0.05), new: true, unread: true, request_id: 'rq-1', unit: '5F-548', floor: 'Fifth Floor', rkind: 'new', days: 3, ask: 'V.Hold', by: 'Waqar Ahmed', state: 'pending' },
  { type: 'request', id: 'r2', at: H(3), new: false, unread: false, request_id: 'rq-2', unit: 'GF-112', floor: 'Ground Floor', rkind: 'new', days: 1, ask: 'Reserved', by: 'Syed Jamshed', state: 'approved' },
  { type: 'comment', id: 'n1', at: H(0.15), new: true, unread: true, update_id: 's1', comment_id: 'c2', by: 'Naseer Khan', office: false, snippet: 'Inshallah, bringing two clients with family.', title: UPD_SAMPLE.items[0].title },
  { type: 'unit', id: 'n2', at: H(0.3), new: true, unread: true, unit: 'LG-24', floor: 'Lower Ground', area: 171.99, area_unit: 'sqft', utype: 'Retail Shop', from: 'Reserved', to: 'Sold', free: false },
  { type: 'unit', id: 'n3', at: H(1.2), new: true, unread: true, unit: 'LG-147', floor: 'Lower Ground', area: 257.27, area_unit: 'sqft', utype: 'Retail Shop', from: 'Available', to: 'Reserved', free: false },
  { type: 'mention', id: 'n5', at: H(1.8), new: true, unread: true, update_id: 's1', comment_id: 'c3', by: 'Rashid Manzoor', office: true, snippet: '@Yousaf At midnight sharp. Gates open at 9.', title: UPD_SAMPLE.items[0].title },
  { type: 'comment', id: 'n4', at: H(2), new: false, update_id: 's1', comment_id: 'c1', by: 'Yousaf', office: false, snippet: 'What time do the fireworks start?', title: UPD_SAMPLE.items[0].title },
  { type: 'unit', id: 'n5', at: H(30), new: false, unread: true, unit: 'GF-189', floor: 'Ground Floor', area: 171.19, area_unit: 'sqft', utype: 'Retail Shop', from: 'V.Hold', to: 'Available', free: true },
  { type: 'post', id: 'n6', at: H(80), new: false, unread: false, update_id: 's2', kind: 'news', title: 'Fifth floor flats now open for booking', by: 'Rashid Manzoor' } ] };
const ART_SAMPLE = { success: true, signed_in: true, can_moderate: true, post: Object.assign({}, UPD_SAMPLE.items[0], { body: 'Say goodbye to 2026 with us.\n\nOn the night of 31 December, Awami Market comes alive to welcome 2027. Join us for an evening of celebration with family, friends and everyone who is building this place with us.\n\nAt the stroke of midnight, the sky above the market will light up with fireworks.' }),
  rx: { going: 12, celebrate: 18, like: 9, mine: ['celebrate'], comments: 3 },
  comments: [ { id: 'c1', body: 'What time do the fireworks start?', created_at: H(2), by: 'Yousaf', office: false, mine: false },
    { id: 'c3', body: '@Yousaf At midnight sharp. Gates open at 9. @all please bring your families.', created_at: H(1.8), by: 'Rashid Manzoor', office: true, mine: true, tags: ['Yousaf'], all: true },
    { id: 'c2', body: 'Inshallah, bringing two clients with family.', created_at: H(0.15), by: 'Naseer Khan', office: false, mine: false } ] };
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
      if (req.method() === 'HEAD' && /availability\.html/.test(req.url())) return req.respond({ status: 200, headers: { etag: global.__ETAG || '"v1"' }, body: '' });
      const m = req.url().match(/supabase\.co\/rest\/v1\/rpc\/([a-z_]+)/);
      if (m) {
        if (req.method() === 'OPTIONS') return req.respond({ status: 200, headers: { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*' } });
        const fn = m[1]; global.NCOUNT = global.NCOUNT || {}; global.NCOUNT[fn] = (global.NCOUNT[fn] || 0) + 1;
        const out = fn === 'link_auth_state'
          ? { success: true, mode: 'required', company: 'Awami Market', signed_in: true, status: 'approved', name: 'Test Approver', phone: '03001112233', approver: true, pending: 0 }
          : fn === 'get_public_availability' ? payload
          : fn === 'link_updates_list' && process.env.UPD ? UPD_SAMPLE
          : fn === 'link_notifs' && process.env.UPD ? NF_SAMPLE : fn === 'link_update_get' && process.env.UPD ? ART_SAMPLE : fn === 'link_mention_list' ? { success: true, can_all: true, people: [{ id: 'p1', name: 'Naseer Khan', office: false }, { id: 'p2', name: 'Nadia Shah', office: false }, { id: 'p3', name: 'Yousaf', office: false }, { id: 'p4', name: 'Waqar Landlord', office: false }] }
          : fn === 'link_updates_seen' || fn === 'link_notifs_seen' || fn === 'link_notif_read' || fn === 'link_notifs_read_all' ? { success: true, unread: 0 } : { success: false, error: 'stub' };
        return req.respond({ status: 200, contentType: 'application/json', headers: { 'Access-Control-Allow-Origin': '*' }, body: JSON.stringify(out) });
      }
      return req.continue();
    });
    await page.goto(BASE + '/availability.html', { waitUntil: 'domcontentloaded' });
    await page.evaluate((th) => { try { localStorage.setItem('avail.sess', 'zz-session'); if (th) localStorage.setItem('avail.theme', th); else localStorage.removeItem('avail.theme'); } catch (e) {} }, process.env.THEME || '');
    await page.goto(BASE + '/a/' + LINK, { waitUntil: 'networkidle2' }); await sleep(4000);
    if (process.env.MOCK && process.env.MOCKCSS) { await page.addStyleTag({ content: fs.readFileSync(process.env.MOCKCSS, 'utf8') }); await page.evaluate((m) => { document.body.classList.add('mk-' + m); if (false) { const c = document.createElement('i'); c.className = 'mk-cue'; document.getElementById('dh').appendChild(c); } }, process.env.MOCK); if (process.env.MOCKJS) await page.evaluate(fs.readFileSync(process.env.MOCKJS, 'utf8')); await sleep(300); }
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-top.png') });
    if (process.env.FLSTEST) { await page.click('#dh-fls button[data-f]'); await sleep(1500); console.log('FLSTEST', tag, await page.evaluate(() => ({ floorOpen: !!document.getElementById('floor') && !document.getElementById('floor').hidden, homeHidden: document.getElementById('home').hidden, rows: document.querySelectorAll('#dh-fls button').length }))); await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-flsgo.png') }); await page.goBack().catch(() => {}); await sleep(1500); }
    if (process.env.BUILDTEST) {
      global.__ETAG = '"v1"'; await page.evaluate(() => { BUILD.tag = null; BUILD.at = 0; return buildCheck(false); }); await sleep(300);
      const t0 = await page.evaluate(() => BUILD.tag);
      global.__ETAG = '"v2"';
      await page.evaluate(() => openNotifs()); await sleep(600);
      await page.evaluate(() => { BUILD.at = 0; BUILD.idle = 0; return buildCheck(false); }); await sleep(1500);
      const busyHeld = await page.evaluate(() => ({ stale: BUILD.stale, still: !!document.getElementById('nfp') && !document.getElementById('nfp').hidden }));
      await page.evaluate(() => { window.__mark = 1; closeNotifs(); BUILD.idle = 0; }); await sleep(800);
      const nav = page.waitForNavigation({ timeout: 9000 }).then(() => true).catch(() => false);
      const reloaded = await nav; const markGone = await page.evaluate(() => window.__mark === undefined).catch(() => 'n/a');
      console.log('BUILDTEST', tag, JSON.stringify({ t0, busyHeld, reloaded, markGone }));
      await sleep(4000);
    }
    if (process.env.DHM && tag === 'desktop') { const px = await page.evaluate(async () => { const c = document.createElement('canvas'); return 1; }); await page.screenshot({ path: path.join(SHOTS, TAG + '-crop.png'), clip: { x: 1100, y: 700, width: 300, height: 100 } }); }
    if (process.env.DHM) console.log('DHM', tag, await page.evaluate(() => { const d = document.getElementById('dh'); const r = d.getBoundingClientRect(); const v = document.getElementById('dh-reel'); const out = { dh: Math.round(r.bottom), reel: v ? Math.round(v.getBoundingClientRect().bottom) : null, reelon: d.classList.contains('dh-reelon') }; const el = document.elementFromPoint(1300, 780); out.at780 = el ? (el.id || el.className) : ''; const a = getComputedStyle(d, '::after'); out.after = a.backgroundImage.slice(0, 160) + ' z=' + a.zIndex; out.page = getComputedStyle(d).getPropertyValue('--tl-page'); return JSON.stringify(out); }));
    if (process.env.SLIDE) {
      console.log('PRE', tag, await page.evaluate(() => [...document.querySelectorAll('.fl > button')].slice(0,3).map(e => e.className).join(' | ')));
      await page.evaluate(() => document.querySelector('.dh-rh').scrollIntoView({ block: 'start' })); await sleep(200);
      console.log('MID', tag, await page.evaluate(() => [...document.querySelectorAll('.fl > button')].slice(0,3).map(e => getComputedStyle(e).transform + ' ' + getComputedStyle(e).opacity).join(' | ')));
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-slide1.png') }); await sleep(1600);
      console.log('SLIDE', tag, await page.evaluate(() => { const b = [...document.querySelectorAll('.fl > button')].slice(0, 4).map(e => e.classList.contains('tl-fl') ? 'L' : 'R').join(''); const sd = [...document.querySelectorAll('.dh-side > .tlr')].every(e => e.classList.contains('tl-fr')); return b + ' fl-tlr:' + document.querySelectorAll('.fl > .tlr').length + ' side-right:' + sd + ' scrollX:' + (document.documentElement.scrollWidth > innerWidth); }));
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-slide2.png') });
      await page.evaluate(() => scrollTo(0, 0)); await sleep(400);
    }
    await page.evaluate(() => document.querySelectorAll('.tlr').forEach(e => e.classList.add('tl-in'))); await sleep(1000);
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-full.png'), fullPage: true });
    await page.evaluate(() => document.querySelector('.dh-rh').scrollIntoView()); await sleep(800);
    if (process.env.HOVER) { await page.hover('.fl > button:nth-child(2)'); await sleep(450); }
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-floors.png') });
    await page.evaluate(() => scrollBy(0, 900)); await sleep(900);
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-fab.png') });
    await page.evaluate(() => scrollBy(0, 1400)); await sleep(600);
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-hdr.png') }); await page.evaluate(() => scrollBy(0, -1400)); await sleep(400);
    await page.click('#rsv-fab'); await sleep(250);
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-pick1.png') }); await sleep(300);
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-pick2.png') }); await sleep(1100);
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-pick.png') });
    await page.click('#rsv-pl [data-pf]'); await sleep(1200);
    await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-pickgo.png') });
    await page.evaluate(() => { const v = document.getElementById('vask'); if (v) v.hidden = true; document.getElementById('back').click(); }); await sleep(1400);
    const w = await page.evaluate(() => [...document.querySelectorAll('body *')].filter(e => { const c = getComputedStyle(e); if (c.position !== 'fixed') return false; const r = e.getBoundingClientRect(); return r.width > 200 && r.height > 40 && c.display !== 'none' && c.visibility !== 'hidden'; }).map(e => e.id || e.className).slice(0, 10));
    if (process.env.UPD) {
      await page.evaluate(() => { const t = document.getElementById('upd-toast'); if (t) t.remove(); scrollTo(0, 0); }); await sleep(300);
      await page.click('#lk-bell'); await sleep(900);
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-bell.png') });
      if (process.env.REQSHOT) { await page.click('[data-nf=r1]'); await sleep(1500); await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-desk.png') });
        await page.evaluate(() => { document.getElementById('dk-gate').hidden = true; document.getElementById('app-body').innerHTML = '<div style="height:900px"></div><div class="rq-c" data-r="rq-0,rq-1" style="padding:20px;border:1px solid #444;border-radius:11px;color:#fff">5F-548 · Waqar Ahmed · V.Hold 3 days</div><div style="height:900px"></div>'; }); await sleep(1500);
        console.log('FOCUSTEST', tag, await page.evaluate(() => { const c = document.querySelector('.rq-c'); const r = c.getBoundingClientRect(); return c.classList.contains('rq-focus') && r.top > 0 && r.bottom < innerHeight; }));
        await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-focus.png') });
        await page.evaluate(() => shutDesk()); await sleep(600); await page.click('#lk-bell'); await sleep(900); }
      await page.click('[data-nf=n2]'); await sleep(700);
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-unit.png') });
      await page.evaluate(() => closeUnitNote()); await sleep(1200);
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-back.png') });
      await page.click('[data-nf=n1]'); await sleep(1600);
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-article.png') });
      await page.click('#art-t'); await page.keyboard.type('Thanks @na', { delay: 40 }); await sleep(900);
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-tag.png') });
      await page.evaluate(() => closeArticle()); await sleep(1000); await page.evaluate(() => closeNotifs()); await sleep(400);
      await page.evaluate(() => { document.querySelectorAll('.tlr').forEach(e => e.classList.add('tl-in')); document.getElementById('nws').scrollIntoView({ block: 'start' }); scrollBy(0, -30); }); await sleep(900);
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-news1.png') }); await page.evaluate(() => { document.getElementById('nws').classList.remove('hold'); NWS.hold = false; nwsGo(1); }); await sleep(1300);
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-news.png') });
      await page.evaluate(() => document.querySelector('.dh-rh').scrollIntoView({ block: 'start' })); await sleep(600);
      await page.screenshot({ path: path.join(SHOTS, TAG + '-' + tag + '-floors.png') });
    }
    console.log(tag, 'fixed:', JSON.stringify(w));
    if (process.env.BACKTEST) {
      const u0 = page.url(), st = () => page.evaluate(() => ({ home: !document.getElementById('home').hidden, vask: !document.getElementById('vask').hidden, art: !!document.getElementById('art') && !document.getElementById('art').hidden, url: location.href }));
      const back = async () => { await page.evaluate(() => history.back()); await sleep(900); };
      await page.evaluate(() => openFloor(0)); await sleep(900); const a1 = await st();
      await back(); const a2 = await st();
      await page.evaluate(() => openArticle('s1')); await sleep(1200); const a3 = await st();
      await back(); await sleep(400); const a4 = await st();
      await back(); const a5 = await st(); await back(); const a6 = await st();
      console.log('BACKTEST', tag, JSON.stringify({ floorOpen: a1.vask && !a1.home, back1Home: a2.home && !a2.vask, artOpen: a3.art, back2Closed: !a4.art && a4.home, stillHere: a5.home && a6.home && a6.url === u0 }));
    }
    if (process.env.LIVETEST) {
      const c0 = (global.NCOUNT || {}).link_notifs || 0; await sleep(45000); const c1 = (global.NCOUNT || {}).link_notifs || 0;
      await page.evaluate(() => { Object.defineProperty(document, 'hidden', { value: false, configurable: true }); document.dispatchEvent(new Event('visibilitychange')); }); await sleep(800);
      const c2 = (global.NCOUNT || {}).link_notifs || 0;
      console.log('LIVETEST', tag, JSON.stringify({ readsIn45s: c1 - c0, onComeBack: c2 - c1 }));
    }
    console.log(tag, errs.length ? errs : 'no errors');
    await page.close();
  }
  await br.close(); srv.close(); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
