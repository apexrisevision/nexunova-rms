/**
 * NexuFinance v1 — Party Ledgers: every party with what has been posted
 * against it on any account, and its balance; click a party for its full
 * ledger (the Party Statement). window.NfPartyLedgers.mount(root, ctx)
 *
 * One tab per kind of party — Clients, Suppliers, Staff, Directors, Group
 * companies (and Other, only when there is one) — never mixed (owner,
 * 2026-12-03). The heading names the tab; the search counts in every tab.
 *
 * Built 2026-12-03 for the site accountant (owner's ask): he is at the site
 * and does not know what has been paid to whom or what is still to come in.
 * A 'ledger' login (migration 20261203a) opens straight onto this screen and
 * can reach nothing else: ctx.ledgerOnly hides the Reports menu here and on
 * the statement, and turns off the double-click into the original entry
 * (every screen that would open is refused to that role on the server anyway).
 * Other roles reach it from the Reports menu like any other report.
 *
 * Paid (20261203c): what was paid to the party on cost / expense / fixed-asset
 * heads. Balance: what is still open on advances, deposits, loans, token money
 * and group accounts, debit − credit. > 0 the party owes the company; < 0 the
 * company owes the party, or holds its advance (a client's token money).
 */
(function (global) {
  'use strict';
  var F = global.NfFmt;
  function esc(s) { return F.esc(s); }

  var TABS = [
    { kind: 'customer', label: 'Clients', one: 'Client' }, { kind: 'supplier', label: 'Suppliers', one: 'Supplier' },
    { kind: 'staff', label: 'Staff', one: 'Staff' }, { kind: 'director', label: 'Directors', one: 'Director' },
    { kind: 'sister_company', label: 'Group companies', one: 'Group company' }, { kind: 'other', label: 'Other', one: 'Party' },
  ];
  var TAB_KEY = 'nf-pl-tab';  // the last tab, per viewer
  function tabOf(kind) { return TABS.filter(function (t) { return t.kind === kind; })[0] || TABS[0]; }

  function mount(root, ctx) {
    var gen = 0;
    var alive = true;
    var trueOnBack = ctx.onBack;
    ctx = Object.assign({}, ctx, { onBack: function () { alive = false; if (trueOnBack) trueOnBack(); } });
    // ctx.q/kind/asOf/showNil: reopened by Back from a party's statement, on the same tab and filters
    var kind = ctx.kind;
    if (!kind) { try { kind = localStorage.getItem(TAB_KEY); } catch (e) {} }
    var state = { rows: null, q: ctx.q || '', kind: tabOf(kind).kind, asOf: ctx.asOf || '', showNil: !!ctx.showNil };

    function load() {
      var myGen = ++gen;
      state.rows = null;
      render(root, ctx, state, load);
      ctx.api.getPartyBalances(ctx.companyId, state.asOf || null).then(function (rows) {
        if (!alive || myGen !== gen) return;
        state.rows = rows || [];
        render(root, ctx, state, load);
      }).catch(function (e) {
        if (!alive || myGen !== gen) return;
        root.innerHTML = '<div class="nf-gate"><h2>Could not open the party ledgers</h2><p>' + esc(e.message || String(e)) + '</p>' +
          (ctx.ledgerOnly ? '' : '<button class="btn" id="nf-pl-back" type="button">' + esc(ctx.backLabel || '← Back to closing sheet') + '</button>') + '</div>';
        var back = root.querySelector('#nf-pl-back');
        if (back) back.addEventListener('click', function () { ctx.onBack(); });
      });
    }
    load();
  }

  function position(r) {
    var b = F.n(r.balance);
    if (b > 0) return '<span class="plthey">They owe us</span>';
    if (b < 0) return '<span class="plwe">' + (r.kind === 'customer' ? 'Advance received' : 'We owe them') + '</span>';
    return '<span class="muted">' + (F.n(r.paid) ? 'Nothing open' : 'Settled') + '</span>';
  }

  function side(v) {
    var x = F.n(v);
    if (!x) return '0';
    return F.fmt(Math.abs(x)) + ' <small class="muted">' + (x > 0 ? 'Dr' : 'Cr') + '</small>';
  }

  // the search and the "no entries" switch, before the tab
  function matching(state) {
    var q = state.q.trim().toLowerCase();
    return (state.rows || []).filter(function (r) {
      if (!state.showNil && !F.n(r.entries)) return false;
      return !q || String(r.name || '').toLowerCase().indexOf(q) > -1;
    });
  }
  function visible(state) { return matching(state).filter(function (r) { return r.kind === state.kind; }); }

  function tabsHtml(state) {
    var all = matching(state);
    return TABS.map(function (t) {
      var n = all.filter(function (r) { return r.kind === t.kind; }).length;
      var any = (state.rows || []).some(function (r) { return r.kind === t.kind; });
      if (!any && t.kind !== state.kind) return '';  // no such party at all: no tab
      return '<button class="pltab' + (t.kind === state.kind ? ' on' : '') + '" type="button" data-tab="' + t.kind + '">' +
        esc(t.label) + ' <small>' + n + '</small></button>';
    }).join('');
  }

  function listHtml(state) {
    if (!state.rows) return '<p class="muted" style="padding:18px 0;text-align:center">Loading…</p>';
    var list = visible(state);
    var owed = list.reduce(function (s, r) { return s + Math.max(0, F.n(r.balance)); }, 0);
    var owe = list.reduce(function (s, r) { return s + Math.max(0, -F.n(r.balance)); }, 0);
    var paid = list.reduce(function (s, r) { return s + F.n(r.paid); }, 0);
    // a Paid column only on a tab where something was paid (suppliers, staff, directors), not on Clients
    var showPaid = (state.rows || []).some(function (r) { return r.kind === state.kind && F.n(r.paid); });
    var cls = 'pgrow plrow' + (showPaid ? '' : ' nopaid');
    var tab = tabOf(state.kind);
    var rows = list.map(function (r) {
      return '<div class="' + cls + ' nf-drill" data-party="' + esc(r.id) + '" title="Open this ledger">' +
        '<span class="wrap"><b>' + esc(r.name) + '</b></span>' +
        (showPaid ? '<span class="r plpaid">' + (F.n(r.paid) ? F.fmt(r.paid) : '') + '</span>' : '') +
        '<span class="r"><b>' + side(r.balance) + '</b></span>' +
        '<span>' + position(r) + '</span>' +
        '<span class="pllast">' + (r.last_date ? F.ddMonYyyy(r.last_date) : '') + '</span>' +
        '</div>';
    }).join('');
    return '' +
      '<section class="rsec rtiles-wrap"><div class="rtiles">' +
      '  <div class="rtile"><small>' + esc(tab.label) + ' shown</small><b>' + list.length + '</b></div>' +
      '  <div class="rtile"><small>They owe us (Dr)</small><b>Rs ' + F.fmt(owed) + '</b></div>' +
      '  <div class="rtile"><small>' + (state.kind === 'customer' ? 'Advances held (Cr)' : 'We owe them (Cr)') + '</small><b>Rs ' + F.fmt(owe) + '</b></div>' +
      (showPaid ? '  <div class="rtile"><small>Paid to them</small><b>Rs ' + F.fmt(paid) + '</b></div>' : '') +
      '</div></section>' +
      '<section class="rsec"><div class="pgtab">' +
      '<div class="' + cls + ' pghead"><span>' + esc(tab.one) + '</span>' +
      (showPaid ? '<span class="r plpaid">Paid</span>' : '') +
      '<span class="r">Balance (open)</span><span>Position</span><span class="pllast">Last entry</span></div>' +
      (rows || '<div class="' + cls + ' muted"><span style="grid-column:1/-1;text-align:center;padding:16px">No ' + esc(tab.label.toLowerCase()) + ' match</span></div>') +
      '</div></section>';
  }

  function render(root, ctx, state, load) {
    var mark = esc(ctx.settings.mark || 'NF');
    var companyLine = esc(ctx.settings.company_line || ctx.companyName || '');

    root.innerHTML = '' +
      '<div class="sheet pgsheet">' +
      '<header class="hdr">' +
      '  <div class="brand">' + F.brandMark(mark) +
      '    <div><div class="co">' + companyLine + '</div><h1>Party Ledgers — <span id="nf-pl-title">' + esc(tabOf(state.kind).label) + '</span></h1></div></div>' +
      '  <div class="actions">' +
      (ctx.ledgerOnly ? '' : '    <button class="btn" id="nf-pl-back" type="button">' + esc(ctx.backLabel || '← Back to closing sheet') + '</button>' + global.NfReportsMenu.html('parties')) +
      '    <button class="btn primary" id="nf-pl-print" type="button">Save as PDF</button>' +
      '  </div>' +
      '</header>' +
      '<nav class="rsec pltabs" id="nf-pl-tabs" aria-label="Kind of party">' + tabsHtml(state) + '</nav>' +
      '<section class="rsec pgfilter">' +
      '  <label>Search <input type="text" id="nf-pl-q" placeholder="Name" value="' + esc(state.q) + '"></label>' +
      '  <label>As of <input type="date" id="nf-pl-asof" value="' + esc(state.asOf) + '"></label>' +
      '  <label><input type="checkbox" id="nf-pl-nil"' + (state.showNil ? ' checked' : '') + '> Show parties with no entries</label>' +
      '</section>' +
      '<div id="nf-pl-body">' + listHtml(state) + '</div>' +
      '<div class="docfoot"><span>' + esc(ctx.companyName || '') + ' · Party Ledgers — <span id="nf-pl-foot">' + esc(tabOf(state.kind).label) + '</span></span>' +
      '<span>' + (state.asOf ? 'As of ' + F.ddMonYyyy(state.asOf) : 'All time') + '</span></div>' +
      '</div>';

    var back = root.querySelector('#nf-pl-back');
    if (back) back.addEventListener('click', function () { ctx.onBack(); });
    if (!ctx.ledgerOnly) global.NfReportsMenu.wire(root, ctx);
    root.querySelector('#nf-pl-print').addEventListener('click', function () { global.print(); });

    // filters redraw only the list, so the search box keeps its focus while typing
    var bodyEl = root.querySelector('#nf-pl-body');
    var tabsEl = root.querySelector('#nf-pl-tabs');
    function redrawList() {
      bodyEl.innerHTML = listHtml(state);
      tabsEl.innerHTML = tabsHtml(state);
      root.querySelector('#nf-pl-title').textContent = tabOf(state.kind).label;
      root.querySelector('#nf-pl-foot').textContent = tabOf(state.kind).label;
    }
    root.querySelector('#nf-pl-q').addEventListener('input', function (e) { state.q = e.target.value; redrawList(); });
    tabsEl.addEventListener('click', function (e) {
      var b = e.target.closest('[data-tab]');
      if (!b) return;
      state.kind = b.getAttribute('data-tab');
      try { localStorage.setItem(TAB_KEY, state.kind); } catch (err) {}
      redrawList();
    });
    root.querySelector('#nf-pl-nil').addEventListener('change', function (e) { state.showNil = e.target.checked; redrawList(); });
    root.querySelector('#nf-pl-asof').addEventListener('change', function (e) { state.asOf = e.target.value; load(); });

    bodyEl.addEventListener('click', function (e) {
      var row = e.target.closest('[data-party]');
      if (!row) return;
      var here = { q: state.q, kind: state.kind, asOf: state.asOf, showNil: state.showNil };
      var listCtx = Object.assign({}, ctx, here);
      global.NfPartyStatement.mount(root, Object.assign({}, ctx, {
        partyId: row.getAttribute('data-party'), from: '', to: state.asOf,
        backLabel: '← All ' + tabOf(state.kind).label.toLowerCase(),
        onBack: function () { global.NfPartyLedgers.mount(root, listCtx); },
      }));
    });
  }

  global.NfPartyLedgers = { mount: mount };
})(window);
