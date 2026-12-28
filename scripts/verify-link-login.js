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
let FAILED = false, DONE = false;
process.on('uncaughtException', e => { if (!DONE) throw e; });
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

// the stand-in server. A session is approved, pending, or gone.
const S = { mode: 'off', sessions: {}, calls: [], pending: 2, payload: null, rows: [] };
function answer(fn, args, sess) {
  const who = sess && S.sessions[sess];
  const ok = who && who.status === 'approved';
  S.calls.push({ fn, args, sess: sess || '' });
  const gated = S.mode === 'required' && !ok;
  switch (fn) {
    case 'link_auth_state':
      return { success: true, mode: S.mode, company: 'Awami Market',
               signed_in: !!ok, status: who ? who.status : null, name: who && who.name, phone: who && who.phone,
               since: new Date().toISOString(),
               approver: !!(ok && who.approver), pending: ok && who.approver ? S.pending : 0 };
    case 'get_public_availability':
      return gated ? { success: false, error: 'not_available' } : S.payload;
    case 'link_signup':
      S.sessions['sess-new'] = { name: args.p_name, phone: args.p_phone, status: 'pending' };
      return { success: true, status: 'pending', session: 'sess-new' };
    case 'link_login':
      if (args.p_phone === '03011112222' && args.p_pin === '482913') {
        S.sessions['sess-boss'] = { name: 'Rashid Manzoor', phone: '03011112222', status: 'approved', approver: true };
        return { success: true, session: 'sess-boss', status: 'approved' };
      }
      if (args.p_pin !== '739215') return { success: false, error: 'wrong', message: 'Wrong mobile number or PIN.' };
      S.sessions['sess-dealer'] = { name: 'Test Dealer', phone: '03001112233', status: 'approved' };
      return { success: true, session: 'sess-dealer', status: 'approved' };
    case 'link_logout':
      if (sess) delete S.sessions[sess];
      return { success: true, ended: 1 };
    case 'link_access_list':
      return ok && who.approver ? { success: true, rows: S.rows, agents: [{ id: 'g1', name: 'Waqar Landlord', code: 'AG-01' }, { id: 'g2', name: 'Iqra', code: 'AG-02' }] } : { success: false, error: 'forbidden' };
    case 'link_access_set_agent':
      if (!(ok && who.approver)) return { success: false, error: 'forbidden' };
      return { success: true, agent_id: args.p_agent, agent_name: args.p_agent === 'g1' ? 'Waqar Landlord' : null, agent_set: !!args.p_agent };
    case 'get_recovery_list':
      return gated ? { success: false, error: 'no' } : { success: true, enabled: true };
    case 'link_access_set_pin':
      if (!(ok && who.approver)) return { success: false, error: 'forbidden' };
      return /^\d{6}$/.test(args.p_pin) ? { success: true, status: 'approved' } : { success: false, message: 'Enter 6 digits.' };
    case 'link_access_decide':
      if (!(ok && who.approver)) return { success: false, error: 'forbidden' };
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
  { const own = S.payload.floors[0].units.find(u => u.s !== 'available');
    own.w = 'Test Dealer'; own.v = 12345678; own.sr = 54321; S.ownUnit = own.n; }
  check(S.payload && S.payload.success && S.payload.floors.length > 0, 'payload read: ' + (S.payload.floors || []).length + ' floors');
  S.rows = [
    { id: 'a1', name: 'Test Dealer', phone: '03001112233', cnic: '42101-1234567-1', status: 'pending', created_at: new Date().toISOString(), has_pin: true, devices: 1 },
    { id: 'a2', name: 'Second Dealer', phone: '03001112234', cnic: '17301-1234567-1', status: 'approved', created_at: new Date().toISOString(), has_pin: true, devices: 1, decided_by: 'Rashid Manzoor', decided_at: new Date().toISOString() },
    { id: 'a3', name: 'Rashid Manzoor', phone: '03011112222', status: 'approved', approver: true, me: true, created_at: new Date().toISOString(), has_pin: true, devices: 1 }
  ];

  const srv = await serve();
  const exe = BROWSERS.find(b => fs.existsSync(b));
  const br = await puppeteer.launch({ executablePath: exe, headless: 'new', args: ['--no-sandbox'] });
  const page = await br.newPage();
  page.on('dialog', d => d.accept().catch(() => {}));   // the link asks before it is left (20261229); a test reload says yes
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
  /* since the dashboard of 26-Dec-2026 these sit in the menu behind the name: their own hidden flag says whether they are offered */
  check(!(await vis('#lk-note')) && await page.$eval('#lk-me', e => e.hidden) && await page.$eval('#lk-acc-open', e => e.hidden), 'no note, no sign-in button, no Access');
  check(S.calls.some(c => c.fn === 'get_public_availability'), 'building fetched');

  const tap = sel => page.$eval(sel, b => b.click());
  const typePin = async (sel, v) => { await page.$eval(sel, e => e.focus()); await page.keyboard.type(v); };

  step('mode signup: open as before, sign-up offered');
  S.mode = 'signup'; S.calls = [];
  await open();
  check(await vis('#app'), 'building shows');
  check(await vis('#lk-note'), 'note offering sign-up shows');
  check(await page.$eval('#lk-me', e => e.textContent) === 'Login', 'header says Login');
  check(!S.calls.some(c => c.fn === 'sales_login' || c.fn === 'link_login_crm'), 'no CRM call anywhere');

  step('mode required: the door, nothing of the building');
  await fresh();
  S.mode = 'required'; S.calls = [];
  await open();
  check(await vis('#lk-gate'), 'login page shows');
  check(!(await page.$('#dr-x')), 'it cannot be closed');
  check(!(await vis('#app')), 'building hidden');
  check(!S.calls.some(c => c.fn === 'get_public_availability'), 'the building is not even asked for');
  check(!(await page.evaluate(() => localStorage.getItem('avail.last'))), 'no saved copy on the phone');
  const gt = await page.$eval('#lk-gate', e => e.textContent);
  check(!/CRM/.test(gt), 'no CRM option on the login page');
  check(await page.$('.dr-lg') !== null && gt.includes('Awami Market'), 'Awami logo and name');
  await sleep(600);
  await page.screenshot({ path: path.join(process.env.TEMP || '.', 'door-login.png') });

  step('sign up: checks on the phone, then the waiting screen');
  await tap('.dr-seg [data-t="up"]'); await sleep(200);
  check(await vis('#dr-cn') && await vis('#dr-pin1-w') && await vis('#dr-pin2-w'), 'sign-up asks name, mobile, CNIC, PIN twice');
  await page.type('#dr-nm', 'Test Dealer'); await page.type('#dr-ph', '03001112233');
  await page.type('#dr-cn', '4210112345671');
  check(await page.$eval('#dr-cn', e => e.value) === '42101-1234567-1', 'CNIC gets its dashes as it is typed');
  await typePin('#dr-pin1', '739215'); await typePin('#dr-pin2', '739216');
  check(await page.$$eval('#dr-pin1-w i.f', l => l.length) === 6, 'six PIN boxes fill');
  await tap('#dr-go'); await sleep(250);
  check((await page.$eval('#dr-err', e => e.textContent)).includes('do not match'), 'PINs that differ are refused');
  await page.$eval('#dr-pin2', e => { e.value = '739215'; e.dispatchEvent(new Event('input')); });
  await page.screenshot({ path: path.join(process.env.TEMP || '.', 'door-signup.png') });
  S.calls = [];
  await tap('#dr-go');
  await sleep(1600);
  const su = S.calls.find(c => c.fn === 'link_signup');
  check(su && su.args.p_cnic === '4210112345671' && su.args.p_pin === '739215' && su.args.p_phone === '03001112233', 'link_signup sent name, mobile, CNIC, PIN');
  check(await vis('#lk-gate') && (await page.$eval('#lk-gate', e => e.textContent)).includes('Waiting for approval'), 'waiting screen right after sign-up');
  check(!(await vis('#app')) && !S.calls.some(c => c.fn === 'get_public_availability'), 'still nothing of the building');
  await page.screenshot({ path: path.join(process.env.TEMP || '.', 'door-waiting.png') });

  step('Rashid approves: the same phone opens by itself');
  S.sessions['sess-new'].status = 'approved';
  S.calls = [];
  await page.evaluate(() => { clearTimeout(WAIT_T); waitCheck(); });
  await sleep(2200);
  check(await vis('#app') && !(await vis('#lk-gate')), 'building opened with no second login');
  const gp = S.calls.filter(c => c.fn === 'get_public_availability');
  check(gp.length && gp.every(c => c.sess === 'sess-new'), 'every building call carried the login');
  check(await page.$eval('#lk-me', e => e.textContent) === 'Log out', 'header offers Log out');
  check(await page.$eval('#lk-acc-open', e => e.hidden), 'a dealer gets no Access button');
  check(S.calls.some(c => c.fn === 'get_recovery_list' && c.sess === 'sess-new'), 'Recovery List asked again with the login');
  check(await page.$eval('#rcl-open', e => !e.hidden), 'Recovery List button shows once logged in (in the menu)');
  const ownChip = await page.evaluate(n => { const d = document.createElement('div'); d.innerHTML = chip(findUnit(n).u); return d.textContent; }, S.ownUnit);
  check(ownChip.includes('54,321/') && ownChip.includes('Test Dealer'), 'own sold unit shows the name and the sale rate');

  step('the login ends elsewhere (blocked / third phone)');
  delete S.sessions['sess-new'];
  await page.evaluate(() => { document.dispatchEvent(new Event('visibilitychange')); });
  await sleep(1500);
  check(await vis('#lk-gate') && !(await vis('#app')), 'back to the login page, not a dead-link screen');
  check(!(await page.evaluate(() => localStorage.getItem('avail.sess'))), 'the ended login is forgotten');

  step('login: wrong PIN, then Rashid');
  await page.type('#dr-ph', '03011112222'); await typePin('#dr-pin', '000000');
  await tap('#dr-go'); await sleep(400);
  check((await page.$eval('#dr-err', e => e.textContent)).includes('Wrong mobile number or PIN'), 'wrong PIN told');
  await page.$eval('#dr-pin', e => { e.value = '482913'; e.dispatchEvent(new Event('input')); });
  S.calls = [];
  await tap('#dr-go');
  await sleep(1800);
  check(await vis('#app'), 'Rashid sees the building');
  check(await page.$eval('#lk-acc-open', e => !e.hidden && e.textContent === 'Access (2)'), 'Access (2) in the header');
  await tap('#lk-acc-open'); await sleep(600);
  const txt = await page.$eval('#lk-acc', e => e.textContent);
  check(txt.includes('Waiting for approval (1)') && txt.includes('Approved (2)'), 'list grouped: waiting 1, approved 2');
  check(!(await page.$('#lk-acc [data-id="a3"]')), 'no buttons on his own row');
  check(!!(await page.$('#lk-acc select[data-agent="a1"]')), 'each row has an agent picker');
  S.calls = [];
  await page.select('#lk-acc select[data-agent="a1"]', 'g1'); await sleep(400);
  const sa = S.calls.find(c => c.fn === 'link_access_set_agent');
  check(sa && sa.args.p_agent === 'g1' && sa.args.p_account === 'a1' && sa.sess === 'sess-boss', 'picking an agent saves it with his login');
  check((await page.$eval('#lk-acc', e => e.textContent)).includes('Waqar Landlord'), 'the row now says Waqar Landlord');
  await tap('#lk-acc [data-a="approve"][data-id="a1"]'); await sleep(400);
  const dc = S.calls.find(c => c.fn === 'link_access_decide');
  check(dc && dc.args.p_action === 'approve' && dc.args.p_account === 'a1' && dc.sess === 'sess-boss', 'Approve sent with his login');
  check((await page.$eval('#lk-acc', e => e.textContent)).includes('Approved (3)'), 'moved to Approved');
  S.calls = [];
  await tap('#lk-acc [data-a="block"][data-id="a2"]'); await sleep(200);
  check(!S.calls.some(c => c.fn === 'link_access_decide'), 'Block needs a second tap');
  await tap('#lk-acc [data-a="block"][data-id="a2"]'); await sleep(400);
  check(S.calls.some(c => c.fn === 'link_access_decide' && c.args.p_action === 'block'), 'second tap blocks');
  await tap('#lk-acc [data-a="pin"][data-id="a2"]').catch(() => {});
  check(!(await page.$('#lk-acc [data-a="pin"][data-id="a2"]')), 'a blocked account offers no Set new PIN');
  await tap('#lk-acc [data-a="unblock"][data-id="a2"]'); await sleep(400);
  await tap('#lk-acc [data-a="pin"][data-id="a2"]'); await sleep(200);
  check(await vis('#lk-np'), 'Set new PIN opens a PIN box on that row');
  await page.type('#lk-np', '58a29b14');
  check(await page.$eval('#lk-np', e => e.value) === '582914', 'only digits, six of them');
  S.calls = [];
  await tap('#lk-np-go'); await sleep(400);
  const sp = S.calls.find(c => c.fn === 'link_access_set_pin');
  check(sp && sp.args.p_pin === '582914' && sp.args.p_account === 'a2' && sp.sess === 'sess-boss', 'new PIN sent with his login');
  check(!(await page.$('#lk-np')), 'box closes once saved');
  check(!(await page.$('#lk-acc [data-a="reset"]')), 'no old "sign up again" reset button');
  await tap('#lk-ax'); await sleep(300);

  step('log out');
  S.calls = [];
  await Promise.all([page.waitForNavigation({ waitUntil: 'domcontentloaded' }), tap('#lk-me')]);
  await sleep(1500);
  check(S.calls.some(c => c.fn === 'link_logout' && c.sess === 'sess-boss'), 'link_logout sent with the login');
  check(await vis('#lk-gate') && !(await vis('#app')), 'logged out: the login page');


  step('a phone that will not save to localStorage (full, or switched off)');
  const p2 = await br.newPage();
  p2.on('dialog', d => d.accept().catch(() => {}));
  await p2.setViewport({ width: 390, height: 844 });
  await p2.evaluateOnNewDocument(() => {
    const orig = Storage.prototype.setItem;
    Storage.prototype.setItem = function (k, v) {
      if (String(k).indexOf('avail.') === 0) throw new DOMException('full', 'QuotaExceededError');
      return orig.call(this, k, v);
    };
  });
  await p2.setRequestInterception(true);
  p2.on('pageerror', e => errs.push('p2: ' + e.message));
  p2.on('request', req => {
    const u = req.url();
    const m = u.match(/supabase\.co\/rest\/v1\/rpc\/([a-z_]+)/);
    if (m) {
      if (req.method() === 'OPTIONS') return req.respond({ status: 200, headers: { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*' } });
      let args = {}; try { args = JSON.parse(req.postData() || '{}'); } catch (e) {}
      return req.respond({ status: 200, contentType: 'application/json', headers: { 'Access-Control-Allow-Origin': '*' },
                           body: JSON.stringify(answer(m[1], args, req.headers()['x-link-session'])) });
    }
    if (/fonts\.(googleapis|gstatic)/.test(u)) return req.respond({ status: 200, body: '' });
    return req.continue();
  });
  await p2.goto(BASE + '/a/' + LINK, { waitUntil: 'domcontentloaded' }); await sleep(1500);
  await p2.type('#dr-ph', '03001112233');
  await p2.$eval('#dr-pin', e => { e.value = '739215'; e.dispatchEvent(new Event('input')); });
  S.calls = [];
  await p2.$eval('#dr-go', b => b.click()); await sleep(2000);
  const v2 = sel => p2.evaluate(q => { const e = document.querySelector(q); if (!e || e.hidden) return false; const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; }, sel);
  check(await v2('#app') && !(await v2('#lk-gate')), 'logged in and through the door, with storage refusing');
  check(S.calls.filter(c => c.fn === 'get_public_availability').every(c => c.sess === 'sess-dealer'), 'the login rode on the calls');
  await p2.reload({ waitUntil: 'domcontentloaded' }); await sleep(1800);
  check(await v2('#app') && !(await v2('#lk-gate')), 'still in after a reload (kept in the cookie)');
  await p2.close();

  check(!errs.length, 'no page errors' + (errs.length ? ': ' + errs.join(' | ') : ''));
  /* a poll still in flight when the browser shuts can throw inside puppeteer; it is not a result */
  DONE = true;
  await br.close(); srv.close();
  console.log(FAILED ? '\nFAILED' : '\nALL PASSED');
  process.exit(FAILED ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
