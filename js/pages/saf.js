/* ════════════════════════════════════════════════════════════════════════
   Sale Approval Form (SAF) — Awami Market, in the RMS.

   One line of hands, each seeing only their part (20261014b):
     Filing    naseer@awami (by name) prepares the form, with the buyer's and
               the nominee's photos, and submits it (submit = he confirms the
               money; the NexuFinance lines are re-read at that moment).
               At full price, Submit makes the sale at once, with the money
               already received recorded on it.
               With a discount too (20261017a): no director step any more —
               Submit approves the form and makes the sale either way. The
               reasons (discount, commission, buyer name) are still asked for
               and printed. The owner / admin login only reads.

   Nothing here does arithmetic: the unit and money blocks are the server's,
   and the live preview is the server's own saf_save(..., p_commit = false).

   The PDF is built with pdf-lib from the stored form. An approved form gives
   the same bytes every time (no clock in it), is uploaded to rms-documents
   under the company's folder the first time it is opened here after the
   desk signs it, and every later open is checked against that sha256.
   ════════════════════════════════════════════════════════════════════════ */
(function () {
  'use strict';

  var S2 = { list: null, me: null, tab: null, cur: null, draft: {}, timer: null, seq: 0, pdfUrl: null };

  (function () {
    var st = document.createElement('style');
    st.textContent =
      '.sf{padding:var(--fk-sp-6);max-width:1080px}' +
      '.sf-h{display:flex;align-items:center;gap:10px;flex-wrap:wrap;margin-bottom:6px}' +
      '.sf-h h2{font-size:20px;font-weight:600;margin:0;color:var(--fk-text)}' +
      '.sf-sub{font-size:13px;color:var(--fk-text-muted);margin:0 0 14px;line-height:1.55}' +
      '.sf-tabs{display:flex;gap:6px;flex-wrap:wrap;margin-bottom:12px}' +
      '.sf-tab{height:32px;padding:0 13px;border-radius:999px;border:1px solid var(--fk-border);background:var(--fk-bg-card);' +
        'font:inherit;font-size:13px;color:var(--fk-text);cursor:pointer;display:inline-flex;align-items:center;gap:7px}' +
      '.sf-tab.on{background:var(--fk-primary);border-color:var(--fk-primary);color:#fff}' +
      '.sf-tab b{font-weight:600;opacity:.85}' +
      '.sf-row{display:grid;grid-template-columns:120px 1.2fr 1fr 130px 130px;gap:12px;align-items:center;padding:12px 15px;' +
        'border:1px solid var(--fk-border);border-radius:12px;background:var(--fk-bg-card);margin-bottom:8px;cursor:pointer}' +
      '.sf-row:hover{border-color:var(--fk-primary)}' +
      '.sf-no{font-weight:600;color:var(--fk-text)}.sf-m{font-size:12px;color:var(--fk-text-muted)}' +
      '.sf-num{text-align:right;font-variant-numeric:tabular-nums}' +
      '@media(max-width:720px){.sf-row{grid-template-columns:1fr 1fr}.sf-row .sf-hide{display:none}}' +
      '.sf-st{display:inline-flex;align-items:center;height:22px;padding:0 9px;border-radius:999px;font-size:11px;font-weight:600;letter-spacing:.04em;text-transform:uppercase}' +
      '.st-draft{background:var(--fk-bg-subtle);color:var(--fk-text-muted)}' +
      '.st-submitted,.st-verified{background:rgba(217,119,6,.14);color:#B45309}' +
      '.st-approved{background:rgba(22,163,74,.14);color:#15803D}' +
      '.st-filed{background:rgba(2,132,199,.14);color:#0369A1}' +
      '.st-rejected{background:rgba(220,38,38,.12);color:#B91C1C}' +
      '.st-superseded{background:rgba(100,116,139,.16);color:#475569;text-decoration:line-through}' +
      '.st-cancelled{background:var(--fk-bg-subtle);color:var(--fk-text-muted)}' +
      '.st-transfer{background:rgba(124,58,237,.12);color:#6D28D9}' +
      '.sf-arrow{display:grid;grid-template-columns:minmax(0,1fr) 34px minmax(0,1fr);gap:8px;align-items:stretch;margin-bottom:12px}' +
      '.sf-arrow .sf-card{margin:0}.sf-arrow>span{display:flex;align-items:center;justify-content:center;font-size:20px;color:var(--fk-primary)}' +
      '.sf-new{border-color:var(--fk-primary)}' +
      '.sf-carry{color:#15803D !important}.sf-due{color:#B45309 !important}' +
      '@media(max-width:720px){.sf-arrow{grid-template-columns:1fr}.sf-arrow>span{transform:rotate(90deg);height:22px}}' +
      '.sf-card{border:1px solid var(--fk-border);border-radius:12px;background:var(--fk-bg-card);padding:15px 17px;margin-bottom:12px}' +
      '.sf-card h3{font-size:12px;letter-spacing:.06em;text-transform:uppercase;color:var(--fk-text-muted);margin:0 0 11px;font-weight:600}' +
      '.sf-ro{background:var(--fk-bg-subtle)}' +
      '.sf-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(170px,1fr));gap:11px 15px}' +
      '.sf-f.sf-wide{grid-column:1/-1}' +
      '.sf-kv span{display:block;font-size:11px;letter-spacing:.05em;text-transform:uppercase;color:var(--fk-text-muted);margin-bottom:3px}' +
      '.sf-kv b{font-weight:500;font-variant-numeric:tabular-nums;color:var(--fk-text)}' +
      '.sf-f label{display:block;font-size:11px;letter-spacing:.05em;text-transform:uppercase;color:var(--fk-text-muted);margin-bottom:4px}' +
      '.sf-in,.sf-sel{width:100%;height:38px;padding:0 10px;border:1px solid var(--fk-border);border-radius:8px;background:var(--fk-bg-card);color:var(--fk-text);font:inherit;font-size:14px}' +
      '.sf-in:focus,.sf-sel:focus{outline:2px solid var(--fk-primary);outline-offset:-1px}' +
      '.sf-t{width:100%;border-collapse:collapse;font-size:13px}' +
      '.sf-t th{text-align:left;font-size:11px;letter-spacing:.05em;text-transform:uppercase;color:var(--fk-text-muted);font-weight:600;padding:6px 8px;border-bottom:1px solid var(--fk-border)}' +
      '.sf-t td{padding:7px 8px;border-bottom:1px solid var(--fk-border);font-variant-numeric:tabular-nums;color:var(--fk-text)}' +
      '.sf-t .r{text-align:right}' +
      '.sf-flag{border:1px solid rgba(220,38,38,.35);background:rgba(220,38,38,.07);color:#B91C1C;border-radius:10px;padding:10px 13px;margin-bottom:12px;font-size:14px}' +
      '.sf-prob{border:1px solid rgba(217,119,6,.35);background:rgba(217,119,6,.08);color:#92400E;border-radius:10px;padding:10px 13px;margin-bottom:12px;font-size:14px}' +
      '.sf-red{color:#DC2626 !important}' +
      '.sf-acts{display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin:12px 0}' +
      '.sf-plans{display:grid;grid-template-columns:repeat(auto-fill,minmax(190px,1fr));gap:8px}' +
      '.sf-plan{border:1px solid var(--fk-border);border-radius:10px;padding:10px 12px;cursor:pointer;background:var(--fk-bg-card)}' +
      '.sf-plan.on{border-color:var(--fk-primary);box-shadow:0 0 0 1px var(--fk-primary) inset}' +
      '.sf-plan b{display:block;font-weight:600;color:var(--fk-text)}.sf-plan small{color:var(--fk-text-muted)}' +
      '.sf-pick{max-height:380px;overflow:auto;border:1px solid var(--fk-border);border-radius:10px;background:var(--fk-bg-card)}' +
      '.sf-pick div{padding:10px 13px;border-bottom:1px solid var(--fk-border);cursor:pointer;display:flex;gap:12px;color:var(--fk-text)}' +
      '.sf-pick div:hover{background:var(--fk-bg-subtle)}' +
      '.sf-doc{display:grid;grid-template-columns:minmax(0,1fr) 300px;gap:16px;align-items:start}' +
      '@media(max-width:980px){.sf-doc{grid-template-columns:1fr}}' +
      '.sf-pdf{width:100%;height:calc(100vh - 170px);min-height:620px;border:1px solid var(--fk-border);border-radius:12px;background:#fff}' +
      '.sf-side .sf-card{margin-bottom:10px}' +
      '.sf-side .btn{width:100%;justify-content:center;margin-bottom:8px}' +
      '.sf-steps{list-style:none;margin:0;padding:0}' +
      '.sf-steps li{display:flex;gap:10px;padding:7px 0;border-bottom:1px dashed var(--fk-border);font-size:13px;color:var(--fk-text)}' +
      '.sf-steps li:last-child{border-bottom:0}' +
      '.sf-steps i{font-style:normal;width:18px;height:18px;border-radius:50%;flex:none;display:inline-flex;align-items:center;justify-content:center;font-size:11px;' +
        'background:var(--fk-bg-subtle);color:var(--fk-text-muted)}' +
      '.sf-steps li.done i{background:#16A34A;color:#fff}' +
      '.sf-steps small{display:block;color:var(--fk-text-muted)}' +
      '.sf-bph{display:flex;gap:16px;align-items:flex-start}' +
      '@media(max-width:600px){.sf-bph{flex-direction:column}}' +
      '.sf-ph{display:flex;flex-direction:column;gap:6px;align-items:center;flex:none;width:120px}' +
      '.sf-ph-i{width:120px;height:146px;border:1px dashed var(--fk-border);border-radius:10px;overflow:hidden;background:var(--fk-bg-subtle);' +
        'display:flex;align-items:center;justify-content:center;font-size:12px;color:var(--fk-text-muted)}' +
      '.sf-ph-i img{width:100%;height:100%;object-fit:cover}' +
      '.sf-ph-b{cursor:pointer;width:120px;justify-content:center;text-align:center;font-size:12px}';
    document.head.appendChild(st);
  })();

  // ── small things ────────────────────────────────────────────────────────
  function $(id) { return document.getElementById(id); }
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"]/g, function (c) {
    return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); }
  function pkr(n) { if (n == null || n === '') return '-'; return Number(n).toLocaleString('en-US', { maximumFractionDigits: 0 }); }
  function pct(n) { return (n == null ? 0 : Math.round(Number(n) * 100) / 100) + '%'; }
  function d8(s) { if (!s) return '-'; var x = new Date(String(s).slice(0, 10) + 'T00:00:00');
    return isNaN(x) ? String(s) : x.toLocaleDateString('en-GB', { day: '2-digit', month: 'short', year: 'numeric' }); }
  function dt(s) { if (!s) return '-'; var x = new Date(s);
    return isNaN(x) ? String(s) : x.toLocaleDateString('en-GB', { day: '2-digit', month: 'short', year: 'numeric' }) + ', ' +
      x.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }); }
  function say(m, k) { if (typeof toast === 'function') toast(m, k || 'ok'); }
  function host() { return $('pg-saf'); }
  function stLabel(f) { return f.status === 'approved' && f.sale_number ? 'filed' : f.status; }
  // a transfer form waits on the approver in Team & Approvals, and its "sale made" is the transfer
  function st(f, tr) { var s = typeof f === 'string' ? f : stLabel(f);
    if (tr == null) tr = typeof f === 'object' && !!f.transfers_sale_id;
    var t = { submitted: tr ? 'With approver' : 'With director', verified: tr ? 'With approver' : 'With director',
              approved: 'Approved', filed: tr ? 'Transferred' : 'Sale made' }[s] || s;
    return (tr ? '<span class="sf-st st-transfer">Transfer</span> ' : '') + '<span class="sf-st st-' + esc(s) + '">' + esc(t) + '</span>'; }
  var PLAN = {
    standard: ['Standard', '30% DP + 36 monthly'],
    full_100: ['100% payment', 'Full price now, 10% off'],
    half_50:  ['50% payment', '50% DP, 5% off, rest monthly'],
    custom:   ['Custom', 'Schedule written by hand']
  };
  async function rpc(fn, args) {
    try {
      var r = await supabase.rpc(fn, args || {});
      if (r.error) return { success: false, error: 'network', message: r.error.message };
      return r.data || { success: false, error: 'empty' };
    } catch (e) { return { success: false, error: 'network', message: e.message }; }
  }
  function role() { var m = S2.me || {}; return m.prepare ? 'accounts' : m.approve ? 'director' : m.filing ? 'filing' : 'none'; }

  // ── the list ────────────────────────────────────────────────────────────
  var TABS = {
    accounts: [['draft', 'Drafts', function (x) { return x.status === 'draft'; }],
               ['rejected', 'Sent back', function (x) { return x.status === 'rejected'; }],
               ['submitted', 'With director', function (x) { return x.status === 'submitted' || x.status === 'verified'; }],
               ['approved', 'Sale made', function (x) { return x.status === 'approved'; }],
               ['all', 'All', function () { return true; }]],
    director: [['submitted', 'Waiting on the desk', function (x) { return x.status === 'submitted' || x.status === 'verified'; }],
               ['approved', 'Approved', function (x) { return x.status === 'approved'; }],
               ['rejected', 'Rejected', function (x) { return x.status === 'rejected'; }],
               ['all', 'All', function () { return true; }]],
    filing:   [['tofile', 'To file', function (x) { return x.status === 'approved' && !x.filed_at; }],
               ['tosale', 'Filed, sale to make', function (x) { return x.status === 'approved' && x.filed_at && !x.sale_number; }],
               ['done', 'Done', function (x) { return !!x.sale_number; }],
               ['all', 'All', function () { return true; }]]
  };

  window.rSaf = async function () {
    var pg = host(); if (!pg) return;
    S2.cur = null; if (S2.pdfUrl) { URL.revokeObjectURL(S2.pdfUrl); S2.pdfUrl = null; }
    pg.innerHTML = '<div class="nx sf">' + NX.pageHeader('Sale Approval', '', { icon: 'file-check' }) +
      '<div id="sf-body">' + NX.card(NX.empty({ icon: 'loader', message: 'Loading Sale Approval Forms…' })) + '</div></div>';
    var r = await rpc('saf_list', {});
    if (!r.success) { $('sf-body').innerHTML = NX.card(NX.banner(r.message || 'Could not load the forms.', 'warn')); return; }
    S2.list = r; S2.me = r.me;
    var who = role();
    if (!r.enabled || who === 'none') { $('sf-body').innerHTML = NX.card(NX.banner('Sale Approval is not open for this login.', 'warn')); return; }
    var tabs = TABS[who];
    if (!S2.tab || !tabs.some(function (t) { return t[0] === S2.tab; })) S2.tab = tabs[0][0];
    var rows = r.rows || [];
    var tabHtml = tabs.map(function (t) {
      var n = rows.filter(t[2]).length;
      return '<button class="sf-tab' + (S2.tab === t[0] ? ' on' : '') + '" onclick="_safTab(\'' + t[0] + '\')">' + esc(t[1]) + ' <b>' + n + '</b></button>'; }).join('');
    var intro = {
      accounts: 'You prepare the form: the unit and the money fill themselves; you add the buyer, the photos, the plan and the agent, then submit. Submit makes the sale at once, with or without a discount.',
      director: 'Forms submitted for a sale. Open one to read it as the PDF, then approve it (your digital signature) or send it back with a reason.',
      filing: 'Approved forms. Print the PDF for the file; the sale entry is made from it.'
    }[who];
    var sel = tabs.filter(function (t) { return t[0] === S2.tab; })[0];
    var list = rows.filter(sel[2]);
    var html = '<div class="sf-h"><span class="sf-m">' + esc(S2.me.name) + ' · ' +
      { accounts: 'Prepares and files', director: 'Director (read only)', filing: 'Filing' }[who] + '</span><span style="flex:1"></span>' +
      (who === 'accounts' ? NX.button('New transfer form', { variant: 'secondary', icon: 'repeat', onclick: '_safTransferPick()' }) +
        NX.button('New Sale Approval Form', { variant: 'primary', icon: 'plus', onclick: '_safPick()' }) : '') + '</div>' +
      '<p class="sf-sub">' + esc(intro) + '</p><div class="sf-tabs">' + tabHtml + '</div>';
    if (!list.length) html += NX.card(NX.empty({ icon: 'file-check', message: 'Nothing here.' }));
    list.forEach(function (x) {
      html += '<div class="sf-row" onclick="_safOpen(\'' + x.id + '\')">' +
        '<div><div class="sf-no">' + esc(x.saf_no) + '</div>' + st(x.status === 'approved' && x.sale_number ? 'filed' : x.status, !!x.transfer) + '</div>' +
        '<div><b>' + esc(x.unit_code) + '</b> <span class="sf-m">' + esc(x.floor_label || '') + '</span>' +
          '<div class="sf-m">' + esc(x.buyer_name || 'buyer not named') + '</div></div>' +
        '<div class="sf-hide"><div>' + esc(x.agent_name || '-') + '</div><div class="sf-m">by ' + esc(x.prepared_by_name || '-') +
          (x.flags ? ' · <span class="sf-red">' + x.flags + ' to check</span>' : '') + '</div></div>' +
        '<div class="sf-num"><div>' + pkr(x.net_price) + '</div><div class="sf-m">net price</div></div>' +
        '<div class="sf-num"><div>' + pkr(x.total_received) + '</div><div class="sf-m">' + (x.sale_number ? esc(x.sale_number) : 'received') + '</div></div></div>';
    });
    $('sf-body').innerHTML = html;
    window._safRefreshBadge && window._safRefreshBadge(r);
    // sent here from the retired Transfer Unit screen: straight to the transfer picker
    if (window._safWantTransfer) { window._safWantTransfer = false; if (who === 'accounts') window._safTransferPick(); }
  };
  window._safTab = function (t) { S2.tab = t; window.rSaf(); };

  // ── Accounts: a new form, from a unit ─────────────────────────────────────
  window._safPick = function () {
    $('sf-body').innerHTML = '<div class="sf-h">' + NX.button('‹ Back', { variant: 'ghost', size: 'sm', onclick: 'rSaf()' }) +
      '<h2>New Sale Approval Form</h2></div><p class="sf-sub">Pick the unit: units on hold or marked Sold, with no sale yet. ' +
      'Its price and the money received come from the system.</p>' +
      '<input class="sf-in" id="sf-q" placeholder="Unit number or buyer" style="margin-bottom:8px" oninput="_safPickFilter(this.value)">' +
      '<div class="sf-pick" id="sf-pick"></div>';
    window._safPickFilter('');
    setTimeout(function () { var q = $('sf-q'); if (q) q.focus(); }, 30);
  };
  window._safPickFilter = function (q) {
    q = String(q || '').trim().toLowerCase();
    var units = ((S2.list && S2.list.units) || []).filter(function (u) {
      return !q || (u.unit_code || '').toLowerCase().indexOf(q) >= 0 || (u.buyer || '').toLowerCase().indexOf(q) >= 0; });
    $('sf-pick').innerHTML = units.slice(0, 250).map(function (u) {
      return '<div onclick="_safStart(\'' + u.id + '\')"><b style="min-width:80px">' + esc(u.unit_code) + '</b>' +
        '<span class="sf-m" style="flex:1">' + esc(u.floor_label || '') + ' · ' + esc(u.status) + '</span><span>' + esc(u.buyer || '') + '</span></div>'; }).join('') ||
      '<div class="sf-m">No unit matches.</div>';
  };
  window._safStart = async function (unitId) {
    var r = await rpc('saf_new', { p_unit_id: unitId });
    if (!r.success) { say(r.message || r.error, 'err'); return; }
    if (r.existing) say('This unit already has a form in progress. Opening it.', 'warn');
    S2.cur = r.saf; S2.draft = {}; draw();
  };
  // ── Accounts: a transfer form, from a running sale (20261217a) ─────────────
  window._safTransferPick = async function () {
    $('sf-body').innerHTML = '<div class="sf-h">' + NX.button('‹ Back', { variant: 'ghost', size: 'sm', onclick: 'rSaf()' }) +
      '<h2>New transfer form</h2></div><p class="sf-sub">Pick the sold unit to transfer to a new buyer. The money received on its file ' +
      'goes with it, and nothing changes on the unit until the form is approved in Team &amp; Approvals.</p>' +
      '<input class="sf-in" id="sf-q" placeholder="Unit, sale number or client" style="margin-bottom:8px" oninput="_safTransferFilter(this.value)">' +
      '<div class="sf-pick" id="sf-pick"><div class="sf-m">Loading the sold units…</div></div>';
    var r = await rpc('saf_transfer_units', {});
    if (!r.success) { $('sf-pick').innerHTML = '<div class="sf-m">' + esc(r.message || 'Could not load the sold units.') + '</div>'; return; }
    S2.tunits = r.rows || [];
    window._safTransferFilter($('sf-q') ? $('sf-q').value : '');
    setTimeout(function () { var q = $('sf-q'); if (q) q.focus(); }, 30);
  };
  window._safTransferFilter = function (q) {
    q = String(q || '').trim().toLowerCase();
    var rows = (S2.tunits || []).filter(function (u) {
      return !q || [u.unit_code, u.sale_number, u.client].some(function (v) { return String(v || '').toLowerCase().indexOf(q) >= 0; }); });
    $('sf-pick').innerHTML = rows.slice(0, 250).map(function (u) {
      return '<div onclick="_safTransferStart(\'' + u.sale_id + '\')"><b style="min-width:80px">' + esc(u.unit_code) + '</b>' +
        '<span style="flex:1">' + esc(u.client || '-') + ' <span class="sf-m">' + esc(u.sale_number) + (u.agent ? ' · ' + esc(u.agent) : '') + '</span></span>' +
        (u.open_form ? '<span class="sf-m">' + esc(u.open_form) + ' open</span>' : '') +
        '<span class="sf-num">' + pkr(u.received) + ' <span class="sf-m">received</span></span></div>'; }).join('') ||
      '<div class="sf-m">No sold unit matches.</div>';
  };
  window._safTransferStart = async function (saleId) {
    var r = await rpc('saf_transfer_start', { p_sale_id: saleId });
    if (!r.success) { say(r.message || r.error, 'err'); return; }
    if (r.existing) say('This unit already has a transfer form in progress. Opening it.', 'warn');
    S2.cur = r.saf; S2.draft = {}; draw();
  };
  window._safOpen = async function (id) {
    var r = await rpc('saf_get', { p_id: id });
    if (!r.success) { say(r.message || r.error, 'err'); return; }
    if (!S2.cur || S2.cur.id !== id) S2.mreason = '';
    S2.cur = r.saf; S2.me = r.me || S2.me; S2.draft = {}; draw();
  };

  // ── one form ────────────────────────────────────────────────────────────
  function kv(k, v, cls) { return '<div class="sf-kv"><span>' + esc(k) + '</span><b class="' + (cls || '') + '">' + v + '</b></div>'; }
  // A figure box is a text box that takes figures (data-num): a type="number"
  // box has no cursor position to read, so after the live preview redrew the
  // form the cursor landed at the start of the figure being typed (Rashid,
  // 25-Dec-2026). The number pad still comes up through inputmode.
  function inp(key, label, val, type, extra) {
    var num = type === 'number';
    return '<div class="sf-f"><label>' + esc(label) + '</label><input class="sf-in" data-k="' + key + '" type="' + (num ? 'text' : (type || 'text')) +
      '"' + (num ? ' inputmode="decimal" data-num="1" autocomplete="off"' : '') +
      ' value="' + esc(val == null ? '' : val) + '" ' + (extra || '') + ' oninput="_safEdit(this)"></div>'; }
  // an address: the whole row, so it can be read while it is typed
  function wide(h) { return h.replace('class="sf-f"', 'class="sf-f sf-wide"'); }
  // a photo box: the picture (or an empty frame) and an Upload button
  function photo(key, label, url) {
    return '<div class="sf-ph"><div class="sf-ph-i">' + (url ? '<img src="' + esc(url) + '" alt="">' : '<span>No photo</span>') + '</div>' +
      '<label class="btn btn-secondary btn-sm sf-ph-b"><input type="file" accept="image/jpeg,image/png" style="display:none" onchange="_safPhoto(this,\'' + key + '\')">' +
      '<span>' + (url ? 'Change ' : 'Upload ') + esc(label) + '</span></label></div>'; }
  function sel(key, label, val, opts) {
    return '<div class="sf-f"><label>' + esc(label) + '</label><select class="sf-sel" data-k="' + key + '" onchange="_safEdit(this)">' +
      opts.map(function (o) { return '<option value="' + esc(o[0]) + '"' + (String(val || '') === String(o[0]) ? ' selected' : '') + '>' + esc(o[1]) + '</option>'; }).join('') +
      '</select></div>'; }

  function draw() {
    var f = S2.cur; if (!f || !host()) return;
    if (f.status === 'draft' && S2.me && S2.me.prepare) {
      // a modification is compared with the form it replaces
      if (f.modifies_sale_id && (!S2.orig || S2.orig.id !== f.supersedes_id)) {
        S2.orig = null;
        rpc('saf_get', { p_id: f.supersedes_id }).then(function (r) { if (r.success && S2.cur && S2.cur.supersedes_id === r.saf.id) { S2.orig = r.saf; drawEditor(S2.cur); } });
      }
      return drawEditor(f);
    }
    return drawDocument(f);
  }

  // ── Modify (20261130d): the people on a made sale, never its deal ──────────
  var MODF = [['buyer_name', 'Buyer name'], ['buyer_relation', 'S/O, D/O or W/O'], ['buyer_father', 'Father / husband'],
    ['buyer_cnic', 'CNIC'], ['buyer_phone', 'Phone'], ['buyer_address', 'Permanent address'], ['buyer_current_address', 'Current address'],
    ['buyer_photo_url', 'Buyer photo'], ['buyer_name_reason', 'Why not the name on the hold'], ['nominee.name', 'Nominee name'],
    ['nominee.relation', 'Nominee relation'], ['nominee.cnic', 'Nominee CNIC'], ['nominee.phone', 'Nominee phone'],
    ['nominee.address', 'Nominee address'], ['nominee_photo_url', 'Nominee photo'], ['agent_id', 'Agent'],
    ['sub_agent_name', 'Sub-agent'], ['commission_pct', 'Commission %'], ['commission_reason', 'Commission reason']];
  function getPath(o, k) { var v = o; k.split('.').forEach(function (p) { v = v == null ? null : v[p]; }); return v == null ? '' : String(v).trim(); }
  function agentName(id, f) {
    if (!id) return '';
    var a = ((S2.list && S2.list.agents) || []).filter(function (x) { return x.id === id; })[0];
    return a ? a.name : (f && f.agent_id === id && f.agent_name) || id;
  }
  // [label, before, after] for each field that differs, as the server will list it
  function modChanges(o, f) {
    return MODF.map(function (m) {
      var a = getPath(o, m[0]), b = getPath(f, m[0]), same;
      if (m[0] === 'buyer_cnic') same = a.replace(/\D/g, '') === b.replace(/\D/g, '');
      else if (m[0] === 'commission_pct') same = Number(a || 0) === Number(b || 0);
      else same = a === b;
      if (same) return null;
      if (/photo_url$/.test(m[0])) return [m[1], a ? 'old photo' : '-', b ? 'new photo' : '-'];
      if (m[0] === 'agent_id') return [m[1], agentName(a, o) || '-', agentName(b, f) || '-'];
      return [m[1], a || '-', b || '-'];
    }).filter(Boolean);
  }
  function changesTable(rows) {
    return '<table class="sf-t"><thead><tr><th>Field</th><th>Before</th><th>After</th></tr></thead><tbody>' +
      rows.map(function (x) { return '<tr><td>' + esc(x[0]) + '</td><td class="sf-m">' + esc(x[1]) + '</td><td><b>' + esc(x[2]) + '</b></td></tr>'; }).join('') +
      '</tbody></table>';
  }
  window._safMReason = function (el) { S2.mreason = el.value; };

  function scheduleBlock(f) {
    var s = f.schedule_json || [];
    var inst = s.filter(function (x) { return x.installment_type === 'installment'; });
    return '<div class="sf-grid" style="margin-bottom:10px">' +
      kv('Down payment', pkr(f.dp_amount) + ' <span class="sf-m">(' + pct(f.dp_pct) + ')</span>') +
      kv('Installments', inst.length ? inst.length + ' × ' + pkr(f.installment_amount || (inst[0] && inst[0].amount_due)) : '-') +
      kv('First / last', inst.length ? d8(inst[0].due_date) + ' – ' + d8(inst[inst.length - 1].due_date) : '-') +
      kv('Schedule total', pkr(f.schedule_total), Math.abs((f.schedule_total || 0) - (f.net_price || 0)) > 1 ? 'sf-red' : '') + '</div>' +
      '<details><summary class="sf-m" style="cursor:pointer">Show all ' + s.length + ' lines</summary>' +
      '<table class="sf-t" style="margin-top:6px"><thead><tr><th>Payment</th><th>Due</th><th class="r">Amount</th></tr></thead><tbody>' +
      s.map(function (x) {
        var typ = x.installment_type === 'down_payment' ? 'Down payment' : x.installment_type === 'possession' ? 'Possession' : '#' + x.installment_number;
        return '<tr><td>' + typ + '</td><td>' + d8(x.due_date) + '</td><td class="r">' + pkr(x.amount_due) + '</td></tr>'; }).join('') +
      '</tbody></table></details>';
  }
  function customEditor(f) {
    var s = f.schedule_json || [];
    return '<div class="sf-m" style="margin:10px 0 4px">Write each payment. The total must equal the net price, ' + pkr(f.net_price) + '.</div>' +
      '<table class="sf-t"><thead><tr><th>Type</th><th>Due</th><th class="r">Amount</th><th></th></tr></thead><tbody>' +
      s.map(function (x, i) {
        return '<tr><td><select class="sf-sel" onchange="_safCustom(' + i + ',\'installment_type\',this.value)">' +
          [['down_payment', 'Down payment'], ['installment', 'Installment'], ['possession', 'Possession']].map(function (o) {
            return '<option value="' + o[0] + '"' + (x.installment_type === o[0] ? ' selected' : '') + '>' + o[1] + '</option>'; }).join('') +
          '</select></td><td><input class="sf-in" type="date" value="' + esc(String(x.due_date || '').slice(0, 10)) + '" onchange="_safCustom(' + i + ',\'due_date\',this.value)"></td>' +
          '<td class="r"><input class="sf-in" type="number" style="text-align:right;width:150px" value="' + esc(x.amount_due) + '" onchange="_safCustom(' + i + ',\'amount_due\',this.value)"></td>' +
          '<td>' + NX.button('Remove', { variant: 'ghost', size: 'sm', onclick: '_safCustom(' + i + ',\'_del\')' }) + '</td></tr>'; }).join('') +
      '</tbody></table><div style="margin-top:8px">' + NX.button('Add a payment', { variant: 'secondary', size: 'sm', onclick: '_safCustom(-1,\'_add\')' }) + '</div>';
  }
  function moneyBlock(f) {
    return '<div class="sf-card sf-ro"><h3>Money received · from NexuFinance</h3>' +
      (f.token_numbers ? '<div class="sf-m" style="margin-bottom:6px">Token ' + esc(f.token_numbers) + '</div>' : '') +
      '<table class="sf-t"><thead><tr><th>Date</th><th>Voucher</th><th>Mode</th><th>Party</th><th class="r">Amount</th></tr></thead><tbody>' +
      ((f.receipts || []).map(function (x) {
        return '<tr><td>' + d8(x.date) + '</td><td>' + esc(x.voucher_no || '') + '</td><td>' + esc(x.mode) + '</td><td>' + esc(x.party || '') +
          '</td><td class="r">' + pkr(x.amount) + '</td></tr>'; }).join('') || '<tr><td colspan="5" class="sf-m">No money booked to this unit in NexuFinance.</td></tr>') +
      '</tbody><tfoot><tr><td colspan="4"><b>Total received</b></td><td class="r"><b>' + pkr(f.total_received) + '</b></td></tr>' +
      '<tr><td colspan="4">Down payment ' + pkr(f.dp_amount) + ' less received</td><td class="r"><b>' + pkr(f.dp_balance) + '</b></td></tr></tfoot></table></div>';
  }

  // Accounts' editor
  function drawEditor(f) {
    if (f.transfers_sale_id) return drawTransferEditor(f);
    var rel = [['S/O', 'S/O'], ['D/O', 'D/O'], ['W/O', 'W/O']];
    // The box shows S/O when nothing is stored, and only changed boxes are
    // saved, so an untouched S/O was never saved and Submit said "Father /
    // husband name (S/O, D/O or W/O) is required" (Amar, SAF-0002, 2026-10-14).
    // Save what the box shows.
    if (!f.buyer_relation && S2.draft.buyer_relation == null) { S2.draft.buyer_relation = 'S/O'; f.buyer_relation = 'S/O'; }
    var mod = !!f.modifies_sale_id, sale = mod && S2.orig ? S2.orig.sale_number || '' : '';
    var html = '<div class="sf-h">' + NX.button('‹ All forms', { variant: 'ghost', size: 'sm', onclick: 'rSaf()' }) +
      '<h2>' + esc(f.saf_no) + '</h2>' + st(f) + (f.supersedes_no ? '<span class="sf-m">' + (mod ? 'modifies ' : 'redoes ') + esc(f.supersedes_no) +
      (sale ? ' · sale ' + esc(sale) : '') + '</span>' : '') + '</div>';
    if (mod) html += NX.banner('Modification of ' + (f.supersedes_no || 'the sale\'s form') + '. Change the buyer, nominee, photos, agent or commission. ' +
      'On save they are written to the client and the sale ' + (sale || '') + ', and ' + (f.supersedes_no || 'the old form') +
      ' stays on record as superseded. The price, plan, schedule and money are the sale\'s own and do not change here.', 'info');
    if ((f.flags || []).length) html += '<div class="sf-flag"><b>Differences from the standard plan (printed on the form)</b><ul style="margin:4px 0 0 18px;padding:0">' +
      f.flags.map(function (x) { return '<li>' + esc(x) + '</li>'; }).join('') + '</ul></div>';
    if ((f.problems || []).length) html += '<div class="sf-prob"><b>Before it can be submitted</b><ul style="margin:4px 0 0 18px;padding:0">' +
      f.problems.map(function (x) { return '<li>' + esc(x) + '</li>'; }).join('') + '</ul></div>';

    html += '<div class="sf-card sf-ro"><h3>Unit · from the unit list</h3><div class="sf-grid">' +
      kv('Unit', esc(f.unit_code)) + kv('Floor', esc(f.floor_label || '-')) + (f.block ? kv('Block', esc(f.block)) : '') +
      kv('Area', esc(f.area_sqft) + ' sqft') + kv('Rate', pkr(f.rate_per_sqft) + ' / sqft') + kv('Price', pkr(f.base_price)) + '</div></div>';

    if (mod) html += '<div class="sf-card sf-ro"><h3>Deal · as on the sale, not changed here</h3><div class="sf-grid">' +
      kv('Plan', esc((PLAN[f.plan_type] || [f.plan_type])[0])) + kv('Sale date', d8(f.sale_date)) +
      kv('Discount', pkr(f.discount_amount) + ' <span class="sf-m">(' + pct(f.discount_pct) + ')</span>') + kv('Net price', pkr(f.net_price)) +
      '</div><div style="margin-top:12px">' + scheduleBlock(f) + '</div></div>';
    else html += '<div class="sf-card"><h3>Deal</h3><div class="sf-plans">' + Object.keys(PLAN).map(function (k) {
        return '<div class="sf-plan' + (f.plan_type === k ? ' on' : '') + '" onclick="_safPlan(\'' + k + '\')"><b>' + PLAN[k][0] + '</b><small>' + PLAN[k][1] + '</small></div>'; }).join('') + '</div>' +
      '<div class="sf-grid" style="margin-top:12px">' + inp('sale_date', 'Sale date', String(f.sale_date || '').slice(0, 10), 'date') +
        (f.plan_type !== 'custom' && f.plan_type !== 'full_100' ? inp('first_due_date', 'First installment', String(f.first_due_date || '').slice(0, 10), 'date') : '') +
        (f.plan_type === 'half_50' ? inp('installment_count', 'Number of installments', f.installment_count, 'number', 'min="1" max="120"') : '') +
        (f.plan_type !== 'custom' && f.plan_type !== 'full_100' ? inp('balloon_amount', 'Possession amount (optional)', f.balloon_amount || '', 'number', 'min="0"') : '') +
        inp('discount_amount', 'Discount (PKR)', f.discount_amount, 'number', 'min="0"') + '</div>';
    if (!mod && Number(f.discount_amount) > 0) html += '<div class="sf-grid" style="margin-top:10px">' + inp('discount_reason', 'Discount reason', f.discount_reason || '') + '</div>';
    if (!mod && f.plan_type === 'custom') html += customEditor(f);
    if (!mod) html += '<div class="sf-grid" style="margin-top:12px">' + kv('Plan', esc((PLAN[f.plan_type] || [f.plan_type])[0])) +
      kv('Discount', pkr(f.discount_amount) + ' <span class="sf-m">(' + pct(f.discount_pct) + ', plan ' + pct(f.standard_discount_pct) + ')</span>', f.discount_beyond_standard ? 'sf-red' : '') +
      kv('Net price', pkr(f.net_price)) + '</div><div style="margin-top:12px">' + scheduleBlock(f) + '</div></div>';

    var nm = f.nominee || {};
    html += '<div class="sf-card"><h3>Buyer</h3><div class="sf-bph">' + photo('buyer_photo_url', 'buyer photo', f.buyer_photo_url) + '<div class="sf-grid" style="flex:1">' + inp('buyer_name', 'Full name', f.buyer_name) +
      sel('buyer_relation', 'S/O, D/O or W/O', f.buyer_relation || 'S/O', rel) + inp('buyer_father', 'Father / husband', f.buyer_father) +
      inp('buyer_cnic', 'CNIC (13 digits)', f.buyer_cnic, 'text', 'inputmode="numeric" placeholder="17301-1234567-1"') +
      inp('buyer_phone', 'Phone', f.buyer_phone, 'tel') + wide(inp('buyer_address', 'Permanent address', f.buyer_address)) +
      wide(inp('buyer_current_address', 'Current address (if different)', f.buyer_current_address)) + '</div></div>';
    if (f.reservation_buyer_name && String(f.buyer_name || '').trim().toLowerCase() !== String(f.reservation_buyer_name).trim().toLowerCase())
      html += '<div class="sf-grid" style="margin-top:10px">' + inp('buyer_name_reason', 'Why not "' + f.reservation_buyer_name + '" (the name on the hold)?', f.buyer_name_reason) + '</div>';
    html += '</div><div class="sf-card"><h3>Nominee <span style="text-transform:none;letter-spacing:0;font-weight:400">(optional; with a name, the photo and address are needed)</span></h3>' +
      '<div class="sf-bph">' + photo('nominee_photo_url', 'nominee photo', f.nominee_photo_url) + '<div class="sf-grid" style="flex:1">' +
      inp('nominee.name', 'Nominee name', nm.name) + inp('nominee.relation', 'Relation', nm.relation) + inp('nominee.cnic', 'Nominee CNIC', nm.cnic) +
      inp('nominee.phone', 'Nominee phone', nm.phone) + wide(inp('nominee.address', 'Nominee address', nm.address)) + '</div></div></div>';

    html += moneyBlock(f);

    html += '<div class="sf-card"><h3>Sold by</h3><div class="sf-grid">' +
      sel('agent_id', 'Agent', f.agent_id, [['', '— pick the agent —']].concat(((S2.list && S2.list.agents) || []).map(function (a) { return [a.id, a.name]; }))) +
      inp('sub_agent_name', 'Sub-agent (optional)', f.sub_agent_name) +
      inp('commission_pct', 'Commission % (standard ' + pct(f.commission_standard_pct) + ')', f.commission_pct, 'number', 'step="0.01" min="0"') + '</div>' +
      (Number(f.commission_pct || 0) !== Number(f.commission_standard_pct || 0) ? '<div class="sf-grid" style="margin-top:10px">' + inp('commission_reason', 'Why a different commission?', f.commission_reason) + '</div>' : '') +
      '<div class="sf-grid" style="margin-top:12px">' + kv('Commission', pct(f.commission_pct) + ' = ' + pkr(f.commission_amount)) + kv('Payable', esc(f.commission_payable_when)) + '</div></div>';

    if (mod) {
      var ch = S2.orig ? modChanges(S2.orig, f) : null;
      html += '<div class="sf-card"><h3>What will change</h3>' +
        (!ch ? '<div class="sf-m">Reading ' + esc(f.supersedes_no || 'the old form') + '…</div>'
             : ch.length ? changesTable(ch) : '<div class="sf-m">Nothing changed yet.</div>') +
        '<div class="sf-f sf-wide" style="margin-top:12px"><label>Why is it being changed? (kept on the record)</label>' +
        '<textarea class="sf-in" style="height:64px;padding:8px 10px" oninput="_safMReason(this)" placeholder="e.g. CNIC typo corrected from the buyer\'s card">' +
        esc(S2.mreason || '') + '</textarea></div></div>';
      html += '<div class="sf-acts">' + NX.button('Save draft', { variant: 'secondary', onclick: '_safSave()' }) +
        NX.button('Save changes to sale ' + sale, { variant: 'primary', icon: 'check', onclick: '_safAct(\'modsubmit\')' }) +
        NX.button('Discard', { variant: 'ghost', onclick: '_safAct(\'cancel\')' }) +
        '<span class="sf-m">Same CNIC: the client\'s record is corrected for all of their units. New CNIC: this unit moves to a new client and their other units stay as they are. The nominee changes on this sale.</span></div>';
      $('sf-body').innerHTML = html;
      return;
    }
    html += '<div class="sf-acts">' + NX.button('Save draft', { variant: 'secondary', onclick: '_safSave()' }) +
      NX.button('Submit and make the sale', { variant: 'primary', icon: 'send', onclick: '_safAct(\'submit\')' }) +
      NX.button('Discard draft', { variant: 'ghost', onclick: '_safAct(\'cancel\')' }) +
      '<span class="sf-m">' + (Number(f.discount_amount) > 0
        ? 'Discount given: no approval is needed, Submit makes the sale with the money received.'
        : 'Full list price: Submit makes the sale with the money received.') +
      ' Submitting confirms the money above matches NexuFinance, in your name.</span></div>';
    $('sf-body').innerHTML = html;
  }

  // ── a transfer form (20261217a): the old file, the new deal, the new buyer ──
  function drawTransferEditor(f) {
    var rel = [['S/O', 'S/O'], ['D/O', 'D/O'], ['W/O', 'W/O']], tr = f.transfer || {};
    if (!f.buyer_relation && S2.draft.buyer_relation == null) { S2.draft.buyer_relation = 'S/O'; f.buyer_relation = 'S/O'; }
    var recv = Number(f.total_received || 0), dp = Number(f.dp_amount || 0), due = Math.max(dp - recv, 0);
    var html = '<div class="sf-h">' + NX.button('‹ All forms', { variant: 'ghost', size: 'sm', onclick: 'rSaf()' }) +
      '<h2>' + esc(f.saf_no) + '</h2>' + st(f) + '<span class="sf-m">transfers sale ' + esc(tr.old_sale_no || '') + '</span></div>';
    html += NX.banner('Transfer of ' + (f.unit_code || '') + ' from ' + (tr.old_client_name || 'the owner') + ' (sale ' + (tr.old_sale_no || '') +
      ') to a new buyer. Nothing changes on the unit until it is approved in Team & Approvals. On approval the old sale closes, the new sale is made from this form, and the ' +
      pkr(recv) + ' received on the old file is carried to the new file.', 'info');
    if ((f.flags || []).length) html += '<div class="sf-flag"><b>For the approver to see</b><ul style="margin:4px 0 0 18px;padding:0">' +
      f.flags.map(function (x) { return '<li>' + esc(x) + '</li>'; }).join('') + '</ul></div>';
    if ((f.problems || []).length) html += '<div class="sf-prob"><b>Before it can be submitted</b><ul style="margin:4px 0 0 18px;padding:0">' +
      f.problems.map(function (x) { return '<li>' + esc(x) + '</li>'; }).join('') + '</ul></div>';

    html += '<div class="sf-card sf-ro"><h3>Unit</h3><div class="sf-grid">' + kv('Unit', esc(f.unit_code)) + kv('Floor', esc(f.floor_label || '-')) +
      (f.block ? kv('Block', esc(f.block)) : '') + kv('Area', esc(f.area_sqft) + ' sqft') + '</div></div>';
    html += '<div class="sf-arrow"><div class="sf-card sf-ro"><h3>Old file · closes on approval</h3><div class="sf-grid">' +
      kv('Sale', esc(tr.old_sale_no || '-')) + kv('Client', esc(tr.old_client_name || '-')) + kv('Price', pkr(tr.old_price)) +
      kv('Received', pkr(recv)) + kv('Agent', esc(tr.old_agent_name || '-')) +
      kv('Unpaid instalments', esc(tr.old_unpaid == null ? '-' : tr.old_unpaid) + ' · cancelled on approval') + '</div></div><span>→</span>' +
      '<div class="sf-card sf-new"><h3>New file · made on approval</h3><div class="sf-grid">' +
      kv('Client', esc(f.buyer_name || '-')) + kv('New price', pkr(f.net_price)) + kv('Brought forward', pkr(recv), 'sf-carry') +
      kv('DP still due', pkr(due), due > 0 ? 'sf-due' : '') + '</div></div></div>';

    html += '<div class="sf-card sf-ro"><h3>Money carried to the new file · the old file\'s receipts</h3>' +
      '<table class="sf-t"><thead><tr><th>Date</th><th>Voucher</th><th>Mode</th><th class="r">Amount</th></tr></thead><tbody>' +
      ((f.receipts || []).map(function (x) {
        return '<tr><td>' + d8(x.date) + '</td><td>' + esc(x.voucher_no || '') + '</td><td>' + esc(x.mode) + '</td><td class="r">' + pkr(x.amount) + '</td></tr>'; }).join('') ||
        '<tr><td colspan="4" class="sf-m">Nothing received on the old file.</td></tr>') +
      '</tbody><tfoot><tr><td colspan="3"><b>Carried to the new file</b></td><td class="r"><b class="sf-carry">' + pkr(recv) + '</b></td></tr></tfoot></table>' +
      '<div class="sf-m" style="margin-top:6px">The receipts stay in the old file\'s history. The new file shows one line, "Brought forward on transfer", and its down payment is paid with it.</div></div>';

    html += '<div class="sf-card"><h3>New deal</h3><div class="sf-grid">' +
      inp('rate_per_sqft', 'Rate per sqft', f.rate_per_sqft, 'number', 'min="0"') + inp('sale_date', 'Transfer date', String(f.sale_date || '').slice(0, 10), 'date') +
      inp('discount_amount', 'Discount (PKR)', f.discount_amount, 'number', 'min="0"') + '</div>' +
      '<div class="sf-plans" style="margin-top:12px">' + Object.keys(PLAN).map(function (k) {
        return '<div class="sf-plan' + (f.plan_type === k ? ' on' : '') + '" onclick="_safPlan(\'' + k + '\')"><b>' + PLAN[k][0] + '</b><small>' +
          (k === 'full_100' ? 'Full price now' : k === 'half_50' ? '50% DP, rest monthly' : PLAN[k][1]) + '</small></div>'; }).join('') + '</div>' +
      '<div class="sf-grid" style="margin-top:12px">' +
        (f.plan_type !== 'custom' && f.plan_type !== 'full_100' ? inp('first_due_date', 'First instalment', String(f.first_due_date || '').slice(0, 10), 'date') : '') +
        (f.plan_type === 'half_50' ? inp('installment_count', 'Number of instalments', f.installment_count, 'number', 'min="1" max="120"') : '') +
        (f.plan_type !== 'custom' && f.plan_type !== 'full_100' ? inp('balloon_amount', 'Possession amount (optional)', f.balloon_amount || '', 'number', 'min="0"') : '') + '</div>';
    if (Number(f.discount_amount) > 0) html += '<div class="sf-grid" style="margin-top:10px">' + inp('discount_reason', 'Discount reason', f.discount_reason || '') + '</div>';
    if (f.plan_type === 'custom') html += customEditor(f);
    html += '<div class="sf-grid" style="margin-top:12px">' + kv('New price', pkr(f.net_price)) +
      kv('Less brought forward', '− ' + pkr(recv), 'sf-carry') + kv('DP still to pay', pkr(due), due > 0 ? 'sf-due' : '') + '</div>' +
      '<div style="margin-top:12px">' + scheduleBlock(f) + '</div></div>';

    var nm = f.nominee || {};
    html += '<div class="sf-card"><h3>New buyer</h3><div class="sf-bph">' + photo('buyer_photo_url', 'buyer photo', f.buyer_photo_url) + '<div class="sf-grid" style="flex:1">' + inp('buyer_name', 'Full name', f.buyer_name) +
      sel('buyer_relation', 'S/O, D/O or W/O', f.buyer_relation || 'S/O', rel) + inp('buyer_father', 'Father / husband', f.buyer_father) +
      inp('buyer_cnic', 'CNIC (13 digits)', f.buyer_cnic, 'text', 'inputmode="numeric" placeholder="17301-1234567-1"') +
      inp('buyer_phone', 'Phone', f.buyer_phone, 'tel') + wide(inp('buyer_address', 'Permanent address', f.buyer_address)) +
      wide(inp('buyer_current_address', 'Current address (if different)', f.buyer_current_address)) + '</div></div>' +
      '<div class="sf-m" style="margin-top:8px">A CNIC that is already a client in this project picks that client; a new CNIC makes a new client. It cannot be the owner now.</div></div>';
    html += '<div class="sf-card"><h3>Nominee <span style="text-transform:none;letter-spacing:0;font-weight:400">(optional; with a name, the photo and address are needed)</span></h3>' +
      '<div class="sf-bph">' + photo('nominee_photo_url', 'nominee photo', f.nominee_photo_url) + '<div class="sf-grid" style="flex:1">' +
      inp('nominee.name', 'Nominee name', nm.name) + inp('nominee.relation', 'Relation', nm.relation) + inp('nominee.cnic', 'Nominee CNIC', nm.cnic) +
      inp('nominee.phone', 'Nominee phone', nm.phone) + wide(inp('nominee.address', 'Nominee address', nm.address)) + '</div></div></div>';

    var paid = String(tr.fee_received) === 'true';
    html += '<div class="sf-card"><h3>Transfer charges</h3><div class="sf-grid">' +
      inp('transfer.fee', 'Transfer fee', tr.fee, 'number', 'min="0"') + inp('transfer.doc_charges', 'Documentation', tr.doc_charges, 'number', 'min="0"') +
      sel('transfer.fee_paid_by', 'Paid by', tr.fee_paid_by || 'new', [['new', 'New buyer'], ['old', 'Old owner']]) +
      sel('transfer.fee_received', 'Received?', paid ? 'true' : 'false', [['false', 'Not yet: due on the file'], ['true', 'Yes: received']]) +
      (paid ? inp('transfer.fee_voucher', 'NexuFinance voucher', tr.fee_voucher) : '') + '</div>' +
      '<div class="sf-m" style="margin-top:8px">' + (paid ? 'Recorded as received with its voucher.' : 'On approval it shows as due on the ' + (tr.fee_paid_by === 'old' ? 'old owner\'s' : 'new buyer\'s') + ' file until it is received.') + '</div></div>';

    html += '<div class="sf-card"><h3>Sold by</h3><div class="sf-grid">' +
      sel('agent_id', 'Agent', f.agent_id || '', [['', '— no agent —']].concat(((S2.list && S2.list.agents) || []).map(function (a) { return [a.id, a.name]; }))) +
      inp('commission_pct', 'Commission on this transfer %', f.commission_pct, 'number', 'step="0.01" min="0"') +
      kv('Commission', pct(f.commission_pct) + ' = ' + pkr(f.commission_amount)) + '</div>' +
      (Number(f.commission_pct || 0) > 0 ? '<div class="sf-grid" style="margin-top:10px">' + inp('commission_reason', 'Why a commission on this transfer?', f.commission_reason) + '</div>' : '') +
      '<div class="sf-m" style="margin-top:8px">No commission unless it is written here; a commission shows to the approver as its own line.</div></div>';

    html += '<div class="sf-card"><h3>Note</h3><textarea class="sf-in" data-k="transfer.note" style="height:64px;padding:8px 10px" oninput="_safEdit(this)" ' +
      'placeholder="e.g. how the old owner was paid">' + esc(tr.note || '') + '</textarea></div>';
    html += '<div class="sf-acts">' + NX.button('Save draft', { variant: 'secondary', onclick: '_safSave()' }) +
      NX.button('Submit for approval', { variant: 'primary', icon: 'send', onclick: '_safAct(\'submit\')' }) +
      NX.button('Discard draft', { variant: 'ghost', onclick: '_safAct(\'cancel\')' }) +
      '<span class="sf-m">Goes to Team &amp; Approvals → Approvals. Nothing changes on the unit until it is approved.</span></div>';
    $('sf-body').innerHTML = html;
  }

  // the director's and Filing's view: the document itself
  async function drawDocument(f) {
    var me = S2.me || {};
    var html = '<div class="sf-h">' + NX.button('‹ All forms', { variant: 'ghost', size: 'sm', onclick: 'rSaf()' }) +
      '<h2>' + esc(f.saf_no) + '</h2>' + st(f) + '<span class="sf-m">' + esc(f.unit_code) + ' · ' + esc(f.buyer_name || '') + '</span></div>';
    if (f.status === 'rejected') html += '<div class="sf-flag"><b>Declined</b> by ' + esc(f.rejected_by_name) + ', ' + dt(f.rejected_at) + ': ' + esc(f.reject_reason) + '</div>';
    html += '<div class="sf-doc"><div><iframe class="sf-pdf" id="sf-pdf" title="Sale Approval Form"></iframe></div><div class="sf-side">';

    var a = [];
    var tf = !!f.transfers_sale_id, tr = f.transfer || {};
    if (f.status === 'submitted' || f.status === 'verified')
      a.push('<div class="sf-m">' + (tf ? 'Waiting for approval in Team & Approvals → Approvals. Nothing has changed on ' + esc(f.unit_code) + ' yet.'
        : 'Waiting for a director. They approve or send it back in the Directors\' Room on the reservation link.') + '</div>');
    if (tf && me.prepare && f.status === 'rejected')
      a.push(NX.button('Start a new transfer form', { variant: 'secondary', icon: 'repeat', onclick: '_safTransferStart(\'' + f.transfers_sale_id + '\')' }));
    if (me.filing && f.status === 'approved') {
      a.push(NX.button('Print / download PDF', { variant: f.sale_id ? 'primary' : 'secondary', icon: 'printer', onclick: '_safPrint()' }));
      if (!f.sale_id) a.push(NX.button('Make the sale entry', { variant: 'primary', icon: 'file-text', onclick: '_safAct(\'sale\')' }));
      if (f.sale_id) a.push(NX.button('Open sale ' + (f.sale_number || ''), { variant: 'secondary', onclick: 'openSaleDetail(\'' + f.sale_id + '\')' }));
    }
    if (!tf && me.prepare && (f.status === 'rejected' || (f.status === 'approved' && !f.sale_id)))
      a.push(NX.button(f.status === 'rejected' ? 'Redo this form' : 'Change it (new form)', { variant: 'secondary', onclick: '_safAct(\'supersede\')' }));
    if (me.prepare && f.status === 'approved' && f.sale_id && !f.superseded_by)
      a.push(NX.button('Modify (buyer, nominee, agent)', { variant: 'secondary', icon: 'pencil', onclick: '_safAct(\'modify\')' }));
    if (f.status === 'superseded' && f.superseded_by)
      a.push('<div class="sf-m" style="margin-bottom:8px">Replaced by ' + esc(f.superseded_by_no || 'a newer form') + '.</div>' +
        NX.button('Open ' + (f.superseded_by_no || 'the newer form'), { variant: 'secondary', onclick: '_safOpen(\'' + f.superseded_by + '\')' }));
    if (!me.filing && f.status === 'approved') a.push(NX.button('Download PDF', { variant: 'secondary', icon: 'printer', onclick: '_safPrint()' }));
    if (a.length) html += '<div class="sf-card">' + a.join('') + '</div>';

    var steps = tf ? [
      ['Transfer form prepared', f.prepared_by_name, f.prepared_at],
      ['Submitted for approval', f.submitted_by_name, f.submitted_at],
      f.status === 'rejected' ? ['Sent back: ' + (f.reject_reason || ''), f.rejected_by_name, f.rejected_at]
                              : ['Approved in Team & Approvals', f.approved_by_name, f.approved_at],
      f.sale_id ? ['Transferred: sale ' + (f.sale_number || tr.new_sale_no || '') + (tr.voucher_no ? ', ' + tr.voucher_no : '') +
                    (tr.carried != null ? ', ' + pkr(tr.carried) + ' carried' : ''), (tr.old_sale_no || '') + ' closed', f.filed_at || ' ']
                : ['Transfer made on approval', '', null]
    ] : f.modify_reason ? [
      ['Modification prepared', f.prepared_by_name, f.prepared_at],
      ['Saved to the client and sale ' + (f.sale_number || ''), f.submitted_by_name, f.approved_at]
    ] : [
      ['Prepared', f.prepared_by_name, f.prepared_at],
      ['Submitted · money confirmed', f.accounts_verified_by_name || f.submitted_by_name, f.accounts_verified_at || f.submitted_at],
      f.approval_route === 'plan' ? ['Approved on submit', Number(f.discount_amount) > 0 ? 'Discount ' + pkr(f.discount_amount) : 'At the list price', f.approved_at]
                                  : ['Approved · digitally signed', f.approved_by_name, f.approved_at],
      ['Sale entry, with the money received', f.sale_number, f.sale_id ? (f.filed_at || ' ') : null]
    ];
    html += '<div class="sf-card"><h3>Trail</h3><ul class="sf-steps">' + steps.map(function (s, i) {
      return '<li class="' + (s[2] ? 'done' : '') + '"><i>' + (s[2] ? '✓' : (i + 1)) + '</i><div>' + esc(s[0]) +
        '<small>' + (s[2] ? esc(s[1] || '') + (String(s[2]).trim() ? ' · ' + dt(s[2]) : '') : '—') + '</small></div></li>'; }).join('') + '</ul>' +
      (f.snapshot_hash ? '<div class="sf-m" style="margin-top:8px;word-break:break-all">Fingerprint ' + esc(f.snapshot_hash) + '</div>' : '') + '</div>';
    // what this modification changed, and the way back to the form before it
    if ((f.modify_changes || []).length) html += '<div class="sf-card"><h3>Changed from ' + esc(f.supersedes_no || 'the earlier form') + '</h3>' +
      '<div class="sf-m" style="margin-bottom:8px">' + esc(f.submitted_by_name || '') + ' · ' + dt(f.approved_at) + '</div>' +
      '<div style="font-size:13px;margin-bottom:10px">' + esc(f.modify_reason) + '</div>' +
      changesTable(f.modify_changes.map(function (x) {
        return /photo/i.test(x.label) ? [x.label, x.old ? 'old photo' : '-', x.new ? 'new photo' : '-'] : [x.label, x.old || '-', x.new || '-']; })) +
      (f.supersedes_id ? '<div style="margin-top:10px">' + NX.button('Open ' + (f.supersedes_no || 'the earlier form'), { variant: 'ghost', size: 'sm', onclick: '_safOpen(\'' + f.supersedes_id + '\')' }) + '</div>' : '') + '</div>';
    html += '</div></div>';
    $('sf-body').innerHTML = html;
    await showPdf(f);
  }

  // ── editing a draft: every change is worked out by the server ─────────────
  function setPath(o, k, v) {
    if (k.indexOf('.') < 0) { o[k] = v; return; }
    var p = k.split('.'); o[p[0]] = Object.assign({}, S2.cur[p[0]] || {}, o[p[0]] || {}); o[p[0]][p[1]] = v;
  }
  window._safEdit = function (el) {
    var k = el.getAttribute('data-k'), v = el.value;
    if (el.getAttribute('data-num')) {
      // figures only (and one decimal point); the cursor stays where it was
      var at = el.selectionStart, clean = v.replace(/[^0-9.]/g, '').replace(/(\..*)\./g, '$1');
      if (clean !== v) {
        el.value = clean;
        try { el.setSelectionRange(Math.max(0, at - (v.length - clean.length)), Math.max(0, at - (v.length - clean.length))); } catch (e) {}
      }
      v = clean === '' || clean === '.' ? null : Number(clean);
    } else if (el.type === 'number') v = v === '' ? null : Number(v);
    setPath(S2.draft, k, v); setPath(S2.cur, k, v);
    S2.edits = (S2.edits || 0) + 1;
    clearTimeout(S2.timer);
    S2.timer = setTimeout(preview, /^(plan_type|discount_amount|installment_count|first_due_date|sale_date|balloon_amount|agent_id|commission_pct|discount_approved_by|buyer_name|rate_per_sqft|transfer\.fee_received|transfer\.fee_paid_by)$/.test(k) ? 350 : 900);
  };
  // a photo: shrunk to 512px, into the company's folder (as the client form does), then on the form
  function shrink(file, max) {
    return new Promise(function (res, rej) {
      var u = URL.createObjectURL(file), img = new Image();
      img.onload = function () {
        var w = img.width, h = img.height;
        if (w > max || h > max) { var k = Math.min(max / w, max / h); w = Math.round(w * k); h = Math.round(h * k); }
        var cv = document.createElement('canvas'); cv.width = w; cv.height = h; cv.getContext('2d').drawImage(img, 0, 0, w, h);
        URL.revokeObjectURL(u); cv.toBlob(function (b) { b ? res(b) : rej(new Error('resize failed')); }, 'image/jpeg', 0.85);
      };
      img.onerror = function () { URL.revokeObjectURL(u); rej(new Error('not a picture')); };
      img.src = u;
    });
  }
  window._safPhoto = async function (input, key) {
    var file = input.files && input.files[0]; if (!file) return;
    if (!/^image\/(jpeg|png)$/.test(file.type)) { say('JPG or PNG only', 'warn'); input.value = ''; return; }
    var lb = input.parentNode && input.parentNode.querySelector('span'); if (lb) lb.textContent = 'Uploading…';
    try {
      var blob = await shrink(file, 512);
      var path = S.cid + '/clients/photos/' + Date.now() + '_' + Math.random().toString(36).slice(2, 8) + '.jpg';
      var up = await supabase.storage.from('rms-documents').upload(path, blob, { upsert: true, contentType: 'image/jpeg' });
      if (up.error) throw up.error;
      var url = supabase.storage.from('rms-documents').getPublicUrl(path).data.publicUrl;
      S2.draft[key] = url; S2.cur[key] = url;
      await window._safSave();
    } catch (e) { say('Upload failed: ' + (e.message || e), 'err'); drawEditor(S2.cur); }
  };
  window._safPlan = function (k) { S2.draft.plan_type = k; if (k !== 'custom') delete S2.draft.schedule_json;
    if (k === 'custom' && !S2.draft.schedule_json) S2.draft.schedule_json = (S2.cur.schedule_json || []).slice();
    delete S2.draft.discount_amount; preview(); };
  window._safCustom = function (i, k, v) {
    var s = (S2.draft.schedule_json || S2.cur.schedule_json || []).map(function (x) { return Object.assign({}, x); });
    if (k === '_add') s.push({ installment_number: s.length, installment_type: 'installment', due_date: '', amount_due: 0 });
    else if (k === '_del') s.splice(i, 1);
    else s[i][k] = k === 'amount_due' ? Number(v || 0) : v;
    s.forEach(function (x, n) { x.installment_number = n; });
    S2.draft.schedule_json = s; preview();
  };
  async function preview() {
    if (!S2.cur || S2.cur.status !== 'draft') return;
    var my = ++S2.seq, typed = S2.edits || 0;
    var r = await rpc('saf_save', { p_id: S2.cur.id, p_input: S2.draft, p_commit: false });
    if (my !== S2.seq || !$('sf-body')) return;
    // Typed since this was asked: its answer is about older text. Redrawing
    // with it put that older text back in the box — the letters typed in the
    // meantime vanished and the cursor jumped (Rashid, 11-Nov-2026). The
    // newer preview is already on its way; let it draw.
    if ((S2.edits || 0) !== typed) return;
    if (!r.success) { say(r.message || r.error, 'err'); return; }
    var keep = S2.cur.id;
    S2.cur = Object.assign({}, S2.cur, r.saf, { id: keep, status: 'draft' });
    var y = window.scrollY, foc = document.activeElement, key = foc && foc.getAttribute && foc.getAttribute('data-k');
    // the box being typed in keeps exactly what is in it and where the cursor is;
    // the server's tidied value (a trimmed space, 1000.50 -> 1000.5) arrives on the next draw
    var typed = key && 'value' in foc ? foc.value : null, s0 = null, s1 = null;
    try { s0 = foc.selectionStart; s1 = foc.selectionEnd; } catch (e) {}
    drawEditor(S2.cur); window.scrollTo(0, y);
    if (key) {
      var el = document.querySelector('[data-k="' + key + '"]');
      if (el) {
        if (typed != null && el.tagName !== 'SELECT' && el.value !== typed) el.value = typed;
        el.focus();
        if (s0 != null) { try { el.setSelectionRange(s0, s1 == null ? s0 : s1); } catch (e) {} }
      }
    }
  }
  window._safSave = async function () {
    var r = await rpc('saf_save', { p_id: S2.cur.id, p_input: S2.draft, p_commit: true });
    if (!r.success) { say(r.message || r.error, 'err'); return false; }
    S2.cur = r.saf; S2.draft = {}; draw(); say('Saved'); return true;
  };

  window._safAct = async function (what) {
    var f = S2.cur, r;
    if (what === 'submit') {
      if (Object.keys(S2.draft).length && !(await window._safSave())) return;
      if (f.transfers_sale_id) {
        if (!confirm('Submit transfer form ' + f.saf_no + ' for approval? ' + f.unit_code + ' goes from ' + ((f.transfer || {}).old_client_name || 'the owner') +
          ' to ' + (S2.cur.buyer_name || 'the new buyer') + ' at ' + pkr(S2.cur.net_price) + ' once it is approved in Team & Approvals. Nothing changes on the unit before that.')) return;
      } else
      if (!confirm('Submit ' + f.saf_no + '? The sale for ' + f.unit_code + ' is made now' + (Number(f.discount_amount) > 0 ? ', with the discount of ' + pkr(f.discount_amount) + '.' : ', at the full list price.') + ' You confirm the money on it matches NexuFinance.')) return;
      r = await rpc('saf_submit', { p_id: f.id });
    } else if (what === 'cancel') {
      if (!confirm('Discard draft ' + f.saf_no + '?')) return;
      r = await rpc('saf_cancel', { p_id: f.id }); if (r.success) { say('Draft discarded'); window.rSaf(); return; }
    } else if (what === 'supersede') {
      if (!confirm('Start a new form to replace ' + f.saf_no + '? The old one stays on record and is marked SUPERSEDED once the new one is submitted.')) return;
      r = await rpc('saf_supersede', { p_id: f.id });
    } else if (what === 'modify') {
      r = await rpc('saf_modify_start', { p_id: f.id });
      if (r.success) { S2.mreason = ''; S2.orig = f; if (r.existing) say('A modification of this sale is already open. Opening it.', 'warn'); }
    } else if (what === 'modsubmit') {
      if (Object.keys(S2.draft).length && !(await window._safSave())) return;
      var ch = S2.orig ? modChanges(S2.orig, S2.cur) : [];
      if (!ch.length) { say('Nothing on the form has changed.', 'warn'); return; }
      if (String(S2.mreason || '').trim().length < 10) { say('Write why it is being changed (at least 10 letters).', 'warn'); return; }
      if (!confirm('Save ' + ch.length + ' change(s) to the client and sale ' + (S2.orig.sale_number || '') + '?\n\n' +
        ch.map(function (x) { return x[0] + ': ' + x[1] + ' → ' + x[2]; }).join('\n') + '\n\n' + (f.supersedes_no || 'The old form') + ' stays on record as superseded.')) return;
      r = await rpc('saf_modify_submit', { p_id: f.id, p_reason: S2.mreason });
      if (r.success) { S2.mreason = ''; S2.orig = null; }
    } else if (what === 'filed') {
      if (!confirm('Mark ' + f.saf_no + ' as printed and filed?')) return;
      r = await rpc('saf_mark_filed', { p_id: f.id });
    } else if (what === 'sale') {
      if (!confirm('Make the sale entry for ' + f.unit_code + ' from ' + f.saf_no + '? The buyer, price, plan and agent come from the approved form exactly.')) return;
      r = await rpc('saf_create_sale', { p_id: f.id });
      if (r.success) { say('Sale ' + r.sale_number + ' made from ' + r.saf_no + (r.payments ? ', with ' + r.payments + ' receipt(s) recorded' : '')); window._safOpen(f.id); refreshBadge(); return; }
    }
    if (r && r.saf) { S2.cur = r.saf; S2.draft = {}; draw(); }
    if (!r || !r.success) { say((r && (r.message || r.error)) || 'That did not work.', 'err'); return; }
    say({ submit: r.saf && r.saf.status === 'approved' ? 'Sale ' + (r.saf.sale_number || '') + ' made from ' + r.saf.saf_no + '.'
            : r.saf && r.saf.transfers_sale_id ? 'Sent for approval. It is in Team & Approvals → Approvals.' : 'Submitted. It is waiting for a director.', supersede: 'New draft started', filed: 'Marked as filed',
          modify: r.existing ? 'Modification open' : 'Modification ' + (r.saf && r.saf.saf_no || '') + ' started',
          modsubmit: (r.changes || []).length + ' change(s) saved to sale ' + (r.saf && r.saf.sale_number || '') }[what] || 'Done');
    refreshBadge();
  };

  // ── the PDF: drawn by js/saf-pdf.js, shared with the Reserve Desk ────────
  async function loadShared() {
    if (window.SafPdf) return;
    await new Promise(function (res, rej) {
      var x = document.createElement('script'); x.src = 'js/saf-pdf.js?v=20261217t';
      x.onload = res; x.onerror = function () { rej(new Error('The PDF drawing did not load.')); };
      document.head.appendChild(x);
    });
  }
  async function buildPdf(f) { await loadShared(); return window.SafPdf.build(f); }
  async function sha256(bytes) { await loadShared(); return window.SafPdf.sha256(bytes); }
  // the approved PDF goes into the company's folder the moment it is signed
  async function keepPdf(f) {
    try {
      var bytes = await buildPdf(f), hex = await sha256(bytes);
      var path = S.cid + '/saf/' + f.saf_no + '-' + hex.slice(0, 12) + '.pdf';
      var up = await supabase.storage.from('rms-documents').upload(path, new Blob([bytes], { type: 'application/pdf' }), { upsert: false, contentType: 'application/pdf' });
      if (up.error && !/exists|duplicate/i.test(up.error.message || '')) { say('The PDF could not be stored yet; it will be stored when it is next opened.', 'warn'); path = null; }
      var r = await rpc('saf_record_pdf', { p_id: f.id, p_sha256: hex, p_path: path });
      if (r.success) { S2.cur.pdf_sha256 = S2.cur.pdf_sha256 || hex; S2.cur.pdf_path = S2.cur.pdf_path || path; }
      return { bytes: bytes, hex: hex };
    } catch (e) { say('The PDF will be stored when it is next opened.', 'warn'); return null; }
  }
  // the bytes to show: the stored file for an approved form (checked against
  // its fingerprint), otherwise built from the form as it is now
  async function pdfBytes(f) {
    if (f.status === 'approved' && f.pdf_path) {
      try {
        var dl = await supabase.storage.from('rms-documents').download(f.pdf_path);
        if (!dl.error && dl.data) {
          var b = new Uint8Array(await dl.data.arrayBuffer());
          if (!f.pdf_sha256 || (await sha256(b)) === f.pdf_sha256) return b;
          say('The stored PDF does not match its fingerprint. Showing the form rebuilt from the record.', 'warn');
        }
      } catch (e) {}
    }
    var bytes = await buildPdf(f);
    if (f.status === 'approved') {
      if (!f.pdf_sha256 || !f.pdf_path) { var k = await keepPdf(f); if (k) bytes = k.bytes; }
      else { var h = await sha256(bytes); if (h !== f.pdf_sha256) say('This print differs from the one recorded at approval. Tell the office.', 'warn'); }
    }
    return bytes;
  }
  async function showPdf(f) {
    var frame = $('sf-pdf'); if (!frame) return;
    try {
      var bytes = await pdfBytes(f);
      if (S2.pdfUrl) URL.revokeObjectURL(S2.pdfUrl);
      S2.pdfUrl = URL.createObjectURL(new Blob([bytes], { type: 'application/pdf' }));
      if ($('sf-pdf')) $('sf-pdf').src = S2.pdfUrl + '#toolbar=1&view=FitH';
    } catch (e) { if (frame.parentNode) frame.outerHTML = NX.card(NX.banner('The PDF could not be made: ' + e.message, 'warn')); }
  }
  window._safPrint = async function () {
    var f = S2.cur; if (!f) return;
    if (!S2.pdfUrl) await showPdf(f);
    var a = document.createElement('a'); a.href = S2.pdfUrl; a.download = f.saf_no + '-' + f.unit_code + '.pdf';
    document.body.appendChild(a); a.click(); a.remove();
    try { var w = window.open(S2.pdfUrl, '_blank'); if (w) setTimeout(function () { try { w.print(); } catch (e) {} }, 900); } catch (e) {}
  };
  window._safBuildPdf = buildPdf;   // for the verification script
  window._safCur = function () { return S2.cur; };

  function refreshBadge() { rpc('saf_list', { p_status: '__none__' }).then(function (r) { if (r.success && window._safRefreshBadge) window._safRefreshBadge(r); }); }
})();
