/**
 * NexuFinance v1 — Unit-wise Token Ledger (was the Token Money Register).
 * window.NfTokenRegister.mount(root, ctx)
 *
 * ctx = { api, companyId, role, displayName, companyName, settings, onBack }
 *
 * One row per unit: every POSTED 21100 leg, its units read from the leg
 * memo, a voucher the memo names, the narration, or the placeholder party's
 * name, split across those units (nf_get_token_register, migration
 * 20261007b). Each unit is compared with the received token on its active
 * reservation; a difference is shown in red with its reason. Click a unit
 * to see the vouchers behind it; double-click a voucher to open it.
 * Below: units the books name that are not in the unit list, money that
 * names no unit, and the 21150 Not Allocated money per party. Both totals
 * are checked against the account balances (21100 and 21150).
 *
 * Row markup is CSS Grid divs (.tkl), not a <table> (docs/PLAN.md §16.3).
 *
 * Search (2026-12-03): unit number, buyer / party name, token or voucher
 * number; it hides the rows that do not match, the totals stay for all.
 *
 * ctx.ledgerOnly (a 'ledger' login, 20261203f): no Reports menu and no
 * double-click into the original entry.
 */
(function (global) {
  'use strict';
  var F = global.NfFmt;
  function esc(s) { return F.esc(s); }
  function money(v) { return F.fmtLakh(v); }  // lakh/crore grouping (owner, 2026-10-07)
  // |net − reservation token| up to this many rupees is rounding, not a
  // mismatch: grey note, not a red flag (owner, 2026-10-07)
  var ROUNDING = 10;
  // "GF-112", "gf 112" and "GF112" are the same unit to the search
  function norm(v) { return String(v || '').toLowerCase().replace(/[^a-z0-9]+/g, ''); }
  function qAttr(parts) { return ' data-q="' + esc(norm(parts.join(' '))) + '"'; }

  function mount(root, ctx) {
    var gen = 0;
    var alive = true;
    var trueOnBack = ctx.onBack;
    ctx = Object.assign({}, ctx, { onBack: function () { alive = false; trueOnBack(); } });
    ctx.search = { q: ctx.q || '' };  // kept across a date change

    function load(range) {
      var myGen = ++gen;
      render(root, ctx, null, range, load);
      return ctx.api.getTokenRegister(ctx.companyId, range.from || null, range.to || null).then(function (r) {
        if (!alive || myGen !== gen) return;
        render(root, ctx, r, range, load);
      }).catch(function (e) {
        if (!alive || myGen !== gen) return;
        root.innerHTML = '<div class="nf-gate"><h2>Could not open the token ledger</h2><p>' + esc(e.message || String(e)) + '</p>' +
          '<button class="btn" id="nf-tkr-back" type="button">' + esc(ctx.backLabel || '← Back to closing sheet') + '</button></div>';
        var back = root.querySelector('#nf-tkr-back');
        if (back) back.addEventListener('click', function () { ctx.onBack(); });
      });
    }

    // ctx.from/ctx.to: reopened by Back from a drill (js/nf/nf-drill.js)
    load({ from: ctx.from || '', to: ctx.to || '' });
  }

  function lines(list) {
    return '<div class="tklines" hidden>' + (list || []).map(function (l) {
      return '<div class="tkline" data-vno="' + esc(l.system_no || l.voucher_no) + '" data-date="' + esc(l.date) + '" title="Double-click to open this voucher">' +
        '<span>' + F.ddMonYyyy(l.date) + '</span>' +
        '<span>' + esc(l.voucher_no) + '</span>' +
        '<span class="wrap">' + esc(l.party || '') + '</span>' +
        '<span class="muted wrap">' + esc(l.how || '') + '</span>' +
        '<span class="r' + (F.n(l.amount) < 0 ? ' neg' : '') + '">' + money(l.amount) + '</span>' +
        '</div>';
    }).join('') + '</div>';
  }

  function unitRows(list, compare) {
    return (list || []).map(function (u) {
      var diff = F.n(u.difference);
      var round = compare && diff !== 0 && Math.abs(diff) <= ROUNDING;
      var off = compare && Math.abs(diff) > ROUNDING;
      return '<div class="tkunit' + (off ? ' off' : round ? ' round' : '') + '"' +
        qAttr([u.unit_code, u.buyer, u.tokens].concat((u.lines || []).map(function (l) { return [l.party, l.voucher_no, l.system_no].join(' '); }))) + '>' +
        '<div class="tkl nf-drill" data-toggle title="Show the vouchers behind this unit">' +
        '<span><b>' + esc(u.unit_code) + '</b></span>' +
        '<span>' + esc(u.floor || '') + '</span>' +
        '<span class="wrap">' + esc(u.buyer || '') + '</span>' +
        '<span class="wrap">' + esc(u.tokens || '') + '</span>' +
        '<span>' + F.ddMonYyyy(u.first_date) + '</span>' +
        '<span>' + F.ddMonYyyy(u.last_date) + '</span>' +
        '<span class="r">' + money(u.received) + '</span>' +
        '<span class="r">' + (F.n(u.returned) ? money(u.returned) : '') + '</span>' +
        '<span class="r"><b>' + money(u.net) + '</b></span>' +
        '<span class="r">' + (compare ? money(u.reservation_token) : '') + '</span>' +
        '<span class="r">' + (compare ? (off ? '<b class="tkflag">' + money(diff) + '</b>' : round ? '<span class="tkround">' + money(diff) + '</span>' : '<span class="tkok">0</span>') : '') + '</span>' +
        '</div>' +
        (off && u.note ? '<div class="tknote">' + esc(u.note) + '</div>' : '') +
        (round ? '<div class="tknote grey">Rounding: a receipt shared by several units was split differently here and on the reservations (Rs ' + money(Math.abs(diff)) + ')</div>' : '') +
        lines(u.lines) +
        '</div>';
    }).join('');
  }

  function head(compare) {
    return '<div class="tkl tkhead"><span>Unit</span><span>Floor</span><span>Buyer</span><span>Token / Receipt #</span>' +
      '<span>First</span><span>Last</span><span class="r">Received</span><span class="r">Returned</span><span class="r">Net</span>' +
      '<span class="r">' + (compare ? 'Reservation' : '') + '</span><span class="r">' + (compare ? 'Difference' : '') + '</span></div>';
  }

  function tie(label, figure, book, code) {
    var ok = F.n(figure) === F.n(book);
    return '<div class="rtile' + (ok ? '' : ' tkbad') + '"><small>' + esc(label) + '</small><b>Rs ' + money(figure) + '</b>' +
      '<em class="' + (ok ? 'tkok' : 'tkflag') + '">' + (ok ? '✓ equals ' + code + ' (Balance Sheet)' : '✗ ' + code + ' is Rs ' + money(book)) + '</em></div>';
  }

  function body(r, range) {
    var t = r.totals || {};
    var compare = !!r.compare_reservations;
    var nil = r.not_in_unit_list || [];
    var nu = r.no_unit || { net: 0, lines: [] };
    var na = r.not_allocated || [];
    var diffs = (r.units || []).map(function (u) { return Math.abs(F.n(u.difference)); });
    var nOff = diffs.filter(function (d) { return d > ROUNDING; }).length;
    var nRound = diffs.filter(function (d) { return d > 0 && d <= ROUNDING; }).length;

    var out = '<section class="rsec rtiles-wrap"><div class="rtiles">' +
      '<div class="rtile"><small>Units holding token money</small><b>' + F.n(t.units) + '</b></div>' +
      tie('Unit net total', t.unit_net_total, t.gl_21100, '21100') +
      tie('Not allocated', t.not_allocated_total, t.gl_21150, '21150') +
      (compare
        ? '<div class="rtile' + (nOff ? ' tkbad' : '') + '"><small>Units that differ from the reservation</small><b>' + nOff + '</b>' +
          '<em class="' + (nOff ? 'tkflag' : 'tkok') + '">Reservations total Rs ' + money(t.reservations) + '</em>' +
          (nRound ? '<em class="tkround">' + nRound + (nRound === 1 ? ' unit' : ' units') + ' off by rupee rounding only</em>' : '') + '</div>'
        : '<div class="rtile"><small>Reservation check</small><b>—</b><em class="muted">Only for "All time" or a range that starts at the beginning</em></div>') +
      '</div></section>';

    out += '<section class="rsec"><div class="rsh"><h2>Units</h2><span class="muted">Click a unit for its vouchers</span></div><div class="tktab">' + head(compare) +
      (unitRows(r.units, compare) || '<div class="tkl muted"><span style="grid-column:1/-1;text-align:center;padding:16px">No token money in this range</span></div>') +
      '<div class="tkl tktot"><span>Total</span><span></span><span></span><span></span><span></span><span></span>' +
      '<span class="r">' + money(t.received) + '</span><span class="r">' + money(t.returned) + '</span>' +
      '<span class="r"><b>' + money(t.units_net) + '</b></span><span class="r">' + (compare ? money(t.reservations) : '') + '</span>' +
      '<span class="r">' + (compare ? money(F.n(t.units_net) - F.n(t.reservations)) : '') + '</span></div>' +
      '</div></section>';

    if (nil.length) {
      out += '<section class="rsec"><div class="rsh"><h2>Not in unit list</h2><span class="muted">The books name these units, the RMS unit list does not have them</span></div><div class="tktab">' + head(false) +
        unitRows(nil, false) + '</div></section>';
    }
    if ((nu.lines || []).length) {
      out += '<section class="rsec"><div class="rsh"><h2>Names no unit</h2><span class="muted">Net Rs ' + money(nu.net) + '</span></div><div class="tktab">' +
        (nu.lines || []).map(function (l) {
          return '<div class="tkline" data-vno="' + esc(l.system_no || l.voucher_no) + '" data-date="' + esc(l.date) + '"' + qAttr([l.party, l.voucher_no, l.system_no]) + '><span>' + F.ddMonYyyy(l.date) + '</span><span>' + esc(l.voucher_no) + '</span>' +
            '<span class="wrap">' + esc(l.party || '') + '</span><span></span><span class="r' + (F.n(l.amount) < 0 ? ' neg' : '') + '">' + money(l.amount) + '</span></div>';
        }).join('') + '</div></section>';
    }

    out += '<section class="rsec"><div class="rsh"><h2>Not Allocated (21150)</h2><span class="muted">Token money not yet against a unit or a named buyer</span></div><div class="tktab">' +
      '<div class="tkna tkhead"><span>Party</span><span>Date</span><span>Voucher</span><span>Narration</span><span class="r">Amount</span></div>' +
      (na.map(function (p) {
        return (p.items || []).map(function (it, i) {
          return '<div class="tkna" data-vno="' + esc(it.system_no || it.voucher_no) + '" data-date="' + esc(it.date) + '" title="Double-click to open this voucher"' +
            qAttr([p.party, it.voucher_no, it.system_no, it.memo, it.narration]) + '>' +
            '<span class="wrap">' + (i === 0 ? '<b>' + esc(p.party) + '</b>' : '') + '</span>' +
            '<span>' + F.ddMonYyyy(it.date) + '</span><span>' + esc(it.voucher_no) + '</span>' +
            '<span class="wrap">' + esc(it.memo ? it.memo : it.narration || '') + (it.memo && it.narration ? '<br><small class="muted">' + esc(it.narration) + '</small>' : '') + '</span>' +
            '<span class="r' + (F.n(it.amount) < 0 ? ' neg' : '') + '">' + money(it.amount) + '</span></div>';
        }).join('') + ((p.items || []).length > 1
          ? '<div class="tkna tksub"' + qAttr([p.party]) + '><span></span><span></span><span></span><span>' + esc(p.party) + ' total</span><span class="r"><b>' + money(p.amount) + '</b></span></div>' : '');
      }).join('') || '<div class="tkna muted"><span style="grid-column:1/-1;text-align:center;padding:12px">Nothing waiting to be allocated</span></div>') +
      '<div class="tkna tktot"><span>Total Not Allocated</span><span></span><span></span><span></span><span class="r"><b>' + money(t.not_allocated_total) + '</b></span></div>' +
      '</div></section>';

    out += '<section class="rsec tkgrand"><div><span>Token money held on units (21100)</span><b>Rs ' + money(t.unit_net_total) + '</b></div>' +
      '<div><span>Not allocated (21150)</span><b>Rs ' + money(t.not_allocated_total) + '</b></div>' +
      '<div><span>Total token money held</span><b>Rs ' + money(F.n(t.unit_net_total) + F.n(t.not_allocated_total)) + '</b></div></section>';
    return out;
  }

  function render(root, ctx, r, range, load) {
    var mark = esc(ctx.settings.mark || 'NF');
    var companyLine = esc(ctx.settings.company_line || ctx.companyName || '');

    root.innerHTML = '' +
      '<div class="sheet tkrsheet">' +
      '<header class="hdr">' +
      '  <div class="brand">' + F.brandMark(mark) +
      '    <div><div class="co">' + companyLine + '</div><h1>Unit-wise Token Ledger</h1></div></div>' +
      '  <div class="actions">' +
      '    <button class="btn" id="nf-tkr-back" type="button">' + esc(ctx.backLabel || '← Back to closing sheet') + '</button>' +
      (ctx.ledgerOnly ? '' : global.NfReportsMenu.html('token')) +
      '    <button class="btn primary" id="nf-tkr-print" type="button">Save as PDF</button>' +
      '  </div>' +
      '</header>' +
      '<section class="rsec tkrfilter">' +
      '  <label>Search <input type="search" id="nf-tkr-q" placeholder="Unit, client name or token #" value="' + esc(ctx.search.q) + '"></label>' +
      '  <span class="muted" id="nf-tkr-qn"></span>' +
      '  <label>From <input type="date" id="nf-tkr-from" value="' + esc(range.from) + '"></label>' +
      '  <label>To <input type="date" id="nf-tkr-to" value="' + esc(range.to) + '"></label>' +
      '  <button class="btn" id="nf-tkr-apply" type="button">Apply</button>' +
      '  <button class="btn" id="nf-tkr-clear" type="button">All time</button>' +
      '</section>' +
      '<div id="nf-tkr-body">' + (r ? body(r, range) : '<p class="muted" style="padding:18px 0;text-align:center">Loading…</p>') + '</div>' +
      '<div class="docfoot"><span>' + esc(ctx.companyName || '') + ' · Unit-wise Token Ledger</span>' +
      '<span>' + (range.from || range.to ? (range.from || '…') + ' – ' + (range.to || '…') : 'All time') + '</span></div>' +
      '</div>';

    root.querySelector('#nf-tkr-back').addEventListener('click', function () { ctx.onBack(); });
    root.querySelector('#nf-tkr-print').addEventListener('click', function () {
      // the PDF carries every unit's vouchers, opened
      [].forEach.call(root.querySelectorAll('.tklines'), function (el) { el.setAttribute('data-was', el.hidden ? '1' : ''); el.hidden = false; });
      global.print();
      [].forEach.call(root.querySelectorAll('.tklines'), function (el) { el.hidden = el.getAttribute('data-was') === '1'; });
    });
    if (!ctx.ledgerOnly) global.NfReportsMenu.wire(root, ctx);
    [].forEach.call(root.querySelectorAll('[data-toggle]'), function (row) {
      row.addEventListener('click', function () {
        var box = row.parentNode.querySelector('.tklines');
        if (box) box.hidden = !box.hidden;
      });
    });
    var here = { from: range.from, to: range.to };
    if (!ctx.ledgerOnly) global.NfDrill.on(root, '[data-vno]', 'dblclick', function (el) {
      global.NfDrill.entry(root, ctx, {
        voucherNo: el.getAttribute('data-vno'), date: el.getAttribute('data-date'),
        backLabel: '← Back to Token Ledger',
        onBack: function () { global.NfTokenRegister.mount(root, Object.assign({}, ctx, here, { q: ctx.search.q })); },
      });
    });
    // search: hides what does not match, no redraw, so the box keeps its focus while typing
    function applySearch() {
      var q = norm(ctx.search.q), shown = 0, all = 0;
      [].forEach.call(root.querySelectorAll('[data-q]'), function (el) {
        var hit = !q || el.getAttribute('data-q').indexOf(q) > -1;
        el.hidden = !hit;
        if (el.classList.contains('tkunit')) { all++; if (hit) shown++; }
      });
      var n = root.querySelector('#nf-tkr-qn');
      if (n) n.textContent = q ? shown + ' of ' + all + ' units match · totals are for all' : '';
    }
    var qBox = root.querySelector('#nf-tkr-q');
    qBox.addEventListener('input', function () { ctx.search.q = qBox.value; applySearch(); });
    if (r) applySearch();
    root.querySelector('#nf-tkr-apply').addEventListener('click', function () {
      load({ from: root.querySelector('#nf-tkr-from').value, to: root.querySelector('#nf-tkr-to').value });
    });
    root.querySelector('#nf-tkr-clear').addEventListener('click', function () {
      load({ from: '', to: '' });
    });
  }

  global.NfTokenRegister = { mount: mount };
})(window);
