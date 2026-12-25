/**
 * SAF: THE CURSOR STAYS WHERE IT IS WHILE A FIGURE IS TYPED (Rashid, 25-Dec-2026).
 *
 * The real js/pages/saf.js runs in a real browser with the server stood in by a
 * stub (saf_get / saf_save). A figure is typed, the live preview fires and
 * redraws the form, and then more digits are typed in the MIDDLE of the figure.
 * Before the fix the figure boxes were type="number": the cursor could not be
 * read, so after the redraw it landed at the start and the next digits went in
 * front. The stub also tidies text the way a server does (trims a trailing
 * space), to show the box keeps what was typed.
 *
 *   node scripts/verify-saf-caret.js
 */
const fs = require('fs'), path = require('path'), http = require('http'), puppeteer = require('puppeteer-core');
const ROOT = path.resolve(__dirname, '..'), PORT = 4198, BASE = 'http://127.0.0.1:' + PORT;
const sleep = ms => new Promise(r => setTimeout(r, ms));
let FAILED = false;
const check = (c, m) => { console.log('  ' + (c ? '\u2705 ' : '\u274C ') + m); if (!c) FAILED = true; };

const PAGE = `<!doctype html><meta charset="utf-8"><body><div id="pg-saf"><div id="sf-body"></div></div>
<script>
  window.$ = function (id) { return document.getElementById(id); };
  window.esc = function (s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[c]; }); };
  window.pkr = function (n) { return 'Rs ' + Math.round(Number(n) || 0).toLocaleString('en-US'); };
  window.toast = function () {};
  window.S = { cid: 'c1' };
  window.NX = { button: function (t) { return '<button>' + t + '</button>'; }, card: function (a, b) { return '<div>' + (b || a || '') + '</div>'; },
                banner: function (t) { return '<div>' + (t && t.message || t || '') + '</div>'; }, empty: function () { return ''; },
                pageHeader: function () { return ''; } };
  window.SAVES = [];
  var CUR = { id: 'f1', saf_no: 'SAF-TEST', status: 'draft', unit_code: 'GF-10', plan_type: 'standard', discount_amount: 0,
              buyer_name: '', buyer_cnic: '', commission_pct: 1, rate_per_sqft: 0, schedule_json: [], area: 200, list_price: 5000000,
              net_price: 5000000, dp_amount: 1500000, dp_pct: 30 };
  window.supabase = {
    rpc: async function (fn, args) {
      if (fn === 'saf_get') return { data: { success: true, saf: CUR, me: { prepare: true } } };
      if (fn === 'saf_save') {
        SAVES.push(JSON.parse(JSON.stringify(args.p_input)));
        var o = Object.assign({}, CUR, args.p_input);
        if (typeof o.buyer_name === 'string') o.buyer_name = o.buyer_name.trim();   // a server trims
        await new Promise(function (r) { setTimeout(r, 120); });
        return { data: { success: true, saf: o } };
      }
      return { data: { success: true, list: [], me: { prepare: true } } };
    },
    storage: { from: function () { return {}; } }
  };
</script>
<script src="/js/pages/saf.js"></script>`;

function serve() {
  return new Promise(r => {
    const s = http.createServer((q, res) => {
      const u = q.url.split('?')[0];
      if (u === '/t.html') { res.writeHead(200, { 'Content-Type': 'text/html' }); return res.end(PAGE); }
      // SAF_FILE: run the same test against another copy (e.g. the one before the fix)
      const p = u === '/js/pages/saf.js' && process.env.SAF_FILE ? process.env.SAF_FILE : path.join(ROOT, u);
      if ((!p.startsWith(ROOT) && p !== process.env.SAF_FILE) || !fs.existsSync(p)) { res.writeHead(404); return res.end(); }
      res.writeHead(200, { 'Content-Type': 'text/javascript' }); fs.createReadStream(p).pipe(res);
    }).listen(PORT, '127.0.0.1', () => r(s));
  });
}

(async () => {
  const srv = await serve();
  const exe = ['C:/Program Files/Google/Chrome/Application/chrome.exe', 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe'].find(b => fs.existsSync(b));
  const br = await puppeteer.launch({ executablePath: exe, headless: 'new' });
  const page = await br.newPage();
  const errs = []; page.on('pageerror', e => errs.push(e.message));
  await page.goto(BASE + '/t.html', { waitUntil: 'load' });
  await page.evaluate(() => window._safOpen('f1'));
  await sleep(500);
  const box = '[data-k="discount_amount"]';
  check(!!(await page.$(box)), 'the editor opened with a Discount box');
  check(await page.$eval(box, e => e.type) === 'text' && await page.$eval(box, e => e.inputMode) === 'decimal', 'figure box: text with the number pad');

  console.log('\n\u2500\u2500 type 1500, wait for the preview to redraw, then put 00 in the middle');
  await page.click(box); await page.$eval(box, e => e.select());
  await page.keyboard.type('1500');
  await sleep(900);                                   // 350 ms wait + the server's answer: the form is redrawn
  const redrawn = await page.evaluate(() => window.SAVES.length);
  check(redrawn >= 1, 'the live preview ran (' + redrawn + ')');
  const after = await page.$eval(box, e => [e.value, e.selectionStart, document.activeElement === e]);
  check(after[0] === '1500' && after[1] === 4 && after[2], 'after the redraw: still 1500, cursor at the end, still in the box');
  await page.keyboard.press('ArrowLeft'); await page.keyboard.press('ArrowLeft');
  await page.keyboard.type('00');
  check(await page.$eval(box, e => e.value) === '150000', 'typing in the middle gives 150000 (not 001500)');
  await sleep(900);
  const mid = await page.$eval(box, e => [e.value, e.selectionStart]);
  check(mid[0] === '150000' && mid[1] === 4, 'after the next redraw the cursor is still after the digits just typed');
  check(await page.evaluate(() => window.SAVES[window.SAVES.length - 1].discount_amount) === 150000, 'the server is sent the number 150000');

  console.log('\n\u2500\u2500 letters and a second point are not taken');
  await page.keyboard.type('a.5.');
  check(await page.$eval(box, e => e.value) === '1500.500', 'letters dropped, one decimal point kept');

  console.log('\n\u2500\u2500 a text box: a trailing space survives the redraw');
  const nm = '[data-k="buyer_name"]';
  await page.click(nm); await page.keyboard.type('Ali ');
  await sleep(700);
  const n1 = await page.$eval(nm, e => [e.value, e.selectionStart]);
  check(n1[0] === 'Ali ' && n1[1] === 4, 'after the redraw the box still says "Ali " with the cursor after the space');
  await page.keyboard.type('Khan');
  check(await page.$eval(nm, e => e.value) === 'Ali Khan', 'next word lands after the space: "Ali Khan"');

  check(!errs.length, 'no page errors' + (errs.length ? ': ' + errs.join(' | ') : ''));
  await br.close(); srv.close();
  console.log(FAILED ? '\nFAILED' : '\nALL PASSED');
  process.exit(FAILED ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
