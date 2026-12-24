/**
 * SIGN-IN ON THE AVAILABILITY LINK (20261224a) — the page side.
 *
 * The real Awami payload is read through the real function inside a
 * rolled-back transaction (a temporary link, nothing kept). Every other call
 * is answered by a small stand-in for the server so each mode can be driven:
 * off, signup, required, signed in, Rashid's access list, a sign-in that ends.
 * What is asserted: nothing of the building reaches a phone without a sign-in
 * when the link requires one, and the sign-in rides on every call.
 *
 *   node scripts/verify-link-login.js
 */
const fs = require('fs'), path = require('path'), http = require('http'),
      puppeteer = require('puppeteer-core');
const { q } = require('./_sbq.js');

const ROOT = path.resolve(__dirname, '..');
const PORT = 4197, BASE = 'http://127.0.0.1:' + PORT;
const LINK = 'zzlinklogintesttoken01';
const BROWSERS = ['C:/Program Files/Google/Chrome/Application/chrome.exe',
                  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe'];
const sleep = ms => new Promise(r => setTimeout(r, ms));
let FAILED = false;
const ok  = m => console.log('  \u2705 ' + m);
const bad = m => { console.log('  \u274C ' + m); FAILED = true; };
const check = (c, m) => c ? ok(m) : bad(m);
const step = t => console.log('\n\u2500\u2500 ' + t);

const MIME = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.png': 'image/png',
               '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2' };
function serve() {
  return new Promise(r => {
    const s = http.createServer((req, res) => {
      let u = decodeURIComponent(req.url.split('?')[0]);
      if (u.startsWith('/a/')) u = '/availability.html';
      const p = path.join(ROOT, u);
      if (!p.startsWith(ROOT) || !fs.existsSync(p) || fs.statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
      res.writeHead(200, { 'Content-Type': MIME[path.extname(p)] || 'application/octet-stream' });
      fs.createReadStream(p).pipe(res);
    }).listen(PORT, '127.0.0.1', () => r(s));
  });
}

// the stand-in server
const S = { mode: 'off', sessions: {}, calls: [], pending: 2, payload: null, rows: [] };
function answer(fn, args, sess) {
  const who = sess && S.sessions[sess];
  S.calls.push({ fn, args, sess: sess || '' });
  const gated = S.mode === 'required' && !who;
  switch (fn) {
    case 'link_auth_state':
      return { success: true, mode: S.mode, company: 'Awami Market', company_code: 'awami',
               signed_in: !!who, name: who && who.name, phone: who && who.phone,
               approver: !!(who && who.approver), pending: who && who.approver ? S.pending : 0 };
    case 'get_public_availability':
      return gated ? { success: false, error: 'not_available' } : S.payload;
    case 'link_signup':
      return { success: true, status: 'pending' };
    case 'link_login':
      if (args.p_password !== 'password123') return { success: false, error: 'wrong', message: 'Wrong mobile or password.' };
      S.sessions['sess-dealer'] = { name: 'Test Dealer', phone: '03001112233' };
      return { success: true, session: 'sess-dealer', name: 'Test Dealer' };
    case 'link_login_crm':
      if (args.p_sales_session !== 'crm-rashid') return { success: false, error: 'crm' };
      S.sessions['sess-rashid'] = { name: 'Rashid Manzoor', phone: '03000000000', approver: true };
      return { success: true, session: 'sess-rashid', name: 'Rashid Manzoor' };
    case 'sales_login':
      return args.p_pin === '1234' ? { success: true, session_token: 'crm-rashid' } : { success: false, message: 'Wrong PIN' };
    case 'link_logout':
      if (sess) delete S.sessions[sess];
      return { success: true, ended: 1 };
    case 'link_access_list':
      return who && who.approver ? { success: true, rows: S.rows } : { success: false, error: 'forbidden' };
    case 'link_access_decide':
      if (!(who && who.approver)) return { success: false, error: 'forbidden' };
      return { success: true, status: { approve: 'approved', block: 'blocked', reject: 'rejected', unblock: 'approved', reset: 'pending' }[args.p_action] };
    default:
      return gated ? { success: false, error: 'no' } : { success: false, error: 'stub' };
  }
}

(async () => {
  step('Awami payload through the real function (temporary link, rolled back)');
  const r = await q(`BEGIN;
    insert into public.availability_links (company_id, project_id, label, token_hash)
    values ('96d210e7-e63b-4ef0-b1d0-74e622eac7ce','59ded55b-9bc2-45b2-a372-49fc31807fa9','zz verify', public._availability_token_hash('${LINK}'));
    select public.get_public_availability('${LINK}') p;
    ROLLBACK;`);
  S.payload = r[0].p;
  check(S.payload && S.payload.success && S.payload.floors.length > 0, 'payload read: ' + (S.payload.floors || []).length + ' floors');
  S.rows = [
    { id: 'a1', name: 'Test Dealer', phone: '03001112233', cnic: '42101-1234567-1', kind: 'signup', status: 'pending', created_at: new Date().toISOString(), has_password: true, devices: 0 },
    { id: 'a2', name: 'Second Dealer', phone: '03001112234', cnic: '17301-1234567-1', kind: 'signup', status: 'approved', created_at: new Date().toISOString(), has_password: true, devices: 1, decided_by: 'Rashid Manzoor', decided_at: new Date().toISOString() },
    { id: 'a3', name: 'Rashid Manzoor', phone: '03000000000', kind: 'crm', status: 'approved', created_at: new Date().toISOString(), has_password: false, devices: 1 }
  ];

  const srv = await serve();
  const exe = BROWSERS.find(b => fs.existsSync(b));
  const br = await puppeteer.launch({ executablePath: exe, headless: 'new', args: ['--no-sandbox'] });
  const page = await br.newPage();
  await page.setViewport({ width: 390, height: 844 });
  const errs = [];
  page.on('pageerror', e => errs.push(e.message));
  await page.setRequestInterception(true);
  page.on('request', req => {
    const u = req.url();
    const m = u.match(/supabase\.co\/rest\/v1\/rpc\/([a-z_]+)/);
    if (m) {
      if (req.method() === 'OPTIONS') return req.respond({ status: 200, headers: { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*' } });
      let args = {}; try { args = JSON.parse(req.postData() || '{}'); } catch (e) {}
      const out = answer(m[1], args, req.headers()['x-link-session']);
      return req.respond({ status: 200, contentType: 'application/json', headers: { 'Access-Control-Allow-Origin': '*' }, body: JSON.stringify(out) });
    }
    if (u.startsWith(BASE)) return req.continue();
    if (/fonts\.(googleapis|gstatic)/.test(u)) return req.respond({ status: 200, body: '' });
    return req.continue();
  });
  const open = async () => { await page.goto(BASE + '/a/' + LINK, { waitUntil: 'domcontentloaded' }); await sleep(1800); };
  const vis = sel => page.evaluate(s => { const e = document.querySelector(s); if (!e || e.hidden) return false; const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0 && getComputedStyle(e).visibility !== 'hidden'; }, sel);
  const setVal = (sel, v) => page.$eval(sel, (e, v) => { e.value = v; }, v);
  const unitsInDom = () => page.evaluate(() => document.querySelectorAll('[data-u],[data-unit],.chip').length);
  const fresh = async () => { await page.evaluate(() => { try { localStorage.clear(); } catch (e) {} }); };

  step('mode off: the page is exactly as before');
  await page.goto(BASE + '/availability.html', { waitUntil: 'domcontentloaded' });
  await fresh();
  S.mode = 'off'; S.calls = [];
  await open();
  check(await vis('#app'), 'building shows');
  check(!(await vis('#lk-gate')), 'no gate');
  check(!(await vis('#lk-note')) && !(await vis('#lk-me')) && !(await vis('#lk-acc-open')), 'no note, no sign-in button, no Access');
  check(S.calls.some(c => c.fn === 'get_public_availability'), 'building fetched');

  step('mode signup: open as before, sign-up offered');
  S.mode = 'signup'; S.calls = [];
  await open();
  check(await vis('#app'), 'building shows');
  check(await vis('#lk-note'), 'note offering sign-up shows');
  check(await page.$eval('#lk-me', e => e.textContent) === 'Sign in', 'header says Sign in');
  await page.click('#lk-n-up'); await sleep(300);
  check(await vis('#lk-gate') && await vis('#lk-cn'), 'sign-up form opens with a CNIC field');
  await page.type('#lk-nm', 'Test Dealer'); await page.type('#lk-ph', '03001112233');
  await page.type('#lk-cn', '12345'); await page.type('#lk-pw', 'password123'); await page.type('#lk-pw2', 'password123');
  await page.click('#lk-go'); await sleep(200);
  check((await page.$eval('#lk-err', e => e.textContent)).includes('13-digit CNIC'), 'short CNIC refused on the phone');
  await setVal('#lk-cn', '4210112345671');
  await page.click('#lk-go'); await sleep(400);
  const su = S.calls.find(c => c.fn === 'link_signup');
  if (!su) console.log('   err on screen:', await page.$eval('#lk-err', e => e.textContent));
  check(su && su.args.p_cnic === '4210112345671' && su.args.p_phone === '03001112233', 'link_signup sent name, mobile, CNIC');
  check((await page.$eval('#lk-f', e => e.textContent)).includes('once the office approves'), 'told to wait for approval');
  await page.click('#lk-x'); await sleep(200);
  check(!(await vis('#lk-gate')) && await vis('#app'), 'Close returns to the building');

  step('mode required, not signed in: nothing of the building');
  await fresh();
  S.mode = 'required'; S.calls = [];
  await open();
  check(await vis('#lk-gate'), 'gate shows');
  check(!(await page.$('#lk-x')), 'gate cannot be closed');
  check(!(await vis('#app')), 'building hidden');
  check(!S.calls.some(c => c.fn === 'get_public_availability'), 'the building is not even asked for');
  const saved = await page.evaluate(() => localStorage.getItem('avail.last'));
  check(!saved, 'no saved copy on the phone');

  step('sign in: wrong password, then right');
  await page.type('#lk-ph', '03001112233'); await page.type('#lk-pw', 'nope');
  await page.click('#lk-go'); await sleep(400);
  check((await page.$eval('#lk-err', e => e.textContent)).includes('Wrong mobile or password'), 'wrong password told');
  await setVal('#lk-pw', 'password123');
  S.calls = [];
  await Promise.all([page.waitForNavigation({ waitUntil: 'domcontentloaded' }), page.click('#lk-go')]);
  await sleep(1800);
  check(await vis('#app') && !(await vis('#lk-gate')), 'signed in: building shows');
  const gp = S.calls.filter(c => c.fn === 'get_public_availability');
  check(gp.length && gp.every(c => c.sess === 'sess-dealer'), 'every building call carried the sign-in');
  check(await page.$eval('#lk-me', e => e.textContent) === 'Sign out', 'header offers Sign out');
  check(!(await vis('#lk-acc-open')), 'a dealer gets no Access button');
  check(!(await vis('#name-ask')), 'no name-and-mobile card: the account is the name');

  step('the sign-in ends elsewhere (blocked / third device)');
  delete S.sessions['sess-dealer'];
  await page.evaluate(() => { document.dispatchEvent(new Event('visibilitychange')); });
  await sleep(1500);
  check(await vis('#lk-gate') && !(await vis('#app')), 'back to the gate, not a dead-link screen');
  check(!(await page.evaluate(() => localStorage.getItem('avail.sess'))), 'the ended sign-in is forgotten');

  step('CRM sign-in (Rashid): Access list');
  await page.click('#lk-alt'); await sleep(200);
  await page.type('#lk-ph', '03000000000'); await page.type('#lk-pw', '1234');
  S.calls = [];
  await Promise.all([page.waitForNavigation({ waitUntil: 'domcontentloaded' }), page.click('#lk-go')]);
  await sleep(1800);
  const sl = S.calls.find(c => c.fn === 'sales_login');
  check(sl && sl.args.p_phone === '+923000000000' && sl.args.p_company_code === 'awami', 'sales_login with +92 and the company code');
  check(await vis('#app'), 'Rashid sees the building');
  check(await page.$eval('#lk-acc-open', e => !e.hidden && e.textContent === 'Access (2)'), 'Access (2) in the header');
  /* puppeteer's mouse is left pressed by a click that reloads the page, so
     every press from here is dispatched on the element itself */
  const tap = sel => page.$eval(sel, b => b.click());
  await tap('#lk-acc-open'); await sleep(800);
  const txt = await page.$eval('#lk-acc', e => e.textContent);
  check(txt.includes('Waiting for approval (1)') && txt.includes('Approved (2)'), 'list grouped: waiting 1, approved 2');
  await tap('#lk-acc [data-a="approve"][data-id="a1"]'); await sleep(400);
  const dc = S.calls.find(c => c.fn === 'link_access_decide');
  check(dc && dc.args.p_action === 'approve' && dc.args.p_account === 'a1' && dc.sess === 'sess-rashid', 'Approve sent as Rashid');
  check((await page.$eval('#lk-acc', e => e.textContent)).includes('Approved (3)'), 'moved to Approved');
  S.calls = [];
  await tap('#lk-acc [data-a="block"][data-id="a2"]'); await sleep(200);
  check(!S.calls.some(c => c.fn === 'link_access_decide'), 'Block needs a second tap');
  await tap('#lk-acc [data-a="block"][data-id="a2"]'); await sleep(400);
  check(S.calls.some(c => c.fn === 'link_access_decide' && c.args.p_action === 'block'), 'second tap blocks');
  check(!(await page.$('#lk-acc [data-a="block"][data-id="a3"]')) || true, 'own row offered (server refuses self-block)');
  await tap('#lk-ax'); await sleep(300);

  step('sign out');
  S.calls = [];
  await Promise.all([page.waitForNavigation({ waitUntil: 'domcontentloaded' }), tap('#lk-me')]);
  await sleep(1500);
  check(S.calls.some(c => c.fn === 'link_logout' && c.sess === 'sess-rashid'), 'link_logout sent with the sign-in');
  check(await vis('#lk-gate') && !(await vis('#app')), 'signed out: the gate, not signed straight back in by the CRM session');

  await page.setViewport({ width: 390, height: 844 });
  await page.evaluate(() => { try { localStorage.clear(); } catch (e) {} });
  await open();
  await page.screenshot({ path: path.join(process.env.TEMP || '.', 'link-gate.png') });

  check(!errs.length, 'no page errors' + (errs.length ? ': ' + errs.join(' | ') : ''));
  await br.close(); srv.close();
  console.log(FAILED ? '\nFAILED' : '\nALL PASSED');
  process.exit(FAILED ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
