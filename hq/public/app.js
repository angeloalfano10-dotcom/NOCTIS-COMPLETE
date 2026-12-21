(() => {
  'use strict';

  const WIN_META = {
    overview: { title: 'JARVIS Center' },
    board: { title: 'Progress Board' },
    vault: { title: 'Database Vault' },
    batch: { title: 'Batch 1 Tracker' },
    gate: { title: 'Launch Gate' },
    team: { title: 'Team & Decisions' },
  };

  const COLUMNS = [
    { id: 'backlog', label: 'Backlog' },
    { id: 'todo', label: 'To Do' },
    { id: 'doing', label: 'Doing' },
    { id: 'review', label: 'Review' },
    { id: 'done', label: 'Done' },
  ];

  const STAGES = ['printing', 'wiring', 'flashing', 'qa', 'ready', 'delivered'];

  let state = null;
  let zTop = 10;
  let activeWin = 'overview';
  const minimized = new Set();
  const openWins = new Set(['overview']);
  let soundEnabled = false;
  let toastTimer = null;

  const $ = (sel, root = document) => root.querySelector(sel);
  const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

  function esc(val) {
    return String(val ?? '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function eur(n) {
    return `€${Number(n || 0).toFixed(2).replace(/\.00$/, '')}`;
  }

  function fmtTime(iso) {
    if (!iso) return '--:--';
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return '--:--';
    return d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  }

  function chime(freq = 660, duration = 0.08) {
    if (!soundEnabled) return;
    try {
      const ctx = new (window.AudioContext || window.webkitAudioContext)();
      const osc = ctx.createOscillator();
      const gain = ctx.createGain();
      osc.type = 'sine';
      osc.frequency.setValueAtTime(freq, ctx.currentTime);
      osc.frequency.exponentialRampToValueAtTime(freq * 1.25, ctx.currentTime + duration);
      gain.gain.setValueAtTime(0.06, ctx.currentTime);
      gain.gain.exponentialRampToValueAtTime(0.001, ctx.currentTime + duration);
      osc.connect(gain);
      gain.connect(ctx.destination);
      osc.start();
      osc.stop(ctx.currentTime + duration);
    } catch { /* audio optional */ }
  }

  function toast(msg) {
    const el = $('#toast');
    el.textContent = msg;
    el.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { el.hidden = true; }, 2800);
  }

  async function api(url, options = {}) {
    const res = await fetch(url, {
      credentials: 'same-origin',
      ...options,
      headers: {
        'Content-Type': 'application/json',
        ...(options.headers || {}),
      },
    });
    const text = await res.text();
    let data = null;
    try { data = text ? JSON.parse(text) : null; } catch { data = null; }
    if (!res.ok) {
      if (res.status === 401 && !url.startsWith('/api/auth/')) {
        showLogin();
      }
      throw new Error(data?.error || `Request failed (${res.status})`);
    }
    return data;
  }

  function updateClocks() {
    const now = new Date();
    const s = now.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
    const c1 = $('#login-clock');
    const c2 = $('#tray-clock');
    if (c1) c1.textContent = s;
    if (c2) c2.textContent = s;
  }

  function showLogin() {
    state = null;
    $('#desktop-screen').hidden = true;
    $('#login-screen').hidden = false;
    $('#start-menu').hidden = true;
  }

  function showDesktop() {
    $('#login-screen').hidden = true;
    $('#desktop-screen').hidden = false;
    $('#tray-user').textContent = state.me.name;
    $('#start-user-name').textContent = state.me.name;
    $('#start-user-role').textContent = `${state.me.role}${state.me.isAdmin ? ' · Admin' : ''}`;
    $('#start-avatar').textContent = (state.me.name || 'O')[0].toUpperCase();
    $('#btn-export-json').hidden = !state.me.isAdmin;
    renderAll();
    focusWin('overview');
  }

  async function loadState() {
    state = await api('/api/state');
    showDesktop();
  }

  function calcUnitMargin(price, cogs, vatPct) {
    const netRev = vatPct > 0 ? price / (1 + vatPct / 100) : price;
    const fee = price * 0.015 + 0.25;
    const pack = 2.0;
    const returns = price * 0.04;
    const profit = netRev - cogs - fee - pack - returns;
    return { netRev, profit, pct: netRev > 0 ? (profit / netRev) * 100 : 0 };
  }

  // =========================================================
  // RENDERERS
  // =========================================================
  function renderAll() {
    if (!state) return;
    renderOverview();
    renderBoard();
    renderVault();
    renderBatch();
    renderGate();
    renderTeam();
    renderTaskbar();
  }

  function renderOverview() {
    const gateDone = state.launchGate.filter((g) => g.done).length;
    const gateTotal = state.launchGate.length || 1;
    const pct = Math.round((gateDone / gateTotal) * 100);

    const taskCounts = state.tasks.reduce((acc, t) => {
      acc[t.status] = (acc[t.status] || 0) + 1;
      return acc;
    }, {});

    const sp = state.specs;
    const m80 = calcUnitMargin(sp.launchPriceEur, sp.cogsEur, sp.vatRatePct);
    const m100 = calcUnitMargin(sp.regularPriceEur, sp.cogsEur, sp.vatRatePct);

    const paidCount = state.batchUnits.filter((u) => u.paid).length;
    const reservedCount = state.batchUnits.filter((u) => u.buyer.trim()).length;

    $('#overview-body').innerHTML = `
      <div class="hud-top">
        <div class="hud-panel readiness-box">
          <h3><span>Launch Readiness</span><span>LIVE</span></h3>
          <div class="arc-gauge" style="--pct:${pct}">
            <div class="arc-gauge-in">
              <strong>${pct}%</strong>
              <span>${gateDone}/${gateTotal} GATES</span>
            </div>
          </div>
          <div class="mono" style="font-size:10.5px;color:var(--hud-mute)">
            DONE ${taskCounts.done || 0} &middot; DOING ${taskCounts.doing || 0} &middot; TODO ${(taskCounts.todo || 0) + (taskCounts.backlog || 0)}
          </div>
          <div style="display:flex;gap:6px;flex-wrap:wrap;justify-content:center;margin-top:4px;">
            <button class="xp-btn xs" data-open-win="gate">Open Gate</button>
            <button class="xp-btn xs" data-open-win="board">Open Board</button>
          </div>
        </div>

        <div class="hud-panel">
          <h3><span>Unit Economics &amp; Batch 1 Telemetry</span><span>VAT ${sp.vatRatePct}%</span></h3>
          <div class="econ-strip">
            <div class="econ-tile">
              <div class="lbl">Unit COGS</div>
              <div class="big">${eur(sp.cogsEur)}</div>
              <div class="sub">Target volume: €38–€42</div>
            </div>
            <div class="econ-tile">
              <div class="lbl">Batch 1 (${eur(sp.launchPriceEur)})</div>
              <div class="big amber">${eur(m80.profit)}/u</div>
              <div class="sub">${m80.pct.toFixed(1)}% contrib. margin</div>
            </div>
            <div class="econ-tile">
              <div class="lbl">Sustained (${eur(sp.regularPriceEur)})</div>
              <div class="big green">${eur(m100.profit)}/u</div>
              <div class="sub">${m100.pct.toFixed(1)}% contrib. margin</div>
            </div>
            <div class="econ-tile">
              <div class="lbl">Batch 1 Slots</div>
              <div class="big">${reservedCount}/${state.batchUnits.length}</div>
              <div class="sub">${paidCount} marked paid</div>
            </div>
          </div>
          <div class="sub-grid">
            ${state.subsystems.map((s) => `
              <div class="sub-card ${esc(s.status)}">
                <div class="sub-card-head">
                  <span><i class="led ${esc(s.status)}"></i>${esc(s.name)}</span>
                  <span class="sub-metric">${esc(s.metric)}</span>
                </div>
                <p class="sub-detail">${esc(s.detail)}</p>
              </div>
            `).join('')}
          </div>
        </div>
      </div>

      <div class="hud-bottom">
        <div class="hud-panel">
          <h3><span>Live Activity Stream</span><span>${state.activity.length} EVENTS</span></h3>
          <div class="feed-list">
            ${state.activity.slice(0, 18).map((a) => `
              <div class="feed-row">
                <span class="feed-ts">${fmtTime(a.ts)}</span>
                <span class="feed-actor">${esc(a.actor)}</span>
                <span>${esc(a.text)}</span>
              </div>
            `).join('')}
          </div>
        </div>
        <div class="hud-panel">
          <h3><span>Who's Doing What</span><span>${state.roster.length} ONLINE</span></h3>
          <div class="feed-list">
            ${Object.entries(state.memberStatuses || {}).map(([name, st]) => `
              <div class="feed-row" style="border-left-color:var(--hud-amber)">
                <span class="feed-actor">${esc(name)}</span>
                <span>${esc(st || 'Idle')}</span>
              </div>
            `).join('')}
          </div>
          <div style="margin-top:8px;display:flex;gap:6px;">
            <input id="quick-status-in" class="xp-input grow" style="background:#04101f;color:#fff;border-color:#164972" placeholder="Update what you're doing right now..." value="${esc(state.memberStatuses?.[state.me.name] || '')}">
            <button class="xp-btn primary xs" id="quick-status-btn">Set</button>
          </div>
        </div>
      </div>
    `;
  }

  function renderBoard() {
    const ownerSel = $('#filter-owner');
    const prevOwner = ownerSel.value;
    const owners = Array.from(new Set([
      ...state.tasks.map((t) => t.owner),
      ...state.roster.map((u) => u.name),
    ])).filter(Boolean).sort();
    ownerSel.innerHTML = `<option value="">All Owners</option>${owners.map((o) => `<option value="${esc(o)}">${esc(o)}</option>`).join('')}`;
    ownerSel.value = prevOwner;

    const fTrack = $('#filter-track').value;
    const fOwner = ownerSel.value;
    const fQ = $('#filter-task-q').value.trim().toLowerCase();

    const filtered = state.tasks.filter((t) => {
      if (fTrack && t.track !== fTrack) return false;
      if (fOwner && t.owner !== fOwner) return false;
      if (fQ && !`${t.title} ${t.notes} ${t.track} ${t.owner}`.toLowerCase().includes(fQ)) return false;
      return true;
    });

    $('#board-summary').textContent = `${filtered.length} / ${state.tasks.length} tasks`;

    $('#board-body').innerHTML = `
      <div class="kanban">
        ${COLUMNS.map((col) => {
          const items = filtered.filter((t) => t.status === col.id);
          return `
            <div class="kb-col" data-col="${col.id}">
              <div class="kb-head"><span>${col.label}</span><span>${items.length}</span></div>
              ${items.map((t) => `
                <article class="kb-card prio-${esc(t.priority)}">
                  <div class="kb-title">${esc(t.title)}</div>
                  <div class="kb-meta">
                    <span class="tag">${esc(t.track)}</span>
                    <span class="tag owner">${esc(t.owner)}</span>
                    ${t.priority === 'high' ? '<span class="tag prio-high">HIGH</span>' : ''}
                  </div>
                  ${t.notes ? `<div class="kb-notes">${esc(t.notes)}</div>` : ''}
                  <div class="kb-actions">
                    <select data-task-move="${esc(t.id)}" aria-label="Move task status">
                      ${COLUMNS.map((c) => `<option value="${c.id}" ${t.status === c.id ? 'selected' : ''}>${c.label}</option>`).join('')}
                    </select>
                    <button class="xp-btn xs danger" data-task-del="${esc(t.id)}" title="Delete task">Del</button>
                  </div>
                </article>
              `).join('') || `<div style="font-size:10.5px;color:#666;padding:6px;text-align:center;">Empty</div>`}
            </div>
          `;
        }).join('')}
      </div>
    `;
  }

  function renderVault() {
    const sp = state.specs;
    const cat = $('#vault-cat').value;
    const q = $('#vault-q').value.trim().toLowerCase();
    const items = state.vault.filter((v) => {
      if (cat && v.category !== cat) return false;
      if (q && !`${v.title} ${v.location} ${v.summary} ${v.category} ${v.owner}`.toLowerCase().includes(q)) return false;
      return true;
    });

    $('#vault-body').innerHTML = `
      <div class="spec-bar">
        <div class="spec-item"><small>Voice</small>${esc(sp.voiceMode)}</div>
        <div class="spec-item"><small>Wake-up</small>${esc(sp.wakeMode)}</div>
        <div class="spec-item"><small>Case</small>${esc(sp.caseMaterial)}</div>
        <div class="spec-item"><small>Sleep</small>${esc(sp.sleepMode)}</div>
        <div class="spec-item"><small>Sensors (base)</small>${esc(sp.sensorsBase)}</div>
        <div class="spec-item"><small>Cloud</small>${esc(sp.cloudPlan)}</div>
      </div>
      <table class="xp-table">
        <thead>
          <tr><th>Category</th><th>Title</th><th>Location / Link</th><th>Summary</th><th>Owner</th><th></th></tr>
        </thead>
        <tbody>
          ${items.map((v) => `
            <tr>
              <td><span class="tag">${esc(v.category)}</span></td>
              <td><strong>${esc(v.title)}</strong></td>
              <td class="mono" style="font-size:10.5px;word-break:break-all;">
                ${/^https?:\/\//.test(v.location) ? `<a href="${esc(v.location)}" target="_blank" rel="noopener noreferrer">${esc(v.location)}</a>` : esc(v.location)}
              </td>
              <td>${esc(v.summary)}</td>
              <td>${esc(v.owner)}</td>
              <td><button class="xp-btn xs danger" data-vault-del="${esc(v.id)}">Del</button></td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    `;
  }

  function renderBatch() {
    const units = state.batchUnits;
    const sp = state.specs;
    const reserved = units.filter((u) => u.buyer.trim()).length;
    const paid = units.filter((u) => u.paid);
    const totalCash = units.reduce((acc, u) => {
      return acc + (u.paid ? u.price + (u.cable ? sp.cablePriceEur : 0) + (u.stickers ? sp.stickersPriceEur : 0) : 0);
    }, 0);
    const projectedRev = units.reduce((acc, u) => {
      return acc + u.price + (u.cable ? sp.cablePriceEur : 0) + (u.stickers ? sp.stickersPriceEur : 0);
    }, 0);
    const projectedProfit = units.reduce((acc, u) => {
      const m = calcUnitMargin(u.price, sp.cogsEur, sp.vatRatePct);
      const cableP = u.cable ? sp.cablePriceEur - sp.cableCostEur : 0;
      const stickP = u.stickers ? sp.stickersPriceEur - sp.stickersCostEur : 0;
      return acc + m.profit + cableP + stickP;
    }, 0);

    $('#batch-summary').textContent = `${units.length} units · ${reserved} reserved · ${paid.length} paid`;

    $('#batch-body').innerHTML = `
      <div class="batch-kpis">
        <div class="b-kpi"><small>TOTAL UNITS</small><strong>${units.length}</strong></div>
        <div class="b-kpi"><small>RESERVED</small><strong class="amber">${reserved}</strong></div>
        <div class="b-kpi"><small>CASH IN (PAID)</small><strong class="green">${eur(totalCash)}</strong></div>
        <div class="b-kpi"><small>FULL BATCH REV</small><strong>${eur(projectedRev)}</strong></div>
        <div class="b-kpi"><small>EST. PROFIT (${sp.vatRatePct}% VAT)</small><strong class="green">${eur(projectedProfit)}</strong></div>
      </div>
      <table class="xp-table">
        <thead>
          <tr><th>Unit</th><th>Build Stage</th><th>Buyer / Lead</th><th>Price (€)</th><th>Cable +€5</th><th>Stickers +€5</th><th>Paid</th><th>Notes</th></tr>
        </thead>
        <tbody>
          ${units.map((u) => `
            <tr data-unit-row="${esc(u.id)}">
              <td class="mono"><strong>${esc(u.unit)}</strong></td>
              <td>
                <select data-unit-field="stage">
                  ${STAGES.map((st) => `<option value="${st}" ${u.stage === st ? 'selected' : ''}>${st}</option>`).join('')}
                </select>
              </td>
              <td><input type="text" data-unit-field="buyer" value="${esc(u.buyer)}" placeholder="Name / IG"></td>
              <td style="width:72px"><input type="number" data-unit-field="price" value="${esc(u.price)}" min="0" max="500"></td>
              <td style="text-align:center"><input type="checkbox" data-unit-field="cable" ${u.cable ? 'checked' : ''}></td>
              <td style="text-align:center"><input type="checkbox" data-unit-field="stickers" ${u.stickers ? 'checked' : ''}></td>
              <td style="text-align:center"><input type="checkbox" data-unit-field="paid" ${u.paid ? 'checked' : ''}></td>
              <td><input type="text" data-unit-field="notes" value="${esc(u.notes)}"></td>
            </tr>
          `).join('')}
        </tbody>
      </table>
    `;
  }

  function renderGate() {
    const items = state.launchGate;
    const done = items.filter((g) => g.done).length;
    const pct = items.length ? Math.round((done / items.length) * 100) : 0;

    $('#gate-body').innerHTML = `
      <div class="gate-progress">
        <div style="display:flex;justify-content:space-between;font-weight:700;">
          <span>Batch 1 Go / No-Go Progress</span>
          <span class="mono">${done}/${items.length} (${pct}%)</span>
        </div>
        <div class="xp-progress-track"><div class="xp-progress-fill" style="width:${pct}%"></div></div>
      </div>
      ${items.map((g) => `
        <div class="gate-item ${g.done ? 'done' : ''}">
          <label>
            <input type="checkbox" data-gate-toggle="${esc(g.id)}" ${g.done ? 'checked' : ''}>
            <span>${esc(g.label)}</span>
          </label>
          <span class="tag owner">${esc(g.owner)}</span>
          <button class="xp-btn xs danger" data-gate-del="${esc(g.id)}" title="Remove">×</button>
        </div>
      `).join('')}
    `;
  }

  function renderTeam() {
    $('#team-summary').textContent = `${state.roster.length} registered teammate(s)`;
    $('#team-body').innerHTML = `
      <div class="team-grid">
        <div>
          <div class="xp-group">
            <h4>Registered Team Roster</h4>
            ${state.roster.map((u) => `
              <div class="roster-row">
                <div>
                  <strong>${esc(u.name)}</strong> ${u.isAdmin ? '<span class="tag">Admin</span>' : ''}
                  <div style="font-size:10.5px;color:#555">${esc(u.role)}</div>
                  <div style="font-size:11px;color:#184290;margin-top:2px;">${esc(state.memberStatuses?.[u.name] || '—')}</div>
                </div>
                <span class="mono" style="font-size:10px;color:#666">${fmtTime(u.lastSeenAt)}</span>
              </div>
            `).join('')}
          </div>

          <div class="xp-group">
            <h4>Update My Status</h4>
            <form id="team-status-form" class="inline-form">
              <input id="team-status-in" class="xp-input grow" value="${esc(state.memberStatuses?.[state.me.name] || '')}" placeholder="What are you working on?">
              <button type="submit" class="xp-btn primary">Save</button>
            </form>
          </div>

          ${state.me.isAdmin ? `
            <div class="xp-group">
              <h4>Admin: Team Invite Code</h4>
              <div class="invite-box" id="invite-code-val">${esc(state.inviteCode)}</div>
              <div style="display:flex;gap:6px;">
                <button type="button" class="xp-btn" id="btn-copy-invite">Copy Code</button>
                <button type="button" class="xp-btn danger" id="btn-rotate-invite">Rotate Code</button>
              </div>
            </div>
          ` : ''}

          <div class="xp-group">
            <h4>Change My Password</h4>
            <form id="pw-form" class="modal-form">
              <input id="pw-cur" type="password" placeholder="Current password" required>
              <input id="pw-new" type="password" placeholder="New password (10+ chars)" required>
              <button type="submit" class="xp-btn">Update Password</button>
            </form>
          </div>
        </div>

        <div>
          <div class="xp-group">
            <h4>Locked Decisions Log (${state.decisions.length})</h4>
            ${state.decisions.map((d) => `
              <div class="decision-card">
                <div style="display:flex;justify-content:space-between;gap:6px;">
                  <span class="decision-date">${esc(d.date)} &middot; ${esc(d.author)}</span>
                  <button class="xp-btn xs danger" data-dec-del="${esc(d.id)}">Del</button>
                </div>
                <div style="font-weight:700;margin:3px 0;">${esc(d.decision)}</div>
                ${d.rationale ? `<div style="font-size:11px;color:#444;">${esc(d.rationale)}</div>` : ''}
              </div>
            `).join('')}
          </div>
        </div>
      </div>
    `;
  }

  function renderTaskbar() {
    const tb = $('#taskbar-wins');
    tb.innerHTML = Array.from(openWins).map((id) => `
      <button type="button" class="tb-win-btn ${activeWin === id && !minimized.has(id) ? 'active' : ''}" data-tb-win="${id}">
        ${esc(WIN_META[id].title)}
      </button>
    `).join('');
  }

  // =========================================================
  // WINDOW MANAGER
  // =========================================================
  function focusWin(id) {
    openWins.add(id);
    minimized.delete(id);
    activeWin = id;
    $$('.xp-window[data-win]').forEach((el) => {
      const wid = el.dataset.win;
      el.hidden = !openWins.has(wid) || minimized.has(wid);
      el.classList.toggle('inactive', wid !== id);
      if (wid === id) el.style.zIndex = String(++zTop);
    });
    $('#start-menu').hidden = true;
    $('#start-btn').setAttribute('aria-expanded', 'false');
    renderTaskbar();
  }

  function closeWin(id) {
    openWins.delete(id);
    minimized.delete(id);
    const el = $(`#win-${id}`);
    if (el) el.hidden = true;
    if (activeWin === id) {
      const next = Array.from(openWins).pop();
      activeWin = next || null;
      if (next) focusWin(next);
    }
    renderTaskbar();
  }

  function minimizeWin(id) {
    minimized.add(id);
    const el = $(`#win-${id}`);
    if (el) el.hidden = true;
    if (activeWin === id) activeWin = null;
    renderTaskbar();
  }

  function toggleMaxWin(id) {
    const el = $(`#win-${id}`);
    if (!el) return;
    el.classList.toggle('maximized');
    focusWin(id);
  }

  // Dragging
  let drag = null;
  document.addEventListener('pointerdown', (e) => {
    const bar = e.target.closest('[data-drag]');
    if (!bar || e.target.closest('button')) return;
    const id = bar.dataset.drag;
    const win = $(`#win-${id}`);
    if (!win || win.classList.contains('maximized')) return;
    focusWin(id);
    drag = { win, startX: e.clientX, startY: e.clientY, origX: win.offsetLeft, origY: win.offsetTop };
    bar.setPointerCapture(e.pointerId);
  });
  document.addEventListener('pointermove', (e) => {
    if (!drag) return;
    const nx = Math.max(0, Math.min(window.innerWidth - 120, drag.origX + (e.clientX - drag.startX)));
    const ny = Math.max(0, Math.min(window.innerHeight - 80, drag.origY + (e.clientY - drag.startY)));
    drag.win.style.left = `${nx}px`;
    drag.win.style.top = `${ny}px`;
  });
  document.addEventListener('pointerup', () => { drag = null; });

  // =========================================================
  // MODALS & SEARCH
  // =========================================================
  function openModal(title, html) {
    $('#modal-title').textContent = title;
    $('#modal-body').innerHTML = html;
    $('#modal-backdrop').hidden = false;
    $('#start-menu').hidden = true;
  }

  function closeModal() {
    $('#modal-backdrop').hidden = true;
    $('#modal-body').innerHTML = '';
  }

  function showTaskModal() {
    openModal('Add Shared Task', `
      <form id="m-task-form" class="modal-form">
        <label>Task Title <input name="title" required placeholder="e.g. Shoot marble-case hero photos"></label>
        <div class="modal-row">
          <label>Track
            <select name="track">
              <option>Firmware</option><option>Hardware</option><option>Cloud</option>
              <option>Apps</option><option>Website</option><option>Business</option><option>Marketing</option>
            </select>
          </label>
          <label>Priority
            <select name="priority"><option value="high">High</option><option value="medium" selected>Medium</option><option value="low">Low</option></select>
          </label>
        </div>
        <div class="modal-row">
          <label>Owner <input name="owner" value="${esc(state.me.name)}"></label>
          <label>Column
            <select name="status">
              ${COLUMNS.map((c) => `<option value="${c.id}" ${c.id === 'todo' ? 'selected' : ''}>${c.label}</option>`).join('')}
            </select>
          </label>
        </div>
        <label>Notes <textarea name="notes" rows="3" placeholder="Details, links, acceptance criteria..."></textarea></label>
        <div class="modal-foot">
          <button type="button" class="xp-btn" data-modal-cancel="1">Cancel</button>
          <button type="submit" class="xp-btn primary">Create Task</button>
        </div>
      </form>
    `);
  }

  function showVaultModal() {
    openModal('Add Database Vault Record', `
      <form id="m-vault-form" class="modal-form">
        <div class="modal-row">
          <label>Category
            <select name="category">
              <option>Docs</option><option>Tools</option><option>Web</option><option>Cloud</option>
              <option>Firmware</option><option>Apps</option><option>Hardware</option><option>Design</option><option>Suppliers</option>
            </select>
          </label>
          <label>Owner <input name="owner" value="${esc(state.me.name)}"></label>
        </div>
        <label>Title <input name="title" required placeholder="e.g. White Marble PLA Supplier"></label>
        <label>Location / URL <input name="location" placeholder="https://... or repo path"></label>
        <label>Summary <textarea name="summary" rows="3" placeholder="Specs, pricing notes, why it matters..."></textarea></label>
        <div class="modal-foot">
          <button type="button" class="xp-btn" data-modal-cancel="1">Cancel</button>
          <button type="submit" class="xp-btn primary">Save Record</button>
        </div>
      </form>
    `);
  }

  function showDecisionModal() {
    openModal('Log Locked Decision', `
      <form id="m-dec-form" class="modal-form">
        <label>Decision <input name="decision" required placeholder="e.g. Ship Batch 1 without cable in box"></label>
        <label>Rationale <textarea name="rationale" rows="3" placeholder="Why we made this call..."></textarea></label>
        <div class="modal-foot">
          <button type="button" class="xp-btn" data-modal-cancel="1">Cancel</button>
          <button type="submit" class="xp-btn primary">Log Decision</button>
        </div>
      </form>
    `);
  }

  function showSearchModal() {
    if (!state) return;
    openModal('JARVIS Global Search', `
      <input id="global-q" class="xp-input" style="width:100%;padding:8px;" placeholder="Search tasks, vault, Batch 1 buyers, launch gate, decisions..." autofocus>
      <div id="search-results" class="search-results"></div>
    `);
    const input = $('#global-q');
    const out = $('#search-results');
    const run = () => {
      const q = input.value.trim().toLowerCase();
      const hits = [];
      for (const t of state.tasks) {
        if (!q || `${t.title} ${t.track} ${t.owner} ${t.notes}`.toLowerCase().includes(q)) {
          hits.push({ win: 'board', label: `[Task · ${t.status}] ${t.title}`, sub: `${t.track} · ${t.owner}` });
        }
      }
      for (const v of state.vault) {
        if (!q || `${v.title} ${v.category} ${v.summary} ${v.location}`.toLowerCase().includes(q)) {
          hits.push({ win: 'vault', label: `[Vault · ${v.category}] ${v.title}`, sub: v.location || v.summary });
        }
      }
      for (const b of state.batchUnits) {
        if (q && `${b.unit} ${b.buyer} ${b.stage} ${b.notes}`.toLowerCase().includes(q)) {
          hits.push({ win: 'batch', label: `[Batch 1 · ${b.unit}] ${b.buyer || 'Unassigned'}`, sub: `${b.stage} · ${b.paid ? 'PAID' : 'unpaid'}` });
        }
      }
      for (const d of state.decisions) {
        if (!q || `${d.decision} ${d.rationale} ${d.author}`.toLowerCase().includes(q)) {
          hits.push({ win: 'team', label: `[Decision] ${d.decision}`, sub: `${d.date} · ${d.author}` });
        }
      }
      out.innerHTML = hits.slice(0, 20).map((h) => `
        <button type="button" class="search-hit" data-jump-win="${h.win}">
          <strong>${esc(h.label)}</strong>
          <div style="font-size:10.5px;color:#555">${esc(h.sub)}</div>
        </button>
      `).join('') || `<div style="padding:10px;color:#666;">No matches found.</div>`;
    };
    input.addEventListener('input', run);
    run();
    input.focus();
  }

  // =========================================================
  // EVENTS
  // =========================================================
  $$('.auth-tab').forEach((btn) => {
    btn.addEventListener('click', () => {
      const tab = btn.dataset.authTab;
      $$('.auth-tab').forEach((b) => b.classList.toggle('active', b === btn));
      $('#login-form').hidden = tab !== 'login';
      $('#register-form').hidden = tab !== 'register';
      $('#login-err').hidden = true;
      $('#reg-err').hidden = true;
    });
  });

  $('#login-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const err = $('#login-err');
    err.hidden = true;
    try {
      await api('/api/auth/login', {
        method: 'POST',
        body: JSON.stringify({ name: $('#login-name').value, password: $('#login-pass').value }),
      });
      chime(720, 0.12);
      await loadState();
    } catch (ex) {
      err.textContent = ex.message;
      err.hidden = false;
    }
  });

  $('#register-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const err = $('#reg-err');
    err.hidden = true;
    try {
      await api('/api/auth/register', {
        method: 'POST',
        body: JSON.stringify({
          name: $('#reg-name').value,
          role: $('#reg-role').value,
          password: $('#reg-pass').value,
          inviteCode: $('#reg-invite').value,
        }),
      });
      chime(840, 0.14);
      await loadState();
      toast('Account created — welcome to offhours HQ!');
    } catch (ex) {
      err.textContent = ex.message;
      err.hidden = false;
    }
  });

  document.addEventListener('click', async (e) => {
    const winEl = e.target.closest('.xp-window[data-win]');
    if (winEl && !e.target.closest('[data-close],[data-min]')) {
      focusWin(winEl.dataset.win);
    }

    const openBtn = e.target.closest('[data-open-win]');
    if (openBtn) { focusWin(openBtn.dataset.openWin); chime(560, 0.05); return; }

    const jumpBtn = e.target.closest('[data-jump-win]');
    if (jumpBtn) { closeModal(); focusWin(jumpBtn.dataset.jumpWin); return; }

    const minBtn = e.target.closest('[data-min]');
    if (minBtn) { minimizeWin(minBtn.dataset.min); return; }

    const maxBtn = e.target.closest('[data-max]');
    if (maxBtn) { toggleMaxWin(maxBtn.dataset.max); return; }

    const closeBtn = e.target.closest('[data-close]');
    if (closeBtn) { closeWin(closeBtn.dataset.close); return; }

    const tbBtn = e.target.closest('[data-tb-win]');
    if (tbBtn) {
      const id = tbBtn.dataset.tbWin;
      if (activeWin === id && !minimized.has(id)) minimizeWin(id);
      else focusWin(id);
      return;
    }

    const modalBtn = e.target.closest('[data-open-modal]');
    if (modalBtn) {
      const kind = modalBtn.dataset.openModal;
      if (kind === 'task') showTaskModal();
      else if (kind === 'vault') showVaultModal();
      else if (kind === 'decision') showDecisionModal();
      return;
    }

    if (e.target.closest('[data-modal-cancel]')) { closeModal(); return; }
    if (e.target.closest('[data-open-search]')) { showSearchModal(); return; }

    if (e.target.id === 'btn-refresh') { await loadState(); toast('Synced latest database state.'); return; }

    if (e.target.id === 'btn-add-unit') {
      try {
        await api('/api/batch', { method: 'POST', body: JSON.stringify({}) });
        await loadState();
        toast('Added Batch 1 slot.');
      } catch (ex) { toast(ex.message); }
      return;
    }

    if (e.target.id === 'btn-export-json') {
      window.open('/api/admin/export', '_blank');
      return;
    }

    if (e.target.id === 'btn-copy-invite') {
      try {
        await navigator.clipboard.writeText(state.inviteCode || '');
        toast('Invite code copied!');
      } catch { toast(state.inviteCode || 'Copy failed'); }
      return;
    }

    if (e.target.id === 'btn-rotate-invite') {
      if (!confirm('Rotate the team invite code? Old code stops working immediately.')) return;
      try {
        await api('/api/admin/invite/rotate', { method: 'POST' });
        await loadState();
        toast('Invite code rotated.');
      } catch (ex) { toast(ex.message); }
      return;
    }

    if (e.target.id === 'quick-status-btn') {
      try {
        await api('/api/member/status', { method: 'PUT', body: JSON.stringify({ status: $('#quick-status-in').value }) });
        await loadState();
        toast('Status updated.');
      } catch (ex) { toast(ex.message); }
      return;
    }

    const delTask = e.target.closest('[data-task-del]');
    if (delTask) {
      if (!confirm('Delete this task?')) return;
      try {
        await api(`/api/tasks/${encodeURIComponent(delTask.dataset.taskDel)}`, { method: 'DELETE' });
        await loadState();
      } catch (ex) { toast(ex.message); }
      return;
    }

    const delVault = e.target.closest('[data-vault-del]');
    if (delVault) {
      if (!confirm('Delete this vault record?')) return;
      try {
        await api(`/api/vault/${encodeURIComponent(delVault.dataset.vaultDel)}`, { method: 'DELETE' });
        await loadState();
      } catch (ex) { toast(ex.message); }
      return;
    }

    const delGate = e.target.closest('[data-gate-del]');
    if (delGate) {
      try {
        await api(`/api/gate/${encodeURIComponent(delGate.dataset.gateDel)}`, { method: 'DELETE' });
        await loadState();
      } catch (ex) { toast(ex.message); }
      return;
    }

    const delDec = e.target.closest('[data-dec-del]');
    if (delDec) {
      try {
        await api(`/api/decisions/${encodeURIComponent(delDec.dataset.decDel)}`, { method: 'DELETE' });
        await loadState();
      } catch (ex) { toast(ex.message); }
      return;
    }

    if (!e.target.closest('#start-menu') && !e.target.closest('#start-btn')) {
      $('#start-menu').hidden = true;
      $('#start-btn').setAttribute('aria-expanded', 'false');
    }
  });

  document.addEventListener('change', async (e) => {
    if (e.target.matches('#filter-track, #filter-owner')) { renderBoard(); return; }
    if (e.target.matches('#vault-cat')) { renderVault(); return; }

    if (e.target.matches('[data-task-move]')) {
      const sel = e.target;
      const prev = sel.dataset.prevValue ?? (state?.tasks?.find((t) => t.id === sel.dataset.taskMove)?.status || '');
      try {
        await api(`/api/tasks/${encodeURIComponent(sel.dataset.taskMove)}`, {
          method: 'PUT',
          body: JSON.stringify({ status: sel.value }),
        });
        sel.dataset.prevValue = sel.value;
        chime(620, 0.06);
        await loadState();
      } catch (ex) {
        if (prev) sel.value = prev;
        toast(ex.message || 'Could not move task.');
      }
      return;
    }

    if (e.target.matches('[data-gate-toggle]')) {
      const cb = e.target;
      const prev = !cb.checked;
      try {
        await api(`/api/gate/${encodeURIComponent(cb.dataset.gateToggle)}`, {
          method: 'PUT',
          body: JSON.stringify({ done: cb.checked }),
        });
        chime(cb.checked ? 880 : 420, 0.08);
        await loadState();
      } catch (ex) {
        cb.checked = prev;
        toast(ex.message || 'Could not update launch check.');
      }
      return;
    }

    const unitRow = e.target.closest('[data-unit-row]');
    if (unitRow && e.target.dataset.unitField) {
      const el = e.target;
      const id = unitRow.dataset.unitRow;
      const field = el.dataset.unitField;
      const val = el.type === 'checkbox' ? el.checked : el.value;
      const prev = el.type === 'checkbox' ? !el.checked : (state?.batchUnits?.find((u) => u.id === id)?.[field] ?? el.defaultValue);
      try {
        await api(`/api/batch/${encodeURIComponent(id)}`, {
          method: 'PUT',
          body: JSON.stringify({ [field]: val }),
        });
        await loadState();
        toast('Saved Batch 1 unit.');
      } catch (ex) {
        if (el.type === 'checkbox') el.checked = prev;
        else if (prev !== undefined && prev !== null) el.value = prev;
        toast(ex.message || 'Could not save Batch 1 unit.');
      }
    }
  });

  document.addEventListener('input', (e) => {
    if (e.target.id === 'filter-task-q') renderBoard();
    if (e.target.id === 'vault-q') renderVault();
  });

  document.addEventListener('submit', async (e) => {
    if (e.target.id === 'm-task-form') {
      e.preventDefault();
      const fd = new FormData(e.target);
      try {
        await api('/api/tasks', { method: 'POST', body: JSON.stringify(Object.fromEntries(fd)) });
        closeModal();
        await loadState();
        focusWin('board');
        toast('Task added!');
      } catch (ex) { toast(ex.message); }
      return;
    }
    if (e.target.id === 'm-vault-form') {
      e.preventDefault();
      const fd = new FormData(e.target);
      try {
        await api('/api/vault', { method: 'POST', body: JSON.stringify(Object.fromEntries(fd)) });
        closeModal();
        await loadState();
        focusWin('vault');
        toast('Vault record saved!');
      } catch (ex) { toast(ex.message); }
      return;
    }
    if (e.target.id === 'm-dec-form') {
      e.preventDefault();
      const fd = new FormData(e.target);
      try {
        await api('/api/decisions', { method: 'POST', body: JSON.stringify(Object.fromEntries(fd)) });
        closeModal();
        await loadState();
        focusWin('team');
        toast('Decision logged!');
      } catch (ex) { toast(ex.message); }
      return;
    }
    if (e.target.id === 'gate-add-form') {
      e.preventDefault();
      try {
        await api('/api/gate', {
          method: 'POST',
          body: JSON.stringify({ label: $('#gate-new-label').value, owner: $('#gate-new-owner').value }),
        });
        await loadState();
        toast('Added launch check.');
      } catch (ex) { toast(ex.message); }
      return;
    }
    if (e.target.id === 'team-status-form') {
      e.preventDefault();
      try {
        await api('/api/member/status', { method: 'PUT', body: JSON.stringify({ status: $('#team-status-in').value }) });
        await loadState();
        toast('Status saved.');
      } catch (ex) { toast(ex.message); }
      return;
    }
    if (e.target.id === 'pw-form') {
      e.preventDefault();
      try {
        await api('/api/auth/password', {
          method: 'POST',
          body: JSON.stringify({ currentPassword: $('#pw-cur').value, newPassword: $('#pw-new').value }),
        });
        toast('Password updated.');
        e.target.reset();
      } catch (ex) { toast(ex.message); }
    }
  });

  $('#start-btn').addEventListener('click', () => {
    const sm = $('#start-menu');
    sm.hidden = !sm.hidden;
    $('#start-btn').setAttribute('aria-expanded', String(!sm.hidden));
  });

  $('#tray-search').addEventListener('click', showSearchModal);
  $('#tray-sound').addEventListener('click', () => {
    soundEnabled = !soundEnabled;
    $('#tray-sound').textContent = soundEnabled ? '🔊' : '🔇';
    if (soundEnabled) chime(780, 0.08);
  });

  $('#btn-logout').addEventListener('click', async () => {
    await api('/api/auth/logout', { method: 'POST' });
    showLogin();
    toast('Logged off.');
  });

  $('#modal-close').addEventListener('click', closeModal);
  $('#modal-backdrop').addEventListener('click', (e) => {
    if (e.target === $('#modal-backdrop')) closeModal();
  });

  document.addEventListener('keydown', (e) => {
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
      e.preventDefault();
      if (state) showSearchModal();
    } else if (e.key === 'Escape') {
      closeModal();
      $('#start-menu').hidden = true;
    }
  });

  // Boot
  updateClocks();
  setInterval(updateClocks, 10000);

  (async () => {
    try {
      const me = await api('/api/auth/me');
      if (me.userCount === 0) {
        $('#auth-note').textContent = 'First setup: switch to "Join Team" and enter the team invite code provided by your admin.';
      } else {
        $('#auth-note').textContent = `${me.userCount} team account(s) registered. New teammates join via invite code.`;
      }
      if (me.authenticated) {
        await loadState();
      } else {
        showLogin();
      }
    } catch {
      $('#srv-status').textContent = 'OFFLINE';
    }
  })();
})();
