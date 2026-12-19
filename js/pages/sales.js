// ══ SALES MODULE ══════════════════════════════════════════════════════
// DB: sales, installments, sale_sequences (Supabase)
// RPCs: create_sale_with_schedule, list_sales, get_sale_detail

// ── State ──────────────────────────────────────────────────────────────
let _salesCache  = [];
let _salSearch   = '';
let _salStatus   = '';
let _salPage     = 1;
const _SAL_PER_PAGE = 20;
let _salId            = null;
let _salEditId        = null;
let _salSchedule      = [];   // [{installment_number,installment_type,due_date,amount_due,notes}]
let _salAgents        = [];
let _salCurrentDetail = null; // holds last loaded sale detail for print

// Sale-type dropdown options (user-defined master). Filtered to a project when known.
function _salSaleTypeOptions(projectId, selectedId) {
  const types = (window._saleTypesCache || [])
    .filter(s => s.isActive !== false && (!projectId || s.projectId === projectId))
    .sort((a, b) => (a.sortOrder || 0) - (b.sortOrder || 0));
  let o = '<option value="">— Select —</option>';
  o += types.map(s => `<option value="${s.id}"${selectedId === s.id ? ' selected' : ''}>${esc(s.name)}</option>`).join('');
  return o;
}
let _salBreachData     = null; // {lastDueDate, deliveryDate, breachMonths} when breach detected
let _salBreachApproval = null; // {approvedBy, approvalRef, approvedAt, reasonType, reasonDetail}

// ── Helpers ────────────────────────────────────────────────────────────
function _ordinal(n) {
  if (n === 1) return '1st';
  if (n === 2) return '2nd';
  if (n === 3) return '3rd';
  return n + 'th';
}

function _salClearErr(id) {
  const el  = document.getElementById(id);
  if (el)  el.classList.remove('inp-err');
  const err = document.getElementById('e-' + id);
  if (err) err.textContent = '';
}

// Auto-flag: warn if the selected client is actively blacklisted (Module 2.2).
async function _salCheckBlacklist(clientId) {
  const warn = document.getElementById('sf-bl-warn');
  if (!warn) return;
  warn.style.display = 'none';
  warn.textContent = '';
  if (!clientId) return;
  try {
    const { data } = await supabase.rpc('check_client_blacklisted', { p_client_id: clientId, p_company_id: S.cid });
    if (data && data.blacklisted) {
      const t = data.reason_type ? data.reason_type.toUpperCase() : 'BLACKLISTED';
      warn.innerHTML = '⛔ This client is BLACKLISTED (' + esc(t) + ')'
        + (data.reason ? ' — ' + esc(data.reason) : '')
        + '. Proceed with caution; obtain approval before booking a new sale.';
      warn.style.display = '';
    }
  } catch(e) { /* non-blocking */ }
}

// ── Badges ─────────────────────────────────────────────────────────────
function _salStatusBadge(s) {
  const map = {
    active:    ['var(--ok)',   'Active'],
    completed: ['var(--info)', 'Completed'],
    cancelled: ['var(--err)',  'Cancelled'],
  };
  const [color, label] = map[s] || ['var(--t3)', s || '?'];
  return `<span style="font-size:10px;font-weight:700;padding:2px 8px;border-radius:20px;background:${color}22;color:${color};border:1px solid ${color}44">${label}</span>`;
}

function _instStatusBadge(s) {
  const map = {
    pending:  ['var(--warn)',  'Pending'],
    paid:     ['var(--ok)',    'Paid'],
    partial:  ['var(--info)',  'Partial'],
    overdue:  ['var(--err)',   'Overdue'],
  };
  const [color, label] = map[s] || ['var(--t3)', s || '?'];
  return `<span style="font-size:10px;font-weight:700;padding:2px 8px;border-radius:20px;background:${color}22;color:${color};border:1px solid ${color}44">${label}</span>`;
}

function _instTypeBadge(t) {
  const map = {
    down_payment: ['var(--brand)', 'Down Pmt'],
    installment:  ['var(--t3)',    'Installment'],
    possession:   ['var(--ok)',    'Possession'],
    custom:       ['var(--info)',  'Custom'],
  };
  const [color, label] = map[t] || ['var(--t3)', t || '?'];
  return `<span style="font-size:10px;font-weight:600;padding:1px 7px;border-radius:12px;background:${color}18;color:${color}">${label}</span>`;
}

// ══ SALES LIST PAGE (nx kit) ═══════════════════════════════════════════
// Single 500-row pull → all filtering (search / status / project / period)
// is CLIENT-SIDE. We deliberately avoid list_sales_filtered's project/date
// keys (silently dropped — register #15) by never sending them to an RPC.

var _salAllSales = [];      // unfiltered cache for this company
var _salProject  = '';      // client-side project filter (by project_name)
var _salPeriod   = '';      // '', 'month', 'quarter', 'year', '12m'
var _salSearchTimer = null;

async function rSales() {
  const cid = S?.cid;
  const pg  = document.getElementById('pg-sales');
  if (!pg) return;
  if (!cid) { pg.innerHTML = `<div class="nx-card">${NX.empty({ icon:'inbox', message:'No company selected' })}</div>`; return; }

  const isA = S.role === 'admin' || S.role === 'owner';
  const actions =
    NX.button('Print', { variant:'ghost', size:'sm', onclick:'printSalesList()' }) +
    NX.button('Export', { variant:'ghost', size:'sm', onclick:'exportSalesExcel()' }) +
    (isA ? NX.button('New sale', { variant:'primary', size:'sm', icon:'plus', onclick:"nav('newsale')" }) : '');

  pg.innerHTML = `<div class="nx-page">
    <div class="nx-page-header">
      <div class="nx-page-head-l">${NX.ichip('file-text', '', { size:'lg' })}
        <div><h1 class="nx-page-title">Sales</h1><div class="nx-kpi-label" id="sal-count" style="margin-top:4px"></div></div></div>
      <div class="nx-page-actions">${actions}</div>
    </div>
    <div id="sal-kpis" class="nx-kpi-row" style="margin-bottom:var(--fk-sp-4)"></div>
    <div class="nx-card nx-card--compact" style="display:flex;flex-wrap:wrap;gap:var(--fk-sp-3);align-items:center;margin-bottom:var(--fk-sp-4)">
      <div style="position:relative;flex:1;min-width:220px;max-width:320px">
        <input class="nx-input" id="sal-s" placeholder="Sale #, client, unit, agent…" value="${esc(_salSearch)}" oninput="_salDoSearch(this.value)" autocomplete="off" style="padding-left:32px">
        <span style="position:absolute;left:10px;top:50%;transform:translateY(-50%);color:var(--fk-text-muted);pointer-events:none">${NX.icon('search',14)}</span>
      </div>
      <div class="nx-segment" id="sal-status-seg">
        ${['','active','completed','cancelled'].map(s =>
          `<button class="nx-btn nx-btn--sm ${(_salStatus||'')===s?'nx-btn--primary':'nx-btn--ghost'}" onclick="_salSetStatus('${s}')">${s?s[0].toUpperCase()+s.slice(1):'All'}</button>`).join('')}
      </div>
      <div id="sal-project-wrap"></div>
      <select class="nx-select" style="width:auto" onchange="_salSetPeriod(this.value)">
        ${[['','All time'],['month','This month'],['quarter','This quarter'],['year','This year'],['12m','Last 12 months']]
          .map(([v,l]) => `<option value="${v}"${_salPeriod===v?' selected':''}>${l}</option>`).join('')}
      </select>
    </div>
    <div id="sal-ct"></div>
  </div>`;

  await _salLoadAll();
}

async function _salLoadAll() {
  const cid = S?.cid;
  const ct = document.getElementById('sal-ct');
  if (!ct || !cid) return;
  ct.innerHTML = `<div class="nx-card">${[0,1,2,3,4].map(()=>`<div class="nx-skel" style="height:40px;margin:6px 0;border-radius:8px"></div>`).join('')}</div>`;
  try {
    const { data, error } = await supabase.rpc('list_sales', {
      p_company_id: cid, p_search: null, p_status: null, p_limit: 2000, p_offset: 0
    });
    if (error) throw error;
    _salAllSales = Array.isArray(data) ? data : [];
    // build project filter from the project_names actually present
    const projs = [...new Set(_salAllSales.map(s => s.project_name).filter(Boolean))].sort();
    const pw = document.getElementById('sal-project-wrap');
    if (pw) pw.innerHTML = projs.length > 1
      ? `<select class="nx-select" style="width:auto" onchange="_salSetProject(this.value)">
           <option value="">All projects</option>
           ${projs.map(p => `<option value="${esc(p)}"${_salProject===p?' selected':''}>${esc(p)}</option>`).join('')}
         </select>` : '';
    _salApplyFilters();
  } catch(e) {
    ct.innerHTML = `<div class="nx-card">${NX.empty({ icon:'alert-triangle', message:'Failed to load sales — ' + (e.message||'') })}</div>`;
  }
}

function _salFiltered() {
  const q = (_salSearch || '').trim().toLowerCase();
  const now = new Date();
  let from = null;
  if (_salPeriod === 'month')   from = new Date(now.getFullYear(), now.getMonth(), 1);
  if (_salPeriod === 'quarter') from = new Date(now.getFullYear(), Math.floor(now.getMonth()/3)*3, 1);
  if (_salPeriod === 'year')    from = new Date(now.getFullYear(), 0, 1);
  if (_salPeriod === '12m')     from = new Date(now.getFullYear()-1, now.getMonth(), now.getDate());
  return _salAllSales.filter(s => {
    if (typeof inProj === 'function' && !inProj(s)) return false;   // global project lens
    if (_salStatus && s.status !== _salStatus) return false;
    if (_salProject && s.project_name !== _salProject) return false;
    if (from && s.sale_date && new Date(s.sale_date) < from) return false;
    if (q) {
      const hay = `${s.sale_number||''} ${s.client_name||''} ${s.unit_no||''} ${s.agent_name||''}`.toLowerCase();
      if (!hay.includes(q)) return false;
    }
    return true;
  })
  // newest sale on top → date desc, then most-recently-created on top
  .sort((a, b) => {
    const da = String(a.sale_date || ''), db = String(b.sale_date || '');
    if (da !== db) return db.localeCompare(da);
    return String(b.created_at || b.sale_number || '').localeCompare(String(a.created_at || a.sale_number || ''));
  });
}

function _salApplyFilters() {
  const rows = _salFiltered();
  _salesCache = rows;  // keep Print/Export in sync with the filtered view
  const cEl = document.getElementById('sal-count');
  if (cEl) cEl.textContent = rows.length + (rows.length === 1 ? ' sale' : ' sales');
  _salRenderKpis(rows);
  _salRenderTable(rows);
}

function _salRenderKpis(rows) {
  const el = document.getElementById('sal-kpis');
  if (!el) return;
  const active = rows.filter(s => s.status === 'active').length;
  const net    = rows.reduce((a,s) => a + Number(s.net_amount||0), 0);
  const bal    = rows.reduce((a,s) => a + Math.max(0, Number(s.net_amount||0) - Number(s.total_collected||0)), 0);
  el.innerHTML =
    NX.kpi({ label:'Total sales',    value: rows.length }) +
    NX.kpi({ label:'Active',         value: active }) +
    NX.kpi({ label:'Net portfolio',  value: fMF(net) }) +
    NX.kpi({ label:'Outstanding',    value: fMF(bal) });
}

function _salRenderTable(rows) {
  const ct = document.getElementById('sal-ct');
  if (!ct) return;
  if (!rows.length) {
    ct.innerHTML = `<div class="nx-card">${NX.empty({ icon:'search', message:(_salSearch||_salStatus||_salProject||_salPeriod)?'No sales match these filters.':'No sales yet — record your first sale.' })}</div>`;
    return;
  }
  const cols = [
    { label:'Sale #' }, { label:'Client' }, { label:'Unit' },
    { label:'Date' }, { label:'Net', num:true }, { label:'Received', num:true },
    { label:'Balance', num:true }, { label:'Status' }
  ];
  const trows = rows.map(s => {
    const bal = Math.max(0, Number(s.net_amount||0) - Number(s.total_collected||0));
    const tone = s.status === 'cancelled' ? 'danger' : s.status === 'completed' ? 'info' : 'success';
    const lbl  = s.status ? s.status[0].toUpperCase()+s.status.slice(1) : '—';
    return [
      `<span class="nx-mono" style="color:var(--fk-primary);font-weight:var(--fk-fw-semibold)">${esc(s.sale_number||'—')}</span>`,
      esc(s.client_name||'—'),
      `${esc(s.unit_no||'—')}${s.project_name?`<div class="nx-kpi-label" style="text-transform:none">${esc(s.project_name)}</div>`:''}`,
      fD(s.sale_date),
      fMF(s.net_amount),
      `<span style="color:var(--fk-success)">${Number(s.total_collected||0)>0?fMF(s.total_collected):'—'}</span>`,
      `<span style="color:${bal>0?'var(--fk-warning)':'var(--fk-success)'}">${fMF(bal)}</span>`,
      NX.badge(lbl, tone, { dot:true })
    ];
  });
  ct.innerHTML = `<div class="nx-card nx-card--flush"><div class="nx-table-wrap">${
    NX.table({ cols, rows: trows, flush:true })
  }</div></div>`;
  // make rows clickable → sale detail
  const body = ct.querySelectorAll('tbody tr');
  body.forEach((tr, i) => { tr.style.cursor = 'pointer'; tr.onclick = () => openSaleDetail(rows[i].id); });
}

function _salDoSearch(v) { _salSearch = v; clearTimeout(_salSearchTimer); _salSearchTimer = setTimeout(_salApplyFilters, 200); }
function _salSetStatus(v) {
  _salStatus = v;
  document.querySelectorAll('#sal-status-seg .nx-btn').forEach(b => b.classList.remove('nx-btn--primary'));
  _salApplyFilters();
  // re-render segment active state
  const seg = document.getElementById('sal-status-seg');
  if (seg) seg.querySelectorAll('.nx-btn').forEach(b => {
    const on = (b.textContent.trim().toLowerCase() === (v||'all'));
    b.classList.toggle('nx-btn--primary', on); b.classList.toggle('nx-btn--ghost', !on);
  });
}
function _salSetProject(v) { _salProject = v; _salApplyFilters(); }
function _salSetPeriod(v)  { _salPeriod = v;  _salApplyFilters(); }


// ══ INSTALLMENT-PLAN GENERATOR ═════════════════════════════════════════
// THE single source of every downstream schedule. Builds lines so that
// Σ amount_due == net EXACTLY (rounding remainder absorbed into the LAST
// monthly line; booking & possession stay at their exact % values).
// Torture-tested in migration_work/test_plan.js (6 awkward nets incl. the
// 6,678,423 @30%+36mo and 5,391,200 @25%+30+10% ground-truth cases).

function _spRound(v) { return Math.round((Number(v) || 0) * 100) / 100; }
function _spYmd(d) { return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0'); }
function _spAddMonths(d, n) { var x = new Date(d.getTime()); var day = x.getDate(); x.setDate(1); x.setMonth(x.getMonth() + n); var last = new Date(x.getFullYear(), x.getMonth() + 1, 0).getDate(); x.setDate(Math.min(day, last)); return x; }

function _spGenerate(net, tpl, p) {
  net = _spRound(net);
  var lines = [];
  var bookingDate = p.bookingDate || _spYmd(new Date());
  var i, d;
  if (tpl === 'custom') {
    var bookingAmt = _spRound(p.bookingAmt || 0);
    if (bookingAmt > 0) lines.push({ type: 'down_payment', label: 'Booking / Down Payment', due: bookingDate, amount: bookingAmt });
    var monthlyAmt = _spRound(p.monthlyAmt || 0);
    var cmonths = parseInt(p.months) || 0;
    var startD = new Date(p.startDate);
    var lastMonthly = cmonths > 0 ? _spAddMonths(startD, cmonths - 1) : startD;
    d = new Date(startD.getTime());
    for (i = 1; i <= cmonths; i++) { lines.push({ type: 'installment', label: 'Installment ' + i, due: _spYmd(d), amount: monthlyAmt }); d = _spAddMonths(d, 1); }
    // Additional payments that run ALONGSIDE the monthlies — annual / half-yearly /
    // quarterly (recurring across the plan window) or a single one-time payment.
    (p.extras || []).forEach(function (ex) {
      var amt = _spRound(ex.amount || 0); if (amt <= 0) return;
      var iv  = ex.freq === 'quarterly' ? 3 : ex.freq === 'halfyearly' ? 6 : ex.freq === 'yearly' ? 12 : 0;
      var lab = ex.freq === 'quarterly' ? 'Quarterly payment' : ex.freq === 'halfyearly' ? 'Half-yearly payment' : ex.freq === 'yearly' ? 'Yearly payment' : 'Extra payment';
      var ed  = ex.start ? new Date(ex.start) : new Date(startD.getTime());
      if (iv === 0) { lines.push({ type: 'custom', label: lab, due: _spYmd(ed), amount: amt }); return; }
      var guard = 0;
      while (_spYmd(ed) <= _spYmd(lastMonthly) && guard < 600) {
        lines.push({ type: 'custom', label: lab, due: _spYmd(ed), amount: amt });
        ed = _spAddMonths(ed, iv); guard++;
      }
    });
    // chronological order so the schedule reads top-to-bottom by date
    lines.sort(function (a, b) { return a.due < b.due ? -1 : a.due > b.due ? 1 : 0; });
  } else { // 'equal' or 'possession'
    var bookingPct = Number(p.bookingPct) || 0;
    var possessionPct = tpl === 'possession' ? (Number(p.possessionPct) || 0) : 0;
    var months = parseInt(p.months) || 0;
    var booking = _spRound(net * bookingPct / 100);
    var possession = _spRound(net * possessionPct / 100);
    var remaining = _spRound(net - booking - possession);
    var monthly = months > 0 ? _spRound(remaining / months) : 0;
    lines.push({ type: 'down_payment', label: 'Booking / Down Payment', due: bookingDate, amount: booking });
    d = new Date(p.startDate);
    for (i = 1; i <= months; i++) { lines.push({ type: 'installment', label: 'Installment ' + i, due: _spYmd(d), amount: monthly }); d = _spAddMonths(d, 1); }
    if (possession > 0) lines.push({ type: 'possession', label: 'On Possession', due: _spYmd(d), amount: possession });
  }
  // ── LAST-INSTALLMENT ABSORPTION: Σ amount_due MUST == net exactly ──
  if (lines.length) {
    var sumAll = lines.reduce(function (s, l) { return s + l.amount; }, 0);
    var diff = _spRound(net - sumAll);
    if (diff !== 0) {
      var idx = -1; for (var k = lines.length - 1; k >= 0; k--) { if (lines[k].type === 'installment') { idx = k; break; } }
      if (idx < 0) idx = lines.length - 1;
      lines[idx].amount = _spRound(lines[idx].amount + diff);
    }
  }
  return lines;
}
function _spSum(lines) { return _spRound((lines||[]).reduce(function (s, l) { return s + l.amount; }, 0)); }
function _spBooking(lines) { var b = (lines||[]).find(function (l) { return l.type === 'down_payment'; }); return b ? b.amount : 0; }
function _spMonthlyCount(lines) { return (lines||[]).filter(function (l) { return l.type !== 'down_payment'; }).length; }

// Force a schedule's active rows to sum EXACTLY to `net` by absorbing any
// shortfall/excess into the LAST installment (prefers an 'installment'-type
// row; else the last active row). Rows use `.amount_due`; soft-deleted rows
// (`._deleted`) are skipped. Mutates in place. Returns the signed amount
// absorbed (0 if already balanced), or null if it can't (no rows, or the
// adjustment would drive the target row negative).
function _absorbIntoLastInstallment(rows, net) {
  var active = (rows || []).filter(function (r) { return !r._deleted; });
  if (!active.length) return null;
  var sum  = active.reduce(function (s, r) { return s + (parseFloat(r.amount_due) || 0); }, 0);
  var diff = _spRound(_spRound(net) - sum);
  if (diff === 0) return 0;
  var target = null;
  for (var k = active.length - 1; k >= 0; k--) {
    if ((active[k].installment_type || active[k].type) === 'installment') { target = active[k]; break; }
  }
  if (!target) target = active[active.length - 1];
  var newAmt = _spRound((parseFloat(target.amount_due) || 0) + diff);
  if (newAmt < 0) return null;
  target.amount_due = newAmt;
  return diff;
}


// ══ NEW SALE — 5-STEP GUIDED FLOW ══════════════════════════════════════
// Step order is load-bearing: UNIT first fixes the project, so the CLIENT
// step (and inline create) can guarantee the server-side cross_project_client
// guard in create_sale_with_schedule is satisfied.

var _ns = null;
const _NS_STEPS = ['Unit', 'Client', 'Deal', 'Plan', 'Review'];

async function rNewSale() {
  const cid = S?.cid;
  const pg  = document.getElementById('pg-newsale');
  if (!pg) return;
  if (!cid) { nav('sales'); return; }

  // Load agents (project-filtered later)
  let agents = [];
  try {
    const { data } = await supabase.rpc('list_agents', { p_company_id: cid, p_search: null, p_status: 'active', p_sort: 'name' });
    agents = Array.isArray(data) ? data : [];
  } catch (e) { agents = []; }
  _salAgents = agents;

  const today = td();
  _ns = {
    step: 1,
    unit: null, client: null, clientNew: null,
    agentId: null, commPct: null,
    saleDate: today, bookingDate: today, startDate: _spYmd(_spAddMonths(new Date(), 1)),
    rate: 0, area: 0, list: 0, deal: 0, discount: 0, pricePerSqft: 0, net: 0,
    tpl: 'equal', bookingPct: 30, months: 12, possessionPct: 10,
    custom: { bookingAmt: 0, monthlyAmt: 0, months: 12, extras: [] },
    plan: [],
    // Optional booking-time extras (FIELD_CENSUS B2) — same columns Edit Sale writes via edit_sale().
    coBuyerName: '', coBuyerCnic: '', coBuyerShare: '',
    nomineeName: '', nomineeCnic: '', nomineeRelation: '',
    wht: '', cvt: '', saleTypeId: ''
  };

  // Pre-select from unit detail ("Sell this unit")
  if (window._nsPreUnitId) {
    const u = (window._unitsCache || []).find(x => x.id === window._nsPreUnitId);
    window._nsPreUnitId = null;
    if (u && u.isAvailable !== false) { _nsPickUnit(u, true); }
  }

  // Convert a reservation → New Sale (admin, Phase 2): preselect the RESERVED unit
  // (bypassing the "available only" guard) + prefill the client + carry token CONTEXT.
  // The token is NOT posted as a payment; the admin records the real deal below.
  if (window._nsConvert) {
    const cv = window._nsConvert; window._nsConvert = null;
    const u = (window._unitsCache || []).find(x => x.id === cv.unitId);
    if (u) _nsPickUnit(u, true);
    if (cv.clientId) {
      const c = (window._clientsCache || []).find(x => x.id === cv.clientId);
      if (c) _ns.client = { id: c.id, full_name: c.fullName, cnic: c.cnic, projectId: c.projectId, isNew: false };
    }
    _ns.convert = cv;
  }

  _nsRender();
}

/* The convert banner's opening clause.
   It used to be `for <strong>${clientName||''}</strong>` unconditionally, which
   on a Reserve Desk booking rendered an empty <strong> — the buyer is usually
   not named at the moment a unit is held on a rep's word. Stage 2 made
   convert_reservation_prefill return requested_by_name, so the banner can name
   the person who actually asked instead of naming nobody.
   Three cases, and none of them emits an empty element. */
function _nsConvertWho(cv) {
  const buyer = (cv.clientName || '').trim();
  const who   = (cv.requestedByName || '').trim();
  const code  = (cv.requestedByAgentCode || '').trim();
  const unit  = (cv.unitNo || '').trim();
  const asked = who
    ? `requested by <strong>${esc(who)}</strong>${code ? ` (${esc(code)})` : ''}`
    : '';

  if (buyer) {
    return `Converting the reservation for <strong>${esc(buyer)}</strong>${asked ? ` · ${asked}` : ''}`;
  }
  if (who) {
    return `Converting${unit ? ` <strong>${esc(unit)}</strong>` : ' this reservation'} — ${asked}, buyer not named yet`;
  }
  return `Converting${unit ? ` <strong>${esc(unit)}</strong>` : ' this reservation'} — buyer not named yet`;
}

function _nsRender() {
  const pg = document.getElementById('pg-newsale');
  if (!pg || !_ns) return;
  pg.innerHTML = `<div class="nx-page">
    <div class="no-p" style="margin-bottom:var(--fk-sp-3)">${NX.button('← Back to Sales', { variant:'ghost', size:'sm', onclick:"nav('sales')" })}</div>
    <div class="nx-page-header"><h1 class="nx-page-title">${_ns.convert ? 'Convert Reservation → Sale' : 'New Sale'}</h1></div>
    ${_ns.convert ? `<div class="nx-banner nx-banner--info" style="margin:var(--fk-sp-3) 0">${NX.icon('bookmark-check',16)}<span>${_nsConvertWho(_ns.convert)}${_ns.convert.clientPhone?` · ${esc(_ns.convert.clientPhone)}`:''}${_ns.convert.tokenReceived?` · token PKR ${Number(_ns.convert.tokenAmount||0).toLocaleString('en-US')} recorded by the sales person (context only — not posted as a payment)`:''}. Record the actual deal and payments below as normal.</span></div>` : ''}
    ${_nsStepper()}
    <div id="ns-body" style="margin-top:var(--fk-sp-4)"></div>
  </div>`;
  _nsRenderStep();
}

function _nsStepper() {
  return `<div class="nx-stepper" style="display:flex;gap:8px;flex-wrap:wrap">${
    _NS_STEPS.map((s, i) => {
      const n = i + 1, done = n < _ns.step, cur = n === _ns.step;
      const bg = cur ? 'var(--fk-primary)' : done ? 'var(--fk-success)' : 'var(--fk-bg-subtle)';
      const fg = (cur||done) ? '#fff' : 'var(--fk-text-muted)';
      const clickable = done;
      return `<div onclick="${clickable?`_nsGoto(${n})`:''}" style="display:flex;align-items:center;gap:7px;padding:7px 12px;border-radius:var(--fk-radius-control);background:var(--fk-bg-card);border:1px solid var(--fk-border);${clickable?'cursor:pointer':''};opacity:${(cur||done)?1:.7}">
        <span style="width:20px;height:20px;border-radius:50%;background:${bg};color:${fg};display:inline-flex;align-items:center;justify-content:center;font-size:11px;font-weight:700">${done?NX.icon('check',12):n}</span>
        <span style="font-size:13px;font-weight:${cur?'var(--fk-fw-semibold)':'400'};color:${cur?'var(--fk-text)':'var(--fk-text-muted)'}">${s}</span>
      </div>`;
    }).join('')
  }</div>`;
}

function _nsRenderStep() {
  const b = document.getElementById('ns-body');
  if (!b) return;
  if (_ns.step === 1) { b.innerHTML = _nsStep1(); _nsUnitSearch(''); }
  else if (_ns.step === 2) { b.innerHTML = _nsStep2(); _nsClientSearch(''); }
  else if (_ns.step === 3) { b.innerHTML = _nsStep3(); _nsDealRecalc(); }
  else if (_ns.step === 4) { b.innerHTML = _nsStep4(); _nsPlanChange(); }
  else if (_ns.step === 5) b.innerHTML = _nsStep5();
}

function _nsGoto(n) { if (n >= 1 && n <= 5) { _ns.step = n; _nsRender(); } }
function _nsBack()  { if (_ns.step > 1) _nsGoto(_ns.step - 1); }

function _nsNav(backLabel, nextLabel, nextFn, nextDisabled) {
  return `<div style="display:flex;justify-content:space-between;gap:10px;margin-top:var(--fk-sp-4)">
    <div>${_ns.step>1 ? NX.button(backLabel||'← Back', { variant:'ghost', onclick:'_nsBack()' }) : ''}</div>
    <div>${nextFn ? NX.button(nextLabel||'Next →', { variant:'primary', onclick:nextFn, disabled:!!nextDisabled }) : ''}</div>
  </div>`;
}

// ── STEP 1: UNIT (available only, floor-grouped) ──────────────────────────
function _nsStep1() {
  const avail = (typeof gunits === 'function' ? gunits() : (window._unitsCache || [])).filter(u => u.isAvailable !== false && !u.saleId);
  // "Next" sits in a STICKY bar at the top so a long unit list never needs
  // scrolling to the bottom to advance — it stays in view and enables on pick.
  return `<div style="position:sticky;top:0;z-index:6;background:var(--fk-bg);border-bottom:1px solid var(--fk-border);padding:var(--fk-sp-2) 0 var(--fk-sp-3);margin-bottom:var(--fk-sp-2);display:flex;align-items:center;justify-content:space-between;gap:10px">
      <span class="nx-kpi-label" style="text-transform:none">${_ns.unit ? 'Selected: <strong>' + esc(_ns.unit.unitNo || '') + '</strong>' : 'Pick a unit to continue'}</span>
      ${NX.button('Next: Client →', { variant:'primary', onclick:'_nsGoto(2)', disabled: !_ns.unit })}
    </div>
    <div class="nx-card">
    <div class="nx-card-title">Select a unit <span class="nx-kpi-label" style="text-transform:none">· ${avail.length} available</span></div>
    <input class="nx-input" id="ns-unit-q" placeholder="Search unit no / type / floor…" oninput="_nsUnitSearch(this.value)" style="margin:var(--fk-sp-3) 0">
    <div id="ns-unit-list"></div>
  </div>`;
}

function _nsUnitSearch(q) {
  const wrap = document.getElementById('ns-unit-list');
  if (!wrap) return;
  q = (q||'').trim().toLowerCase();
  let avail = (typeof gunits === 'function' ? gunits() : (window._unitsCache || [])).filter(u => u.isAvailable !== false && !u.saleId);
  if (q) avail = avail.filter(u => `${u.unitNo||''} ${u.type||''} ${u.floorLabel||''}`.toLowerCase().includes(q));
  if (!avail.length) { wrap.innerHTML = NX.empty({ icon:'search', message:'No available units match.' }); return; }
  // sort by floor order (floorNo = floor sort_order) then natural unit no — so
  // groups read bottom-to-top and units go 01,02,…10 (not 4F-first string sort)
  avail = avail.slice().sort((a, b) =>
    (Number(a.floorNo != null ? a.floorNo : 9999) - Number(b.floorNo != null ? b.floorNo : 9999)) ||
    String(a.unitNo || '').localeCompare(String(b.unitNo || ''), undefined, { numeric: true }));
  // group by floor (insertion order now follows the sort above)
  const groups = {};
  avail.forEach(u => { const k = u.floorLabel || 'Unassigned'; (groups[k] = groups[k] || []).push(u); });
  wrap.innerHTML = Object.keys(groups).map(fl => `
    <div style="margin-bottom:var(--fk-sp-3)">
      <div class="nx-kpi-label" style="margin-bottom:6px">${esc(fl)} <span class="nx-chip">${groups[fl].length}</span></div>
      <div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:8px">
        ${groups[fl].map(u => {
          const sel = _ns.unit && _ns.unit.id === u.id;
          return `<div onclick="_nsPickUnitById('${u.id}')" style="cursor:pointer;padding:10px 12px;border-radius:var(--fk-radius-control);border:1.5px solid ${sel?'var(--fk-primary)':'var(--fk-border)'};background:${sel?'var(--fk-primary-tint)':'var(--fk-bg-card)'}">
            <div style="font-weight:var(--fk-fw-semibold);font-size:14px">${esc(u.unitNo||'—')}</div>
            <div class="nx-kpi-label" style="text-transform:none">${esc(u.type||'—')}${u.area?` · ${fM(u.area)} sqft`:''}</div>
            ${u.basePrice?`<div class="nx-kpi-label" style="text-transform:none;color:var(--fk-text-muted)">${fMF(u.basePrice)}</div>`:''}
          </div>`;
        }).join('')}
      </div>
    </div>`).join('');
}

function _nsPickUnitById(id) {
  const u = (window._unitsCache || []).find(x => x.id === id);
  if (u) _nsPickUnit(u);
}
function _nsPickUnit(u, silent) {
  _ns.unit = u;
  _ns.area = Number(u.area || 0);
  _ns.rate = _ns.area > 0 ? _spRound(Number(u.basePrice || 0) / _ns.area) : 0;
  // reset client if it no longer matches the unit's project
  if (_ns.client && _ns.client.projectId && _ns.client.projectId !== u.projectId) { _ns.client = null; }
  if (!silent) _nsRefreshNav();
}
function _nsRefreshNav() {
  // re-render step 1 so the Next button enables; preserve the search query
  if (_ns.step !== 1) return;
  const q = document.getElementById('ns-unit-q')?.value || '';
  const b = document.getElementById('ns-body'); if (!b) return;
  b.innerHTML = _nsStep1();
  const qi = document.getElementById('ns-unit-q'); if (qi) qi.value = q;
  _nsUnitSearch(q);
}

// ── STEP 2: CLIENT (search existing in project, or quick-create) ──────────
function _nsStep2() {
  const proj = (window._projectsCache || []).find(p => p.id === _ns.unit?.projectId);
  const sel = _ns.client;
  return `<div class="nx-card">
    <div class="nx-card-title">Client <span class="nx-kpi-label" style="text-transform:none">· for ${esc(_ns.unit?.unitNo||'')}${proj?` (${esc(proj.name)})`:''}</span></div>
    ${sel ? `<div class="nx-banner nx-banner--info" style="margin:var(--fk-sp-3) 0">${NX.icon('check',16)}<span>Selected: <strong>${esc(sel.full_name||sel.fullName)}</strong>${sel.cnic?` · ${esc(sel.cnic)}`:''} ${NX.button('Change', { variant:'ghost', size:'sm', onclick:'_nsClearClient()' })}</span></div>` : ''}
    <div id="ns-client-pane" style="${sel?'display:none':''}">
      <div style="display:flex;gap:var(--fk-sp-3);align-items:center;margin:var(--fk-sp-3) 0;flex-wrap:wrap">
        <input class="nx-input" id="ns-client-q" placeholder="Search existing — name / NIC / phone…" oninput="_nsClientSearch(this.value)" style="flex:1;min-width:200px">
        ${NX.button('+ Create new client', { variant:'secondary', onclick:'_nsOpenCreateClient()' })}
      </div>
      <div id="ns-client-results"></div>
    </div>
  </div>
  ${_nsNav('← Back', 'Next: Deal →', _ns.client ? '_nsGoto(3)' : null, !_ns.client)}`;
}

// Opens the ONE shared client form (same component as the Clients page / profile).
// On save it creates the client immediately and selects it, then advances to Deal.
function _nsOpenCreateClient() {
  if (typeof ClientForm === 'undefined') { toast('Client form unavailable', 'warn'); return; }
  ClientForm.open({
    projectId: _ns.unit?.projectId,
    onSaved: (c) => {
      _ns.client = { id: c.id, full_name: c.full_name, cnic: c.cnic, projectId: c.projectId, isNew: false };
      _nsGoto(3);
    }
  });
}

function _nsClientSearch(q) {
  const box = document.getElementById('ns-client-results');
  if (!box) return;
  const pid = _ns.unit?.projectId;
  q = (q||'').trim().toLowerCase();
  let list = (window._clientsCache || []).filter(c => !pid || c.projectId === pid);
  if (q) list = list.filter(c => `${c.fullName||''} ${c.cnic||''} ${c.phonePrimary||''}`.toLowerCase().includes(q));
  list = list.slice(0, 30);
  if (!list.length) {
    box.innerHTML = NX.empty({ icon:'search', message: q ? 'No matching client in this project. Use "Create new".' : 'Start typing, or switch to "Create new".' });
    return;
  }
  box.innerHTML = list.map(c => `<div onclick="_nsUseExisting('${c.id}')" style="cursor:pointer;display:flex;justify-content:space-between;align-items:center;padding:9px 12px;border-bottom:1px solid var(--fk-border)">
    <div><div style="font-weight:var(--fk-fw-semibold);font-size:13px">${esc(c.fullName||'Unnamed')}</div>
      <div class="nx-kpi-label" style="text-transform:none">${c.cnic?esc(c.cnic):''}${c.phonePrimary?` · ${esc(c.phonePrimary)}`:''}</div></div>
    ${NX.button('Select', { variant:'ghost', size:'sm' })}
  </div>`).join('');
}

function _nsUseExisting(id) {
  const c = (window._clientsCache || []).find(x => x.id === id);
  if (!c) return;
  _ns.client = { id: c.id, full_name: c.fullName, cnic: c.cnic, projectId: c.projectId, isNew: false };
  _nsGoto(3);  // auto-advance to Deal on selection
}
function _nsClearClient() { _ns.client = null; _nsGoto(2); }

// ── STEP 3: DEAL (list = area×rate; deal → discount live) ─────────────────
// Optional booking extras → the exact columns Edit Sale persists via edit_sale().
// Empty when the disclosure is untouched, so no second-phase write happens.
function _nsMorePatch() {
  if (!_ns) return {};
  const s = v => { v = (v == null ? '' : String(v)).trim(); return v || null; };
  const n = v => { const x = parseAmt(v); return x > 0 ? x : null; };
  const p = {};
  if (s(_ns.coBuyerName))     p.co_buyer_name      = s(_ns.coBuyerName);
  if (s(_ns.coBuyerCnic))     p.co_buyer_cnic      = s(_ns.coBuyerCnic);
  if (n(_ns.coBuyerShare) != null) p.co_buyer_share_pct = n(_ns.coBuyerShare);
  if (s(_ns.nomineeName))     p.nominee_name       = s(_ns.nomineeName);
  if (s(_ns.nomineeCnic))     p.nominee_cnic       = s(_ns.nomineeCnic);
  if (s(_ns.nomineeRelation)) p.nominee_relation   = s(_ns.nomineeRelation);
  if (n(_ns.wht) != null)     p.wht_amount         = n(_ns.wht);
  if (n(_ns.cvt) != null)     p.cvt_amount         = n(_ns.cvt);
  if (s(_ns.saleTypeId))      p.sale_type_id       = s(_ns.saleTypeId);
  return p;
}
function _nsHasMore() { return Object.keys(_nsMorePatch()).some(k => k !== 'sale_type_id'); }

function _nsStep3() {
  const agentOpts = '<option value="">— None —</option>' +
    (_salAgents||[]).filter(a => !_ns.unit?.projectId || a.project_id === _ns.unit.projectId)
      .map(a => `<option value="${a.id}"${_ns.agentId===a.id?' selected':''}>${esc(a.full_name||'?')}</option>`).join('');
  // Default the sale type to Installment (the common case) so it's never left blank.
  if (!_ns.saleTypeId) {
    const _defT = (window._saleTypesCache || []).find(t => t.projectId === _ns.unit?.projectId && t.typeCode === 'installment');
    if (_defT) _ns.saleTypeId = _defT.id;
  }
  return `<div class="nx-card">
    <div class="nx-card-title">Deal terms</div>
    <div style="display:grid;grid-template-columns:1fr 1fr;gap:var(--fk-sp-3);margin-top:var(--fk-sp-3)">
      <div class="nx-field"><label class="nx-label">Area (sqft)</label><input class="nx-input" id="ns-area" type="text" inputmode="decimal" value="${_ns.area||''}" oninput="_nsDealRecalc()"></div>
      <div class="nx-field"><label class="nx-label">Rate / sqft</label><input class="nx-input" id="ns-rate" type="text" inputmode="decimal" value="${_ns.rate||''}" oninput="_nsDealRecalc()"></div>
      <div class="nx-field"><label class="nx-label">List price (area × rate)</label><input class="nx-input" id="ns-list" readonly style="background:var(--fk-bg-subtle)"></div>
      <div class="nx-field"><label class="nx-label">Negotiated deal <span class="nx-req">*</span></label><input class="nx-input" id="ns-deal" type="text" inputmode="decimal" value="${_ns.deal||''}" oninput="_nsDealRecalc()" placeholder="net payable"></div>
      <div class="nx-field"><label class="nx-label">Discount (list − deal)</label><input class="nx-input" id="ns-disc" readonly style="background:var(--fk-bg-subtle)"></div>
      <div class="nx-field"><label class="nx-label">Booking date</label><input class="nx-input" id="ns-bkdate" type="date" value="${_ns.bookingDate}" oninput="_ns.bookingDate=this.value"></div>
      <div class="nx-field"><label class="nx-label">Sale date</label><input class="nx-input" id="ns-saledate" type="date" value="${_ns.saleDate}" oninput="_ns.saleDate=this.value"></div>
      <div class="nx-field"><label class="nx-label">Agent (optional)</label><select class="nx-select" id="ns-agent" onchange="_ns.agentId=this.value||null;_nsAgentComm()">${agentOpts}</select></div>
      <div class="nx-field"><label class="nx-label">Commission %</label><input class="nx-input" id="ns-comm" type="text" inputmode="decimal" value="${_ns.commPct||''}" oninput="_ns.commPct=parseFloat(this.value)||null"></div>
      <div class="nx-field"><label class="nx-label">Sale type <span class="nx-kpi-label" style="text-transform:none">— installment / cash / adjustment</span></label><select class="nx-select" id="ns-saletype" onchange="_ns.saleTypeId=this.value">${_salSaleTypeOptions(_ns.unit?.projectId, _ns.saleTypeId)}</select></div>
    </div>
    <div id="ns-deal-note" class="nx-kpi-label" style="text-transform:none;margin-top:var(--fk-sp-3)"></div>
  </div>
  <details class="nx-card" style="margin-top:var(--fk-sp-3)"${_nsHasMore() ? ' open' : ''}>
    <summary style="cursor:pointer;font-size:var(--fk-fs-body,13px);color:var(--fk-text-muted)">More booking details (optional) — co-buyer · nominee · WHT/CVT</summary>
    <div style="margin-top:var(--fk-sp-3)">
      <div class="nx-kpi-label" style="text-transform:none;margin-bottom:var(--fk-sp-1);color:var(--fk-text)">Co-buyer / joint applicant</div>
      <div style="display:grid;grid-template-columns:2fr 1.6fr 1fr;gap:var(--fk-sp-3)">
        <div class="nx-field"><label class="nx-label">Co-buyer name</label><input class="nx-input" id="ns-cb-name" value="${esc(_ns.coBuyerName)}" oninput="_ns.coBuyerName=this.value"></div>
        <div class="nx-field"><label class="nx-label">Co-buyer CNIC</label><input class="nx-input" id="ns-cb-cnic" value="${esc(_ns.coBuyerCnic)}" placeholder="42101-1234567-1" oninput="_ns.coBuyerCnic=this.value"></div>
        <div class="nx-field"><label class="nx-label">Share %</label><input class="nx-input num" id="ns-cb-share" type="text" inputmode="decimal" value="${esc(_ns.coBuyerShare)}" oninput="_ns.coBuyerShare=this.value"></div>
      </div>
      <div class="nx-kpi-label" style="text-transform:none;margin:var(--fk-sp-3) 0 var(--fk-sp-1);color:var(--fk-text)">Sale nominee</div>
      <div style="display:grid;grid-template-columns:2fr 1.6fr 1fr;gap:var(--fk-sp-3)">
        <div class="nx-field"><label class="nx-label">Nominee name</label><input class="nx-input" id="ns-nm-name" value="${esc(_ns.nomineeName)}" oninput="_ns.nomineeName=this.value"></div>
        <div class="nx-field"><label class="nx-label">Nominee CNIC</label><input class="nx-input" id="ns-nm-cnic" value="${esc(_ns.nomineeCnic)}" placeholder="42101-1234567-1" oninput="_ns.nomineeCnic=this.value"></div>
        <div class="nx-field"><label class="nx-label">Relation</label><select class="nx-select" id="ns-nm-rel" onchange="_ns.nomineeRelation=this.value">${['', 'Spouse', 'Son', 'Daughter', 'Father', 'Mother', 'Brother', 'Sister', 'Other'].map(r => `<option value="${r}"${_ns.nomineeRelation === r ? ' selected' : ''}>${r || '— Relation —'}</option>`).join('')}</select></div>
      </div>
      <div class="nx-kpi-label" style="text-transform:none;margin:var(--fk-sp-3) 0 var(--fk-sp-1);color:var(--fk-text)">Taxes &amp; classification</div>
      <div style="display:grid;grid-template-columns:1fr 1fr 1fr;gap:var(--fk-sp-3)">
        <div class="nx-field"><label class="nx-label">WHT amount</label><input class="nx-input num" id="ns-wht" type="text" inputmode="decimal" value="${esc(_ns.wht)}" oninput="_ns.wht=this.value"></div>
        <div class="nx-field"><label class="nx-label">CVT amount</label><input class="nx-input num" id="ns-cvt" type="text" inputmode="decimal" value="${esc(_ns.cvt)}" oninput="_ns.cvt=this.value"></div>
      </div>
    </div>
  </details>
  ${_nsNav('← Back', 'Next: Plan →', '_nsDealNext()')}`;
}

function _nsDealRecalc() {
  const area = parseAmt(document.getElementById('ns-area')?.value);
  const rate = parseAmt(document.getElementById('ns-rate')?.value);
  let deal   = parseAmt(document.getElementById('ns-deal')?.value);
  _ns.area = area; _ns.rate = rate; _ns.deal = deal;
  const list = _spRound(rate * area);
  _ns.list = list;
  let pricePerSqft, discount;
  if (deal > 0 && deal >= list && area > 0) {
    // deal ≥ list → silently recompute rate, no discount (spec rule)
    pricePerSqft = _spRound(deal / area);
    discount = 0;
  } else {
    pricePerSqft = rate;
    discount = deal > 0 ? _spRound(list - deal) : 0;
  }
  // net == the DB GENERATED formula so the schedule ties to the real net
  const net = _spRound(_spRound(pricePerSqft * area) - discount);
  _ns.pricePerSqft = pricePerSqft; _ns.discount = Math.max(0, discount); _ns.net = net;
  const listEl = document.getElementById('ns-list'); if (listEl) listEl.value = list ? fMF(list) : '';
  const discEl = document.getElementById('ns-disc'); if (discEl) discEl.value = fMF(_ns.discount);
  const note = document.getElementById('ns-deal-note');
  if (note) {
    if (deal > 0 && deal >= list && list > 0) note.innerHTML = `Deal ≥ list — rate recomputed to ${fMF(pricePerSqft)}/sqft, discount 0. Net payable: <strong>${fMF(net)}</strong>`;
    else if (deal > 0) note.innerHTML = `Net payable: <strong>${fMF(net)}</strong>${_ns.discount>0?` (discount ${fMF(_ns.discount)})`:''}`;
    else note.textContent = '';
  }
}
function _nsAgentComm() {
  const a = (_salAgents||[]).find(x => x.id === _ns.agentId);
  if (a && a.commission_percent != null && !document.getElementById('ns-comm').value) {
    document.getElementById('ns-comm').value = a.commission_percent;
    _ns.commPct = Number(a.commission_percent);
  }
}
function _nsDealNext() {
  _nsDealRecalc();
  if (!(_ns.net > 0)) { toast('Enter area, rate and a valid deal amount', 'warn'); return; }
  _nsGoto(4);
}

// ── STEP 4: PLAN (template + live preview + tie-out) ──────────────────────
function _nsStep4() {
  const tpl = _ns.tpl;
  const tplBtn = (v, l) => `<button class="nx-btn nx-btn--sm ${tpl===v?'nx-btn--primary':'nx-btn--ghost'}" onclick="_nsSetTpl('${v}')">${l}</button>`;
  let params;
  if (tpl === 'custom') {
    params = `<div style="display:grid;grid-template-columns:repeat(3,1fr);gap:var(--fk-sp-3)">
      <div class="nx-field"><label class="nx-label">Booking amount</label><input class="nx-input" id="ns-p-bookamt" type="text" inputmode="decimal" value="${_ns.custom.bookingAmt||''}" oninput="_nsPlanChange()"></div>
      <div class="nx-field"><label class="nx-label">Monthly amount</label><input class="nx-input" id="ns-p-monthamt" type="text" inputmode="decimal" value="${_ns.custom.monthlyAmt||''}" oninput="_nsPlanChange()"></div>
      <div class="nx-field"><label class="nx-label"># Months</label><input class="nx-input" id="ns-p-months" type="number" min="0" value="${_ns.custom.months||''}" oninput="_nsPlanChange()"></div>
      <div class="nx-field" style="grid-column:1/4"><label class="nx-label">First installment date</label><input class="nx-input" id="ns-p-start" type="date" value="${_ns.startDate}" oninput="_nsPlanChange()"></div>
    </div>
    <div class="nx-kpi-label" style="text-transform:none;margin-top:6px">Remainder (net − booking − Σmonthly − Σperiodic) is absorbed into the last monthly line automatically.</div>
    ${_nsExtrasSection()}`;
  } else {
    params = `<div style="display:grid;grid-template-columns:repeat(${tpl==='possession'?4:3},1fr);gap:var(--fk-sp-3)">
      <div class="nx-field"><label class="nx-label">Booking %</label><input class="nx-input" id="ns-p-bookpct" type="number" min="0" max="100" step="0.5" value="${_ns.bookingPct}" oninput="_nsPlanChange()"></div>
      <div class="nx-field"><label class="nx-label"># Monthly installments</label><input class="nx-input" id="ns-p-months" type="number" min="1" value="${_ns.months}" oninput="_nsPlanChange()"></div>
      ${tpl==='possession'?`<div class="nx-field"><label class="nx-label">Possession %</label><input class="nx-input" id="ns-p-posspct" type="number" min="0" max="100" step="0.5" value="${_ns.possessionPct}" oninput="_nsPlanChange()"></div>`:''}
      <div class="nx-field"><label class="nx-label">First installment date</label><input class="nx-input" id="ns-p-start" type="date" value="${_ns.startDate}" oninput="_nsPlanChange()"></div>
    </div>`;
  }
  return `<div class="nx-card">
    <div class="nx-card-title">Payment plan <span class="nx-kpi-label" style="text-transform:none">· net ${fMF(_ns.net)}</span></div>
    <div class="nx-segment" style="margin:var(--fk-sp-3) 0">${tplBtn('equal','Booking % + equal monthly')}${tplBtn('possession','Booking % + monthly + possession %')}${tplBtn('custom','Custom')}</div>
    ${params}
    <div id="ns-tieout" style="margin-top:var(--fk-sp-3)"></div>
    <div id="ns-plan-preview" style="margin-top:var(--fk-sp-3)"></div>
  </div>
  ${_nsNav('← Back', 'Next: Review →', '_nsPlanNext()', true)}`;
}

function _nsSetTpl(v) { _ns.tpl = v; _nsRenderStep(); }

function _nsReadPlanParams() {
  _ns.startDate = document.getElementById('ns-p-start')?.value || _ns.startDate;
  if (_ns.tpl === 'custom') {
    _ns.custom.bookingAmt = parseAmt(document.getElementById('ns-p-bookamt')?.value);
    _ns.custom.monthlyAmt = parseAmt(document.getElementById('ns-p-monthamt')?.value);
    _ns.custom.months     = parseInt(document.getElementById('ns-p-months')?.value) || 0;
    return { bookingAmt:_ns.custom.bookingAmt, monthlyAmt:_ns.custom.monthlyAmt, months:_ns.custom.months,
             startDate:_ns.startDate, bookingDate:_ns.bookingDate, extras:(_ns.custom.extras || []) };
  }
  _ns.bookingPct    = parseFloat(document.getElementById('ns-p-bookpct')?.value) || 0;
  _ns.months        = parseInt(document.getElementById('ns-p-months')?.value) || 0;
  _ns.possessionPct = _ns.tpl === 'possession' ? (parseFloat(document.getElementById('ns-p-posspct')?.value) || 0) : 0;
  return { bookingPct:_ns.bookingPct, months:_ns.months, possessionPct:_ns.possessionPct,
           startDate:_ns.startDate, bookingDate:_ns.bookingDate };
}

// ── Custom plan: additional periodic / one-time payments (run alongside monthly) ──
// Each extra = { amount, freq: once|quarterly|halfyearly|yearly, start:YYYY-MM-DD }.
// Recurring extras are expanded into dated lines by _spGenerate (custom branch);
// the last monthly installment absorbs the net difference.
const _NS_FREQ = [['once','One-time'], ['quarterly','Quarterly'], ['halfyearly','Half-yearly'], ['yearly','Yearly']];

function _nsExtrasSection() {
  const extras = _ns.custom.extras || [];
  const rows = extras.map((ex, i) => `
    <div style="display:grid;grid-template-columns:1.2fr 1.1fr 1.2fr auto;gap:var(--fk-sp-2);align-items:end;margin-bottom:8px">
      <div class="nx-field" style="margin:0"><label class="nx-label">Amount</label>
        <input class="nx-input num" inputmode="decimal" value="${ex.amount || ''}" placeholder="e.g. 300000" oninput="_nsExtraEdit(${i},'amount',this.value)" style="text-align:right"></div>
      <div class="nx-field" style="margin:0"><label class="nx-label">Frequency</label>
        <select class="nx-select" onchange="_nsExtraEdit(${i},'freq',this.value)">${_NS_FREQ.map(([v,l]) => `<option value="${v}"${ex.freq===v?' selected':''}>${l}</option>`).join('')}</select></div>
      <div class="nx-field" style="margin:0"><label class="nx-label">${ex.freq==='once'?'Payment date':'Starts on'}</label>
        <input class="nx-input" type="date" value="${ex.start || ''}" onchange="_nsExtraEdit(${i},'start',this.value)"></div>
      <div>${NX.button('✕', { variant:'ghost', size:'sm', onclick:`_nsExtraDel(${i})`, attrs:'title="Remove this payment"' })}</div>
    </div>`).join('');
  return `<div class="nx-card" style="margin-top:var(--fk-sp-3);background:var(--fk-bg-subtle)">
    <div class="nx-card-title" style="font-size:var(--fk-fs-body,13px)">Additional payments <span class="nx-kpi-label" style="text-transform:none">— annual / half-yearly / quarterly / one-time, on top of the monthly</span></div>
    <div style="margin-top:var(--fk-sp-2)">${rows || '<div class="nx-kpi-label" style="text-transform:none">None yet — e.g. a fixed yearly amount agreed with the client.</div>'}</div>
    <div style="margin-top:var(--fk-sp-2)">${NX.button('+ Add periodic payment', { variant:'secondary', size:'sm', onclick:'_nsExtraAdd()' })}</div>
  </div>`;
}
function _nsExtraAdd() {
  if (!_ns.custom.extras) _ns.custom.extras = [];
  const base = _ns.startDate ? new Date(_ns.startDate) : new Date();
  _ns.custom.extras.push({ amount:'', freq:'yearly', start:_spYmd(_spAddMonths(base, 12)) });
  _nsRenderStep();
}
function _nsExtraDel(i) { (_ns.custom.extras || []).splice(i, 1); _nsRenderStep(); }
function _nsExtraEdit(i, field, val) {
  const ex = (_ns.custom.extras || [])[i]; if (!ex) return;
  ex[field] = (field === 'amount') ? parseAmt(val) : val;
  if (field === 'freq') _nsRenderStep();   // date label flips (Starts on ↔ Payment date)
  else _nsPlanChange();                    // amount/date: live recompute, keep focus
}

function _nsPlanChange() {
  const p = _nsReadPlanParams();
  // validation: booking%+possession% must be < 100, months>=1
  let warnMsg = '';
  if (_ns.tpl !== 'custom') {
    if (p.months < 1) warnMsg = 'Enter at least 1 monthly installment.';
    else if ((p.bookingPct + p.possessionPct) >= 100) warnMsg = 'Booking % + possession % must be under 100%.';
  } else if (p.months < 1 && !(p.bookingAmt > 0)) warnMsg = 'Enter booking and/or monthly installments.';

  _ns.plan = warnMsg ? [] : _spGenerate(_ns.net, _ns.tpl, p);
  const sum = _spSum(_ns.plan);
  // Periodic extras can outgrow the net and push the absorbing last line negative —
  // that ties out numerically but is nonsense money, so block it explicitly.
  const negLine = _ns.plan.find(l => l.amount < -0.01);
  const matches = !warnMsg && !negLine && _ns.plan.length && Math.abs(sum - _ns.net) < 0.01;

  const tie = document.getElementById('ns-tieout');
  if (tie) {
    if (warnMsg) tie.innerHTML = NX.banner(warnMsg, 'warn');
    else if (negLine) tie.innerHTML = NX.banner(`Periodic payments are too large — the last installment goes negative (${fMF(negLine.amount)}). Increase # months or lower the periodic amount.`, 'danger');
    else if (matches) tie.innerHTML = `<div class="nx-banner nx-banner--info" style="background:rgba(34,197,94,.1);border-color:rgba(34,197,94,.35);color:var(--fk-success)">${NX.icon('check',16)}<span><strong>Plan = Deal ✓</strong> — schedule totals ${fMF(sum)}, exactly the net payable.</span></div>`;
    else tie.innerHTML = NX.banner(`Schedule ${fMF(sum)} ≠ net ${fMF(_ns.net)}`, 'danger');
  }
  _nsRenderPreview();
  // toggle Next button
  const nextBtn = document.querySelector('#ns-body .nx-btn--primary[onclick="_nsPlanNext()"]');
  if (nextBtn) { nextBtn.disabled = !matches; }
}

function _nsRenderPreview() {
  const box = document.getElementById('ns-plan-preview');
  if (!box) return;
  if (!_ns.plan.length) { box.innerHTML = ''; return; }
  let run = 0, instN = 0;
  const cols = [{label:'#'},{label:'Type'},{label:'Due'},{label:'Amount',num:true},{label:'Cumulative',num:true}];
  const rows = _ns.plan.map(l => {
    run += l.amount;
    const isBk = l.type === 'down_payment';
    let num; if (isBk) num = 'Bk'; else { instN++; num = instN; }
    const tone = isBk ? 'primary' : l.type === 'possession' ? 'success' : '';
    const tlabel = isBk ? 'Booking' : l.type === 'possession' ? 'Possession' : l.type === 'custom' ? esc(l.label) : 'Installment';
    return [ num, NX.badge(tlabel, tone), fD(l.due), fMF(l.amount), `<span style="color:var(--fk-text-muted)">${fMF(run)}</span>` ];
  });
  box.innerHTML = `<div class="nx-table-wrap" style="max-height:320px;overflow:auto">${NX.table({ cols, rows })}</div>
    <div style="display:flex;justify-content:flex-end;gap:18px;margin-top:8px;font-size:13px">
      <span class="nx-kpi-label" style="text-transform:none">${_ns.plan.length} lines · ${_spMonthlyCount(_ns.plan)} installments</span>
      <span><strong>Total ${fMF(_spSum(_ns.plan))}</strong></span></div>`;
}

function _nsPlanNext() {
  _nsPlanChange();
  if (!_ns.plan.length || Math.abs(_spSum(_ns.plan) - _ns.net) >= 0.01) { toast('Plan must equal the net payable', 'warn'); return; }
  _nsGoto(5);
}

// ── STEP 5: REVIEW & CREATE ───────────────────────────────────────────────
function _nsStep5() {
  const c = _ns.client || {};
  const agent = (_salAgents||[]).find(a => a.id === _ns.agentId);
  const booking = _spBooking(_ns.plan);
  const row = (l, v) => `<div style="display:flex;justify-content:space-between;padding:5px 0;border-bottom:1px solid var(--fk-border)"><span class="nx-kpi-label" style="text-transform:none">${l}</span><span style="font-weight:var(--fk-fw-semibold)">${v}</span></div>`;
  // Nominee reminder — non-blocking. Existing client without a nominee links to the
  // profile; a brand-new client gets the same reminder (profile exists after save).
  const _nsExistingId = (!c.isNew && c.id) ? c.id : null;
  const _nsCli = _nsExistingId && typeof gclient === 'function' ? gclient(_nsExistingId) : null;
  const _nsNoNominee = !(_nsCli && _nsCli.nextOfKinName);
  const nomineeChip = _nsNoNominee
    ? `<div style="padding:6px 0"><span class="nx-badge nx-badge--warning"${_nsExistingId?` onclick="ClientForm.open({clientId:'${_nsExistingId}', onSaved:function(){ _nsRenderStep(); }})" style="cursor:pointer"`:''}><span class="nx-dot"></span>Nominee missing — add after sale</span></div>`
    : '';
  return `<div style="display:grid;grid-template-columns:1fr 1fr;gap:var(--fk-sp-4)">
    <div class="nx-card">
      <div class="nx-card-title">Sale summary</div>
      <div style="margin-top:var(--fk-sp-3)">
        ${row('Unit', esc(_ns.unit?.unitNo||'—') + (_ns.unit?.floorLabel?` · ${esc(_ns.unit.floorLabel)}`:''))}
        ${row('Client', esc(c.full_name||c.fullName||'—') + (c.isNew?' <span class="nx-chip">new</span>':''))}
        ${c.cnic?row('NIC', esc(c.cnic)):''}
        ${nomineeChip}
        ${agent?row('Agent', esc(agent.full_name) + (_ns.commPct?` · ${_ns.commPct}%`:'')):''}
        ${row('Sale date', fD(_ns.saleDate))}
      </div>
    </div>
    <div class="nx-card">
      <div class="nx-card-title">Deal & plan</div>
      <div style="margin-top:var(--fk-sp-3)">
        ${row('List price', fMF(_ns.list))}
        ${_ns.discount>0?row('Discount', '− ' + fMF(_ns.discount)):''}
        ${row('Net payable', fMF(_ns.net))}
        ${row('Booking / down', fMF(booking))}
        ${row('Installments', _spMonthlyCount(_ns.plan) + ' lines')}
        ${row('Schedule total', `<span style="color:var(--fk-success)">${fMF(_spSum(_ns.plan))} ✓</span>`)}
      </div>
    </div>
  </div>
  ${_nsHasMore() ? `<div class="nx-card" style="margin-top:var(--fk-sp-4)"><div class="nx-card-title">Booking extras</div><div style="margin-top:var(--fk-sp-3)">
    ${_ns.coBuyerName ? row('Co-buyer', esc(_ns.coBuyerName) + (_ns.coBuyerShare ? ` · ${esc(_ns.coBuyerShare)}%` : '')) : ''}
    ${_ns.coBuyerCnic ? row('Co-buyer CNIC', esc(_ns.coBuyerCnic)) : ''}
    ${_ns.nomineeName ? row('Nominee', esc(_ns.nomineeName) + (_ns.nomineeRelation ? ` (${esc(_ns.nomineeRelation)})` : '')) : ''}
    ${_ns.nomineeCnic ? row('Nominee CNIC', esc(_ns.nomineeCnic)) : ''}
    ${parseAmt(_ns.wht) > 0 ? row('WHT', fMF(parseAmt(_ns.wht))) : ''}
    ${parseAmt(_ns.cvt) > 0 ? row('CVT', fMF(parseAmt(_ns.cvt))) : ''}
    ${_ns.saleTypeId ? row('Sale type', esc((window._saleTypesCache || []).find(t => t.id === _ns.saleTypeId)?.name || '—')) : ''}
  </div></div>` : ''}
  <div id="ns-create-err" class="nx-error" style="margin-top:var(--fk-sp-3)"></div>
  <div style="display:flex;justify-content:space-between;gap:10px;margin-top:var(--fk-sp-4)">
    ${NX.button('← Back', { variant:'ghost', onclick:'_nsBack()' })}
    ${NX.button('Create sale', { variant:'primary', onclick:'_nsCreate()', attrs:'id="ns-create-btn"' })}
  </div>`;
}

async function _nsCreate() {
  const cid = S?.cid;
  if (!cid || !_ns) return;
  const btn = document.getElementById('ns-create-btn');
  const err = document.getElementById('ns-create-err');
  if (err) err.textContent = '';
  if (btn) { btn.disabled = true; btn.querySelector('span') && (btn.querySelector('span').textContent = 'Creating…'); }

  try {
    // 1. Resolve client (create inline if new) — project_id MUST match the unit's project
    let clientId = _ns.client?.id;
    if (_ns.client?.isNew) {
      const cres = await supabase.rpc('create_client', { p_data: {
        company_id: cid, project_id: _ns.unit.projectId,
        full_name: _ns.client.full_name, father_name: _ns.client.father_name,
        cnic: _ns.client.cnic, phone_primary: _ns.client.phone_primary,
        address: _ns.client.address, status: 'active', created_by: S.userId || null
      }});
      if (cres.error) throw cres.error;
      if (!cres.data?.success && !cres.data?.id) throw new Error(cres.data?.error || 'Client create failed');
      clientId = cres.data.id || cres.data.client_id || cres.data.client?.id;
      if (!clientId) throw new Error('Client created but no id returned');
      if (typeof loadClientsCache === 'function') { try { await loadClientsCache(cid); } catch(e){} }
    }
    if (!clientId) throw new Error('No client selected');

    // 2. Build installments from the plan (booking → installment_number 0; rest 1..N)
    let n = 0;
    const installments = _ns.plan.map(l => {
      let num, itype, notes = null;
      if (l.type === 'down_payment') { num = 0; itype = 'down_payment'; }
      else { n++; num = n; itype = (l.type === 'installment') ? 'installment' : l.type;
             if (l.type !== 'installment') notes = l.label; }
      return { installment_number: num, due_date: l.due, amount_due: l.amount, installment_type: itype, notes };
    });

    // Optional CNICs — validate format only when entered (mirrors Edit Sale)
    const _cbCnic = (_ns.coBuyerCnic || '').trim(), _nmCnic = (_ns.nomineeCnic || '').trim();
    if (_cbCnic && !isValidCNIC(_cbCnic)) throw new Error('Co-buyer CNIC format: 42101-1234567-1');
    if (_nmCnic && !isValidCNIC(_nmCnic)) throw new Error('Nominee CNIC format: 42101-1234567-1');

    // 3. Tie-out asserts (binding note #2): header can never disagree with schedule
    const booking = _spBooking(_ns.plan);
    const monthlyCount = _spMonthlyCount(_ns.plan);

    const pSale = {
      company_id: cid, unit_id: _ns.unit.id, client_id: clientId,
      agent_id: _ns.agentId || null,
      sale_date: _ns.saleDate,
      price_per_sqft: _ns.pricePerSqft, area_sqft: _ns.area, discount: _ns.discount,
      down_payment: booking,                 // == booking line amount_due
      installment_count: monthlyCount,       // == count of non-booking lines
      created_by: S.userId || null,
      commission_rate: _ns.commPct || null
    };

    const { data, error } = await supabase.rpc('create_sale_with_schedule', { p_sale: pSale, p_installments: installments });
    if (error) throw error;
    if (!data?.success) throw new Error(data?.error === 'cross_project_client' ? 'Client is not in the unit\'s project.' : (data?.detail || data?.error || 'Create failed'));

    // Booking-rule exception parked for Admin sign-off (no sale_id yet — the sale is
    // created when the request is approved). Don't run the extras / detail nav.
    if (data.status === 'pending_approval') {
      if (typeof refreshApprovalsBadge === 'function') refreshApprovalsBadge();
      toast('Sale submitted for Admin approval', 'ok');
      _ns = null; nav('sales'); return;
    }

    // Reservation conversion (Phase 2): the sale exists now → flip the reservation to
    // 'converted'. The token was CONTEXT only — no payment was posted by this flow.
    // (Server guard: mark_reservation_converted rejects a non-active reservation.)
    if (_ns.convert && _ns.convert.reservationId && data.sale_id) {
      try { await supabase.rpc('mark_reservation_converted', { p_reservation_id: _ns.convert.reservationId, p_sale_id: data.sale_id }); } catch (e) { /* sale already created; reservation flip is best-effort */ }
    }

    // Optional booking extras (FIELD_CENSUS B2). create_sale_with_schedule's contract does NOT
    // accept these columns, so — exactly like Edit Sale — persist them via a second edit_sale().
    // Untouched disclosure ⇒ empty patch ⇒ NO second call ⇒ core payload byte-identical to 3D.
    const _morePatch = _nsMorePatch();
    if (data.sale_id && Object.keys(_morePatch).length) {
      const ext = await supabase.rpc('edit_sale', { p_sale_id: data.sale_id, p_company_id: cid, p_data: _morePatch });
      if (ext.error || !ext.data?.success) {
        toast(`Sale ${data.sale_number} created — but co-buyer / nominee / tax details didn't save (${ext.error?.message || ext.data?.error || 'error'}). Open the sale and use Edit to re-enter them.`, 'warn');
        if (typeof loadUnitsCache === 'function') { try { await loadUnitsCache(cid); } catch(e){} }
        _ns = null; openSaleDetail(data.sale_id); return;
      }
    }

    if (typeof loadUnitsCache === 'function') { try { await loadUnitsCache(cid); } catch(e){} }
    toast(`Sale ${data.sale_number} created`, 'ok');
    _ns = null;
    openSaleDetail(data.sale_id);
  } catch (e) {
    if (err) err.textContent = 'Could not create sale: ' + (e.message || e);
    if (btn) { btn.disabled = false; const sp = btn.querySelector('span'); if (sp) sp.textContent = 'Create sale'; }
  }
}
// ── Print schedule ──────────────────────────────────────────────────────

function _salPrintFromForm() {
  if (!_salSchedule.length) { toast('Generate a schedule first', 'warn'); return; }

  const unitSel  = document.getElementById('sf-unit');
  const unitOpt  = unitSel?.options[unitSel?.selectedIndex];
  const cliSel   = document.getElementById('sf-client');
  const cliOpt   = cliSel?.options[cliSel?.selectedIndex];
  const pSqft    = parseFloat(document.getElementById('sf-price-sqft')?.value) || 0;
  const area     = parseFloat(document.getElementById('sf-area')?.value)        || 0;
  const discount = parseFloat(document.getElementById('sf-discount')?.value)    || 0;
  const down     = parseFloat(document.getElementById('sf-down')?.value)        || 0;
  const total    = pSqft * area;
  const net      = total - discount;
  const saleDate = document.getElementById('sf-date')?.value || '';

  const unitId  = unitOpt?.value || '';
  const unitObj = (window._unitsCache || []).find(u => u.id === unitId);
  const proj    = unitObj ? (window._projectsCache || []).find(p => p.id === unitObj?.projectId) : null;

  _salPrintSchedule({
    saleNumber:    '(DRAFT)',
    clientName:    (cliOpt && cliOpt.value) ? cliOpt.text : '—',
    unitNo:        unitObj?.unitNo || (unitOpt?.value ? unitOpt.text : '—'),
    projectName:   proj?.name || '',
    saleDate:      saleDate,
    pricePerSqft:  pSqft,
    areaSqft:      area,
    totalAmount:   total,
    discount:      discount,
    netAmount:     net,
    downPayment:   down
  }, _salSchedule);
}

function _salPrintScheduleFromDetail() {
  const d = _salCurrentDetail;
  if (!d) return;
  _salPrintSchedule({
    saleNumber:   d.sale_number,
    clientName:   d.client_name,
    unitNo:       d.unit_no,
    projectName:  d.project_name,
    saleDate:     d.sale_date,
    pricePerSqft: d.price_per_sqft,
    areaSqft:     d.area_sqft,
    totalAmount:  d.total_amount,
    discount:     d.discount,
    netAmount:    d.net_amount,
    downPayment:  d.down_payment
  }, d.installments || []);
}

function _salPrintSchedule(info, rows) {
  const fmtPKR  = n => 'PKR ' + Number(n || 0).toLocaleString('en-US', { maximumFractionDigits: 0 });
  const fmtDate = s => {
    if (!s) return '—';
    return new Date(s + 'T00:00:00').toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' });
  };

  const bkTotal = rows.filter(r => r.installment_type === 'down_payment' || r.installment_number === 0).length;
  let bkNum = 0, instNum = 0, runTotal = 0;
  const rowsHtml = rows.map(r => {
    runTotal += Number(r.amount_due || 0);
    const isBooking = r.installment_type === 'down_payment' || r.installment_number === 0;
    if (isBooking) bkNum++; else instNum++;
    const defaultLbl = isBooking
      ? (bkTotal === 1 ? 'BOOKING' : 'Booking ' + bkNum)
      : _ordinal(instNum) + ' Installment';
    const label   = r.notes || defaultLbl;
    const numDisp = isBooking ? (bkTotal === 1 ? 'Bk' : 'Bk' + bkNum) : instNum;
    return `<tr${isBooking ? ' style="background:#fffbeb"' : ''}>
      <td style="text-align:center">${numDisp}</td>
      <td${isBooking ? ' style="font-weight:700;color:#92400e"' : ''}>${esc(label)}</td>
      <td style="text-align:center">${fmtDate(r.due_date)}</td>
      <td style="text-align:right;font-weight:600">${fmtPKR(r.amount_due)}</td>
      <td style="text-align:right;font-weight:700">${fmtPKR(runTotal)}</td>
    </tr>`;
  }).join('');

  const installmentCount = rows.filter(r => r.installment_type !== 'down_payment' && r.installment_number !== 0).length;

  const w = _pw('Payment Schedule — ' + (info.saleNumber || ''), _pCSS('A4'));
  if (!w) return;

  let h = _lh('Installment Schedule', info.projectName);
  h += '<div class="body">';
  h += '<div style="display:flex;justify-content:space-between;align-items:flex-start;margin-bottom:12px">'
     + '<div class="doc-title" style="border:none;margin:0;padding:0">Installment Payment Schedule</div>'
     + '<div style="text-align:right"><div style="font-size:8px;text-transform:uppercase;letter-spacing:.5px;color:#888">Sale No</div>'
     + '<div style="font-size:14px;font-weight:700;font-family:monospace">' + esc(info.saleNumber || 'DRAFT') + '</div></div></div>';

  h += '<div class="info-grid info-grid-2">'
     + '<div class="ig-item"><span class="ig-lbl">Client</span><span class="ig-val">' + esc(info.clientName || '—') + '</span></div>'
     + '<div class="ig-item"><span class="ig-lbl">Unit</span><span class="ig-val">' + esc(info.unitNo || '—') + (info.projectName ? ' — ' + esc(info.projectName) : '') + '</span></div>'
     + '<div class="ig-item"><span class="ig-lbl">Sale Date</span><span class="ig-val">' + fmtDate(info.saleDate) + '</span></div>'
     + '<div class="ig-item"><span class="ig-lbl">Price / Sq Ft</span><span class="ig-val">' + fmtPKR(info.pricePerSqft) + '</span></div>'
     + '<div class="ig-item"><span class="ig-lbl">Area</span><span class="ig-val">' + (info.areaSqft ? Number(info.areaSqft).toLocaleString('en-US') + ' sq ft' : '—') + '</span></div>'
     + '<div class="ig-item"><span class="ig-lbl">Net Amount</span><span class="ig-val">' + fmtPKR(info.netAmount) + '</span></div>'
     + '</div>';

  h += '<div class="sec-title">Payment Schedule (' + installmentCount + ' installments)</div>';
  h += '<table><thead><tr>'
     + '<th style="width:44px;text-align:center">#</th><th>Installment</th>'
     + '<th style="width:90px;text-align:center">Due Date</th>'
     + '<th style="width:120px;text-align:right">Amount</th>'
     + '<th style="width:120px;text-align:right">Cumulative</th>'
     + '</tr></thead><tbody>' + rowsHtml + '</tbody>'
     + '<tfoot><tr><td colspan="3" style="font-weight:700">TOTAL</td>'
     + '<td style="text-align:right;font-weight:700">' + fmtPKR(info.netAmount) + '</td>'
     + '<td style="text-align:right;font-weight:700">' + fmtPKR(runTotal) + '</td></tr></tfoot></table>';

  h += '<div style="display:flex;justify-content:flex-end;margin-top:10px"><div style="min-width:300px">'
     + '<div class="row"><span class="lbl">Total Amount</span><span class="val">' + fmtPKR(info.totalAmount) + '</span></div>'
     + (Number(info.discount) > 0 ? '<div class="row"><span class="lbl">Discount</span><span class="val" style="color:#dc2626">− ' + fmtPKR(info.discount) + '</span></div>' : '')
     + '<div class="row"><span class="lbl">Down Payment (Booking)</span><span class="val">' + fmtPKR(info.downPayment) + '</span></div>'
     + '<div class="row"><span class="lbl">Balance After Booking</span><span class="val">' + fmtPKR(Number(info.netAmount) - Number(info.downPayment)) + '</span></div>'
     + '<div class="row"><span class="lbl" style="font-weight:700">NET AMOUNT</span><span class="val">' + fmtPKR(info.netAmount) + '</span></div>'
     + '</div></div>';

  h += '<div class="no-break">' + _sigBlock({ label: 'Client Signature', value: info.clientName || '' }) + '</div>';
  h += '</div>';

  w.document.write(h);
  _pclose(w);
}

// ── Save sale ──────────────────────────────────────────────────────────

async function saveSale() {
  const cid = S?.cid;
  if (!cid) return;

  const unitId   = document.getElementById('sf-unit')?.value;
  const clientId = document.getElementById('sf-client')?.value;
  const agentId  = document.getElementById('sf-agent')?.value || null;
  const saleDate = document.getElementById('sf-date')?.value;
  const pSqft    = parseFloat(document.getElementById('sf-price-sqft')?.value) || 0;
  const area     = parseFloat(document.getElementById('sf-area')?.value)        || 0;
  const discount = parseFloat(document.getElementById('sf-discount')?.value)    || 0;
  const down     = parseFloat(document.getElementById('sf-down')?.value)        || 0;
  const notes    = document.getElementById('sf-notes')?.value?.trim() || null;

  // ── Validation with red highlights ──
  let valid = true;
  const setErr = (id, msg) => {
    const el = document.getElementById(id);
    if (el) el.classList.add('inp-err');
    const errEl = document.getElementById('e-' + id);
    if (errEl) errEl.textContent = msg;
    valid = false;
  };
  ['sf-unit','sf-client','sf-date','sf-price-sqft','sf-area','sf-cobuyer-cnic','sf-nominee-cnic'].forEach(id => _salClearErr(id));

  if (!unitId)    setErr('sf-unit',       'Please select a unit');
  if (!clientId)  setErr('sf-client',     'Please select a client');
  if (!saleDate)  setErr('sf-date',       'Please enter the sale date');
  if (pSqft <= 0) setErr('sf-price-sqft', 'Enter price per sq ft');
  if (area  <= 0) setErr('sf-area',       'Select a unit with area set in Add Unit');

  // CNIC format — optional fields, so validate only when something was entered
  const _cbCnic = document.getElementById('sf-cobuyer-cnic')?.value?.trim();
  const _nmCnic = document.getElementById('sf-nominee-cnic')?.value?.trim();
  if (_cbCnic && !isValidCNIC(_cbCnic)) setErr('sf-cobuyer-cnic', 'Format: 42101-1234567-1');
  if (_nmCnic && !isValidCNIC(_nmCnic)) setErr('sf-nominee-cnic', 'Format: 42101-1234567-1');

  if (!valid) {
    const firstErr = document.querySelector('.inp-err');
    if (firstErr) firstErr.scrollIntoView({ behavior: 'smooth', block: 'center' });
    return;
  }

  if (!_salSchedule.length) {
    _salSchedErrorPopup(0, pSqft * area - discount, 'No schedule — generate or add installments first.');
    return;
  }

  // Auto-balance: absorb any shortfall/excess into the LAST installment so the
  // schedule always equals net.
  const net      = pSqft * area - discount;
  const absorbed = _absorbIntoLastInstallment(_salSchedule, net);
  if (absorbed === null) {
    const scheduled = _salSchedule.reduce((s, r) => s + (parseFloat(r.amount_due) || 0), 0);
    _salSchedErrorPopup(scheduled, net);
    return;
  }
  if (absorbed !== 0) toast('Last installment auto-adjusted by PKR ' + Math.abs(absorbed).toLocaleString('en-US', { maximumFractionDigits: 0 }) + ' to match net', 'info');

  const confirmed = await _salSaveConfirmPopup();
  if (!confirmed) return;

  const saveBtn = document.getElementById('sf-save-btn');
  const origTxt = saveBtn?.textContent;
  if (saveBtn) { saveBtn.disabled = true; saveBtn.textContent = 'Saving…'; }

  try {
    const commPct = parseFloat(document.getElementById('sf-comm-pct')?.value) || null;

    const pSale = {
      company_id:        cid,
      unit_id:           unitId,
      client_id:         clientId,
      agent_id:          agentId,
      sale_date:         saleDate,
      price_per_sqft:    pSqft,
      area_sqft:         area,
      discount:          discount,
      down_payment:      down,
      installment_count: _salSchedule.filter(r => r.installment_type !== 'down_payment').length,
      notes:             notes,
      created_by:        S.userId || null,
      commission_rate:   commPct
    };

    // RPC validates sum(ALL installments) === net_amount (booking rows now included in DB)
    const { data, error } = await supabase.rpc('create_sale_with_schedule', {
      p_sale:         pSale,
      p_installments: _salSchedule
    });

    if (error) throw error;
    if (!data?.success) throw new Error(data?.error || 'Unknown error');

    // Booking-rule exception parked for Admin sign-off (no sale_id yet — created on approval).
    if (data.status === 'pending_approval') {
      if (typeof refreshApprovalsBadge === 'function') refreshApprovalsBadge();
      toast('Sale submitted for Admin approval', 'ok');
      _salSchedule = []; _salBreachData = null; _salBreachApproval = null;
      nav('sales'); return;
    }

    // Save extended fields via direct update
    const extPatch = {
      sale_type_id:        document.getElementById('sf-sale-type')?.value || null,
      co_buyer_name:       document.getElementById('sf-cobuyer-name')?.value?.trim()   || null,
      co_buyer_cnic:       document.getElementById('sf-cobuyer-cnic')?.value?.trim()   || null,
      co_buyer_share_pct:  parseFloat(document.getElementById('sf-cobuyer-share')?.value) || null,
      nominee_name:        document.getElementById('sf-nominee-name')?.value?.trim()   || null,
      nominee_cnic:        document.getElementById('sf-nominee-cnic')?.value?.trim()   || null,
      nominee_relation:    document.getElementById('sf-nominee-relation')?.value?.trim()|| null,
      wht_amount:          parseAmt(document.getElementById('sf-wht')?.value),
      cvt_amount:          parseAmt(document.getElementById('sf-cvt')?.value),
      discount_approved_by:document.getElementById('sf-disc-approved-by')?.value?.trim()|| null,
      discount_notes:      document.getElementById('sf-disc-notes')?.value?.trim()     || null,
    };
    if (_salBreachApproval && _salBreachData) {
      extPatch.delivery_breach       = true;
      extPatch.breach_months         = _salBreachData.breachMonths;
      extPatch.breach_reason_type    = _salBreachApproval.reasonType;
      extPatch.breach_reason_detail  = _salBreachApproval.reasonDetail;
      extPatch.breach_approved_by    = _salBreachApproval.approvedBy;
      extPatch.breach_approval_ref   = _salBreachApproval.approvalRef;
      extPatch.breach_approved_at    = _salBreachApproval.approvedAt;
    }
    // Two-phase write: the sale + schedule are committed atomically by the RPC
    // above. The extended fields (co-buyer / nominee / WHT-CVT / discount &
    // breach approval) are a SECOND update. We cannot client-side roll back the
    // committed sale (no reversible delete RPC; the sale_number + unit-Sold flag
    // are already set), so if the second write fails we DON'T silently report
    // success — we tell the user the core sale exists but the extra details did
    // not save, and point them to Edit Sale to re-enter them.
    // (Proper fix = fold these fields into create_sale_with_schedule so it's one
    //  transaction — tracked with the project_id/RPC hardening.)
    let extError = '';
    const hasExt = Object.values(extPatch).some(v => v !== null && v !== 0 && v !== false);
    if (data.sale_id && hasExt) {
      const extRes = await supabase.rpc('edit_sale', { p_sale_id: data.sale_id, p_company_id: S.cid, p_data: extPatch });
      if (extRes.error || !extRes.data?.success) {
        extError = extRes.error?.message || extRes.data?.error || 'unknown error';
      }
    }

    _salSchedule = [];
    _salBreachData = null;
    _salBreachApproval = null;
    await loadUnitsCache(cid);
    await _salLoadAll();

    if (extError) {
      toast(`Sale ${data.sale_number} created — but the extra details (co-buyer / tax / approval) failed to save (${extError}). Open the sale and use Edit to re-enter them.`, 'warn');
      // Land on the new sale's detail page so the user can immediately fix it.
      if (data.sale_id) { openSaleDetail(data.sale_id); return; }
    } else {
      toast(`Sale ${data.sale_number} created`, 'ok');
    }
    nav('sales');
  } catch(e) {
    toast('Save failed: ' + e.message, 'err');
    if (saveBtn) { saveBtn.disabled = false; saveBtn.textContent = origTxt; }
  }
}

// ══ PRINT SALES LIST ══════════════════════════════════════════════════

function printSalesList() {
  const sales = _salesCache || [];
  const filters = [];
  if (_salSearch) filters.push(`Search: "${_salSearch}"`);
  if (_salStatus) filters.push(`Status: ${_salStatus}`);

  const totalNet = sales.reduce((a, s) => a + Number(s.net_amount || 0), 0);
  const totalRem = sales.reduce((a, s) => a + Math.max(0, Number(s.net_amount||0) - Number(s.total_collected||0)), 0);

  const w = _pw('Sales List — Nexunova RMS', _pCSS('A4 landscape'));
  if (!w) return;
  w.document.write(`
    ${_lh('SALES LIST')}
    <h2 style="font-size:17px;font-weight:700;margin:0 0 4px">Sales</h2>
    <p style="font-size:11px;color:#555;margin:0 0 ${filters.length ? '6' : '14'}px">
      ${sales.length} sale${sales.length !== 1 ? 's' : ''} &nbsp;·&nbsp; Printed: ${new Date().toLocaleDateString('en-IN',{day:'2-digit',month:'short',year:'numeric'})}
    </p>
    ${filters.length ? `<p style="font-size:11px;color:#666;background:#f5f7fa;padding:5px 10px;border-radius:4px;margin-bottom:14px">
      Filters: ${filters.join(' &nbsp;|&nbsp; ')}
    </p>` : ''}
    <table>
      <thead><tr>
        <th>Sale #</th>
        <th>Unit</th>
        <th>Project</th>
        <th>Client</th>
        <th>Agent</th>
        <th>Sale Date</th>
        <th style="text-align:right">Net Amount</th>
        <th style="text-align:right">Remaining</th>
        <th>Status</th>
      </tr></thead>
      <tbody>
        ${sales.map(s => `<tr>
          <td style="font-family:monospace;font-size:10px;font-weight:700;color:#4f46e5">${s.sale_number || '—'}</td>
          <td style="font-weight:600">${s.unit_no || '—'}</td>
          <td style="font-size:10px;color:#666">${s.project_name || '—'}</td>
          <td>${s.client_name || '—'}</td>
          <td style="font-size:10px;color:#666">${s.agent_name || '—'}</td>
          <td style="white-space:nowrap">${s.sale_date ? new Date(s.sale_date).toLocaleDateString('en-IN',{day:'2-digit',month:'short',year:'numeric'}) : '—'}</td>
          <td style="text-align:right;font-weight:700">PKR ${Number(s.net_amount||0).toLocaleString('en-US')}</td>
          <td style="text-align:right;color:${Math.max(0,Number(s.net_amount||0)-Number(s.total_collected||0))>0?'#b45309':'#16a34a'};font-weight:600">PKR ${Math.max(0,Number(s.net_amount||0)-Number(s.total_collected||0)).toLocaleString('en-US')}</td>
          <td>${s.status || '—'}</td>
        </tr>`).join('')}
      </tbody>
      <tfoot><tr>
        <td colspan="6" style="font-weight:700;color:#1E2D47">Total: ${sales.length} sales</td>
        <td style="text-align:right;font-weight:700">PKR ${Number(totalNet).toLocaleString('en-US')}</td>
        <td style="text-align:right;font-weight:700;color:#b45309">PKR ${Number(totalRem).toLocaleString('en-US')}</td>
        <td></td>
      </tr></tfoot>
    </table>
  `);
  _pclose(w);
}

// ══ EXPORT SALES → EXCEL (SheetJS) ═════════════════════════════════════
// Exports the currently-loaded/filtered sales list. Amounts are raw numbers
// (so Excel can sum/sort); column headers carry the PKR unit.
async function exportSalesExcel() { await window.ensureXLSX();
  if (typeof XLSX === 'undefined') { toast('Excel library not loaded', 'warn'); return; }
  const sales = _salesCache || [];
  if (!sales.length) { toast('No sales to export', 'warn'); return; }

  const rows = sales.map(s => {
    const net  = Number(s.net_amount || 0);
    const total = Number(s.total_amount != null ? s.total_amount : net);
    const paid = Number(s.total_collected || 0);
    const rem  = Math.max(0, net - paid);
    return {
      'Sale ID':            s.sale_number || '',
      'Client Name':        s.client_name || '',
      'Unit':               s.unit_no || '',
      'Project':            s.project_name || '',
      'Sale Date':          s.sale_date || '',
      'Total Amount (PKR)': total,
      'Paid Amount (PKR)':  paid,
      'Remaining (PKR)':    rem,
      'Status':             s.status || ''
    };
  });

  const ws = XLSX.utils.json_to_sheet(rows);
  ws['!cols'] = [{wch:16},{wch:26},{wch:12},{wch:22},{wch:12},{wch:18},{wch:18},{wch:16},{wch:12}];
  xlsxWesternNumFmt(ws);
  const wb = XLSX.utils.book_new();
  XLSX.utils.book_append_sheet(wb, ws, 'Sales');
  const d = (typeof td === 'function' ? td() : new Date().toISOString().slice(0,10));
  XLSX.writeFile(wb, 'Nexunova_Sales_' + d + '.xlsx');
  if (typeof toast === 'function') toast(`Exported ${rows.length} sale${rows.length !== 1 ? 's' : ''} to Excel`, 'ok');
}

// ══ SALE DETAIL PAGE ══════════════════════════════════════════════════

function openSaleDetail(id) { _salId = id; nav('salesdetail'); }

// Warmth-kit bridge for the Sale Detail page — flattens the legacy glass/3D cards
// (heavy 8/32 shadow + backdrop-blur + the gradient "sweep" ::before) into flat
// nx-card-style surfaces, and remaps the legacy --t*/--brand/--line tokens onto the
// --fk-* kit palette, so the page matches the rest of the reskinned app. Scoped to
// #pg-salesdetail, zero markup change (same pattern as the batch-5/6 CSS bridges).
function _salDetailWarmCSS() {
  return '<style>' +
    '#pg-salesdetail .sd-mono{font-family:ui-monospace,SFMono-Regular,Menlo,monospace}' +
    // ── strict type scale (one place) ──
    '#pg-salesdetail .sd-title{font-size:22px;font-weight:600;color:var(--fk-text);margin:0;line-height:1.15;letter-spacing:-.01em}' +
    '#pg-salesdetail .sd-meta{font-size:12.5px;color:var(--fk-text-muted);margin-top:5px}' +
    '#pg-salesdetail .sd-heronum{font-size:28px;font-weight:600;color:var(--fk-text);letter-spacing:-.015em;line-height:1.05}' +
    '#pg-salesdetail .sd-cap{font-size:12.5px;color:var(--fk-text-muted);margin-top:8px}' +
    '#pg-salesdetail .sd-fact-l{font-size:10.5px;font-weight:600;letter-spacing:.05em;text-transform:uppercase;color:var(--fk-text-muted)}' +
    '#pg-salesdetail .sd-fact-v{font-size:14px;font-weight:600;color:var(--fk-text);margin-top:1px}' +
    '#pg-salesdetail .sd-kv{display:flex;justify-content:space-between;align-items:baseline;gap:14px;padding:8px 0;border-bottom:1px solid var(--fk-border);font-size:13px}' +
    '#pg-salesdetail .sd-kv:last-child{border-bottom:none}' +
    '#pg-salesdetail .sd-kv-l{color:var(--fk-text-muted);flex-shrink:0}' +
    '#pg-salesdetail .sd-kv-r{color:var(--fk-text);font-weight:500;text-align:right;word-break:break-word}' +
    '#pg-salesdetail .sd-ops-row{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:12px 0;border-bottom:1px solid var(--fk-border)}' +
    '#pg-salesdetail .sd-ops-row:last-child{border-bottom:none}' +
    '#pg-salesdetail .sd-ops-t{font-size:13px;font-weight:500;color:var(--fk-text)}' +
    '#pg-salesdetail .sd-ops-s{font-size:11.5px;color:var(--fk-text-muted);margin-top:2px}' +
    // ── responsive info columns (full-width tables sit below) ──
    '#pg-salesdetail .sd-cols{display:grid;grid-template-columns:1fr 1fr;gap:var(--fk-sp-4);align-items:start}' +
    '#pg-salesdetail .sd-col{display:flex;flex-direction:column;gap:var(--fk-sp-4);min-width:0}' +
    '@media(max-width:900px){#pg-salesdetail .sd-cols{grid-template-columns:1fr}}' +
    // ── embedded Account Statement "paper" (mirrors #pg-statements .stmt-paper) ──
    '#pg-salesdetail .sd-stmt-paper{background:#fff;color:#1a1a1a;border:1px solid var(--fk-border);border-radius:8px;padding:18px 20px;overflow-x:auto}' +
    '#pg-salesdetail .sd-stmt-paper .doc-title{font-size:16px;font-weight:700;color:#1E2D47;margin-bottom:6px;border-bottom:2px solid #1E2D47;padding-bottom:5px}' +
    '#pg-salesdetail .sd-stmt-paper .sec-title{font-size:11px;font-weight:700;text-transform:uppercase;letter-spacing:.5px;color:#1E2D47;margin:16px 0 6px;border-bottom:1px solid #ddd;padding-bottom:3px}' +
    '#pg-salesdetail .sd-stmt-paper .info-grid{display:grid;grid-template-columns:1fr 1fr;gap:2px 22px;margin-bottom:6px}' +
    '#pg-salesdetail .sd-stmt-paper .ig-item{display:flex;justify-content:space-between;gap:10px;font-size:11.5px;padding:4px 0;border-bottom:1px dotted #e5e7eb}' +
    '#pg-salesdetail .sd-stmt-paper .ig-lbl{color:#666}' +
    '#pg-salesdetail .sd-stmt-paper .ig-val{font-weight:600;color:#1a1a1a;text-align:right}' +
    '#pg-salesdetail .sd-stmt-paper table{width:100%;border-collapse:collapse;margin:4px 0 10px;font-size:11.5px;font-variant-numeric:tabular-nums}' +
    '#pg-salesdetail .sd-stmt-paper th{background:#f3f4f6;text-align:left;padding:7px 9px;border-bottom:2px solid #ccc;font-size:10px;text-transform:uppercase;letter-spacing:.3px;color:#444}' +
    '#pg-salesdetail .sd-stmt-paper td{padding:6px 9px;border-bottom:1px solid #eee;vertical-align:top}' +
  '</style>';
}

// Fill the embedded Account Statement card (DR/CR ledger) for this unit.
// Reuses _stmtData/_stmtBody from print.js so screen + print stay identical.
async function _salLoadStatement(ref, unitId) {
  const host = document.getElementById('sd-stmt-body');
  if (!host) return;
  const msg = t => `<div style="padding:22px;text-align:center;color:var(--fk-text-muted);font-size:13px">${t}</div>`;
  if (!ref) { host.innerHTML = msg('No client linked to this sale.'); return; }
  if (typeof _stmtData !== 'function' || typeof _stmtBody !== 'function') { host.innerHTML = msg('Statement view unavailable.'); return; }
  try {
    const data = await _stmtData(ref, unitId);
    if (!data) { host.innerHTML = msg('No statement data for this unit yet.'); return; }
    host.innerHTML = '<div class="sd-stmt-paper">' + _stmtBody(data) + '</div>';
  } catch (e) {
    host.innerHTML = msg('Could not load statement: ' + esc(e.message || String(e)));
  }
}

async function rSaleDetail() {
  const pg = document.getElementById('pg-salesdetail');
  if (!pg) return;
  if (!_salId) { nav('sales'); return; }

  pg.innerHTML = `<div class="ani"><div class="empty"><div class="ei"><svg width="32" height="32" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24" style="animation:rops-spin 0.8s linear infinite;opacity:.4"><path d="M12 2v4M12 18v4M4.93 4.93l2.83 2.83M16.24 16.24l2.83 2.83M2 12h4M18 12h4M4.93 19.07l2.83-2.83M16.24 7.76l2.83-2.83" stroke-linecap="round"/></svg></div><div class="et">Loading sale…</div></div></div>`;

  try {
    const [detailRes, docsAmendsRes] = await Promise.all([
      supabase.rpc('get_sale_detail', { p_sale_id: _salId, p_company_id: S.cid }),
      supabase.rpc('get_sale_documents_amendments', { p_sale_id: _salId, p_company_id: S.cid })
    ]);
    if (detailRes.error) throw detailRes.error;
    if (!detailRes.data || !detailRes.data.success) throw new Error(detailRes.data?.error || 'Sale not found');

    const d = { ...detailRes.data.sale, installments: detailRes.data.installments || [] };
    const docs = docsAmendsRes.data?.documents || [];
    const amendments = docsAmendsRes.data?.amendments || [];
    // full client row (to_jsonb surfaces all doc URLs incl. nominee CNIC images)
    let client = null;
    if (d.client_id) {
      try { const r = await supabase.rpc('get_client_by_id', { p_id: d.client_id, p_company_id: S.cid });
            if (!r.error && r.data) client = r.data; } catch (e) { /* blank docs card */ }
    }
    _renderSaleDetail(d, docs, amendments, client);
  } catch(e) {
    pg.innerHTML = `<div class="ani">
      <div style="margin-bottom:12px"><button class="bk" onclick="nav('sales')">← Back to Sales</button></div>
      <div class="card"><div class="empty"><div class="ei"><svg width="32" height="32" fill="none" stroke="#D1D5DB" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/><line x1="15" y1="9" x2="9" y2="15"/><line x1="9" y1="9" x2="15" y2="15"/></svg></div><div class="et">Failed to load</div><div class="es">${esc(e.message)}</div></div></div>
    </div>`;
  }
}

function _renderSaleDetail(d, docs, amendments, client) {
  docs = docs || [];
  amendments = amendments || [];
  const rawInst = Array.isArray(d.installments) ? d.installments : [];
  _salCurrentDetail = d;
  const pg  = document.getElementById('pg-salesdetail');
  const isA = S.role === 'admin' || S.role === 'owner';
  const isR = S.role === 'recovery' || S.role === 'recovery_officer';
  const inst = rawInst;

  // Balance derives from Σ installments paid (sales.remaining_amount is inconsistent
  // across the imported-KBH vs 5-step cohorts — see binding note #1).
  const totalPaid = rawInst.reduce((s, i) => s + Number(i.amount_paid || 0), 0);
  const remaining = Math.max(0, Number(d.net_amount || 0) - totalPaid);
  const recovPct  = Number(d.net_amount) > 0 ? Math.min(100, Math.round(totalPaid / Number(d.net_amount) * 100)) : 0;
  const cmp = n => { n = Number(n || 0); const a = Math.abs(n), s = n < 0 ? '-' : ''; if (a >= 1e9) return s + (a / 1e9).toFixed(2) + 'B'; if (a >= 1e6) return s + (a / 1e6).toFixed(2) + 'M'; if (a >= 1e3) return s + Math.round(a / 1e3) + 'K'; return s + Math.round(a); };
  const kv = (l, v) => v ? `<div class="sd-kv"><span class="sd-kv-l">${l}</span><span class="sd-kv-r">${v}</span></div>` : '';
  const saleStBadge = () => { const m = { active:['Active','success'], cancelled:['Cancelled','danger'], completed:['Completed','info'], transferred:['Transferred','warning'] }; const x = m[d.status] || [String(d.status || '—'), '']; return NX.badge(x[0], x[1]); };

  // ── Schedule table rows — the PURE contractual schedule fixed at sale time.
  // No receivings / paid / overdue here — that picture lives in the Account
  // Statement (DR/CR ledger) card below. This is strictly the agreed plan.
  let runTotal = 0;
  const pendingInstOpts = rawInst.filter(r => r.installment_number > 0 && r.status !== 'paid')
    .map(r => `<option value="${inst.indexOf(r)}">${_ordinal(r.installment_number)} Installment · PKR ${fM(r.amount_due)} · Due ${fD(r.due_date)}</option>`).join('');
  const schedRows = inst.map((ins, idx) => {
    runTotal += Number(ins.amount_due || 0);
    const isBooking = ins.installment_type === 'down_payment' || ins.installment_number === 0;
    const instN = Number(ins.installment_number || 0);
    const demandBtn = !isBooking ? `<button class="nx-btn nx-btn--ghost nx-btn--sm nx-btn--icon" title="Demand notice" onclick="printDemandNotice(${idx})">${NX.icon('megaphone', 13)}</button>` : '';
    const editBtn = isA && ins.id ? `<button class="nx-btn nx-btn--ghost nx-btn--sm nx-btn--icon" title="Edit installment" onclick="openInstEditModal('${ins.id}')">${NX.icon('pencil', 13)}</button>` : '';
    return [
      `<span style="color:var(--fk-text-muted)">${isBooking ? '—' : instN}</span>`,
      `<span style="font-weight:${isBooking ? 600 : 400};color:${isBooking ? 'var(--fk-primary)' : 'var(--fk-text)'}">${esc(ins.notes || (isBooking ? 'BOOKING' : _ordinal(instN) + ' Installment'))}</span>`,
      fD(ins.due_date),
      fMF(ins.amount_due),
      `<span style="color:var(--fk-text-muted)">${fMF(runTotal)}</span>`,
      `<span style="display:inline-flex;gap:4px;justify-content:flex-end;white-space:nowrap">${demandBtn}${editBtn}</span>`
    ];
  });
  const schedInner = inst.length
    ? NX.table({ cols: [{ label:'#', width:'40px' }, { label:'Particulars' }, { label:'Due Date' }, { label:'Amount', num:true }, { label:'Cumulative', num:true }, { label:'', width:'84px' }], rows: schedRows, flush: true })
    : NX.empty({ icon:'calendar', message:'No installments on this sale.' });

  const aTypeLbl = t => ({ price_change:'Price Change', schedule_change:'Schedule Change', discount_change:'Discount Change', agent_change:'Agent Change', other:'Other' }[t] || t || '—');

  // ── Documents ──
  const docsInner = (docs.length === 0
    ? `<div style="font-size:13px;color:var(--fk-text-muted);padding:4px 0">No documents uploaded yet.</div>`
    : docs.map(doc => {
        const isImg = /\.(jpg|jpeg|png|gif|webp)$/i.test(doc.document_url);
        return `<div style="display:flex;align-items:center;gap:10px;padding:9px 0;border-bottom:1px solid var(--fk-border)">
          <span style="color:var(--fk-primary);flex-shrink:0">${NX.icon(isImg ? 'image' : 'file-text', 16)}</span>
          <div style="flex:1;min-width:0">
            <div style="font-size:13px;font-weight:500;color:var(--fk-text);overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(doc.document_name)}</div>
            <div style="font-size:11px;color:var(--fk-text-muted)">${esc(doc.document_type)} · ${fD(doc.uploaded_at ? doc.uploaded_at.slice(0,10) : '')}</div>
          </div>
          <a href="${esc(doc.document_url)}" target="_blank" class="nx-btn nx-btn--ghost nx-btn--sm">View</a>
          ${isA ? `<button class="nx-btn nx-btn--danger-soft nx-btn--sm nx-btn--icon" title="Delete" onclick="deleteSaleDoc('${doc.id}')">${NX.icon('trash-2', 13)}</button>` : ''}
        </div>`;
      }).join(''))
    + (isA ? `<label style="display:flex;align-items:center;gap:8px;padding:10px 14px;margin-top:12px;background:var(--fk-bg-subtle);border:1.5px dashed var(--fk-border);border-radius:10px;font-size:12.5px;font-weight:500;cursor:pointer;color:var(--fk-text-muted)">${NX.icon('upload', 14)} Attach document<input type="file" accept="image/jpeg,image/png,application/pdf" style="display:none" onchange="uploadSaleDoc(this,'${d.id}')"></label>` : '');

  // ── Amendments ──
  const amendInner = amendments.length === 0
    ? NX.empty({ icon:'file-text', message:'No amendments recorded.' })
    : NX.table({ cols: [{ label:'Type' }, { label:'Description' }, { label:'Reason' }, { label:'By' }, { label:'Date' }, { label:'', width:'46px' }],
        rows: amendments.map(a => [
          `<span style="font-weight:600;white-space:nowrap">${aTypeLbl(a.amendment_type)}</span>`,
          esc(a.description || '—'),
          `<span style="color:var(--fk-text-muted)">${esc(a.reason || '—')}</span>`,
          `<span style="color:var(--fk-text-muted);white-space:nowrap">${esc(a.amended_by || '—')}</span>`,
          `<span style="color:var(--fk-text-muted);white-space:nowrap">${fD(a.amended_at ? a.amended_at.slice(0,10) : '')}</span>`,
          isA ? `<button class="nx-btn nx-btn--danger-soft nx-btn--sm nx-btn--icon" title="Delete" onclick="deleteSaleAmendment('${a.id}')">${NX.icon('trash-2', 13)}</button>` : ''
        ]), flush: true });

  // ── Actions: primary live in the header; documents/reports grouped in a toolbar ──
  const B = (label, opts) => NX.button(label, opts);
  const headerActions = ''
    + (d.status !== 'cancelled' ? B('Record Payment', { variant:'primary', size:'sm', icon:'hand-coins', onclick:`nav('addpayment','${d.unit_id}')` }) : '')
    + ((isA || isR) ? B('Edit', { variant:'secondary', size:'sm', icon:'pencil', onclick:`openSaleEdit('${d.id}')` }) : '');
  const tbDiv = '<span aria-hidden="true" style="width:1px;align-self:stretch;background:var(--fk-border);margin:3px 5px"></span>';
  const moreBtns = (isA && typeof openAuditHistory === 'function' ? B('History', { variant:'ghost', size:'sm', icon:'history', onclick:`openAuditHistory('sales','${d.id}','Sale History: ${esc(d.sale_number || '')}')` }) : '')
    + (d.status !== 'cancelled' && typeof plOpenCreate === 'function' ? B('Payment Link', { variant:'ghost', size:'sm', icon:'handshake', onclick:`plOpenCreate(null,'${d.client_id}','${d.id}')` }) : '');
  // Slim cross-reference row only — every printable doc/letter now lives in the
  // single "Documents, Letters & Operations" card (no more toolbar duplication).
  const toolbar = '<div class="no-p" style="display:flex;align-items:center;gap:7px;flex-wrap:wrap;margin-bottom:var(--fk-sp-5)">'
    + B('Unit Statement', { variant:'ghost', size:'sm', icon:'list', onclick:"nav('reports');setTimeout(function(){if(typeof openRptViewer==='function')openRptViewer('unit_statement')},300)" })
    + B('Client Ledger', { variant:'ghost', size:'sm', icon:'wallet', onclick:"nav('reports');setTimeout(function(){if(typeof openRptViewer==='function')openRptViewer('client_ledger')},300)" })
    + (moreBtns ? tbDiv + moreBtns : '')
    + '</div>';

  // ── Banners ──
  let banners = '';
  if (d.status === 'cancelled') banners += NX.banner('Sale cancelled' + (d.cancellation_date ? ' — ' + fD(d.cancellation_date) : '') + (d.cancellation_reason ? ' · ' + d.cancellation_reason : ''), 'danger');
  if (d.delivery_breach) banners += '<div style="margin-top:8px">' + NX.banner('Delivery date breach — approved' + (d.breach_months ? ' · ' + d.breach_months + ' month' + (d.breach_months !== 1 ? 's' : '') : '') + (d.breach_approved_by ? ' · by ' + d.breach_approved_by : '') + (d.breach_approval_ref ? ' · ref ' + d.breach_approval_ref : ''), 'warn') + '</div>';
  if (banners) banners = '<div style="margin-bottom:var(--fk-sp-4)">' + banners + '</div>';

  // ── Identity header + hero (single money picture) ──
  const heroTip = 'Net = contract value (gross − discount). Balance = Net − Σ installments paid. Collected + Remaining = Net.';
  const subline = [d.unit_no ? 'Unit ' + esc(d.unit_no) : '', d.project_name ? esc(d.project_name) : '', d.agent_name ? 'Agent: ' + esc(d.agent_name) : ''].filter(Boolean).join('  ·  ');

  const header = `<div style="display:flex;align-items:flex-start;justify-content:space-between;gap:16px;flex-wrap:wrap;margin-bottom:var(--fk-sp-4)">
    <div style="display:flex;align-items:flex-start;gap:13px;min-width:0">
      ${NX.ichip('file-text', '', { size:'lg' })}
      <div style="min-width:0">
        <div style="display:flex;align-items:center;gap:10px;flex-wrap:wrap">
          <h1 class="sd-title">${esc(d.client_name || 'Unknown Client')}</h1>
          ${saleStBadge()}
          ${d.co_buyer_name ? NX.badge('Joint owner', 'info') : ''}
        </div>
        <div class="sd-meta"><span class="sd-mono" style="color:var(--fk-primary);font-weight:600">${esc(d.sale_number || '—')}</span>${subline ? '  ·  ' + subline : ''}</div>
      </div>
    </div>
    ${headerActions ? `<div style="display:flex;gap:8px;flex-shrink:0;align-items:center">${headerActions}</div>` : ''}
  </div>`;

  const fact = (l, v) => `<div><div class="sd-fact-l">${l}</div><div class="sd-fact-v">${v}</div></div>`;
  const hero = NX.card(
    `<div style="display:grid;grid-template-columns:1.55fr 1fr;gap:var(--fk-sp-6);align-items:center">
      <div style="min-width:0">
        <div class="nx-kpi-label" style="display:flex;align-items:center">Net contract value${NX.infoTip(heroTip)}</div>
        <div class="sd-heronum" style="margin-top:6px">${fMF(d.net_amount)}</div>
        <div class="sd-cap"><b style="color:${recovPct >= 100 ? 'var(--fk-success)' : 'var(--fk-primary)'};font-weight:600">${recovPct}%</b> of the contract value recovered</div>
        <div style="margin-top:14px">${NX.journeybar({ height:10, segments:[{ value:totalPaid, tone:'primary', label:'Collected', amount:fMF(totalPaid) }, { value:remaining, tone:'muted', label:'Remaining', amount:fMF(remaining) }] })}</div>
      </div>
      <div style="border-left:1px solid var(--fk-border);padding-left:var(--fk-sp-6);display:grid;grid-template-columns:1fr 1fr;gap:14px 16px">
        ${fact('Down payment', fMF(d.down_payment))}
        ${fact('Total price', fMF(d.total_amount))}
        ${fact('Discount', d.discount > 0 ? fMF(d.discount) : '—')}
        ${fact('Sale date', fD(d.sale_date))}
      </div>
    </div>`, { class:'nx-rise' });

  // ── Sale Info ──
  // Down payment / Total / Discount / Sale date already headline the hero — keep
  // this card to the details the hero does NOT show (no duplication).
  const saleInfo = NX.card(
    kv('Sale number', `<span class="sd-mono" style="color:var(--fk-primary)">${esc(d.sale_number)}</span>`)
    + kv('Price / sq ft', fMF(d.price_per_sqft))
    + kv('Area', d.area_sqft ? fM(d.area_sqft) + ' sq ft' : '')
    + kv('Installments', d.installment_count ? d.installment_count + ' installments' : '')
    + kv('Sales agent / dealer', d.agent_name ? esc(d.agent_name) : '')
    + kv('Commission %', d.commission_rate ? Number(d.commission_rate) + '%  ·  est. ' + fMF(Math.round(Number(d.net_amount || 0) * Number(d.commission_rate) / 100)) : '')
    + kv('Commission note', d.commission_notes ? esc(d.commission_notes) : '')
    + (d.discount > 0 && d.discount_approved_by ? kv('Discount approved by', esc(d.discount_approved_by)) : '')
    + (d.discount > 0 && d.discount_notes ? kv('Discount notes', esc(d.discount_notes)) : '')
    + kv('Notes', d.notes ? esc(d.notes) : ''),
    { header:{ icon:'info', title:'Sale Information' } });

  // ── Co-buyer & Nominee ──
  const cobuyer = (d.co_buyer_name || d.nominee_name) ? NX.card(
    (d.co_buyer_name ? '<div class="nx-kpi-label" style="margin-bottom:4px">Co-buyer / Joint owner</div>'
      + kv('Name', esc(d.co_buyer_name)) + kv('CNIC', d.co_buyer_cnic ? `<span class="sd-mono">${esc(d.co_buyer_cnic)}</span>` : '') + kv('Share', d.co_buyer_share_pct ? d.co_buyer_share_pct + '%' : '') : '')
    + (d.co_buyer_name && d.nominee_name ? '<div style="height:12px"></div>' : '')
    + (d.nominee_name ? '<div class="nx-kpi-label" style="margin-bottom:4px">Nominee (legal heir)</div>'
      + kv('Name', esc(d.nominee_name)) + kv('CNIC', d.nominee_cnic ? `<span class="sd-mono">${esc(d.nominee_cnic)}</span>` : '') + kv('Relation', d.nominee_relation ? esc(d.nominee_relation) : '') : ''),
    { header:{ icon:'users', title:'Co-buyer & Nominee' } }) : '';

  // ── WHT / CVT ──
  const tax = (Number(d.wht_amount) > 0 || Number(d.cvt_amount) > 0) ? NX.card(
    kv('Withholding Tax (WHT)', fMF(d.wht_amount)) + kv('Capital Value Tax (CVT)', fMF(d.cvt_amount)) + kv('Total tax', fMF(Number(d.wht_amount || 0) + Number(d.cvt_amount || 0))),
    { header:{ icon:'banknote', title:'Taxes (WHT / CVT)' } }) : '';

  const docsCard = NX.card(docsInner, { header:{ icon:'file-text', title:'Documents', sub: docs.length + ' file' + (docs.length !== 1 ? 's' : '') } });

  // ── Client & Nominee Documents (KYC images saved with the client) ──
  const kycCard = (() => {
    const cl = client || {};
    const items = [
      ['Client photo',         cl.client_photo_url,            'photo'],
      ['Client CNIC — front',  cl.cnic_front_url,              'card'],
      ['Client CNIC — back',   cl.cnic_back_url,               'card'],
      ['Nominee photo',        cl.next_of_kin_photo_url,       'photo'],
      ['Nominee CNIC — front', cl.next_of_kin_cnic_front_url,  'card'],
      ['Nominee CNIC — back',  cl.next_of_kin_cnic_back_url,   'card'],
    ].filter(x => x[1]);
    if (!items.length) return '';
    const doc = (label, url, kind) => {
      const ar = kind === 'photo' ? '3 / 4' : '1.585 / 1';
      return `<div><div style="font-size:11px;font-weight:600;color:var(--fk-text-muted);margin-bottom:5px">${label}</div>
        <a href="${esc(url)}" target="_blank" rel="noopener" style="display:block;text-decoration:none"><div style="aspect-ratio:${ar};background:var(--fk-bg-subtle);border:1px solid var(--fk-border);border-radius:10px;overflow:hidden;display:grid;place-items:center"><img src="${esc(url)}" style="width:100%;height:100%;object-fit:contain"></div></a></div>`;
    };
    return NX.card(
      `<div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:12px">${items.map(x => doc(x[0], x[1], x[2])).join('')}</div>`,
      { header:{ icon:'id-card', title:'Client & Nominee Documents', sub: items.length + ' file' + (items.length !== 1 ? 's' : '') } });
  })();

  const schedCard = NX.card(schedInner, { flush: true, header:{ icon:'calendar', title:'Payment Schedule', sub: 'Fixed at sale · ' + inst.length + ' row' + (inst.length !== 1 ? 's' : ''), actions: ((isA && d.status !== 'cancelled') ? NX.button('Edit Schedule', { variant:'secondary', size:'sm', icon:'pencil', onclick:'openScheduleEditor()' }) : '') + NX.button('Print', { variant:'ghost', size:'sm', icon:'printer', onclick:'_salPrintScheduleFromDetail()' }) } });

  // ── Account Statement (DR/CR ledger) — embedded per-unit, async-filled.
  // This is the receivings-vs-dues picture; the schedule above stays pure.
  const stmtCard = NX.card(
    '<div id="sd-stmt-body"><div style="padding:22px;text-align:center;color:var(--fk-text-muted);font-size:13px">Loading account statement…</div></div>',
    { header:{ icon:'wallet', title:'Account Statement', sub:'Schedule vs receivings — DR / CR ledger', actions: NX.button('Print', { variant:'ghost', size:'sm', icon:'printer', onclick:`printClientStatement('${d.client_id}','${d.unit_id}')` }) } });

  // ── Documents, Letters & Operations — ONE home for everything printable ──
  // (was split between a top toolbar and an admin-only card → consolidated here).
  const opRow = (title, sub, action) => `<div class="sd-ops-row"><div style="min-width:0"><div class="sd-ops-t">${title}</div><div class="sd-ops-s">${sub}</div></div><div style="flex-shrink:0;display:flex;gap:8px;align-items:center">${action}</div></div>`;
  const opDivider = '<div style="height:1px;background:var(--fk-border);margin:var(--fk-sp-2) 0"></div>';
  const ops = NX.card(
      opRow('Sale Detail', 'Full sale record print-out', NX.button('Print', { variant:'secondary', size:'sm', icon:'printer', onclick:'printSaleDetail()' }))
    + `<div class="sd-ops-row" style="flex-wrap:wrap"><div style="min-width:0"><div class="sd-ops-t">Application / Booking Form</div><div class="sd-ops-s">Booking form for the physical file</div></div><div style="display:flex;gap:8px;align-items:center"><select id="sd-appform-size" class="nx-select" style="width:auto;font-size:12px"><option value="Legal" selected>Legal</option><option value="A4">A4</option></select>${NX.button('Print', { variant:'secondary', size:'sm', icon:'printer', onclick:'printApplicationForm()' })}</div></div>`
    + opRow('Sale Agreement', 'Formal sale agreement document', NX.button('Open', { variant:'secondary', size:'sm', icon:'file-text', onclick:`openAgreementReport('${d.id}')` }))
    + opRow('Payment Schedule', 'Full installment schedule', NX.button('Open', { variant:'secondary', size:'sm', icon:'calendar', onclick:`openScheduleReport('${d.id}')` }))
    + `<div class="sd-ops-row" style="flex-wrap:wrap"><div style="min-width:0"><div class="sd-ops-t">Demand Notice</div><div class="sd-ops-s">For a specific overdue installment</div></div><div style="display:flex;gap:8px;align-items:center;flex:1;justify-content:flex-end;min-width:220px"><select id="sd-demand-inst" class="nx-select" style="flex:1;max-width:280px;font-size:12px">${pendingInstOpts || '<option value="">— No pending installments —</option>'}</select>${NX.button('Print', { variant:'secondary', size:'sm', icon:'printer', onclick:'printDemandNotice()' })}</div></div>`
    + opRow('Payment Statement', 'Outstanding balance view', NX.button('Print', { variant:'secondary', size:'sm', icon:'printer', onclick:'_salPrintPaymentStatement()' }))
    + (isA ? `<div class="sd-ops-row" style="flex-wrap:wrap"><div style="min-width:0"><div class="sd-ops-t">Provisional Allotment Letter</div><div class="sd-ops-s">Data only, for the pre-printed sheet (8.5&times;14.5in) &mdash; margins None, scale 100%</div></div><div style="display:flex;gap:8px;align-items:center"><select id="sd-allot-mode" class="nx-select" style="width:auto;font-size:12px"><option value="member" selected>Member Copy</option><option value="office">Office Copy</option><option value="both">Both copies</option><option value="full">Full letter (plain paper)</option></select>${NX.button('Print', { variant:'secondary', size:'sm', icon:'printer', onclick:'printAllotmentLetter()' })}</div></div>` : '')
    + (isA ? `<div class="sd-ops-row" style="flex-wrap:wrap"><div style="min-width:0"><div class="sd-ops-t">Possession Letter</div><div class="sd-ops-s">Unit handover document &mdash; enter the possession date</div></div><div style="display:flex;gap:8px;align-items:center"><input type="date" id="sd-poss-date" class="nx-input" style="width:auto;font-size:12px" title="Possession date">${NX.button('Print', { variant:'secondary', size:'sm', icon:'printer', onclick:'printPossessionLetter()' })}</div></div>` : '')
    + (isA ? opDivider + opRow('Log Amendment', 'Record a price or schedule change', NX.button('Log', { variant:'ghost', size:'sm', icon:'pencil', onclick:`openSaleAmendmentModal('${d.id}')` })) : '')
    + (isA && d.status !== 'cancelled' ? opRow('<span style="color:var(--fk-danger)">Cancel Unit</span>', 'Full cancellation — reverses the unit, agent commission &amp; logs the refund', NX.button('Cancel Unit', { variant:'danger-soft', size:'sm', icon:'x-circle', onclick:`nav('unitcancel','${d.unit_id}')` })) : '')
    + (isA && d.status === 'cancelled' ? '<div class="sd-ops-row" style="color:var(--fk-text-muted);font-style:italic;font-size:12px">This sale has been cancelled.</div>' : ''),
    { header:{ icon:'printer', title:'Documents, Letters & Operations' } });

  const amendCard = NX.card(amendInner, { flush: amendments.length > 0, header:{ icon:'file-text', title:'Amendment History', sub: amendments.length + ' record' + (amendments.length !== 1 ? 's' : '') } });

  pg.innerHTML = `<div class="ani">
    ${_salDetailWarmCSS()}
    <div id="sd-form-nav"></div>
    ${header}
    ${toolbar}
    ${banners}
    ${hero}
    <div class="sd-cols" style="margin-top:var(--fk-sp-4)">
      <div class="sd-col">${saleInfo}${cobuyer}${tax}</div>
      <div class="sd-col">${ops}${docsCard}</div>
    </div>
    ${kycCard ? `<div style="margin-top:var(--fk-sp-4)">${kycCard}</div>` : ''}
    <div style="margin-top:var(--fk-sp-4)">${schedCard}</div>
    <div style="margin-top:var(--fk-sp-4)">${stmtCard}</div>
    <div style="margin-top:var(--fk-sp-4)">${amendCard}</div>
  </div>`;
  if (typeof NX.animateCounts === 'function') NX.animateCounts(pg);
  _salLoadStatement(d.client_id, d.unit_id);

  // Mount the reusable form-nav bar (unchanged): all active sales (light projection).
  if (typeof mountFormNav === 'function') {
    mountFormNav({
      targetSel: '#sd-form-nav',
      entity:    'sale',
      dateField: 'sale_date',
      currentId: d.id,
      storageKey:'rms.fnav.sale',
      loadList: async () => {
        try {
          const { data } = await supabase.rpc('list_sales_for_fnav', { p_company_id: S.cid });
          return Array.isArray(data) ? data : [];
        } catch (e) { console.error('[fnav sale]', e); return []; }
      },
      openEntry: (id) => openSaleDetail(id),
      onEdit:    (id) => isA && openSaleEdit(id),
      onDelete:  async () => {
        if (typeof toast === 'function') toast('Use Cancel Sale (Operations) — sales are not hard-deleted.', 'warn');
      }
    });
  }
}

// ── Print payment statement (outstanding view) from sale detail ───
function _salPrintPaymentStatement() {
  const d = _salCurrentDetail;
  if (!d) { toast('No sale loaded', 'warn'); return; }

  const rawInst  = Array.isArray(d.installments) ? d.installments : [];
  const dpRow    = rawInst.find(r => r.installment_type === 'down_payment' || r.installment_number === 0);
  const instRows = rawInst.filter(r => Number(r.installment_number) > 0);

  const dpDue   = dpRow ? Number(dpRow.amount_due  || 0) : Number(d.down_payment || 0);
  const dpPaid  = dpRow ? Number(dpRow.amount_paid || 0) : 0;
  const dpOut   = Math.max(0, dpDue - dpPaid);
  const dpStat  = dpRow?.status || (dpPaid >= dpDue && dpDue > 0 ? 'paid' : 'pending');

  const data = {
    sale: {
      sale_number:   d.sale_number,
      client_name:   d.client_name,
      agent_name:    d.agent_name,
      unit_no:       d.unit_no,
      floor_label:   d.floor_label,
      unit_type:     d.unit_type,
      project_name:  d.project_name,
      area_sqft:     d.area_sqft,
      price_per_sqft:d.price_per_sqft,
      net_amount:    d.net_amount,
      sale_date:     d.sale_date,
      down_payment:  d.down_payment,
    },
    down_payment: {
      amount_due:  dpDue,
      amount_paid: dpPaid,
      outstanding: dpOut,
      status:      dpStat,
    },
    installments: instRows.map(r => ({
      installment_number: r.installment_number,
      installment_type:   r.installment_type || 'installment',
      notes:              r.notes,
      due_date:           r.due_date,
      amount_due:         Number(r.amount_due  || 0),
      amount_paid:        Number(r.amount_paid || 0),
      outstanding:        Math.max(0, Number(r.amount_due || 0) - Number(r.amount_paid || 0)),
      status:             r.status || 'pending',
    }))
  };

  printPaymentStatement(data);
}

// ══ EDIT SALE — FULL PAGE ══════════════════════════════════════════════

function openSaleEdit(id) { _salEditId = id; nav('editsale'); }

async function rEditSale() {
  const pg = document.getElementById('pg-editsale');
  if (!pg) return;
  if (!_salEditId) { nav('sales'); return; }

  pg.innerHTML = `<div class="ani"><div class="empty"><div class="ei"><svg width="32" height="32" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24" style="animation:rops-spin 0.8s linear infinite;opacity:.4"><path d="M12 2v4M12 18v4M4.93 4.93l2.83 2.83M16.24 16.24l2.83 2.83M2 12h4M18 12h4M4.93 19.07l2.83-2.83M16.24 7.76l2.83-2.83" stroke-linecap="round"/></svg></div><div class="et">Loading sale…</div></div></div>`;

  try {
    // Fetch sale + full installment data + agents
    const [editRes, agentRes] = await Promise.all([
      supabase.rpc('get_sale_for_edit', { p_sale_id: _salEditId, p_company_id: S.cid }),
      supabase.rpc('list_agents', { p_company_id: S.cid, p_search: null, p_status: 'active', p_sort: 'name' }),
    ]);

    if (editRes.error) throw editRes.error;
    if (!editRes.data?.success) throw new Error(editRes.data?.error || 'Sale not found');
    const d = editRes.data.sale;
    const instData = editRes.data.installments || [];
    const totalPaid = instData.reduce((s, i) => s + Number(i.amount_paid || 0), 0);
    window._salEditAgents = Array.isArray(agentRes.data) ? agentRes.data : [];
    window._salEditSchedule = instData.map(i => ({ ...i, _new: false, _deleted: false }));
    window._salEditNetAmount    = Number(d.net_amount    || 0);
    window._salEditOrigDiscount = Number(d.discount      || 0);
    window._salEditOrigPriceSqft= Number(d.price_per_sqft|| 0);
    window._salEditOrigArea     = Number(d.area_sqft     || 0);

    const clientOpts = (window._clientsCache || []).map(c =>
      `<option value="${c.id}" ${c.id === d.client_id ? 'selected' : ''}>${esc(c.fullName || 'Unnamed')}</option>`
    ).join('');
    const agentOpts = (window._salEditAgents).map(a =>
      `<option value="${a.id}" ${a.id === d.agent_id ? 'selected' : ''}>${esc(a.full_name || '?')}</option>`
    ).join('');

    // Unit label from units cache
    const unitRec = (window._unitsCache || []).find(u => u.id === d.unit_id);
    const projRec = unitRec ? (window._projectsCache || []).find(p => p.id === unitRec.projectId) : null;
    const unitLabel = unitRec
      ? `${unitRec.unitNo}${projRec ? ' — ' + projRec.name : ''}${unitRec.type ? ' (' + unitRec.type + ')' : ''}`
      : d.unit_id;

    const fmtV = n => Number(n || 0);

    pg.innerHTML = `<div class="ani">
      <div style="margin-bottom:14px" class="no-p">
        <button class="bk" onclick="nav('salesdetail')">← Back to Sale</button>
      </div>

      <!-- Form navigation bar (browse other sales) -->
      <div id="es-form-nav"></div>

      <div class="ph" style="margin-bottom:20px">
        <div class="ph-l"><h2>Edit Sale</h2><p style="font-family:monospace;font-size:12px">${esc(d.sale_number || '')}</p></div>
      </div>

      <!-- Sale Details -->
      <div class="card mb14">
        <div class="ch"><h3><svg width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><rect x="4" y="2" width="16" height="20" rx="2"/><path d="M9 22v-4h6v4"/><path d="M8 6h.01M16 6h.01M12 6h.01M12 10h.01M8 10h.01M16 10h.01M12 14h.01M8 14h.01M16 14h.01"/></svg>Sale Details</h3></div>
        <div class="cb">
          <div class="g2">
            <div class="fr">
              <label class="fl">Unit</label>
              <input class="inp-light" type="text" value="${esc(unitLabel)}" readonly style="opacity:.7;cursor:default">
              <div style="font-size:10px;color:var(--t3);margin-top:3px">Unit cannot be changed after sale</div>
            </div>
            <div class="fr">
              <label class="fl">Client <span class="req-star">*</span></label>
              <select id="ef-client" class="inp-light">
                <option value="">— Select Client —</option>${clientOpts}
              </select>
              <div id="e-ef-client" class="ferr"></div>
            </div>
          </div>
          <div class="g2">
            <div class="fr">
              <label class="fl">Agent <span style="opacity:.4">(optional)</span></label>
              <select id="ef-agent" class="inp-light">
                <option value="">— None —</option>${agentOpts}
              </select>
            </div>
            <div class="fr">
              <label class="fl">Sale Date <span class="req-star">*</span></label>
              <input id="ef-date" class="inp-light" type="date" value="${d.sale_date || ''}">
              <div id="e-ef-date" class="ferr"></div>
            </div>
          </div>
          <div class="g2">
            <div class="fr">
              <label class="fl">Sale type <span style="opacity:.45;font-size:10px">(installment / cash / adjustment / transfer)</span></label>
              <select id="ef-saletype" class="inp-light">${_salSaleTypeOptions(unitRec?.projectId, d.sale_type_id)}</select>
            </div>
          </div>
          <div class="g2">
            <div class="fr">
              <label class="fl">Agent Commission % <span style="opacity:.45;font-size:10px">(optional — on net amount)</span></label>
              <input id="ef-comm-pct" class="inp-light" type="number" min="0" max="100" step="0.01" placeholder="e.g. 2.5" value="${d.commission_rate != null ? fmtV(d.commission_rate) : ''}">
              <div id="ef-comm-amt" style="font-size:11px;color:var(--ok);margin-top:4px">${d.commission_rate ? 'Est. commission: PKR ' + Math.round(Number(d.net_amount||0)*Number(d.commission_rate)/100).toLocaleString('en-US') : ''}</div>
            </div>
          </div>
          <div class="g2">
            <div class="fr" style="grid-column:1 / -1">
              <label class="fl">Commission Note <span style="opacity:.45;font-size:10px">(splits, vouchers, discount or pending notes)</span></label>
              <textarea id="ef-comm-notes" class="inp-light" rows="2" placeholder="e.g. Zubair 3% & Syed Yousaf 2%">${d.commission_notes != null ? esc(d.commission_notes) : ''}</textarea>
            </div>
          </div>
        </div>
      </div>

      <!-- Pricing -->
      <div class="card mb14">
        <div class="ch"><h3><svg width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><line x1="12" y1="1" x2="12" y2="23"/><path d="M17 5H9.5a3.5 3.5 0 0 0 0 7h5a3.5 3.5 0 0 1 0 7H6"/></svg>Pricing</h3></div>
        <div class="cb">
          <div style="max-width:440px">
            <div class="fr">
              <label class="fl">Price per Sq Ft (PKR) <span class="req-star">*</span></label>
              <input id="ef-price-sqft" class="inp-light inp-amt" type="text" inputmode="decimal"
                value="${Number(d.price_per_sqft||0).toLocaleString('en-US',{maximumFractionDigits:2})}" oninput="_salEditCalc()">
              <div id="e-ef-price-sqft" class="ferr"></div>
            </div>
            <div class="fr">
              <label class="fl">Area (Sq Ft)</label>
              <input id="ef-area" class="inp-light" type="number" readonly
                style="opacity:.7;cursor:default" value="${fmtV(d.area_sqft)}">
              <div style="font-size:10px;color:var(--t3);margin-top:3px">Fixed to the unit record</div>
            </div>
            <div class="fr">
              <label class="fl">Total Amount</label>
              <input id="ef-total" class="inp-light" readonly style="opacity:.65;font-weight:700" value="${fmtV(d.total_amount)}">
            </div>
            <div class="fr">
              <label class="fl">Discount (PKR)</label>
              <input id="ef-discount" class="inp-light inp-amt" type="text" inputmode="decimal"
                value="${Number(d.discount||0).toLocaleString('en-US',{maximumFractionDigits:2})}" oninput="_salEditCalc()">
            </div>
            <div class="fr">
              <label class="fl">Net Amount</label>
              <input id="ef-net" class="inp-light" readonly style="opacity:.65;font-weight:800;color:var(--info)" value="${fmtV(d.net_amount)}">
            </div>
            <div class="fr">
              <label class="fl">Down Payment (PKR)</label>
              <input id="ef-down" class="inp-light inp-amt" type="text" inputmode="decimal"
                value="${Number(d.down_payment||0).toLocaleString('en-US',{maximumFractionDigits:2})}" oninput="_salEditCalc()">
            </div>
            <div class="fr">
              <label class="fl">Already Collected</label>
              <input class="inp-light" readonly style="opacity:.65;color:var(--ok)" value="PKR ${Number(totalPaid).toLocaleString('en-US',{maximumFractionDigits:0})}">
              <div style="font-size:10px;color:var(--t3);margin-top:3px">Sum of all payments received — not editable here</div>
            </div>
            <div class="fr">
              <label class="fl">Remaining (calculated)</label>
              <input id="ef-remaining" class="inp-light" readonly style="opacity:.65;font-weight:700;color:var(--warn)" value="${fmtV(Number(d.net_amount)-totalPaid)}">
            </div>
          </div>
          <input type="hidden" id="ef-total-paid" value="${totalPaid}">
        </div>
      </div>

      <!-- Payment Schedule -->
      <div class="card mb14">
        <div class="ch">
          <h3><svg width="13" height="13" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><rect width="18" height="18" x="3" y="4" rx="2"/><line x1="16" y1="2" x2="16" y2="6"/><line x1="8" y1="2" x2="8" y2="6"/><line x1="3" y1="10" x2="21" y2="10"/></svg>Payment Schedule</h3>
          <div style="display:flex;gap:8px;margin-left:auto">
            <button class="btn btn-gh btn-sm" onclick="_salEditAddRow()">+ Add Row</button>
          </div>
        </div>
        <div class="cb" style="padding:0">
          <div class="tw">
            <table class="t" style="width:100%">
              <thead><tr>
                <th style="width:32px;text-align:center">#</th>
                <th style="width:130px">Type</th>
                <th style="width:140px">Due Date</th>
                <th style="text-align:right;width:150px">Amount (PKR)</th>
                <th>Note / Label</th>
                <th style="width:64px"></th>
              </tr></thead>
              <tbody id="ef-grid-body"></tbody>
            </table>
          </div>
          <div id="ef-balance-bar" style="padding:10px 14px;font-size:12px;border-top:1px solid var(--line)"></div>
        </div>
      </div>

      <!-- Notes -->
      <div class="card mb14">
        <div class="ch"><h3><svg width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="16" y1="13" x2="8" y2="13"/><line x1="16" y1="17" x2="8" y2="17"/></svg>Notes</h3></div>
        <div class="cb">
          <textarea id="ef-notes" class="inp-light" rows="3" style="width:100%">${esc(d.notes || '')}</textarea>
        </div>
      </div>

      <!-- Co-buyer -->
      <div class="card mb14">
        <div class="ch"><h3><svg width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><path d="M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M23 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/></svg>Co-buyer / Joint Owner <span style="font-size:11px;font-weight:400;color:var(--t3);text-transform:none">(optional)</span></h3></div>
        <div class="cb">
          <div class="g2">
            <div class="fr">
              <label class="fl">Co-buyer Full Name</label>
              <input id="ef-cobuyer-name" class="inp-light" type="text" value="${esc(d.co_buyer_name || '')}">
            </div>
            <div class="fr">
              <label class="fl">Co-buyer CNIC</label>
              <input id="ef-cobuyer-cnic" class="inp-light" type="text" inputmode="numeric" placeholder="42101-1234567-1" maxlength="15" value="${esc(d.co_buyer_cnic || '')}" oninput="maskCNIC(this);_salClearErr('ef-cobuyer-cnic')">
              <div id="e-ef-cobuyer-cnic" class="ferr"></div>
            </div>
          </div>
          <div class="fr" style="max-width:260px">
            <label class="fl">Co-buyer Share %</label>
            <input id="ef-cobuyer-share" class="inp-light" type="number" min="0" max="100" step="0.1" value="${fmtV(d.co_buyer_share_pct) || ''}">
          </div>
        </div>
      </div>

      <!-- Nominee -->
      <div class="card mb14">
        <div class="ch"><h3><svg width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><path d="M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2"/><rect x="8" y="2" width="8" height="4" rx="1"/></svg>Nominee Information <span style="font-size:11px;font-weight:400;color:var(--t3);text-transform:none">(optional)</span></h3></div>
        <div class="cb">
          <div class="g2">
            <div class="fr">
              <label class="fl">Nominee Full Name</label>
              <input id="ef-nominee-name" class="inp-light" type="text" value="${esc(d.nominee_name || '')}">
            </div>
            <div class="fr">
              <label class="fl">Nominee CNIC</label>
              <input id="ef-nominee-cnic" class="inp-light" type="text" inputmode="numeric" placeholder="42101-1234567-1" maxlength="15" value="${esc(d.nominee_cnic || '')}" oninput="maskCNIC(this);_salClearErr('ef-nominee-cnic')">
              <div id="e-ef-nominee-cnic" class="ferr"></div>
            </div>
          </div>
          <div class="fr" style="max-width:260px">
            <label class="fl">Relation to Buyer</label>
            <input id="ef-nominee-relation" class="inp-light" type="text" value="${esc(d.nominee_relation || '')}">
          </div>
        </div>
      </div>

      <!-- WHT / CVT -->
      <div class="card mb14">
        <div class="ch"><h3><svg width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><line x1="19" y1="5" x2="5" y2="19"/><circle cx="6.5" cy="6.5" r="2.5"/><circle cx="17.5" cy="17.5" r="2.5"/></svg>Withholding Tax / CVT <span style="font-size:11px;font-weight:400;color:var(--t3);text-transform:none">(optional)</span></h3></div>
        <div class="cb">
          <div class="g2">
            <div class="fr">
              <label class="fl">WHT Amount (PKR)</label>
              <input id="ef-wht" class="inp-light inp-amt" type="text" inputmode="numeric" value="${Number(d.wht_amount||0).toLocaleString('en-US',{maximumFractionDigits:0})}">
            </div>
            <div class="fr">
              <label class="fl">CVT Amount (PKR)</label>
              <input id="ef-cvt" class="inp-light inp-amt" type="text" inputmode="numeric" value="${Number(d.cvt_amount||0).toLocaleString('en-US',{maximumFractionDigits:0})}">
            </div>
          </div>
        </div>
      </div>

      <!-- Discount Approval -->
      <div class="card mb14">
        <div class="ch"><h3><svg width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><path d="M22 11.08V12a10 10 0 1 1-5.93-9.14"/><polyline points="22 4 12 14.01 9 11.01"/></svg>Discount Approval <span style="font-size:11px;font-weight:400;color:var(--t3);text-transform:none">(optional)</span></h3></div>
        <div class="cb">
          <div class="g2">
            <div class="fr">
              <label class="fl">Approved By</label>
              <input id="ef-disc-approved-by" class="inp-light" type="text" value="${esc(d.discount_approved_by || '')}">
            </div>
            <div class="fr">
              <label class="fl">Approval Notes / Reference</label>
              <input id="ef-disc-notes" class="inp-light" type="text" value="${esc(d.discount_notes || '')}">
            </div>
          </div>
        </div>
      </div>

      <!-- Actions -->
      <div style="display:flex;gap:8px;justify-content:flex-end;margin-bottom:24px">
        <div id="ef-err" class="ferr" style="flex:1;align-self:center"></div>
        <button class="btn btn-gh" onclick="nav('salesdetail')">Cancel</button>
        <button class="btn btn-g" id="ef-save-btn" onclick="saveEditSale()" style="display:inline-flex;align-items:center;gap:6px"><svg width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><path d="M19 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11l5 5v11a2 2 0 0 1-2 2z"/><polyline points="17 21 17 13 7 13 7 21"/><polyline points="7 3 7 8 15 8"/></svg>Save Changes</button>
      </div>
    </div>`;

    _salEditRenderGrid();

    // Mount form-nav — browse other sales without leaving Edit
    if (typeof mountFormNav === 'function') {
      mountFormNav({
        targetSel: '#es-form-nav',
        entity:    'sale',
        dateField: 'sale_date',
        currentId: d.id,
        storageKey:'rms.fnav.sale',
        loadList: async () => {
          try {
            const { data } = await supabase.rpc('list_sales_for_fnav', { p_company_id: S.cid });
            return Array.isArray(data) ? data : [];
          } catch (e) { return []; }
        },
        openEntry: (id) => openSaleEdit(id),
        onEdit:    (id) => openSaleEdit(id),
        onDelete:  async () => {
          if (typeof toast === 'function') toast('Use Cancel Sale flow — sales are not hard-deleted.', 'warn');
        },
        onSave:    () => saveEditSale(),
        onCancel:  () => nav('salesdetail'),
        saveLabel: 'Update Sale'
      });
    }

  } catch(e) {
    pg.innerHTML = `<div class="ani">
      <div style="margin-bottom:12px"><button class="bk" onclick="nav('salesdetail')">← Back</button></div>
      <div class="card"><div class="empty"><div class="ei"><svg width="32" height="32" fill="none" stroke="#D1D5DB" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/><line x1="15" y1="9" x2="9" y2="15"/><line x1="9" y1="9" x2="15" y2="15"/></svg></div><div class="et">Failed to load</div><div class="es">${esc(e.message)}</div></div></div>
    </div>`;
  }
}

function _salEditCalc() {
  const pSqft    = parseAmt(document.getElementById('ef-price-sqft')?.value);
  const area     = parseFloat(document.getElementById('ef-area')?.value)        || 0;
  const discount = parseAmt(document.getElementById('ef-discount')?.value);
  const down     = parseAmt(document.getElementById('ef-down')?.value);
  const paid     = parseFloat(document.getElementById('ef-total-paid')?.value)  || 0;

  const total     = pSqft * area;
  const net       = Math.max(0, total - discount);
  const remaining = Math.max(0, net - paid);

  const fmt = n => Number(n).toLocaleString('en-US', { maximumFractionDigits: 0 });

  const tEl = document.getElementById('ef-total');
  const nEl = document.getElementById('ef-net');
  const rEl = document.getElementById('ef-remaining');
  if (tEl) tEl.value = fmt(total);
  if (nEl) nEl.value = fmt(net);
  if (rEl) rEl.value = fmt(remaining);

  window._salEditNetAmount = net;
  _salEditUpdateBalance();
}

function _salEditRenderGrid() {
  const tbody = document.getElementById('ef-grid-body');
  if (!tbody) return;
  const schedule = window._salEditSchedule || [];
  const visible  = schedule.map((r, origIdx) => ({ ...r, origIdx })).filter(r => !r._deleted);

  if (!visible.length) {
    tbody.innerHTML = `<tr><td colspan="6" style="text-align:center;color:var(--t3);padding:16px;font-size:12px">No installments. Click + Add Row to create.</td></tr>`;
    _salEditUpdateBalance();
    return;
  }

  tbody.innerHTML = visible.map(r => {
    const isPaid  = Number(r.amount_paid || 0) > 0;
    const oi      = r.origIdx;
    const typeOpts = ['installment','down_payment','possession','custom'].map(v =>
      `<option value="${v}" ${r.installment_type === v ? 'selected' : ''}>${v === 'down_payment' ? 'Down Payment' : v.charAt(0).toUpperCase() + v.slice(1)}</option>`
    ).join('');
    return `<tr>
      <td style="text-align:center;font-size:11px;color:var(--t3)">${r.installment_number || '—'}</td>
      <td>
        <select class="inp-light" style="padding:5px 8px;font-size:12px;width:100%" onchange="_salEditField(${oi},'installment_type',this.value)">
          ${typeOpts}
        </select>
      </td>
      <td><input type="date" class="inp-light" style="padding:5px 8px;font-size:12px;width:100%" value="${r.due_date || ''}" onchange="_salEditField(${oi},'due_date',this.value)" onkeydown="_salEditGridEnter(event,${oi},'date')"></td>
      <td><input type="text" inputmode="numeric" class="inp-light inp-amt" style="padding:5px 8px;font-size:12px;width:100%;text-align:right" value="${Number(r.amount_due||0) > 0 ? Number(r.amount_due).toLocaleString('en-US',{maximumFractionDigits:0}) : 0}" oninput="_salEditField(${oi},'amount_due',parseAmt(this.value));_salEditUpdateBalance()" onkeydown="_salEditGridEnter(event,${oi},'amount')"></td>
      <td><input type="text" class="inp-light" style="padding:5px 8px;font-size:12px;width:100%" value="${esc(r.notes || '')}" onchange="_salEditField(${oi},'notes',this.value)" onkeydown="_salEditGridEnter(event,${oi},'label')"></td>
      <td style="text-align:center">
        ${isPaid
          ? `<span style="font-size:10px;color:var(--ok);white-space:nowrap">Paid</span>`
          : `<button class="btn btn-r btn-xs" onclick="_salEditRemoveRow(${oi})" title="Remove"><svg width="11" height="11" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><polyline points="3 6 5 6 21 6"/><path d="M19 6l-1 14H6L5 6"/><path d="M10 11v6"/><path d="M14 11v6"/><path d="M9 6V4h6v2"/></svg></button>`}
      </td>
    </tr>`;
  }).join('');

  _salEditUpdateBalance();
}

function _salEditUpdateBalance() {
  const bar = document.getElementById('ef-balance-bar');
  if (!bar) return;
  const schedule = window._salEditSchedule || [];
  const instSum  = schedule.filter(r => !r._deleted).reduce((s, r) => s + (parseFloat(r.amount_due) || 0), 0);
  const net      = window._salEditNetAmount || 0;
  const diff     = instSum - net;
  const fmtPKR   = n => 'PKR ' + Math.abs(n).toLocaleString('en-US', { maximumFractionDigits: 0 });

  if (net === 0) { bar.innerHTML = ''; return; }

  const ok    = Math.abs(diff) < 1;
  const color = ok ? 'var(--ok)' : diff > 0 ? 'var(--err)' : 'var(--warn)';
  const msg   = ok
    ? 'Schedule matches net amount'
    : diff > 0
      ? `▲ Over by ${fmtPKR(diff)} — reduce installment amounts`
      : `▼ Short by ${fmtPKR(diff)} — add more installments or increase amounts`;

  bar.innerHTML = `<div style="display:flex;align-items:center;gap:12px;flex-wrap:wrap">
    <span style="color:${color};font-weight:600">${msg}</span>
    <span style="color:var(--t3);font-size:11px">Schedule total: ${fmtPKR(instSum)} &nbsp;|&nbsp; Net amount: ${fmtPKR(net)}</span>
  </div>`;
}

function _salEditField(origIdx, field, value) {
  if (!window._salEditSchedule) return;
  window._salEditSchedule[origIdx][field] = field === 'amount_due' ? parseAmt(value) : value;
}

function _salEditGridEnter(e, origIdx, field) {
  if (e.key !== 'Enter') return;
  e.preventDefault();
  const visible = (window._salEditSchedule || []).map((r, i) => ({ ...r, origIdx: i })).filter(r => !r._deleted);
  const curPos  = visible.findIndex(r => r.origIdx === origIdx);
  const next    = visible[curPos + 1];
  if (!next) {
    // Last visible row — add a new one
    _salEditAddRow();
    return;
  }
  const tbody = document.getElementById('ef-grid-body');
  const rows  = tbody?.querySelectorAll('tr');
  if (!rows?.[curPos + 1]) return;
  const target = field === 'amount'
    ? rows[curPos + 1].querySelector('input[type=number]')
    : field === 'date'
      ? rows[curPos + 1].querySelector('input[type=date]')
      : rows[curPos + 1].querySelector('input[type=text]');
  if (target) target.focus();
}

function _salEditAddRow() {
  if (!window._salEditSchedule) window._salEditSchedule = [];
  const existing = window._salEditSchedule.filter(r => !r._deleted);
  const maxNum   = existing.reduce((m, r) => Math.max(m, Number(r.installment_number || 0)), 0);
  window._salEditSchedule.push({
    id: null, installment_number: maxNum + 1, installment_type: 'installment',
    due_date: '', amount_due: 0, amount_paid: 0, notes: '', status: 'pending',
    _new: true, _deleted: false,
  });
  _salEditRenderGrid();
}

function _salEditRemoveRow(origIdx) {
  if (!window._salEditSchedule) return;
  const row = window._salEditSchedule[origIdx];
  if (!row) return;
  if (row._new) {
    window._salEditSchedule.splice(origIdx, 1);
  } else {
    row._deleted = true;
  }
  _salEditRenderGrid();
}

async function saveEditSale() {
  const clientId = document.getElementById('ef-client').value;
  const saleDate = document.getElementById('ef-date').value;
  const pSqft    = parseAmt(document.getElementById('ef-price-sqft').value);
  const area     = parseFloat(document.getElementById('ef-area').value)       || 0;
  const discount = parseAmt(document.getElementById('ef-discount').value);
  const down     = parseAmt(document.getElementById('ef-down').value);
  const paid     = parseFloat(document.getElementById('ef-total-paid').value) || 0;
  const err      = document.getElementById('ef-err');
  const btn      = document.getElementById('ef-save-btn');

  err.textContent = '';

  if (!clientId) { document.getElementById('e-ef-client').textContent = 'Client is required.'; err.textContent = 'Please fix the errors above.'; return; }
  if (!saleDate) { document.getElementById('e-ef-date').textContent   = 'Sale date is required.'; err.textContent = 'Please fix the errors above.'; return; }
  if (pSqft <= 0){ document.getElementById('e-ef-price-sqft').textContent = 'Price per sq ft is required.'; err.textContent = 'Please fix the errors above.'; return; }

  // CNIC format — optional fields, validate only when entered
  const _efCb = document.getElementById('ef-cobuyer-cnic').value.trim();
  const _efNm = document.getElementById('ef-nominee-cnic').value.trim();
  document.getElementById('e-ef-cobuyer-cnic').textContent = '';
  document.getElementById('e-ef-nominee-cnic').textContent = '';
  // say WHICH field and what it holds: a name typed into a CNIC box on the SAF reached the sale (SAL-2026-0032)
  const _efCnicBad = (id, label, v) => {
    document.getElementById('e-' + id).textContent = 'Format: 42101-1234567-1';
    err.textContent = label + ' is not a CNIC (it says "' + v + '"). Type the 13-digit CNIC, or clear the box.';
    const el = document.getElementById(id); if (el) { el.scrollIntoView({ block: 'center' }); el.focus(); }
  };
  if (_efCb && !isValidCNIC(_efCb)) { _efCnicBad('ef-cobuyer-cnic', 'Co-buyer CNIC', _efCb); return; }
  if (_efNm && !isValidCNIC(_efNm)) { _efCnicBad('ef-nominee-cnic', 'Nominee CNIC', _efNm); return; }

  // Generated columns (total_amount, net_amount, remaining_amount) are computed by DB —
  // only include the source fields: price_per_sqft, area_sqft, discount, down_payment
  const net      = Math.max(0, pSqft * area - discount);
  const schedule = window._salEditSchedule || [];

  // A row added with "Add row" starts with no date; the server cannot store it
  // and answered "invalid input syntax for type date" after the sale itself had
  // saved (LG-135, 2026-10-24). Stop here and say which row.
  const _noDate = schedule.find(r => !r._deleted && !r.due_date);
  if (_noDate) {
    err.textContent = `Installment #${_noDate.installment_number} has no due date. Pick a date, or remove the row with the bin button.`;
    return;
  }

  // Auto-balance: absorb any shortfall/excess into the LAST installment so the
  // schedule always equals net — no manual re-balancing needed.
  if (schedule.filter(r => !r._deleted).length > 0) {
    const absorbed = _absorbIntoLastInstallment(schedule, net);
    if (absorbed === null) {
      const instSum = schedule.filter(r => !r._deleted).reduce((s, r) => s + (parseFloat(r.amount_due) || 0), 0);
      _salSchedErrorPopup(instSum, net);
      return;
    }
    if (absorbed !== 0) toast('Last installment auto-adjusted by PKR ' + Math.abs(absorbed).toLocaleString('en-US', { maximumFractionDigits: 0 }) + ' to match net', 'info');
  }

  const confirmed = await _salSaveConfirmPopup();
  if (!confirmed) return;

  // ── Protected-field detection (discount / rate) ───────────────────────
  // These go through edit_sale like every other field. edit_sale is the ONE
  // gate: it demands a reason whenever a protected value actually changes
  // (admins included) and routes non-admins to a 'sale_edit' approval that
  // the approve engine applies via _edit_sale_core. The old code sent the
  // discount to request_discount_change instead and dropped it from this
  // payload — that RPC wrote the dead `sales.discount_amount` column, so the
  // new discount never reached `sales.discount` (net_amount is GENERATED from
  // it) and the rebalanced schedule below was never sent at all.
  const origDiscount  = window._salEditOrigDiscount  || 0;
  const origPriceSqft = window._salEditOrigPriceSqft || 0;
  const origArea      = window._salEditOrigArea      || 0;
  const origNet       = Math.max(0, origPriceSqft * origArea - origDiscount);

  const discountChanged  = Math.abs(discount - origDiscount) >= 1;
  const priceChanged     = Math.abs(pSqft - origPriceSqft)   >= 0.01;
  const protectedChanged = discountChanged || priceChanged;

  const efCommPct = parseFloat(document.getElementById('ef-comm-pct')?.value);
  const payload = {
    client_id:            clientId,
    agent_id:             document.getElementById('ef-agent').value || null,
    sale_date:            saleDate,
    price_per_sqft:       pSqft,
    discount:             discount,
    down_payment:         down,
    commission_rate:      isNaN(efCommPct) ? null : efCommPct,
    commission_notes:     document.getElementById('ef-comm-notes')?.value.trim()         || null,
    sale_type_id:         document.getElementById('ef-saletype')?.value                  || null,
    notes:                document.getElementById('ef-notes').value.trim()              || null,
    co_buyer_name:        document.getElementById('ef-cobuyer-name').value.trim()       || null,
    co_buyer_cnic:        document.getElementById('ef-cobuyer-cnic').value.trim()       || null,
    co_buyer_share_pct:   parseFloat(document.getElementById('ef-cobuyer-share').value) || null,
    nominee_name:         document.getElementById('ef-nominee-name').value.trim()       || null,
    nominee_cnic:         document.getElementById('ef-nominee-cnic').value.trim()       || null,
    nominee_relation:     document.getElementById('ef-nominee-relation').value.trim()   || null,
    wht_amount:           parseAmt(document.getElementById('ef-wht').value),
    cvt_amount:           parseAmt(document.getElementById('ef-cvt').value),
    discount_approved_by: document.getElementById('ef-disc-approved-by').value.trim()  || null,
    discount_notes:       document.getElementById('ef-disc-notes').value.trim()         || null,
  };

  // edit_sale (price/discount/status) and edit_installment_schedule are approval-gated
  // server-side for non-admins. Collect one reason up front. Admins normally skip
  // the prompt, but edit_sale requires a reason (min 10 chars) from EVERYONE the
  // moment a protected value changes — so prompt on protected changes too.
  const _isAdminUser = !!(S && (S.role === 'owner' || S.role === 'admin'));
  let _reason = null;
  if (protectedChanged || !_isAdminUser) {
    const bits = [];
    if (discountChanged) bits.push(`Discount: PKR ${fM(origDiscount)} → PKR ${fM(discount)}`);
    if (priceChanged)    bits.push(`Rate: PKR ${fM(origPriceSqft)} → PKR ${fM(pSqft)}/sqft`);
    if (protectedChanged) bits.push(`Net: PKR ${fM(origNet)} → PKR ${fM(net)}`);
    const detail = bits.length
      ? bits.join('  ·  ')
      : 'Changes to price/discount or the installment schedule require Admin approval.';
    _reason = await _salMakerCommentPrompt(
      _isAdminUser ? 'Reason required for this change' : 'Approval Required', detail,
      _isAdminUser ? 'Save' : 'Submit for Approval');
    if (!_reason) return;   // cancelled
  }

  btn.disabled    = true;
  btn.textContent = 'Saving…';

  const saleRes = await supabase.rpc('edit_sale', {
    p_sale_id: _salEditId, p_company_id: S.cid, p_data: payload, p_reason: _reason
  });

  if (saleRes.error || saleRes.data?.success === false) {
    btn.disabled    = false;
    btn.textContent = 'Save Changes';
    err.textContent = saleRes.error?.message || saleRes.data?.message || saleRes.data?.error || 'Save failed';
    return;
  }
  const _salePended = saleRes.data?.status === 'pending_approval';

  // Sync installments via single RPC call
  const instRes = await supabase.rpc('edit_installment_schedule', {
    p_sale_id: _salEditId, p_company_id: S.cid, p_schedule: schedule, p_reason: _reason
  });

  btn.disabled    = false;
  btn.textContent = 'Save Changes';

  if (instRes.error || instRes.data?.success === false) {
    const errs = instRes.data?.errors ||
      [instRes.error?.message || instRes.data?.message || instRes.data?.error || 'unknown error'];
    err.textContent = 'Sale saved but some installments failed: ' + errs.join('; ');
    return;
  }
  const _instPended = instRes.data?.status === 'pending_approval';

  if (typeof refreshApprovalsBadge === 'function') refreshApprovalsBadge();
  toast((_salePended || _instPended) ? 'Submitted for Admin approval' : 'Sale updated', 'ok');
  nav('salesdetail');
}

// ── Maker-comment prompt for approval-gated actions ───────────────────
// Returns the comment string (min 10 chars) or null if cancelled.
// okLabel: 'Save' when the caller's change applies directly (admin/owner);
// only a non-admin's change goes to Approvals.
function _salMakerCommentPrompt(title, detail, okLabel) {
  return new Promise(resolve => {
    document.getElementById('_sal-comment-overlay')?.remove();
    const ov = document.createElement('div');
    ov.id = '_sal-comment-overlay';
    ov.style.cssText = 'position:fixed;inset:0;z-index:10002;background:rgba(0,0,0,.55);backdrop-filter:blur(5px);display:flex;align-items:center;justify-content:center;padding:20px';
    ov.innerHTML = `
      <div style="background:var(--surface,#0f172a);border:1px solid rgba(99,102,241,.3);border-radius:14px;padding:28px 24px 20px;width:100%;max-width:420px;box-shadow:0 20px 60px rgba(0,0,0,.6)">
        <div style="font-size:16px;font-weight:700;color:var(--text,#f8fafc);margin-bottom:6px">${esc(title)}</div>
        <div style="font-size:12px;color:var(--t3,rgba(255,255,255,.45));margin-bottom:16px">${esc(detail)}</div>
        <div style="font-size:11px;font-weight:600;color:var(--t2,rgba(255,255,255,.6));margin-bottom:6px">Reason / Justification <span style="color:var(--err,#f43f5e)">*</span></div>
        <textarea id="_sal-cm-txt" rows="3" autocomplete="off"
          placeholder="Explain why this change is needed (min 10 characters)…"
          style="width:100%;padding:9px 11px;background:rgba(255,255,255,.05);border:1.5px solid rgba(255,255,255,.12);border-radius:8px;color:var(--text,#f1f5f9);font-size:13px;font-family:inherit;box-sizing:border-box;resize:vertical;outline:none"
          onfocus="this.style.borderColor='#6366f1'" onblur="this.style.borderColor='rgba(255,255,255,.12)'"></textarea>
        <div id="_sal-cm-err" style="font-size:11px;color:var(--err,#f43f5e);min-height:16px;margin-top:4px"></div>
        <div style="display:flex;gap:8px;margin-top:14px">
          <button id="_sal-cm-cancel" style="flex:1;padding:9px;background:transparent;border:1.5px solid rgba(255,255,255,.15);border-radius:8px;color:var(--t2,rgba(255,255,255,.6));font-size:13px;font-weight:600;cursor:pointer;font-family:inherit">Cancel</button>
          <button id="_sal-cm-ok" style="flex:2;padding:9px;background:#6366f1;border:none;border-radius:8px;color:#fff;font-size:13px;font-weight:600;cursor:pointer;font-family:inherit">${esc(okLabel || 'Submit for Approval')}</button>
        </div>
      </div>`;
    document.body.appendChild(ov);
    const txt = ov.querySelector('#_sal-cm-txt');
    const errEl = ov.querySelector('#_sal-cm-err');
    setTimeout(() => txt?.focus(), 50);

    ov.querySelector('#_sal-cm-cancel').addEventListener('click', () => { ov.remove(); resolve(null); });
    ov.querySelector('#_sal-cm-ok').addEventListener('click', () => {
      const v = (txt?.value || '').trim();
      if (v.length < 10) { errEl.textContent = 'Please enter at least 10 characters.'; txt?.focus(); return; }
      ov.remove();
      resolve(v);
    });
    txt?.addEventListener('keydown', e => { if (e.key === 'Enter' && e.ctrlKey) ov.querySelector('#_sal-cm-ok').click(); });
  });
}

// ══ SCHEDULE / SAVE POPUPS ═════════════════════════════════════════════

function _salSchedErrorPopup(instSum, net, customMsg) {
  document.getElementById('_sal-err-overlay')?.remove();
  const fmtPKR = n => 'PKR ' + Math.abs(Number(n)).toLocaleString('en-US', { maximumFractionDigits: 0 });
  const diff   = instSum - net;
  const detail = customMsg || (
    diff > 0
      ? `Schedule total is <strong>${fmtPKR(diff)} over</strong> the net amount.<br>Reduce installment amounts by ${fmtPKR(diff)}.`
      : `Schedule total is <strong>${fmtPKR(diff)} short</strong> of the net amount.<br>Add ${fmtPKR(diff)} more to the schedule.`
  );
  const msg = customMsg || `Schedule: <strong>${fmtPKR(instSum)}</strong> &nbsp;≠&nbsp; Net: <strong>${fmtPKR(net)}</strong>`;

  const el = document.createElement('div');
  el.id = '_sal-err-overlay';
  el.style.cssText = 'position:fixed;inset:0;background:rgba(0,0,0,.55);z-index:9999;display:flex;align-items:center;justify-content:center;padding:16px';
  el.innerHTML = `
    <div style="background:var(--bg,#fff);border:2px solid #dc2626;border-radius:16px;padding:32px 28px;max-width:460px;width:100%;text-align:center;box-shadow:0 12px 48px rgba(220,38,38,.25)">
      <div style="margin-bottom:10px"><svg width="40" height="40" fill="none" stroke="#dc2626" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/><line x1="4.93" y1="4.93" x2="19.07" y2="19.07"/></svg></div>
      <div style="font-size:17px;font-weight:700;color:#dc2626;margin-bottom:8px">Schedule Not Balanced</div>
      <div style="font-size:13px;color:#666;margin-bottom:6px">${msg}</div>
      <div style="font-size:12px;color:#444;margin-bottom:22px;line-height:1.6">${detail}</div>
      <button onclick="document.getElementById('_sal-err-overlay').remove()"
        style="background:#dc2626;color:#fff;border:none;border-radius:8px;padding:10px 24px;font-size:13px;font-weight:600;cursor:pointer">
        ✕ Close &amp; Adjust Schedule
      </button>
    </div>`;
  document.body.appendChild(el);
  el.addEventListener('click', e => { if (e.target === el) el.remove(); });
  const _errKey = (e) => { if (e.key === 'Escape' || e.key === 'Enter') { el.remove(); document.removeEventListener('keydown', _errKey); } };
  document.addEventListener('keydown', _errKey);
}

function _salSaveConfirmPopup() {
  document.getElementById('_sal-confirm-overlay')?.remove();
  return new Promise(resolve => {
    const el = document.createElement('div');
    el.id = '_sal-confirm-overlay';
    el.style.cssText = 'position:fixed;inset:0;background:rgba(0,0,0,.5);z-index:9999;display:flex;align-items:center;justify-content:center;padding:16px';
    el.innerHTML = `
      <div style="background:#fff;border:1px solid #e5e7eb;border-radius:16px;padding:32px 28px;max-width:380px;width:100%;text-align:center;box-shadow:0 12px 48px rgba(0,0,0,.2)">
        <div style="margin-bottom:10px"><svg width="36" height="36" fill="none" stroke="#444" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" viewBox="0 0 24 24"><path d="M19 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11l5 5v11a2 2 0 0 1-2 2z"/><polyline points="17 21 17 13 7 13 7 21"/><polyline points="7 3 7 8 15 8"/></svg></div>
        <div style="font-size:16px;font-weight:700;color:#111;margin-bottom:8px">Save Changes?</div>
        <div style="font-size:12px;color:#555;margin-bottom:24px">This will update the sale record and all schedule changes in the database.</div>
        <div style="display:flex;gap:10px;justify-content:center">
          <button id="_sal-confirm-no"
            style="background:transparent;border:1px solid #ccc;border-radius:8px;padding:9px 22px;font-size:13px;font-weight:500;cursor:pointer;color:#444">
            Cancel
          </button>
          <button id="_sal-confirm-yes"
            style="background:#16a34a;color:#fff;border:none;border-radius:8px;padding:9px 22px;font-size:13px;font-weight:600;cursor:pointer">
            Save
          </button>
        </div>
      </div>`;
    document.body.appendChild(el);
    const close = (val) => { el.remove(); document.removeEventListener('keydown', onKey); resolve(val); };
    const onKey = (e) => { if (e.key === 'Escape') close(false); if (e.key === 'Enter') close(true); };
    document.getElementById('_sal-confirm-yes').onclick = () => close(true);
    document.getElementById('_sal-confirm-no').onclick  = () => close(false);
    el.addEventListener('click', e => { if (e.target === el) close(false); });
    document.addEventListener('keydown', onKey);
  });
}

// ══ CANCEL SALE ════════════════════════════════════════════════════════

function openCancelSaleModal(saleId) {
  document.getElementById('cs-sale-id').value       = saleId;
  document.getElementById('cs-reason').value        = '';
  document.getElementById('cs-by').value            = '';
  document.getElementById('cs-err').textContent     = '';
  document.getElementById('e-cs-reason').textContent = '';
  om('m-cancel-sale');
}

async function saveCancelSale() {
  const saleId = document.getElementById('cs-sale-id').value;
  const reason = document.getElementById('cs-reason').value.trim();
  const by     = document.getElementById('cs-by').value.trim();
  const err    = document.getElementById('cs-err');
  const btn    = document.getElementById('cs-save-btn');

  document.getElementById('e-cs-reason').textContent = '';
  err.textContent = '';

  if (!reason) {
    document.getElementById('e-cs-reason').textContent = 'Reason is required';
    return;
  }

  btn.disabled    = true;
  btn.textContent = 'Cancelling…';

  const res = await supabase.rpc('edit_sale', {
    p_sale_id: saleId, p_company_id: S.cid, p_data: {
      status:              'cancelled',
      cancellation_reason: reason,
      cancellation_date:   td(),
      cancelled_by:        by || null,
    }
  });

  btn.disabled    = false;
  btn.textContent = 'Confirm Cancellation';

  if (res.error || !res.data?.success) { err.textContent = res.error?.message || res.data?.error || 'Cancel failed'; return; }
  cm('m-cancel-sale');
  toast('Sale cancelled');
  rSaleDetail();
}

// ══ SALE AMENDMENTS ════════════════════════════════════════════════════

function openSaleAmendmentModal(saleId) {
  document.getElementById('sa-sale-id').value       = saleId;
  document.getElementById('sa-type').value          = 'price_change';
  document.getElementById('sa-by').value            = '';
  document.getElementById('sa-desc').value          = '';
  document.getElementById('sa-reason').value        = '';
  document.getElementById('sa-err').textContent     = '';
  document.getElementById('e-sa-desc').textContent  = '';
  om('m-sale-amendment');
}

async function saveSaleAmendment() {
  const saleId = document.getElementById('sa-sale-id').value;
  const type   = document.getElementById('sa-type').value;
  const by     = document.getElementById('sa-by').value.trim();
  const desc   = document.getElementById('sa-desc').value.trim();
  const reason = document.getElementById('sa-reason').value.trim();
  const err    = document.getElementById('sa-err');
  const btn    = document.getElementById('sa-save-btn');

  document.getElementById('e-sa-desc').textContent = '';
  err.textContent = '';

  if (!desc) { document.getElementById('e-sa-desc').textContent = 'Description is required'; return; }

  btn.disabled    = true;
  btn.textContent = 'Saving…';

  const res = await supabase.rpc('add_sale_amendment', {
    p_company_id:    S.cid,
    p_sale_id:       saleId,
    p_amendment_type: type,
    p_description:   desc,
    p_reason:        reason || null,
    p_amended_by:    by || null,
  });

  btn.disabled    = false;
  btn.textContent = 'Save Amendment';

  if (res.error || !res.data?.success) { err.textContent = res.error?.message || res.data?.error || 'Save failed'; return; }
  cm('m-sale-amendment');
  toast('Amendment logged');
  rSaleDetail();
}

async function deleteSaleAmendment(id) {
  if (!confirm('Delete this amendment record?')) return;
  const res = await supabase.rpc('delete_sale_amendment', { p_id: id, p_company_id: S.cid });
  if (res.error || !res.data?.success) { toast(res.error?.message || res.data?.error || 'Delete failed', 'err'); return; }
  toast('Amendment deleted');
  rSaleDetail();
}

// ══ SALE DOCUMENTS ═════════════════════════════════════════════════════

async function uploadSaleDoc(input, saleId) {
  const file = input.files?.[0];
  if (!file) return;

  const docType = window.prompt('Document label (e.g. CNIC, Agreement, Payment Proof):', 'Sale Document');
  if (docType === null) { input.value = ''; return; }

  const safeName = file.name.replace(/[^a-zA-Z0-9._-]/g, '_');
  const path     = `${S.cid}/sales/${saleId}/${Date.now()}_${safeName}`;
  input.disabled = true;

  const { error: upErr } = await supabase.storage.from('rms-documents').upload(path, file, { upsert: false });
  if (upErr) {
    toast('Upload failed: ' + upErr.message, 'err');
    input.disabled = false;
    input.value    = '';
    return;
  }

  const { data: { publicUrl } } = supabase.storage.from('rms-documents').getPublicUrl(path);

  const res = await supabase.rpc('upload_sale_document', {
    p_company_id:    S.cid,
    p_sale_id:       saleId,
    p_document_type: docType.trim() || 'Sale Document',
    p_document_name: file.name,
    p_document_url:  publicUrl,
    p_uploaded_by:   S.uid || null,
  });

  input.disabled = false;
  input.value    = '';

  if (res.error || !res.data?.success) { toast('DB error: ' + (res.error?.message || res.data?.error || 'unknown'), 'err'); return; }
  toast('Document uploaded');
  rSaleDetail();
}

async function deleteSaleDoc(id) {
  if (!confirm('Remove this document?')) return;
  const res = await supabase.rpc('delete_sale_document', { p_id: id, p_company_id: S.cid });
  if (res.error || !res.data?.success) { toast(res.error?.message || res.data?.error || 'Delete failed', 'err'); return; }
  toast('Document removed');
  rSaleDetail();
}

// ══ PRINT: PROVISIONAL ALLOTMENT LETTER ════════════════════════════════
// The letter is PRE-PRINTED stationery (8.5in × 14.5in — slightly longer than
// Legal). The physical sheet already carries the logos, the three title lines,
// all four body paragraphs, both signature blocks, the seal and the footer.
// Only the blank band between the title block and "Dear Member," is ours, so
// the 'member' / 'office' modes print NOTHING except that band, positioned
// absolutely on a zero-margin page. 'full' reproduces the whole sheet for plain
// paper (when pre-printed stock runs out or a PDF has to be emailed).
//
// ── CALIBRATION ────────────────────────────────────────────────────────
// AL_TOP / AL_SIDE / AL_BAND were measured off a photo of the real sheet and
// MUST be trued against a test print — nudge them, don't rebuild the layout.
// Print with margins = None and scale = 100%, or the overlay drifts.
const AL_TOP  = 3.30;   // in — sheet top edge → top of the blank band
const AL_SIDE = 1.10;   // in — left/right margin, matched to the printed text block
const AL_BAND = 2.60;   // in — height of the blank band (title bottom → "Dear Member,")
const AL_PAD  = 0.25;   // in — the text starts this far down the band (2026-10-14: lower, larger, no box round MID/Unit/Floor/Area)

const AL_PAGE_W = 8.5;
const AL_PAGE_H = 14.5;

// ══ AWAMI — FROZEN 2026-10-26 ══════════════════════════════════════════
// Trued against Rashid's test print on the pre-printed Awami sheet: the box
// clears the title above and the printed "DEAR CLIENT" below. Its position and
// size are FIXED here, independent of AL_TOP / AL_PAD (those stay for the other
// companies) and of the data: every Awami letter prints exactly this box,
// whatever the length of the name or address (the address is held to 2 lines,
// the other values to 1). It drifted before because the box grew with its
// content (22-Oct: the currency note beside the address).
// scripts/check-allotment-frozen.js measures the printed box and runs in the
// push gate: change anything here or in _alCSS / _alBand that moves it and the
// push fails. Only change these after a new test print on the real sheet.
const AL_AWAMI = Object.freeze({
  top:    3.45,   // in — sheet top edge → top border of the box
  side:   1.10,   // in — sheet left/right edge → box sides
  height: 1.78    // in — box height, border included
});
// FMH (2026-12-19): the Awami box, same top and sides, but taller — on FMH's
// sheet the printed body starts lower (about 5.90in, the AL_TOP + AL_BAND
// calibration taken off the FMH sheet), and the 1.78in box left a wide gap
// above it. Rows are spaced out to fill the height. Change only after a test print.
const AL_FMH_HEIGHT = 2.25;   // in — box height, border included (bottom at 5.70in)

function _alCSS() {
  return '@page{size:' + AL_PAGE_W + 'in ' + AL_PAGE_H + 'in;margin:0}' +
    '*{box-sizing:border-box}html,body{margin:0;padding:0}' +
    'body{font-family:"Times New Roman",Times,Georgia,serif;color:#111;' +
      '-webkit-print-color-adjust:exact;print-color-adjust:exact}' +
    '.al-page{position:relative;width:' + AL_PAGE_W + 'in;height:' + AL_PAGE_H + 'in;overflow:hidden;page-break-after:always}' +
    '.al-page:last-child{page-break-after:auto}' +
    // The data band — the only thing that prints on pre-printed stock.
    '.al-band{position:absolute;left:' + AL_SIDE + 'in;right:' + AL_SIDE + 'in;top:' + AL_TOP + 'in;height:' + AL_BAND + 'in;padding-top:' + AL_PAD + 'in;overflow:hidden}' +
    // one block round all the data (2026-10-14); flow-root keeps the floated MID column inside it
    '.al-wrap{display:flow-root;border:1.3px solid #111;border-radius:4px;padding:8px 14px 9px}' +
    '.al-box{float:right;padding:0 0 0 4px;min-width:2.0in;margin:0 0 4px 14px}' +
    '.al-br{display:flex;align-items:baseline;justify-content:space-between;gap:16px;line-height:1.45}' +
    '.al-br span{font-size:11px;font-weight:bold;letter-spacing:1px;text-transform:uppercase;color:#555;flex:none}' +
    '.al-br b{font-size:16px;text-align:right}' +
    '.al-l{display:flex;font-size:16px;line-height:1.45}' +
    '.al-l .k{width:1.45in;flex:none;color:#333}' +
    '.al-l .v{font-weight:bold;flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}' +
    '.al-l .v.wrap{white-space:normal}' +
    '.al-split{display:flex;gap:18px}.al-split>*{flex:1;min-width:0}' +
    '.al-addr{clear:both}' +
    // Awami — FROZEN (see AL_AWAMI): currency note in the right column, address
    // full width on at most 2 lines, a box of fixed position and size.
    '.al-band.al-band-aw{top:' + AL_AWAMI.top + 'in;left:' + AL_AWAMI.side + 'in;right:' + AL_AWAMI.side + 'in;' +
      'height:' + AL_AWAMI.height + 'in;padding-top:0}' +
    '.al-band-aw .al-aw{height:' + AL_AWAMI.height + 'in;overflow:hidden;padding:4px 14px 5px}' +
    '.al-band-aw .al-aw .al-l,.al-band-aw .al-aw .al-br{line-height:1.24}' +
    '.al-aw .al-2l{display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;white-space:normal;font-size:15px}' +
    // FMH: the same box, taller, rows spaced to fill it (AL_FMH_HEIGHT)
    '.al-band.al-band-aw.al-band-fmh{height:' + AL_FMH_HEIGHT + 'in}' +
    '.al-band-fmh .al-aw{height:' + AL_FMH_HEIGHT + 'in;padding:9px 14px 8px}' +
    '.al-band-fmh .al-aw .al-l,.al-band-fmh .al-aw .al-br{line-height:1.55}' +
    // on screen only, never printed: the print settings the sheet needs
    '.al-howto{display:none}@media screen{.al-howto{display:block;position:fixed;top:0;left:0;right:0;z-index:9;' +
      'background:#fff7d6;border-bottom:1px solid #d9b84a;font:13px/1.45 Arial,sans-serif;padding:8px 14px;color:#5a4500}}';
}

// The data band — identical on every mode, so the overlay and the full letter
// can never disagree about what was allotted.
function _alBand(d, c, noteNo, fmh) {
  const v     = x => (x === null || x === undefined || String(x).trim() === '') ? '—' : esc(String(x));
  const money = x => (x === null || x === undefined || x === '' || isNaN(Number(x)))
    ? '—' : 'PKR ' + Number(x).toLocaleString('en-US', { maximumFractionDigits: 0 });
  const dated = d.sale_date
    ? new Date(d.sale_date + 'T00:00:00').toLocaleDateString('en-GB', { day: '2-digit', month: 'short', year: 'numeric' })
    : '—';
  // MID = the client code (owner's call, 2026-08-05). Imported FMH clients carry
  // FMH-C-0018, newer ones CLT-2026-0014 — both are the member's identity here.
  const mid  = c.client_code || d.client_code || '—';
  const area = d.area_sqft ? Number(d.area_sqft).toLocaleString('en-US', { maximumFractionDigits: 2 }) + ' sft' : '—';
  const br   = (l, x) => '<div class="al-br"><span>' + l + '</span><b>' + v(x) + '</b></div>';

  const aw = noteNo !== undefined;   // Awami: currency note in the right column, address on 2 lines
  return '<div class="al-band' + (aw ? ' al-band-aw' : '') + (aw && fmh ? ' al-band-fmh' : '') + '"><div class="al-wrap' + (aw ? ' al-aw' : '') + '">' +
    '<div class="al-box">' +
      br('MID',   mid) +
      br('Unit',  d.unit_no) +
      br('Floor', d.floor_label) +
      '<div class="al-br"><span>Area</span><b>' + area + '</b></div>' +
      (aw ? br('Currency Note', noteNo) : '') +
    '</div>' +
    '<div class="al-l"><div class="k">Member Name</div><div class="v">' + v(d.client_name || c.full_name) + '</div></div>' +
    '<div class="al-l"><div class="k">S/O, D/O, W/O</div><div class="v">' + v(c.father_name) + '</div></div>' +
    '<div class="al-l"><div class="k">CNIC</div><div class="v">' + v(c.cnic) + '</div></div>' +
    '<div class="al-l"><div class="k">Mobile</div><div class="v">' + v(c.phone_primary) + '</div></div>' +
    (aw
      ? '<div class="al-l al-addr"><div class="k">Address</div><div class="v al-2l">' + v(c.address) + '</div></div>'
      : '<div class="al-l"><div class="k">Address</div><div class="v wrap">' + v(c.address) + '</div></div>') +
    '<div class="al-split">' +
      '<div class="al-l"><div class="k">Net Price</div><div class="v">' + money(d.net_amount) + '</div></div>' +
      '<div class="al-l"><div class="k" style="width:0.7in">Dated</div><div class="v">' + dated + '</div></div>' +
    '</div>' +
  '</div></div>';
}

// Full letter for plain paper — same sheet size, so it reads identically to the
// pre-printed stock. Company address / phone / website come from the company
// record; whatever is blank there simply prints blank (never invented).
function _alFullPage(d, c, copyLabel, noteNo) {
  const br      = window._cobranding || {};
  let logo = br.logo_url || null;
  try { if (typeof getCoLogo === 'function') logo = getCoLogo() || logo; } catch (e) { /* branding not loaded */ }
  const project = d.project_name || br.company_name || '';
  const coAddr  = br.address_full || br.address || '';
  const coPhone = br.business_phone || '';
  const coMail  = br.business_email || '';
  const coWeb   = br.website || '';
  const place   = coAddr || d.project_location || '';

  let h = '<div class="al-page" style="padding:0.45in">';
  h += '<div style="border:2px dashed #111;height:100%;padding:0.35in 0.45in;display:flex;flex-direction:column">';

  h += '<div style="display:flex;justify-content:space-between;align-items:flex-start;min-height:0.85in">' +
       (logo ? '<img src="' + esc(logo) + '" style="height:0.8in;max-width:2.1in;object-fit:contain">' : '<div></div>') +
       '<div style="text-align:right;font-size:11px;letter-spacing:1px;color:#444">' +
         (br.company_name ? 'A PROJECT OF<br><b style="font-size:14px;letter-spacing:0;color:#111">' + esc(br.company_name) + '</b>' : '') +
       '</div></div>';

  h += '<div style="text-align:center;margin-top:0.18in">' +
       '<div style="font-size:22px;font-weight:bold;letter-spacing:.5px">PROVISIONAL ALLOTMENT LETTER</div>' +
       '<div style="font-size:17px;font-weight:bold;margin-top:5px">' + esc(copyLabel) + '</div>' +
       '<div style="font-size:17px;font-weight:bold;margin-top:4px">' + esc(project) + '</div>' +
       '</div>';

  // The band is absolutely positioned against the PAGE, so it lands in exactly
  // the same spot as on the pre-printed sheet.
  h += _alBand(d, c, noteNo);

  h += '<div style="margin-top:' + (AL_TOP + AL_BAND - 1.55).toFixed(2) + 'in;font-size:14px;line-height:1.62;text-align:justify">';
  h += '<p style="margin:0 0 11px"><b>Dear Member,</b></p>';
  h += '<p style="margin:0 0 11px">Management of <b>' + esc(project) + '</b> is pleased to allot you above mentioned Unit at <b><u>' + esc(project) + '</u></b>' +
       (place ? ', at <b><u>' + esc(place) + '</u></b>' : '') +
       '. By virtue of this allotment you are bound by terms and conditions mentioned overleaf and adhere to the bye-laws as approved from time to time by the management. The physical possession of unit shall be handed over to you as per the agreed terms and conditions.</p>';
  h += '<p style="margin:0 0 11px">Detail of your <b>Unit</b> and MID number is given on top right corner of this letter. Please always quote your MID number for all future correspondence/query.</p>';
  h += '<p style="margin:0 0 11px">The Member shall ensure timely payment of the Installments through cash, pay order, demand draft or electronic funds Transfer to company account to avoid cancellation.</p>';
  h += '<p style="margin:0">Assuring you of our best co-operation and services at all times.</p>';
  h += '</div>';

  h += '<div style="flex:1 1 auto;min-height:0.5in"></div>';
  h += '<div style="display:flex;justify-content:space-between;font-size:11px;line-height:1.4">' +
       '<div><b>Chief Executive Officer</b><br>' + esc(br.company_name || '') + '</div>' +
       '<div style="text-align:right"><b>Director (Finance)</b><br>' + esc(br.company_name || '') + '</div>' +
       '</div>';

  h += '<div style="text-align:center;margin-top:0.22in;font-size:10.5px;line-height:1.5;color:#333">' +
       '<b style="letter-spacing:1px">PROJECT ADDRESS:</b>' +
       (coAddr  ? '<br>' + esc(coAddr) : '') +
       (coPhone ? '<br>C: ' + esc(coPhone) : '') +
       (coMail  ? '<br>E: ' + esc(coMail) : '') +
       (coWeb   ? '<br>W: ' + esc(coWeb) : '') +
       '</div>';

  h += '</div></div>';
  return h;
}

async function printAllotmentLetter() {
  const d = _salCurrentDetail;
  if (!d) { toast('No sale loaded', 'warn'); return; }

  const sel  = document.getElementById('sd-allot-mode');
  const mode = (sel && sel.value) || 'member';

  // Awami (Rashid, 2026-10-22) and FMH (2026-12-19, the same pre-printed
  // sheet): the currency note number is asked every time and is required; it
  // prints in the right column, and the box is the frozen AL_AWAMI one. It is
  // saved on the sale and one note can belong to one sale only (20261022a), so
  // a reprint offers the saved number. Other companies print the letter as before.
  // By the project too, not only by the cid (umbrella logins).
  const isAwami = S.cid === '96d210e7-e63b-4ef0-b1d0-74e622eac7ce' || /awami/i.test(String(d.project_name || '')) ||
                  S.cid === '71d33e07-e55c-49af-8f5b-fdd7fd6e8612' || /manzil/i.test(String(d.project_name || ''));
  // FMH's sheet: the same box, taller (AL_FMH_HEIGHT); the plain-paper full letter is unchanged
  const isFmh = !/awami/i.test(String(d.project_name || '')) &&
                (S.cid === '71d33e07-e55c-49af-8f5b-fdd7fd6e8612' || /manzil/i.test(String(d.project_name || '')));
  let noteNo;
  if (isAwami) {
    let saved = '';
    try {
      const g = await supabase.rpc('sale_currency_note', { p_sale_id: d.id, p_company_id: S.cid });
      if (!g.error && g.data && g.data.success) saved = g.data.note || '';
    } catch (e) { /* ask with an empty box */ }
    const noteIn = window.prompt('Currency note number:', saved);
    if (noteIn === null) return;
    if (!noteIn.trim()) { toast('Enter the currency note number to print the allotment letter', 'warn'); return; }
    const sv = await supabase.rpc('sale_currency_note', { p_sale_id: d.id, p_company_id: S.cid, p_note: noteIn });
    if (sv.error || !sv.data || !sv.data.success) {
      toast((sv.data && sv.data.message) || (sv.error && sv.error.message) || 'Could not save the currency note number', 'err');
      return;
    }
    noteNo = sv.data.note;
  }

  // Full client row — father_name / cnic / phone_primary / address only exist on
  // the clients table, not on the sale detail payload.
  let c = {};
  if (d.client_id) {
    try {
      const r = await supabase.rpc('get_client_by_id', { p_id: d.client_id, p_company_id: S.cid });
      if (!r.error && r.data) c = r.data;
    } catch (e) { /* blank fields rather than no letter */ }
  }

  let body;
  if (mode === 'full') {
    body = _alFullPage(d, c, 'MEMBER COPY', noteNo) + _alFullPage(d, c, 'OFFICE COPY', noteNo);
  } else if (mode === 'both') {
    body = '<div class="al-page">' + _alBand(d, c, noteNo, isFmh) + '</div>' +
           '<div class="al-page">' + _alBand(d, c, noteNo, isFmh) + '</div>';
  } else {
    body = '<div class="al-page">' + _alBand(d, c, noteNo, isFmh) + '</div>';
  }
  // The frozen box only lands right with these dialog settings (Awami overlay).
  if (isAwami && mode !== 'full') {
    body = '<div class="al-howto"><b>Printing on the pre-printed sheet:</b> in the print window set ' +
           '<b>Margins: None</b> and <b>Scale: 100</b> (not "Fit to page"). This yellow note does not print.</div>' + body;
  }

  const title = 'Provisional Allotment Letter — ' + (d.sale_number || '');
  const html  = '<!DOCTYPE html><html><head><meta charset="UTF-8"><title>' + esc(title) +
                '</title><style>' + _alCSS() + '</style></head><body>' + body + '</body></html>';
  NXPrint.emit(html, title);
}


// ══ PRINT: APPLICATION / BOOKING FORM ══════════════════════════════════
// Overlay for the PRE-PRINTED project sheet (Legal, 8.5in × 14in). The sheet
// already carries the logo + building photo header, the gold band and the
// "A project of" footer, so only the data prints — every piece absolutely
// placed on a zero-margin page, like the allotment letter. Layout copied from
// the owner's reference (Sajid Jahangir, booking 280, 2026-10-09): label on the
// left, value in a box, photo boxes on the right, "Application Form" in the
// gold band, body running down to the signatures beside the footer logo.
//
// ── CALIBRATION ────────────────────────────────────────────────────────
// Every y below is inches from the sheet's top edge, measured off photos of
// the reference print and a test print. If the whole body sits high or low,
// change AF_DY only; don't rebuild the layout. Print at scale 100%.
const AF_DY = 0.63;     // in — shifts the body up (−) or down (+); 0.30 since the 2026-10-09 test print sat on the gold band;
                        // 0.63 since 2026-10-14, when the title came down by the same 0.33 (Rashid: lower, centred)
const AF_TT = 2.25;     // in — the "Application Form" title, centred across the sheet (was 1.72, at the left; 2.05, then 2.25 on 2026-10-14, title only)
const AF_SQ = 0.82;     // below the top grid, gaps AND box heights are pulled in by this much so the signatures get room (2026-10-09)
const AF_SIG = 12.38;   // in — the signature line, fixed: it does not move with AF_DY or AF_SQ

async function printApplicationForm() {
  const d = _salCurrentDetail;
  if (!d) { toast('No sale loaded', 'warn'); return; }

  const sizeSel = document.getElementById('sd-appform-size');
  const size    = (sizeSel && sizeSel.value === 'A4') ? 'A4' : 'Legal';

  // Full client row — occupation / monthly_income / ntn / next_of_kin / photos
  // all surface via get_client_by_id's to_jsonb(clients).
  let c = {};
  if (d.client_id) {
    try {
      const r = await supabase.rpc('get_client_by_id', { p_id: d.client_id, p_company_id: S.cid });
      if (!r.error && r.data) c = r.data;
    } catch (e) { /* fall back to blank boxes */ }
  }

  // The layout is drawn once on a Legal sheet; A4 gets the same sheet scaled.
  const pageW = size === 'A4' ? 8.27  : 8.5;
  const pageH = size === 'A4' ? 11.69 : 14;
  const k     = size === 'A4' ? Math.min(8.27 / 8.5, 11.69 / 14) : 1;

  const v = x => (x === null || x === undefined || String(x).trim() === '') ? '' : esc(String(x));
  const saleDate = (() => {
    if (!d.sale_date) return '';
    const t = new Date(String(d.sale_date).slice(0, 10) + 'T00:00:00');
    if (isNaN(t)) return '';
    return String(t.getDate()).padStart(2, '0') + '-' + t.toLocaleDateString('en-GB', { month: 'long' }) + '-' + t.getFullYear();
  })();
  // 03109192367 → 0310-9192367, as written on the reference; anything else as-is
  const phone = x => {
    const raw = String(x || '').trim(); if (!raw) return '';
    let n = raw.replace(/[^\d]/g, '');
    if (/^92\d{10}$/.test(n)) n = '0' + n.slice(2);
    return /^0\d{10}$/.test(n) ? n.slice(0, 4) + '-' + n.slice(4) : esc(raw);
  };
  const money = x => (x === null || x === undefined || x === '' || isNaN(Number(x))) ? '' : 'PKR ' + Number(x).toLocaleString('en-US');
  const nat   = c.country ? (c.country === 'Pakistan' ? 'Pakistani' : c.country) : 'Pakistani';
  const area  = d.area_sqft ? Number(d.area_sqft).toFixed(2) : '';
  const ut    = String(d.unit_type || '');
  const kind  = /bed|apartment|flat|studio|penthouse|residen/i.test(ut) ? 'Residential'
              : /shop|office|commercial|kiosk|showroom|counter/i.test(ut) ? 'Commercial' : '';

  // Nominee: the sale's own first (a buyer with two units names one per unit — GF-250 / GF-251,
  // 20261125a), then the client's next-of-kin for older sales that never stored one.
  const ownNom   = !!d.nominee_name;
  const nomName  = d.nominee_name     || c.next_of_kin_name     || '';
  const nomCnic  = ownNom ? (d.nominee_cnic || '') : (c.next_of_kin_cnic || '');
  const nomRel   = ownNom ? (d.nominee_relation || '') : (c.next_of_kin_relation || '');
  const nomPhoto = d.nominee_photo_url
    || ((!ownNom || d.nominee_name === c.next_of_kin_name) ? (c.next_of_kin_photo_url || '') : '');

  const Y = y => ((y > 3.6 ? 3.6 + (y - 3.6) * AF_SQ : y) + AF_DY).toFixed(3) + 'in';
  const X = x => x.toFixed(3) + 'in';
  // a label at lx and its box from bx, bw wide — the label sits on the box's middle
  const row = (label, lx, bx, bw, y, val, h, extra) => {
    h = h || 0.36;
    const tall = h > 0.4;
    if (y > 3.6) h *= AF_SQ;
    return '<div class="lb" style="left:' + X(lx) + ';top:' + Y(y) + ';width:' + X(bx - lx - 0.08) + ';height:' + X(h) + '">' + label + '</div>' +
      '<div class="bx' + (tall ? ' tall' : '') + '" style="left:' + X(bx) + ';top:' + Y(y) + ';width:' + X(bw) + ';height:' + X(h) + '">' +
        '<span>' + val + '</span>' + (extra || '') + '</div>';
  };
  const photo = (x, y, w, h, url, ph) =>
    '<div class="ph" style="left:' + X(x) + ';top:' + Y(y) + ';width:' + X(w) + ';height:' + X(y > 3.6 ? h * AF_SQ : h) + '">' +
      (url ? '<img src="' + esc(url) + '">' : '<i>' + ph + '</i>') + '</div>';
  const rule = y => '<div class="rl" style="top:' + Y(y) + '"></div>';
  const head = (t, y) => '<div class="hd" style="top:' + Y(y) + '">' + t + '</div>';

  const css =
    '@page{size:' + pageW + 'in ' + pageH + 'in;margin:0}' +
    '*{box-sizing:border-box}html,body{margin:0;padding:0}' +
    'body{font-family:Arial,Helvetica,sans-serif;color:#111;-webkit-print-color-adjust:exact;print-color-adjust:exact}' +
    '.pg{width:' + pageW + 'in;height:' + pageH + 'in;overflow:hidden;position:relative}' +
    '.sh{position:absolute;left:0;top:0;width:8.5in;height:14in;transform-origin:0 0;transform:scale(' + k + ')}' +
    '.sh>*{position:absolute}' +
    '.tt{left:0;width:8.5in;text-align:center;font-size:21px;font-weight:bold;color:#1c2633;line-height:0.36in}' +
    '.lb{display:flex;align-items:center;font-size:13.5px;color:#222;line-height:1.15}' +
    '.bx{border:1.3px solid #555;border-radius:3px;padding:0 8px;display:flex;align-items:center;justify-content:space-between;font-size:14px;color:#111;overflow:hidden}' +
    '.bx span{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}' +
    '.bx.tall{align-items:flex-start;padding-top:5px}.bx.tall span{white-space:normal;line-height:1.3}' +
    '.bx em{font-style:normal;color:#222;flex:none;padding-left:8px}' +
    '.ph{border:1.3px solid #555;border-radius:3px;padding:6px;display:flex;align-items:center;justify-content:center;overflow:hidden}' +
    '.ph img{width:100%;height:100%;object-fit:cover}' +
    '.ph i{font-style:normal;font-size:11px;color:#999;text-transform:uppercase;letter-spacing:1px;text-align:center}' +
    '.rl{left:0.7in;width:7.4in;border-top:1.3px solid #444}' +
    '.hd{left:0.85in;font-size:15px;font-weight:bold;text-decoration:underline;color:#111}' +
    '.dt{left:0.7in;width:5.55in;font-size:13.5px;line-height:1.4;color:#111}' +
    '.sg{width:2.5in;border-top:1.3px solid #222;padding-top:5px;font-size:14px;text-align:center;color:#111}';

  // columns: single rows + photo, then the two-up rows
  const L = 0.85, BX = 1.95, MAINW = 4.55, PX = 6.75, PW = 1.3;
  const RL = 4.15, RB = 5.25, LW = 2.0, RW = 2.8;

  let b = '<div class="pg"><div class="sh">';
  b += '<div class="tt" style="top:' + AF_TT + 'in">Application Form</div>';

  // top grid — three columns, three rows
  const g1 = (l, val, y, ex) => row(l, 0.85, 1.85, 1.52, y, val, 0.36, ex);
  const g2 = (l, val, y) => row(l, 3.5, 4.04, 1.45, y, val);
  const g3 = (l, val, y) => row(l, 5.63, 6.47, 1.63, y, val);
  b += g1('Booking No', v(d.sale_number), 2.28) + g2('MID #', v(c.client_code), 2.28) + g3('Date', saleDate, 2.28);
  b += g1('Unit Address', v(d.unit_no), 2.74)   + g2('Floor', v(d.floor_label), 2.74) + g3('Category', v(ut), 2.74);
  b += g1('Size', area, 3.20, area ? '<em>Sqft</em>' : '') + g2('Type', kind, 3.20);

  // client
  b += rule(3.72) + head('Client Information', 3.80);
  b += row('Name', L, BX, MAINW, 4.20, v(c.full_name || d.client_name));
  b += row('S/O D/O W/O', L, BX, MAINW, 4.66, v(c.father_name));
  b += row('CNIC #', L, BX, MAINW, 5.12, v(c.cnic));
  // permanent and current (20261111a); a client with one address prints it on both lines, as before
  b += row('Permanent<br>Address', L, BX, MAINW, 5.58, v(c.address), 0.58);
  b += row('Current<br>Address', L, BX, MAINW, 6.26, v(c.current_address || c.address), 0.58);
  b += photo(PX, 4.20, PW, 1.72, c.client_photo_url, 'Affix<br>Photograph');

  b += row('Phone Off.', L, BX, LW, 6.98, '') + row('Phone Res #', RL, RB, RW, 6.98, phone(c.phone_secondary));
  b += row('Mobile #', L, BX, LW, 7.44, phone(c.phone_primary)) + row('Email ID:', RL, RB, RW, 7.44, v(c.email));
  b += row('Occupation', L, BX, LW, 7.90, v(c.occupation)) + row('Nationality', RL, RB, RW, 7.90, v(nat));
  b += row('Monthly Income', 0.7, BX, LW, 8.36, money(c.monthly_income)) + row('NTN#', RL, RB, RW, 8.36, v(c.ntn));

  // nominee
  b += rule(8.84) + head('Nominee Information', 8.92);
  b += row('Name', L, BX, MAINW, 9.30, v(nomName));
  b += row('CNIC No.', L, BX, MAINW, 9.74, v(nomCnic));
  b += row('Relation with<br>Buyer', L, BX, MAINW, 10.18, v(nomRel));
  b += row('Address', L, BX, MAINW, 10.62, v(c.next_of_kin_address || ''), 0.58);   // the nominee's; was left blank
  b += photo(PX, 9.30, PW, 1.90, nomPhoto, 'Photo /<br>Thumb');

  // declaration — the reference's own words
  b += '<div class="hd" style="left:0.7in;top:' + Y(11.36) + '">Declaration</div>';
  b += '<div class="dt" style="top:' + Y(11.64) + '">I further agree to pay all the dues (down payment and installments) and abide by all the existing rules and regulations agreed with the terms which may be prescribed by the management of the project from time to time.</div>';

  // signatures — left of the footer's "A project of" logo
  b += '<div class="sg" style="left:0.7in;top:' + AF_SIG + 'in">Signature of Applicant</div>';
  b += '<div class="sg" style="left:3.6in;top:' + AF_SIG + 'in">Authorized Signature</div>';
  b += '</div></div>';

  const docHtml = '<!DOCTYPE html><html><head><meta charset="UTF-8"><title>Application Form — ' +
    esc(d.sale_number || '') + '</title><style>' + css + '</style></head><body>' + b + '</body></html>';
  NXPrint.emit(docHtml, 'Application Form — ' + (d.sale_number || ''));
}

// ══ PRINT: DEMAND NOTICE ═══════════════════════════════════════════════

function printDemandNotice(idx) {
  const d = _salCurrentDetail;
  if (!d) { toast('No sale loaded', 'warn'); return; }

  const allInst = Array.isArray(d.installments) ? d.installments : [];
  let inst;
  if (idx !== undefined && idx !== null) {
    inst = allInst[idx];
  } else {
    const sel = document.getElementById('sd-demand-inst');
    inst = sel ? allInst[Number(sel.value)] : null;
  }
  if (!inst) { toast('No installment selected', 'warn'); return; }

  const fmtPKR      = n => 'PKR ' + Number(n || 0).toLocaleString('en-US', { maximumFractionDigits: 0 });
  const dueDate     = inst.due_date ? new Date(inst.due_date).toLocaleDateString('en-IN', { day: '2-digit', month: 'long', year: 'numeric' }) : '—';
  const outstanding = Math.max(0, Number(inst.amount_due || 0) - Number(inst.amount_paid || 0));
  const isOverdue   = inst.due_date && inst.due_date < td();
  const instLabel   = Number(inst.installment_number) > 0
    ? _ordinal(inst.installment_number) + ' Installment'
    : (inst.notes || 'Installment');

  const w = _pw('Demand Notice — ' + (d.sale_number || ''), _pCSS('A4'));
  if (!w) return;

  const kv = (l, v) => '<tr><td style="background:#f5f7fa;font-weight:700;color:#555;width:180px">' + l + '</td><td>' + v + '</td></tr>';

  let h = _lh('Demand Notice', d.project_name);
  h += '<div class="body">';
  h += '<div class="doc-title" style="color:#b91c1c;border-color:#b91c1c">Payment Demand Notice</div>';
  h += '<p style="margin-bottom:10px">Dear <b>' + esc(d.client_name || 'Valued Customer') + '</b>,</p>';
  h += '<p style="margin-bottom:12px;line-height:1.7">This is a formal demand notice for your outstanding installment payment due for the property allotted to you. Please arrange payment at the earliest to avoid any default charges.</p>';
  h += '<table>';
  h += kv('Sale Number', '<span style="font-family:monospace">' + esc(d.sale_number || '—') + '</span>');
  h += kv('Client Name', esc(d.client_name || '—'));
  h += kv('Project', esc(d.project_name || '—'));
  h += kv('Unit No.', esc(d.unit_no || '—') + (d.floor_label ? ' — ' + esc(d.floor_label) : ''));
  h += kv('Installment', esc(instLabel) + (isOverdue ? ' <span style="background:#fee2e2;color:#dc2626;border:1px solid #fca5a5;padding:1px 7px;border-radius:10px;font-size:9px;font-weight:700">OVERDUE</span>' : ''));
  h += kv('Due Date', '<span style="font-weight:700;color:' + (isOverdue ? '#dc2626' : '#111') + '">' + dueDate + '</span>');
  h += kv('Amount Due', '<b>' + fmtPKR(inst.amount_due) + '</b>');
  if (Number(inst.amount_paid) > 0) h += kv('Amount Paid', '<span style="color:#16a34a">' + fmtPKR(inst.amount_paid) + '</span>');
  h += '</table>';
  h += '<div style="text-align:center;background:#fef2f2;border:2px solid #fca5a5;border-radius:8px;padding:16px;margin:14px 0;-webkit-print-color-adjust:exact;print-color-adjust:exact">'
     + '<div style="font-size:10px;color:#7f1d1d;font-weight:700;text-transform:uppercase;letter-spacing:.8px;margin-bottom:4px">Outstanding Amount</div>'
     + '<div style="font-size:26px;font-weight:800;color:#b91c1c">' + fmtPKR(outstanding) + '</div></div>';
  h += '<p style="line-height:1.7">Kindly deposit the outstanding amount via bank transfer or visit our office. Failure to pay within <b>7 days</b> of this notice may result in penalty charges as per your agreement.</p>';
  h += '<p>For payment or queries, please contact us immediately.</p>';
  h += '<div class="no-break">' + _sigBlock({ label: 'Client Acknowledgement', value: d.client_name || '' }) + '</div>';
  h += '</div>';

  w.document.write(h);
  _pclose(w);
}

// ══ PRINT: POSSESSION LETTER ═══════════════════════════════════════════

function printPossessionLetter() {
  const d = _salCurrentDetail;
  if (!d) { toast('No sale loaded', 'warn'); return; }
  const br        = window._cobranding || {};
  const H         = br.doc_brand_color || '#1E2D47';
  const printDate = new Date().toLocaleDateString('en-IN', { day: '2-digit', month: 'long', year: 'numeric' });
  const fmtPKR    = n => 'PKR ' + Number(n || 0).toLocaleString('en-US', { maximumFractionDigits: 0 });
  const saleDate  = d.sale_date ? new Date(d.sale_date).toLocaleDateString('en-IN', { day: '2-digit', month: 'long', year: 'numeric' }) : '—';
  // The possession date is entered by hand beside Print (2026-10-14), never today's date
  const possIn    = (document.getElementById('sd-poss-date') || {}).value || '';
  if (!possIn) { toast('Enter the possession date first', 'warn'); const el = document.getElementById('sd-poss-date'); if (el) el.focus(); return; }
  const possDate  = new Date(possIn + 'T00:00:00').toLocaleDateString('en-IN', { day: '2-digit', month: 'long', year: 'numeric' });

  const html = `<!DOCTYPE html>
<html>
<head>
<meta charset="UTF-8">
<title>Possession Letter — ${d.sale_number || ''}</title>
<style>${_pCSS('A4')}
  p{font-size:12px;line-height:1.9;margin-bottom:12px}
  .hl{font-weight:700;color:${H}}
  .detail-tbl{width:100%;border-collapse:collapse;margin:16px 0}
  .detail-tbl td{padding:8px 14px;font-size:11.5px;border-bottom:1px solid #edf2f7;vertical-align:top}
  .detail-tbl td:first-child{background:#f6f8fa;font-weight:700;color:#57606a;width:190px}
  .detail-tbl tr:last-child td{border-bottom:none}
  ol{margin:10px 0 14px 20px}
  ol li{font-size:11.5px;margin-bottom:6px;line-height:1.7}
</style>
</head>
<body>
  ${_lh('Possession Letter', d.project_name, (typeof S !== 'undefined' && S && S.cid === '96d210e7-e63b-4ef0-b1d0-74e622eac7ce')
       // Awami (2026-10-14): "By 14 Group of Companies" under the name; nothing on the right
       ? { sub: 'By 14 Group of Companies', plain: true } : null)}
  <div style="font-size:11px;color:#57606a;margin:8px 0 14px">Date: ${printDate} &nbsp;|&nbsp; Ref: ${esc(d.sale_number || '—')}</div>

  <div class="doc-title">Possession / Handover Letter</div>

  <p>Dear <span class="hl">${esc(d.client_name || 'Valued Customer')}</span>,</p>
  <p>We are delighted to inform you that possession of the following property is hereby handed over to you. This letter serves as a formal acknowledgement of the transfer of physical possession.</p>

  <table class="detail-tbl">
    <tr><td>Client Name</td><td>${esc(d.client_name || '—')}</td></tr>
    ${d.co_buyer_name ? `<tr><td>Co-buyer / Joint Owner</td><td>${esc(d.co_buyer_name)}</td></tr>` : ''}
    <tr><td>Sale Number</td><td style="font-family:monospace">${esc(d.sale_number || '—')}</td></tr>
    <tr><td>Project</td><td>${esc(d.project_name || '—')}</td></tr>
    <tr><td>Unit No.</td><td>${esc(d.unit_no || '—')}${d.floor_label ? ' — ' + esc(d.floor_label) : ''}</td></tr>
    ${d.unit_type ? `<tr><td>Unit Type</td><td>${esc(d.unit_type)}</td></tr>` : ''}
    ${d.area_sqft ? `<tr><td>Area</td><td>${Number(d.area_sqft).toLocaleString('en-US')} sq ft</td></tr>` : ''}
    <tr><td>Original Sale Date</td><td>${saleDate}</td></tr>
    <tr><td>Possession Date</td><td style="font-weight:700;color:${H}">${possDate}</td></tr>
    <tr><td>Total Sale Value</td><td style="font-weight:700">${fmtPKR(d.net_amount)}</td></tr>
  </table>

  <p>By accepting this possession, you confirm the following:</p>
  <ol>
    <li>You have inspected the property and found it to be in satisfactory condition.</li>
    <li>All keys, access codes, and relevant documents have been received.</li>
    <li>Any outstanding dues remain payable as per the agreed payment schedule.</li>
    <li>Maintenance and utility responsibilities transfer to you from this date.</li>
  </ol>

  <p>Congratulations on your new property. We look forward to a continued relationship with you.</p>

  ${_sigBlock({ label: 'Client Signature', value: '' })}
</body>
</html>`;

  _printHTML(html);
}

// ══ PRINT: SALE SUMMARY ════════════════════════════════════════════════

function printSaleDetail() {
  const d = _salCurrentDetail;
  if (!d) { toast('No sale loaded', 'warn'); return; }
  const fmtPKR    = n => 'PKR ' + Number(n || 0).toLocaleString('en-US', { maximumFractionDigits: 0 });
  const saleDate  = d.sale_date ? new Date(d.sale_date).toLocaleDateString('en-IN', { day: '2-digit', month: 'long', year: 'numeric' }) : '—';

  const installments = (d.installments || []);
  const totalPaid = installments.reduce((s, i) => s + Number(i.amount_paid || 0), 0);
  const totalDue  = installments.reduce((s, i) => s + Number(i.amount_due  || 0), 0);
  const totalOut  = installments.reduce((s, i) => s + Number(i.outstanding || 0), 0);

  const stColor = st => st === 'paid' ? '#15803d' : st === 'overdue' ? '#dc2626' : st === 'partial' ? '#d97706' : '#6b7280';
  const schedRows = installments.map((inst, idx) => {
    const dueDate = inst.due_date ? new Date(inst.due_date).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' }) : '—';
    const statusLabel = inst.status === 'paid' ? 'Paid' : inst.status === 'overdue' ? 'Overdue' : inst.status === 'partial' ? 'Partial' : 'Pending';
    return '<tr>'
      + '<td style="text-align:center">' + (idx + 1) + '</td>'
      + '<td>' + dueDate + '</td>'
      + '<td>' + esc(inst.installment_type || '—') + '</td>'
      + '<td style="text-align:right">' + fmtPKR(inst.amount_due) + '</td>'
      + '<td style="text-align:right">' + fmtPKR(inst.amount_paid) + '</td>'
      + '<td style="text-align:right;font-weight:600;color:' + (Number(inst.outstanding) > 0 ? '#dc2626' : '#15803d') + '">' + fmtPKR(inst.outstanding) + '</td>'
      + '<td style="text-align:center;color:' + stColor(inst.status) + ';font-weight:600">' + statusLabel + '</td>'
      + '</tr>';
  }).join('');

  const w = _pw('Sale Summary — ' + (d.sale_number || ''), _pCSS('A4'));
  if (!w) return;

  const ig = (l, v) => '<div class="ig-item"><span class="ig-lbl">' + l + '</span><span class="ig-val">' + v + '</span></div>';
  const fr = (l, v) => '<div class="row" style="padding:7px 14px"><span class="lbl">' + l + '</span><span class="val">' + v + '</span></div>';

  let h = _lh('Sale Summary', d.project_name);
  h += '<div class="body">';
  h += '<div style="display:flex;justify-content:space-between;align-items:flex-start;margin-bottom:8px">'
     + '<div class="doc-title" style="border:none;margin:0;padding:0">Sale Summary</div>'
     + '<div style="text-align:right"><div style="font-size:8px;text-transform:uppercase;letter-spacing:.5px;color:#888">Sale No</div>'
     + '<div style="font-size:14px;font-weight:700;font-family:monospace">' + esc(d.sale_number || '—') + '</div></div></div>';

  h += '<div class="sec-title">Sale Information</div>';
  h += '<div class="info-grid info-grid-2">';
  h += ig('Client', '<b>' + esc(d.client_name || '—') + '</b>');
  if (d.co_buyer_name) h += ig('Co-buyer', esc(d.co_buyer_name) + (d.co_buyer_cnic ? ' — ' + esc(d.co_buyer_cnic) : ''));
  h += ig('Sale Date', saleDate);
  h += ig('Status', esc(d.status || '—'));
  h += ig('Project', esc(d.project_name || '—'));
  h += ig('Unit No.', '<b>' + esc(d.unit_no || '—') + '</b>');
  if (d.unit_type) h += ig('Unit Type', esc(d.unit_type));
  if (d.area_sqft) h += ig('Area', Number(d.area_sqft).toLocaleString('en-US') + ' sq ft');
  if (d.agent_name) h += ig('Agent', esc(d.agent_name));
  if (d.nominee_name) h += ig('Nominee', esc(d.nominee_name) + ' (' + esc(d.nominee_relation || '—') + ')');
  h += '</div>';

  h += '<div class="sec-title">Financial Summary</div>';
  h += '<div style="border:1px solid #dde;border-radius:4px;overflow:hidden;margin-bottom:12px">';
  h += fr('Total Price', fmtPKR(d.total_amount));
  if (Number(d.discount) > 0) h += fr('Discount', '<span style="color:#dc2626">− ' + fmtPKR(d.discount) + '</span>');
  h += fr('Net Amount', '<b>' + fmtPKR(d.net_amount) + '</b>');
  h += fr('Down Payment', '<span style="color:#15803d">' + fmtPKR(d.down_payment) + '</span>');
  h += fr('Total Collected', '<span style="color:#15803d">' + fmtPKR(totalPaid) + '</span>');
  h += fr('Outstanding Balance', '<span style="color:' + (totalOut > 0 ? '#dc2626' : '#15803d') + ';font-weight:700">' + fmtPKR(totalOut) + '</span>');
  if (Number(d.wht_amount) > 0) h += fr('WHT', fmtPKR(d.wht_amount));
  if (Number(d.cvt_amount) > 0) h += fr('CVT', fmtPKR(d.cvt_amount));
  h += '</div>';

  if (installments.length > 0) {
    h += '<div class="sec-title">Payment Schedule (' + installments.length + ' installments)</div>';
    h += '<table><thead><tr>'
       + '<th style="text-align:center;width:32px">#</th><th>Due Date</th><th>Type</th>'
       + '<th style="text-align:right">Amount Due</th><th style="text-align:right">Paid</th>'
       + '<th style="text-align:right">Outstanding</th><th style="text-align:center">Status</th>'
       + '</tr></thead><tbody>' + schedRows + '</tbody>'
       + '<tfoot><tr><td colspan="3" style="font-weight:700">Total</td>'
       + '<td style="text-align:right;font-weight:700">' + fmtPKR(totalDue) + '</td>'
       + '<td style="text-align:right;font-weight:700">' + fmtPKR(totalPaid) + '</td>'
       + '<td style="text-align:right;font-weight:700;color:' + (totalOut > 0 ? '#dc2626' : '#15803d') + '">' + fmtPKR(totalOut) + '</td>'
       + '<td></td></tr></tfoot></table>';
  }

  if (d.notes) h += '<div class="sec-title">Notes</div><p style="font-size:11px;color:#444;background:#f9fafb;border:1px solid #e1e8ed;border-radius:6px;padding:10px 14px">' + esc(d.notes) + '</p>';

  h += _footer();
  h += '</div>';

  w.document.write(h);
  _pclose(w);
}

// ══ EDIT INSTALLMENT ═══════════════════════════════════════════════════

async function openInstEditModal(instId) {
  const { data, error } = await supabase.rpc('get_installment_for_edit', { p_id: instId, p_company_id: S.cid });
  if (error || !data || data.error) { toast('Could not load installment', 'err'); return; }

  document.getElementById('ie-inst-id').value       = data.id;
  document.getElementById('ie-inst-num').textContent = data.installment_number > 0 ? `#${data.installment_number}` : 'Booking';
  document.getElementById('ie-type').value           = data.installment_type || 'installment';
  document.getElementById('ie-due-date').value       = data.due_date || '';
  document.getElementById('ie-amount-due').value     = data.amount_due || '';
  document.getElementById('ie-notes').value          = data.notes || '';
  document.getElementById('ie-err').textContent      = '';

  om('m-inst-edit');
}

async function saveInstEdit() {
  const instId  = document.getElementById('ie-inst-id').value;
  const dueDate = document.getElementById('ie-due-date').value;
  const amtDue  = document.getElementById('ie-amount-due').value;
  const err     = document.getElementById('ie-err');
  const btn     = document.getElementById('ie-save-btn');

  err.textContent = '';

  if (!dueDate)       { err.textContent = 'Due date is required.'; return; }
  if (!amtDue || isNaN(Number(amtDue)) || Number(amtDue) <= 0) {
    err.textContent = 'Amount must be a positive number.'; return;
  }

  const payload = {
    installment_type: document.getElementById('ie-type').value,
    due_date:         dueDate,
    amount_due:       Number(amtDue),
    notes:            document.getElementById('ie-notes').value.trim() || null,
  };

  btn.disabled    = true;
  btn.textContent = 'Saving…';

  // Look up the parent sale_id for the schedule RPC (single-row update)
  const lookup = await supabase.rpc('get_installment_for_edit', { p_id: instId, p_company_id: S.cid });
  const parentSaleRes = await supabase.rpc('get_sale_for_edit', { p_sale_id: null, p_company_id: S.cid });
  // Simpler path: edit via single-row schedule call. Need sale_id — fetch installment record first.
  const instRow = lookup?.data;
  const saleIdFromInst = window._salCurrentDetail?.id || null;

  if (!saleIdFromInst) { err.textContent = 'Cannot resolve parent sale'; btn.disabled=false; btn.textContent='Save'; return; }

  // Schedule changes are approval-gated server-side for non-admins.
  const _isAdminUser = !!(S && (S.role === 'owner' || S.role === 'admin'));
  let _reason = null;
  if (!_isAdminUser) {
    _reason = await _salMakerCommentPrompt('Approval Required',
      'Editing an installment requires Admin approval. Enter a reason.');
    if (!_reason) { btn.disabled=false; btn.textContent='Save'; return; }
  }

  const res = await supabase.rpc('edit_installment_schedule', {
    p_sale_id: saleIdFromInst,
    p_company_id: S.cid,
    p_schedule: [{ id: instId, ...payload }],
    p_reason: _reason
  });

  btn.disabled    = false;
  btn.textContent = 'Save';

  if (res.data?.status === 'pending_approval') {
    cm('m-inst-edit');
    toast('Installment change submitted for Admin approval', 'ok');
    if (typeof refreshApprovalsBadge === 'function') refreshApprovalsBadge();
    return;
  }
  if (res.error || res.data?.success === false) { err.textContent = res.error?.message || (res.data?.errors?.[0]) || 'Save failed'; return; }
  cm('m-inst-edit');
  toast('Installment updated');
  rSaleDetail();
}

// ══ SCHEDULE EDITOR — adjust/insert/delete lines, balance to net ═══════════
// Never wipes the schedule: edit amounts/dates, insert a line anywhere, delete
// an unpaid line. A live Difference (net − scheduled) must reach zero to save,
// so the admin decides exactly where to put any change. Paid lines are protected.
let _seRows = null, _seNet = 0;

function openScheduleEditor() {
  const d = _salCurrentDetail;
  if (!d) { toast('No sale loaded', 'warn'); return; }
  _seNet = Number(d.net_amount || 0);
  _seRows = (d.installments || []).map(i => ({
    id: i.id || null,
    installment_number: Number(i.installment_number || 0),
    installment_type: i.installment_type || (Number(i.installment_number || 0) === 0 ? 'down_payment' : 'installment'),
    due_date: i.due_date ? String(i.due_date).slice(0, 10) : '',
    amount_due: Number(i.amount_due || 0),
    amount_paid: Number(i.amount_paid || 0),
    notes: i.notes || '',
    _new: false, _deleted: false
  }));
  document.body.insertAdjacentHTML('beforeend', NX.modal({
    id: 'se-modal', title: 'Edit Schedule', size: 'l', onClose: '_seClose()',
    body: `<div style="font-size:12.5px;color:var(--fk-text-muted);margin-bottom:var(--fk-sp-2)">Change amounts/dates, insert a line anywhere, or delete an unpaid line. The schedule must equal the net price before you can save — the difference is shown below, so you decide exactly where to adjust it.</div>
      <div id="se-tbl"></div>
      <div style="margin-top:var(--fk-sp-2)">${NX.button('+ Add line', { variant: 'secondary', size: 'sm', onclick: '_seInsert(-1)' })}</div>
      <div id="se-bar"></div>
      <div class="nx-error" id="se-err" style="display:none;margin-top:var(--fk-sp-2)"></div>`,
    footer: NX.button('Cancel', { variant: 'ghost', onclick: '_seClose()' }) +
            NX.button('Save schedule', { variant: 'primary', attrs: 'id="se-save"', onclick: '_seSave()' })
  }));
  _seRender();
}
function _seClose() { document.getElementById('se-modal')?.closest('.nx-modal-overlay')?.remove(); }

function _seVisible() { return _seRows.filter(r => !r._deleted); }
function _seTotal() { return _seVisible().reduce((s, r) => s + Number(r.amount_due || 0), 0); }
function _seDiff() { return Math.round(_seNet - _seTotal()); }

function _seRender() {
  const rows = _seRows.map((r, idx) => {
    if (r._deleted) return '';
    const paid = Number(r.amount_paid || 0);
    const isBooking = r.installment_type === 'down_payment' || r.installment_number === 0;
    return `<tr>
      <td style="white-space:nowrap;color:var(--fk-text-muted);font-size:12px">${isBooking ? 'Booking' : '#' + r.installment_number}</td>
      <td><input type="date" class="nx-input" style="font-size:12px;padding:4px 6px" value="${esc(r.due_date)}" onchange="_seSet(${idx},'due_date',this.value)"></td>
      <td><input type="number" class="nx-input" style="font-size:12px;text-align:right;padding:4px 6px" value="${r.amount_due}" oninput="_seSet(${idx},'amount_due',this.value)"></td>
      <td style="text-align:right;color:var(--fk-text-muted);font-size:11px;white-space:nowrap">${paid > 0 ? 'paid ' + fMF(paid) : ''}</td>
      <td style="white-space:nowrap;text-align:right">
        <button class="nx-btn nx-btn--ghost nx-btn--sm nx-btn--icon" title="Insert line below" onclick="_seInsert(${idx})">${NX.icon('plus', 13)}</button>
        ${paid > 0 ? '' : `<button class="nx-btn nx-btn--ghost nx-btn--sm nx-btn--icon" title="Delete line" onclick="_seDelete(${idx})">${NX.icon('trash-2', 13)}</button>`}
      </td></tr>`;
  }).join('');
  const tbl = document.getElementById('se-tbl');
  if (tbl) tbl.innerHTML = `<table class="nx-table" style="width:100%"><thead><tr><th>#</th><th>Due date</th><th style="text-align:right">Amount</th><th></th><th></th></tr></thead><tbody>${rows}</tbody></table>`;
  _seRecalc();
}

function _seRecalc() {
  const diff = _seDiff();
  const balanced = Math.abs(diff) < 1;
  const bar = document.getElementById('se-bar');
  if (bar) {
    const col = balanced ? 'var(--fk-success)' : 'var(--fk-danger)';
    bar.innerHTML = `<div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;margin-top:var(--fk-sp-3);padding:10px 12px;border:1px solid var(--fk-border);border-radius:var(--fk-radius-control);background:var(--fk-bg-subtle);font-size:13px">
        <span>Net price <b>${fMF(_seNet)}</b> · Scheduled <b>${fMF(_seTotal())}</b></span>
        <span style="color:${col};font-weight:700">${balanced ? '✓ Balanced' : 'Difference: ' + fMF(diff) + (diff > 0 ? ' (add this)' : ' (remove this)')}</span>
      </div>${balanced ? '' : `<div style="font-size:12px;color:var(--fk-text-muted);margin-top:6px">Where to adjust this? Click <b>+ Add line</b> (a new line is prefilled with ${fMF(diff > 0 ? diff : 0)}) or change any line's amount until the difference is zero.</div>`}`;
  }
  const save = document.getElementById('se-save');
  if (save) { if (balanced) save.removeAttribute('disabled'); else save.setAttribute('disabled', 'disabled'); }
}

function _seSet(idx, key, val) {
  if (!_seRows[idx]) return;
  if (key === 'amount_due') {
    let n = Number(String(val).replace(/[^0-9.]/g, '')) || 0;
    const paid = Number(_seRows[idx].amount_paid || 0);
    if (n < paid) n = paid;   // never below what's already paid
    _seRows[idx].amount_due = n;
  } else { _seRows[idx][key] = val; }
  _seRecalc();
}

function _seInsert(afterIdx) {
  const diff = _seDiff();
  const ref = _seRows[afterIdx] || _seVisible()[_seVisible().length - 1];
  let dd = '';
  if (ref && ref.due_date) { const dt = new Date(ref.due_date); dt.setMonth(dt.getMonth() + 1); dd = dt.toISOString().slice(0, 10); }
  const newRow = { id: null, installment_number: 0, installment_type: 'installment',
    due_date: dd, amount_due: Math.max(0, diff > 0 ? diff : 0), amount_paid: 0, notes: 'Installment', _new: true, _deleted: false };
  const pos = afterIdx < 0 ? _seRows.length : afterIdx + 1;
  _seRows.splice(pos, 0, newRow);
  _seRender();
}

function _seDelete(idx) {
  if (!_seRows[idx]) return;
  if (Number(_seRows[idx].amount_paid || 0) > 0) { toast('Cannot delete a paid installment', 'warn'); return; }
  if (_seRows[idx]._new) _seRows.splice(idx, 1); else _seRows[idx]._deleted = true;
  _seRender();
}

async function _seSave() {
  const err = document.getElementById('se-err');
  const show = (m) => { if (err) { err.textContent = m; err.style.display = 'block'; } };
  if (err) err.style.display = 'none';
  const vis = _seVisible();
  for (const r of vis) {
    if (!r.due_date) return show('Every line needs a due date.');
    if (Number(r.amount_due || 0) <= 0) return show('Every line needs an amount greater than zero.');
  }
  if (Math.abs(_seDiff()) >= 1) return show('Schedule must equal the net price first — adjust the difference to zero.');

  // renumber by due-date (booking → 0, then 1..N) so order stays correct
  const ordered = vis.slice().sort((a, b) => {
    const ab = (a.installment_type === 'down_payment') ? 0 : 1, bb = (b.installment_type === 'down_payment') ? 0 : 1;
    if (ab !== bb) return ab - bb;
    return String(a.due_date).localeCompare(String(b.due_date));
  });
  let n = 0;
  ordered.forEach(r => { if (r.installment_type === 'down_payment') r.installment_number = 0; else { n++; r.installment_number = n; } });

  const payload = [];
  _seRows.forEach(r => {
    if (r._deleted && r.id) { payload.push({ id: r.id, _deleted: true }); return; }
    if (r._deleted) return;
    if (r._new) payload.push({ _new: true, installment_number: r.installment_number, installment_type: r.installment_type, due_date: r.due_date, amount_due: r.amount_due, notes: r.notes || null });
    else if (r.id) payload.push({ id: r.id, installment_number: r.installment_number, installment_type: r.installment_type, due_date: r.due_date, amount_due: r.amount_due, notes: r.notes || null });
  });

  const isAdmin = !!(S && (S.role === 'owner' || S.role === 'admin'));
  let reason = null;
  if (!isAdmin && typeof _salMakerCommentPrompt === 'function') {
    reason = await _salMakerCommentPrompt('Approval Required', 'Editing the schedule requires Admin approval. Enter a reason.');
    if (!reason) return;
  }
  const save = document.getElementById('se-save');
  if (save) { save.setAttribute('disabled', 'disabled'); save.textContent = 'Saving…'; }
  try {
    const res = await supabase.rpc('edit_installment_schedule', { p_sale_id: _salCurrentDetail.id, p_company_id: S.cid, p_schedule: payload, p_reason: reason });
    if (res.data?.status === 'pending_approval') {
      _seClose(); toast('Schedule change submitted for Admin approval', 'ok');
      if (typeof refreshApprovalsBadge === 'function') refreshApprovalsBadge();
      return;
    }
    if (res.error || res.data?.success === false) { show(res.error?.message || (res.data?.errors?.[0]) || 'Save failed'); if (save) { save.removeAttribute('disabled'); save.textContent = 'Save schedule'; } return; }
    _seClose(); toast('Schedule updated'); rSaleDetail();
  } catch (e) { show('Save failed: ' + (e.message || e)); if (save) { save.removeAttribute('disabled'); save.textContent = 'Save schedule'; } }
}
