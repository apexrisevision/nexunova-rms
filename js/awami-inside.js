/* AWAMI · STEP INSIDE (26-Dec-2026). The places inside Awami Market as the architect rendered them, the clips made
   for the launch and the drone footage of the site, with a full-screen viewer that plays like a film: the clip
   first, then the pictures drifting one into the next. Used by the link's dashboard; window.AwamiInside.open(key). */
(function () {
  var I = '/assets/awami/in/', V = '/assets/awami/v/';
  var im = function (n, cap) { return { src: I + n + '.jpg', th: I + 't/' + n + '.jpg', cap: cap }; };
  var ext = function (n, cap) { return { src: '/assets/awami/' + n + '.jpg', th: '/assets/awami/' + n + '.jpg', cap: cap }; };
  var vd = function (n, cap, th) { return { v: V + n + '.mp4', th: th, cap: cap }; };
  var PL = [
    { k: 'market', t: 'Inside the market', s: 'Atrium, escalators, shop corridors',
      i: [vd('atrium', 'Through the atrium', I + 't/market-1.jpg'), vd('escalator', 'Up the escalators', I + 't/market-2.jpg'),
        im('market-1', 'The atrium, escalators to every floor'), im('market-2', 'Galleries round the atrium, under the skylight'), im('market-3', 'A shop corridor'),
        im('market-4', 'Corridor to the far end'), im('market-5', 'Shops and a café along the corridor'), im('market-6', 'The atrium at ground level'),
        im('market-7', 'Shoppers in the corridor'), im('market-8', 'A busy day'), vd('loading', 'Goods come in by truck', I + 't/market-6.jpg')] },
    { k: 'shops', t: 'The shops', s: 'Mobile market, perfumes, two levels',
      i: [vd('shops', 'Past the shops', I + 't/shops-2.jpg'), im('shops-1', 'Two floors of mobile shops'), im('shops-2', 'Mobile phone shops'), im('shops-5', 'The mobile market'),
        im('shops-4', 'Perfume shopfronts'), im('shops-3', 'Inside a perfume shop'), im('shops-6', 'Lifts between the shops')] },
    { k: 'flats', t: 'The flats', s: 'One-bedroom flats, fifth floor',
      i: [im('flat-1', 'Lounge and dining'), im('flat-2', 'Bedroom'), im('flat-3', 'Kitchen'), im('flat-4', 'Bedroom, another view')] },
    { k: 'offices', t: 'Offices', s: 'Workspaces and cabins',
      i: [im('office-1', 'Open workspace'), im('office-2', 'Team room'), im('office-3', "Manager's cabin")] },
    { k: 'fac', t: 'Facilities', s: 'Prayer hall, gym, play area, power',
      i: [im('fac-prayer', 'Prayer hall'), im('fac-ablution', 'Ablution area'), im('fac-gym', 'Gym'), im('fac-play', "Children's play area"), im('fac-power', 'Backup generators')] },
    { k: 'park', t: 'Parking', s: 'Basement parking and the ramp',
      i: [vd('drive-in', 'Drive in, park, walk into the atrium', I + 't/park-2.jpg'), vd('parking', 'Basement parking', I + 't/park-1.jpg'), im('park-1', 'Basement parking'), im('park-2', 'The parking entrance')] },
    { k: 'roof', t: 'The roof', s: 'Garden, seating, play area',
      i: [vd('roof', 'On the roof', I + 't/fac-play.jpg'), im('fac-play', "Children's play area")] },
    { k: 'out', t: 'Outside', s: 'By day and at night',
      i: [vd('outside', 'Round the building', '/assets/awami/r1.jpg'), im('out-shopfront', 'Ground-floor shopfronts'), ext('r1', 'Aerial at dusk'), ext('r2', 'Front at night'),
        ext('r3', 'Corner at dusk'), ext('r4', 'Side at dusk'), ext('r5', 'Aerial by day'), ext('r6', 'Front by day')] },
    { k: 'site', t: 'The site today', s: 'Drone footage, November 2026',
      i: [vd('site-reveal', 'The site from the air · November 2026', I + 't/site-1122-a.jpg'), vd('site-high', 'Looking down on the work · November 2026', I + 't/site-1122-f.jpg'),
        im('site-1122-a', 'Site · 22 November 2026'), im('site-1122-b', 'Site · 22 November 2026'), im('site-1122-c', 'Site · 22 November 2026'),
        im('site-1122-d', 'Site · 22 November 2026'), im('site-1122-e', 'Site · 22 November 2026'), im('site-1122-f', 'Site · 22 November 2026'),
        im('site-1126-a', 'Site · 26 November 2026'), im('site-1126-b', 'Site · 26 November 2026'), im('site-1126-c', 'Site · 26 November 2026'), im('site-1126-d', 'Site · 26 November 2026')] },
    { k: 'loc', t: 'Location', s: 'Beside Karkhano BRT station',
      i: [vd('location', 'Karkhano BRT station is at the door', '/assets/awami/r1.jpg'), ext('r5', 'From the air, by day')] }
  ];
  var BY = {}; PL.forEach(function (p) { BY[p.k] = p; });
  var RM = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;

  var CSS = '#awv{position:fixed;inset:0;z-index:200;background:#000;overflow:hidden;color:#fff;font-family:Inter,"Segoe UI",system-ui,sans-serif;touch-action:pan-y}' +
    '#awv[hidden]{display:none}' +
    '#awv .bg{position:absolute;inset:-40px;background-size:cover;background-position:center;filter:blur(36px) brightness(.45);transform:scale(1.1)}' +
    '#awv .st{position:absolute;inset:0}' +
    '#awv .st>*{position:absolute;inset:0;width:100%;height:100%;opacity:0;transition:opacity 1s ease}' +
    '#awv .st>.on{opacity:1}' +
    '#awv .st>video{object-fit:contain}' +
    '@media (min-aspect-ratio:4/3){#awv .st>video{object-fit:cover}}' +
    "#awv .st>div{opacity:1;transition:none;overflow:hidden}" +
    "#awv .st>div:not(.on){opacity:0}" +
    "#awv .st>div>i{position:absolute;inset:0;background-size:cover;background-position:center;background-repeat:no-repeat;will-change:transform,filter}" +
    "@media (max-aspect-ratio:4/3){#awv .st>div>i{background-size:contain}}" +
    "#awv .st>div.on.fx-dolly{animation:awDolly 1.6s cubic-bezier(.2,.7,.2,1) both}" +
    "#awv .st>div.on.fx-focus{animation:awFocus 1.8s cubic-bezier(.3,.6,.2,1) both}" +
    "#awv .st>div.on.fx-tilt{animation:awTilt 1.6s cubic-bezier(.2,.7,.2,1) both}" +
    "#awv .st>div.on.fx-sweep{animation:awSweep 1.5s cubic-bezier(.6,0,.2,1) both}" +
    "#awv .st>div.on.fx-crane{animation:awCrane 1.8s cubic-bezier(.2,.7,.2,1) both}" +
    "#awv .st>div.on.fx-iris{animation:awIris 1.5s cubic-bezier(.5,0,.2,1) both}" +
    "#awv .st>div.on.fx-leak{animation:awFade 1.4s ease both}" +
    "#awv .st>div.on.fx-leak::after{content:\"\";position:absolute;inset:0;pointer-events:none;mix-blend-mode:screen;background:linear-gradient(100deg,transparent 25%,rgba(255,214,160,.65) 48%,rgba(255,240,215,.35) 55%,transparent 72%);animation:awLeak 1.7s ease-out both}" +
    "#awv .st>div.out{opacity:1;animation:awOut 1.1s ease-in both}" +
    "@keyframes awDolly{from{opacity:0;transform:scale(1.18);filter:blur(10px)}to{opacity:1;transform:none;filter:none}}" +
    "@keyframes awFocus{0%{opacity:0;filter:blur(22px) brightness(1.35)}35%{opacity:1}100%{opacity:1;filter:none}}" +
    "@keyframes awTilt{from{opacity:0;transform:translateY(7%) scale(1.1)}to{opacity:1;transform:none}}" +
    "@keyframes awSweep{from{clip-path:inset(0 100% 0 0);filter:brightness(1.25)}to{clip-path:inset(0 0 0 0);filter:none}}" +
    "@keyframes awCrane{from{opacity:0;transform:translateY(-6%) scale(1.22)}to{opacity:1;transform:none}}" +
    "@keyframes awIris{from{clip-path:circle(0% at 50% 50%)}to{clip-path:circle(75% at 50% 50%)}}" +
    "@keyframes awFade{from{opacity:0}to{opacity:1}}" +
    "@keyframes awLeak{from{transform:translateX(-110%);opacity:1}70%{opacity:1}to{transform:translateX(110%);opacity:0}}" +
    "@keyframes awOut{to{opacity:0;transform:scale(1.07);filter:blur(6px)}}" +
    "#awv .st>div.on.fx-dolly>i{animation:awMPush 8s ease-out both}" +
    "#awv .st>div.on.fx-focus>i{animation:awMPull 8s ease-out both}" +
    "#awv .st>div.on.fx-tilt>i{animation:awMRise 8s ease-in-out both}" +
    "#awv .st>div.on.fx-sweep>i{animation:awMTrackL 8s linear both}" +
    "#awv .st>div.on.fx-crane>i{animation:awMSink 8s ease-out both}" +
    "#awv .st>div.on.fx-iris>i{animation:awMPush 8s ease-out both}" +
    "#awv .st>div.on.fx-leak>i{animation:awMTrackR 8s linear both}" +
    "@keyframes awMPush{from{transform:scale(1.02)}to{transform:scale(1.12)}}" +
    "@keyframes awMPull{from{transform:scale(1.12)}to{transform:scale(1.02)}}" +
    "@keyframes awMRise{from{transform:scale(1.1) translateY(3%)}to{transform:scale(1.1) translateY(-3%)}}" +
    "@keyframes awMTrackL{from{transform:scale(1.1) translateX(3%)}to{transform:scale(1.1) translateX(-3%)}}" +
    "@keyframes awMTrackR{from{transform:scale(1.1) translateX(-3%)}to{transform:scale(1.1) translateX(3%)}}" +
    "@keyframes awMSink{from{transform:scale(1.14) translateY(-3%)}to{transform:scale(1.05) translateY(1%)}}" +
    "@media (max-aspect-ratio:3/4){#awv .st>div>i{background-size:auto 66%;background-position:0% 44%;transform:none}#awv .st>div.on>i{animation:awPanR 6.5s ease-in-out both!important}#awv .st>div.on.fx-sweep>i,#awv .st>div.on.fx-crane>i,#awv .st>div.on.fx-leak>i{animation-name:awPanL!important}}" +
    "@keyframes awPanR{from{background-position:0% 44%}to{background-position:100% 44%}}" +
    "@keyframes awPanL{from{background-position:100% 44%}to{background-position:0% 44%}}" +
    "@media (prefers-reduced-motion:reduce){#awv .st>div.on,#awv .st>div.on>i,#awv .st>div.out,#awv .st>div.on::after{animation:none!important}}" +
    '#awv .sh{position:absolute;inset:0;pointer-events:none;background:linear-gradient(180deg,rgba(0,0,0,.55) 0%,rgba(0,0,0,0) 22%,rgba(0,0,0,0) 58%,rgba(0,0,0,.8) 100%)}' +
    '#awv .tp{position:absolute;z-index:2;top:calc(env(safe-area-inset-top,0px) + 14px);left:max(16px,env(safe-area-inset-left,0px));right:max(16px,env(safe-area-inset-right,0px));display:flex;justify-content:space-between;align-items:center}' +
    '#awv .x{border:1px solid rgba(255,255,255,.25);background:rgba(10,12,18,.5);backdrop-filter:blur(8px);-webkit-backdrop-filter:blur(8px);color:#fff;border-radius:12px;padding:9px 14px;font:inherit;font-size:14px;cursor:pointer}' +
    '#awv .c{font-size:12px;color:rgba(255,255,255,.8);font-variant-numeric:tabular-nums}' +
    '#awv .cap{position:absolute;z-index:2;left:max(20px,env(safe-area-inset-left,0px));right:max(20px,env(safe-area-inset-right,0px));bottom:calc(env(safe-area-inset-bottom,0px) + 104px);max-width:640px}' +
    '#awv .ck{font-size:11px;letter-spacing:.2em;text-transform:uppercase;color:#f0d79c}' +
    '#awv .ct{font-size:clamp(24px,4vw,42px);font-weight:600;letter-spacing:-.025em;line-height:1.12;margin-top:6px;text-shadow:0 2px 20px rgba(0,0,0,.6);animation:awT .7s cubic-bezier(.2,.7,.2,1) both}' +
    '@keyframes awT{from{opacity:0;transform:translateY(10px)}to{opacity:1;transform:none}}' +
    '#awv .pg{height:2px;width:120px;background:rgba(255,255,255,.25);margin-top:14px;border-radius:2px;overflow:hidden}#awv .pg i{display:block;height:100%;width:0;background:#f0d79c}#awv .pg i.run{animation:awPg var(--d,5s) linear forwards}@keyframes awPg{to{width:100%}}' +
    '#awv .ar{position:absolute;z-index:2;top:50%;transform:translateY(-50%);width:48px;height:48px;border-radius:50%;border:1px solid rgba(255,255,255,.25);background:rgba(10,12,18,.45);backdrop-filter:blur(8px);color:#fff;font-size:26px;line-height:1;display:grid;place-items:center;cursor:pointer}' +
    '#awv .pv{left:max(16px,env(safe-area-inset-left,0px))}#awv .nx{right:max(16px,env(safe-area-inset-right,0px))}' +
    '#awv .s{position:absolute;z-index:2;left:0;right:0;bottom:calc(env(safe-area-inset-bottom,0px) + 16px);display:flex;gap:8px;overflow-x:auto;scrollbar-width:none;padding-left:max(20px,env(safe-area-inset-left,0px));padding-right:max(20px,env(safe-area-inset-right,0px))}' +
    '#awv .s::-webkit-scrollbar{display:none}' +
    '#awv .s button{position:relative;flex:0 0 auto;width:96px;height:60px;border-radius:10px;border:0;padding:0;background:#222 center/cover no-repeat;opacity:.55;transition:opacity .3s,box-shadow .3s;cursor:pointer}' +
    '#awv .s button.on{opacity:1;box-shadow:0 0 0 2px #f0d79c}#awv .s button.v::after{content:"\\25B6";position:absolute;inset:0;display:grid;place-items:center;font-size:15px;color:#fff;text-shadow:0 1px 6px rgba(0,0,0,.8)}' +
    '@media (max-width:760px){#awv .ar{display:none}#awv .s button{width:72px;height:46px}#awv .cap{bottom:calc(env(safe-area-inset-bottom,0px) + 80px)}}' +
    '';
  var root = null, cur = null, idx = 0, tmr = null, onClose = null;
  var FX = ['dolly', 'focus', 'tilt', 'sweep', 'crane', 'iris', 'leak'], fxLast = '';
  function fxPick() { var f; do { f = FX[Math.floor(Math.random() * FX.length)]; } while (f === fxLast); fxLast = f; return f; }
  function q(s) { return root.querySelector(s); }
  function build() {
    if (root) return;
    var st = document.createElement('style'); st.textContent = CSS; document.head.appendChild(st);
    root = document.createElement('section'); root.id = 'awv'; root.hidden = true; root.setAttribute('aria-label', 'Inside Awami Market');
    root.innerHTML = '<div class="bg"></div><div class="st"></div><div class="sh"></div>' +
      '<div class="tp"><button type="button" class="x">← Back</button><span class="c"></span></div>' +
      '<div class="cap"><div class="ck"></div><div class="ct"></div><div class="pg"><i></i></div></div>' +
      '<button type="button" class="ar pv" aria-label="Previous">‹</button><button type="button" class="ar nx" aria-label="Next">›</button><div class="s"></div>';
    document.body.appendChild(root);
    q('.x').onclick = close; q('.pv').onclick = function () { step(-1); }; q('.nx').onclick = function () { step(1); };
    q('.s').onclick = function (e) { var b = e.target.closest('button[data-n]'); if (b) show(+b.dataset.n); };
    var sx = null;
    root.addEventListener('pointerdown', function (e) { if (e.target.closest('.s,.tp,.ar')) return; sx = e.clientX; });
    root.addEventListener('pointerup', function (e) { if (sx == null) return; var dx = e.clientX - sx; sx = null; if (Math.abs(dx) > 40) step(dx < 0 ? 1 : -1); });
    window.addEventListener('keydown', function (e) { if (!cur) return; if (e.key === 'Escape') close(); else if (e.key === 'ArrowRight') step(1); else if (e.key === 'ArrowLeft') step(-1); });
  }
  function open(k, n, closed) {
    build(); cur = BY[k]; if (!cur) return; onClose = closed || null;
    q('.ck').textContent = cur.t;
    q('.s').innerHTML = cur.i.map(function (x, m) { return '<button type="button" data-n="' + m + '" class="' + (x.v ? 'v' : '') + '" style="background-image:url(' + x.th + ')" aria-label="' + x.cap + '"></button>'; }).join('');
    q('.st').innerHTML = ''; root.hidden = false; document.documentElement.style.overflow = 'hidden'; show(n || 0);
  }
  function close() { clearTimeout(tmr); if (!root) return; root.querySelectorAll('video').forEach(function (v) { v.pause(); }); q('.st').innerHTML = ''; root.hidden = true; document.documentElement.style.overflow = ''; cur = null; if (onClose) onClose(); }
  function step(d) { if (cur) show((idx + d + cur.i.length) % cur.i.length); }
  function show(n) {
    clearTimeout(tmr); idx = n; var x = cur.i[n], st = q('.st'), el;
    if (x.v) { el = document.createElement('video'); el.src = x.v; el.muted = true; el.playsInline = true; el.setAttribute('playsinline', ''); el.autoplay = true; el.poster = x.th;
      el.onended = function () { if (st.lastChild === el) step(1); }; el.onerror = function () { if (st.lastChild === el) tmr = setTimeout(function () { step(1); }, 600); }; }
    else { el = document.createElement('div'); el.className = 'fx-' + fxPick(); var pic = document.createElement('i'); pic.style.backgroundImage = 'url(' + x.src + ')'; el.appendChild(pic); }
    st.appendChild(el); requestAnimationFrame(function () { requestAnimationFrame(function () { el.classList.add('on'); }); });
    var old = [].slice.call(st.children, 0, -1); old.forEach(function (o) { if (o.tagName === 'DIV') { o.classList.remove('on'); o.classList.add('out'); } }); setTimeout(function () { old.forEach(function (o) { if (o.pause) o.pause(); o.remove(); }); }, 1100);
    if (x.v) { var pr = el.play && el.play(); if (pr && pr.catch) pr.catch(function () {}); }
    q('.bg').style.backgroundImage = 'url(' + (x.src || x.th) + ')';
    var t = q('.ct'); t.textContent = x.cap; t.style.animation = 'none'; void t.offsetWidth; t.style.animation = '';
    q('.c').textContent = (n + 1) + ' / ' + cur.i.length;
    [].forEach.call(q('.s').children, function (b, m) { b.classList.toggle('on', m === n); if (m === n && b.scrollIntoView) b.scrollIntoView({ block: 'nearest', inline: 'center', behavior: RM ? 'auto' : 'smooth' }); });
    var bar = q('.pg').firstChild; bar.className = ''; void bar.offsetWidth;
    if (!x.v && !RM) { bar.style.setProperty('--d', '5.5s'); bar.className = 'run'; tmr = setTimeout(function () { step(1); }, 5500); }
  }
  window.AwamiInside = { places: PL, open: open, close: close, isOpen: function () { return !!cur; } };
})();
