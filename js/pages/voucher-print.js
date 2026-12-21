/* ════════════════════════════════════════════════════════════════════════
   Print Voucher (20261221a) — Rashid, 21-Dec-2026: "Sharose payment voucher
   ka print le sakay". A login ticked voucher_print (or the owner/admin)
   finds a recorded payment and opens its Receipt Voucher to print — the
   same reports/payment-receipt.html every other screen opens. Read only:
   nothing here records, edits or cancels a payment. The search is the
   server's voucher_print_search (assigned projects only).
   ════════════════════════════════════════════════════════════════════════ */
(function () {
  'use strict';

  var VP = { seq: 0, timer: null };
  var METHOD = { cash: 'Cash', cheque: 'Cheque', pdc: 'Pay Order / PDC', bank_transfer: 'Bank Transfer',
                 bank: 'Bank', online: 'Online', adjustment: 'Adjustment', other: 'Other' };

  (function () {
    var st = document.createElement('style');
    st.textContent =
      '.vp{padding:var(--fk-sp-6);max-width:980px}' +
      '.vp-sub{font-size:13px;color:var(--fk-text-muted);margin:0 0 14px;line-height:1.55}' +
      '.vp-q{width:100%;height:42px;padding:0 14px;border:1px solid var(--fk-border);border-radius:10px;' +
        'background:var(--fk-bg-card);color:var(--fk-text);font:inherit;font-size:14px;margin-bottom:12px}' +
      '.vp-q:focus{outline:none;border-color:var(--fk-primary)}' +
      '.vp-row{display:grid;grid-template-columns:150px 1.4fr 90px 110px 130px 90px;gap:12px;align-items:center;' +
        'padding:11px 15px;border:1px solid var(--fk-border);border-radius:12px;background:var(--fk-bg-card);margin-bottom:8px}' +
      '.vp-no{font-weight:600;color:var(--fk-text);font-family:ui-monospace,monospace;font-size:13px}' +
      '.vp-m{font-size:12px;color:var(--fk-text-muted)}' +
      '.vp-num{text-align:right;font-variant-numeric:tabular-nums}' +
      '.vp-x{color:#B91C1C;font-size:11px;font-weight:600;text-transform:uppercase;letter-spacing:.04em}' +
      '@media(max-width:720px){.vp-row{grid-template-columns:1fr 1fr}.vp-row .vp-hide{display:none}}';
    document.head.appendChild(st);
  })();

  function $(id) { return document.getElementById(id); }
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
    return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function day(d) {
    if (!d) return '—';
    var x = new Date(d + 'T12:00:00');
    return isNaN(x) ? esc(d) : x.toLocaleDateString('en-GB', { day: '2-digit', month: 'short', year: 'numeric' });
  }

  window.rVoucherPrint = function () {
    var pg = $('pg-voucherprint'); if (!pg) return;
    pg.innerHTML = '<div class="nx vp">' + NX.pageHeader('Print Voucher', '', { icon: 'printer' }) +
      '<p class="vp-sub">Find a payment by receipt no., client name, unit or booking no., then open its Receipt Voucher and print it.</p>' +
      '<input id="vp-q" class="vp-q" type="search" placeholder="Receipt no., client, unit or booking no." autocomplete="off">' +
      '<div id="vp-list"></div></div>';
    $('vp-q').addEventListener('input', function () {
      clearTimeout(VP.timer); VP.timer = setTimeout(_vpLoad, 300);
    });
    _vpLoad();
  };

  async function _vpLoad() {
    var box = $('vp-list'); if (!box) return;
    var q = ($('vp-q') && $('vp-q').value || '').trim();
    var seq = ++VP.seq;
    box.innerHTML = NX.card(NX.empty({ icon: 'loader', message: 'Loading payments…' }));
    var res;
    try { res = await supabase.rpc('voucher_print_search', { p_company_id: S.cid, p_q: q || null }); }
    catch (e) { res = { error: e }; }
    if (seq !== VP.seq) return;
    if (res.error) {
      var msg = /not_allowed/.test(res.error.message || '') ? 'Print Voucher is not open for this login.' : 'Could not load payments.';
      box.innerHTML = NX.card(NX.banner(msg, 'warn')); return;
    }
    var rows = res.data || [];
    if (!rows.length) { box.innerHTML = NX.card(NX.empty({ icon: 'search', message: q ? 'No payment matches that.' : 'No payments yet.' })); return; }
    box.innerHTML = (q ? '' : '<div class="vp-m" style="margin-bottom:8px">Latest 30 payments</div>') + rows.map(function (p) {
      var no = p.voucher_code || p.payment_code || '—';
      return '<div class="vp-row">' +
        '<div><div class="vp-no">' + esc(no) + '</div>' + (p.status === 'cancelled' ? '<div class="vp-x">Cancelled</div>' : '') + '</div>' +
        '<div><div>' + esc(p.client_name || '—') + '</div><div class="vp-m">' + esc(p.sale_number || '') + '</div></div>' +
        '<div>' + esc(p.unit_no || '—') + '</div>' +
        '<div class="vp-m vp-hide">' + day(p.payment_date) + '<br>' + esc(METHOD[p.payment_method] || p.payment_method || '') + '</div>' +
        '<div class="vp-num">PKR ' + Math.round(Number(p.amount) || 0).toLocaleString('en-US') + '</div>' +
        '<div style="text-align:right"><button class="btn btn-gh btn-xs" onclick="_vpOpen(\'' + esc(p.id) + '\')">Print</button></div>' +
        '</div>';
    }).join('');
  }

  window._vpOpen = function (id) {
    window.open('reports/payment-receipt.html?id=' + encodeURIComponent(id) + '&cid=' + encodeURIComponent(S.cid), '_blank');
  };
})();
