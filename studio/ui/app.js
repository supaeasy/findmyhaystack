/* FindMyHaystack Studio – UI logic. Talks to Python through window.pywebview.api. */
(() => {
  'use strict';

  const COLORS = ['#0A84FF', '#30D158', '#FF9F0A', '#FF375F', '#BF5AF2', '#64D2FF', '#FFD60A', '#8E8E93'];
  const INTERVALS = [15, 30, 60, 120, 240];
  const REPO = 'https://github.com/supaeasy/findmyhaystack';

  // Shown when hovering or focusing a hardware choice
  const HW_HELP = {
    nrf51: {
      title: 'nRF51 – most cheap iBeacons',
      chip: 'Nordic nRF51822 (256 kB flash). Tested.',
      examples: ['YJ-15044 waterproof beacon (CR2477)', 'Round iBeacon tags and key fobs with a CR2032', 'Boards sold as “nRF51822 iBeacon” or “BLE 4.0 beacon”'],
      how: 'Flashed with an ST-Link V2 over SWD (SWDIO, SWCLK, GND, 3.3 V).',
    },
    nrf52: {
      title: 'nRF52832 – larger nRF52',
      chip: 'Nordic nRF52832 (512 kB flash, 64 kB RAM). Builds, but not tested on hardware yet.',
      examples: ['nRF52832 beacons and tags', 'nRF52832 modules such as Ebyte E73-2G4M04S1B', 'Nordic nRF52 DK'],
      how: 'Flashed with an ST-Link V2 over SWD, like the nRF51.',
    },
    nrf52810: {
      title: 'nRF52810 – newer small beacons',
      chip: 'Nordic nRF52810 (192 kB flash, 24 kB RAM). Tested with a Holyiot 21011.',
      examples: ['Holyiot 21011 and 21014', 'Boards sold as “nRF52810 beacon” or “BLE 5.0 beacon”'],
      how: 'Flashed with an ST-Link V2 over SWD, like the nRF51.',
    },
    esp32: {
      title: 'ESP32 – development boards',
      chip: 'Classic ESP32 only (ESP32-WROOM-32 / -WROVER), not S2, S3 or C3.',
      examples: ['ESP32 DevKitC', 'NodeMCU-32S', 'Any board with an ESP32-WROOM-32 module'],
      how: 'Flashed over USB. Wakes up once a minute and sends briefly – needs far more power than a beacon, no rolling Google IDs.',
    },
  };

  // Rough power model for the battery estimate: charge per advertising event (µC) and sleep current (µA)
  const CHIP_POWER = { nrf51: { event: 12, sleep: 4 }, nrf52810: { event: 7, sleep: 3 }, nrf52: { event: 7, sleep: 3 } };
  const BATTERY_LABEL = { CR2032: 'CR2032 coin cell', CR2450: 'CR2450 coin cell', CR2477: 'CR2477 coin cell', '2xAAA': '2 × AAA', '2xAA': '2 × AA' };
  const USABLE_CAPACITY = 0.8;  // share of the nominal capacity a tag can really use
  const SHELF_LIFE_YEARS = 7;    // lithium cells lose their charge on the shelf anyway
  const TAG_ICONS = window.TAG_ICONS;   // icons.js, the same icons as in the app
  const DOCKER_CP = 'docker cp google_secrets.json findmyhaystack:/app/endpoint/data/google_secrets.json\ndocker restart findmyhaystack';

  const ICON = {
    apple: '<svg viewBox="0 0 24 24"><path d="M15.5 3.5c-.9.1-2 .7-2.6 1.4-.6.6-1 1.6-.9 2.5 1 .1 2-.5 2.6-1.2.6-.7 1-1.7.9-2.7ZM18.6 16.3c-.5 1.1-.7 1.6-1.3 2.5-.9 1.3-2.1 2.9-3.6 2.9-1.4 0-1.7-.9-3.6-.9s-2.2.9-3.6.9c-1.5 0-2.7-1.5-3.5-2.8C.8 15.3.6 11 2.1 8.7 3.2 7.1 4.9 6.1 6.5 6.1c1.6 0 2.7.9 4 .9 1.3 0 2.1-.9 4-.9 1.4 0 2.9.8 4 2.1-3.5 1.9-2.9 6.9.1 8.1Z" fill="currentColor" stroke="none"/></svg>',
    google: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="8.5"/><path d="M12 12h8"/></svg>',
    tag: '<svg viewBox="0 0 24 24"><path d="M12 2.5a7 7 0 0 0-7 7c0 5.1 6.1 11.4 6.4 11.7a.8.8 0 0 0 1.2 0c.3-.3 6.4-6.6 6.4-11.7a7 7 0 0 0-7-7Zm0 9.8a2.8 2.8 0 1 1 0-5.6 2.8 2.8 0 0 1 0 5.6Z" fill="currentColor" stroke="none"/></svg>',
    chip: '<svg viewBox="0 0 24 24"><rect x="6" y="6" width="12" height="12" rx="2"/><path d="M9 2v4M15 2v4M9 18v4M15 18v4M2 9h4M2 15h4M18 9h4M18 15h4"/></svg>',
    bolt: '<svg viewBox="0 0 24 24"><path d="M13 2 4 14h7l-1 8 9-12h-7l1-8Z"/></svg>',
    phone: '<svg viewBox="0 0 24 24"><rect x="6.5" y="2.5" width="11" height="19" rx="2.5"/><path d="M11 18.5h2"/></svg>',
    key: '<svg viewBox="0 0 24 24"><circle cx="8" cy="15" r="4.5"/><path d="m11.5 11.5 8-8M16 7l2.5 2.5M18.5 4.5 21 7"/></svg>',
    check: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9.5"/><path d="m7.5 12.2 3 3 6-6.4"/></svg>',
    error: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9.5"/><path d="M12 7.5v5.5M12 16.4v.1"/></svg>',
    warn: '<svg viewBox="0 0 24 24"><path d="M10.3 3.9 2.4 17.6A2 2 0 0 0 4.1 20.6h15.8a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0Z"/><path d="M12 9v4.5M12 17v.1"/></svg>',
    copy: '<svg viewBox="0 0 24 24"><rect x="8.5" y="8.5" width="12" height="12" rx="2.5"/><path d="M15.5 8.5V6a2.5 2.5 0 0 0-2.5-2.5H6A2.5 2.5 0 0 0 3.5 6v7A2.5 2.5 0 0 0 6 15.5h2.5"/></svg>',
    save: '<svg viewBox="0 0 24 24"><path d="M12 3.5v11M7.5 10l4.5 4.5 4.5-4.5M4.5 15.5v3a2 2 0 0 0 2 2h11a2 2 0 0 0 2-2v-3"/></svg>',
    chevron: '<svg class="chev" viewBox="0 0 24 24"><path d="m9 5 7 7-7 7"/></svg>',
    trash: '<svg viewBox="0 0 24 24"><path d="M4.5 6.5h15M9.5 6.5V4.5h5v2M6.5 6.5l1 13h9l1-13"/></svg>',
    battery: '<svg viewBox="0 0 24 24"><rect x="2.5" y="7" width="16.5" height="10" rx="2.5"/><path d="M21.5 10.5v3"/><path d="M5.5 10v4M8.5 10v4"/></svg>',
    clock: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3.2 2"/></svg>',
    refresh: '<svg viewBox="0 0 24 24"><path d="M20 11.5A8 8 0 0 0 5.6 6.6L4 8.5M4 4v4.5h4.5M4 12.5a8 8 0 0 0 14.4 4.9l1.6-1.9M20 20v-4.5h-4.5"/></svg>',
  };

  const S = {
    state: null,
    view: 'home',
    tagId: null,
    editLook: false,    // name, color and icon of the shown tag are unfolded
    draft: null,
    tasks: {},          // kind -> {state, lines, result, error}
    port: null,
    ports: [],
  };

  const $ = (sel, root = document) => root.querySelector(sel);
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const api = () => window.pywebview.api;
  const tagById = (id) => (S.state?.tags || []).find((t) => t.id === id);
  const signedIn = () => !!S.state?.google?.signedIn;

  // ------------------------------------------------------------------ startup

  function start() {
    if (window.pywebview && window.pywebview.api && window.pywebview.api.get_state) {
      refresh().then(() => {
        const tags = S.state.tags;
        if (tags.length) navigate('tag', tags[tags.length - 1].id); else navigate('home');
      }).catch((e) => { $('#content').innerHTML = `<div class="callout">${ICON.warn}<div>${esc(e.message || e)}</div></div>`; });
    } else {
      window.addEventListener('pywebviewready', start, { once: true });
    }
  }

  async function refresh() {
    S.state = await api().get_state();
    renderSidebar();
  }

  // ------------------------------------------------------------------ navigation

  function navigate(view, tagId = null) {
    if (tagId !== S.tagId) S.editLook = false;
    S.view = view;
    S.tagId = tagId;
    if (view === 'new' && !S.draft) S.draft = newDraft();
    if (view === 'tag' && tagById(tagId)?.hardware === 'esp32') loadPorts();
    renderSidebar();
    renderView(true);
    $('#content').scrollTop = 0;
  }

  function newDraft() {
    const used = new Set((S.state?.tags || []).map((t) => t.color));
    return {
      name: '',
      color: COLORS.find((c) => !used.has(c)) || COLORS[0],
      icon: 'mappin',
      hardware: 'nrf51',
      apple: { enabled: true, rolling: false, count: 12, interval: 30 },
      google: { enabled: signedIn(), rolling: false },
    };
  }

  // ------------------------------------------------------------------ sidebar

  function renderSidebar() {
    const st = S.state;
    if (!st) return;
    const list = $('#tag-list');
    list.innerHTML = st.tags.length
      ? st.tags.map((t) => `
        <li><button class="nav-item ${S.view === 'tag' && S.tagId === t.id ? 'selected' : ''}" data-nav="tag" data-id="${t.id}">
          <span class="nav-icon">${badge(t, 'small')}</span>
          <span class="nav-label">${esc(t.name)}</span>
          <span class="nav-meta">${t.apple ? 'A' : ''}${t.google ? ' G' : ''}</span>
        </button></li>`).join('')
      : '<li class="nav-empty">No tags yet</li>';
    document.querySelectorAll('.nav-item[data-nav="google"], .nav-item[data-nav="help"]').forEach((el) => {
      el.classList.toggle('selected', S.view === el.dataset.nav);
    });
    $('#google-dot').classList.toggle('on', signedIn());
    $('#version').textContent = `Version ${st.version}`;
  }

  // ------------------------------------------------------------------ views

  function renderView(animate = false) {
    hideTip();
    const view = $('#view');
    const html = {
      home: viewHome, new: viewNew, tag: viewTag, google: viewGoogle, help: viewHelp,
    }[S.view]();
    view.innerHTML = html;
    if (animate) {
      view.classList.remove('enter');
      void view.offsetWidth; // restart the entrance
      view.classList.add('enter');
    }
  }

  /** Round icon of a tag, like the marker in the app. */
  function badge(t, size) {
    const [r, g, b] = [1, 3, 5].map((i) => parseInt(String(t.color).slice(i, i + 2), 16) / 255)
      .map((v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
    const light = 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.337;  // same limit as in the app
    return `<span class="badge ${size} ${light ? 'light' : ''}" style="background:${esc(t.color)}" aria-hidden="true">${iconSvg(t.icon)}</span>`;
  }

  function iconSvg(name) {
    return `<svg viewBox="0 0 24 24"><path d="${(TAG_ICONS[name] || TAG_ICONS.mappin).d}"/></svg>`;
  }

  /** Rows to choose name, color and icon – for a new tag (prefix '') and an existing one ('tag-'). */
  function lookRows(t, prefix) {
    return `
      <div class="row"><div class="row-text"><div class="row-title">Name</div></div>
        <input class="field" data-action="${prefix}name" maxlength="40" placeholder="e.g. Keys, Backpack" value="${esc(t.name)}" aria-label="Name" ${prefix ? '' : 'autofocus'}></div>
      <div class="row"><div class="row-text"><div class="row-title">Color</div></div>
        <div class="swatches">${COLORS.map((c) => `<button class="swatch ${t.color === c ? 'on' : ''}" style="background:${c}" data-action="${prefix}color" data-value="${c}" aria-label="Color ${c}" aria-pressed="${t.color === c}"></button>`).join('')}</div></div>
      <div class="row icons-row"><div class="row-text"><div class="row-title">Icon</div></div>
        <div class="icon-grid">${Object.entries(TAG_ICONS).map(([name, i]) => `<button class="icon-choice ${t.icon === name ? 'on' : ''}" data-action="${prefix}icon" data-value="${name}" title="${i.label}" aria-label="${i.label}" aria-pressed="${t.icon === name}">${iconSvg(name)}</button>`).join('')}</div></div>`;
  }

  function pageHead(title, sub, tag) {
    return `<header class="page-head">
      <h1 class="page-title">${tag ? badge(tag, 'large') : ''}${title}</h1>
      ${sub ? `<p class="page-sub">${sub}</p>` : ''}
    </header>`;
  }

  function section(title, body, footer = '', step = null) {
    return `<section class="section">
      ${title ? `<div class="section-head">${step ? `<span class="step-num">${step}</span>` : ''}${title}</div>` : ''}
      <div class="group">${body}</div>
      ${footer ? `<div class="footer">${footer}</div>` : ''}
    </section>`;
  }

  function toggle(action, on, disabled = false) {
    return `<label class="switch"><input type="checkbox" data-action="${action}" ${on ? 'checked' : ''} ${disabled ? 'disabled' : ''}>
      <span class="track"></span><span class="thumb"></span></label>`;
  }

  // home ----------------------------------------------------------------

  function viewHome() {
    return `<div class="hero">
      <div class="hero-art">${ICON.tag}</div>
      <h1>Your own tracker,<br>in both networks.</h1>
      <p>Create keys for Apple Find My and Google Find Hub, write them onto a tag and add it to the FindMyHaystack app.</p>
      <button class="btn primary large" data-nav="new">New Tag</button>
      <div class="steps">
        <div class="step"><span class="row-icon blue">${ICON.key}</span><b>Create</b><span>Keys for one or both networks, fixed or rolling.</span></div>
        <div class="step"><span class="row-icon blue">${ICON.bolt}</span><b>Flash</b><span>With an ST-Link (nRF51/nRF52) or USB (ESP32).</span></div>
        <div class="step"><span class="row-icon blue">${ICON.phone}</span><b>Find</b><span>Import the tag into the app and see it on the map.</span></div>
      </div>
    </div>`;
  }

  // new tag -------------------------------------------------------------

  function viewNew() {
    const d = S.draft;
    const st = S.state;
    const hw = Object.entries(st.hardware).map(([k, label]) =>
      `<button data-action="hardware" data-value="${k}" data-help="${k}" class="${d.hardware === k ? 'on' : ''}">${esc(label.replace(' (iBeacon)', ''))}</button>`).join('');
    const espRolling = d.hardware === 'esp32';
    if (espRolling) d.google.rolling = false;
    const task = S.tasks['create-tag'];
    const busy = task?.state === 'running';

    const tagGroup = `${lookRows(d, '')}
      <div class="row"><div class="row-text"><div class="row-title">Hardware</div>
        <div class="row-detail">${esc(HW_HELP[d.hardware].title)} · hover a choice for examples</div></div>
        <div class="segmented" role="radiogroup">${hw}</div></div>`;

    const a = d.apple;
    const appleGroup = `
      <div class="row"><span class="row-icon apple">${ICON.apple}</span>
        <div class="row-text"><div class="row-title">Apple Find My</div><div class="row-detail">Found by iPhones nearby</div></div>
        ${toggle('apple', a.enabled)}</div>
      ${a.enabled ? `
      <div class="row sub"><span class="row-icon neutral">${ICON.refresh}</span>
        <div class="row-text"><div class="row-title">Rolling keys</div><div class="row-detail">Switch between several keys</div></div>
        ${toggle('apple-rolling', a.rolling)}</div>
      ${a.rolling ? `
      <div class="row sub"><span class="row-icon" aria-hidden="true"></span><div class="row-text"><div class="row-title">Number of keys</div></div>
        <div class="stepper"><button data-action="count" data-value="-1" aria-label="Fewer">−</button><span>${a.count}</span><button data-action="count" data-value="1" aria-label="More">+</button></div></div>
      <div class="row sub"><span class="row-icon" aria-hidden="true"></span><div class="row-text"><div class="row-title">Change key every</div></div>
        <select class="select" data-action="interval">${INTERVALS.map((m) => `<option value="${m}" ${a.interval === m ? 'selected' : ''}>${m < 60 ? `${m} minutes` : `${m / 60} hour${m > 60 ? 's' : ''}`}</option>`).join('')}</select></div>` : ''}` : ''}`;
    const appleFooter = !a.enabled ? '' : a.rolling
      ? `The tag cycles through <strong>${a.count} keys</strong>, a new one every ${a.interval} minutes – a full round takes ${roundText(a.count * a.interval)}. Harder to follow than one fixed key; the app asks Apple for all of them, so a refresh takes a little longer.`
      : 'One fixed key, like OpenHaystack. Simple, but the tag can be recognized wherever it goes.';

    const g = d.google;
    const googleGroup = `
      <div class="row"><span class="row-icon google">${ICON.google}</span>
        <div class="row-text"><div class="row-title">Google Find Hub</div><div class="row-detail">Found by Android phones nearby</div></div>
        ${toggle('google', g.enabled && signedIn(), !signedIn())}</div>
      ${!signedIn() ? `
      <div class="row sub"><span class="row-icon" aria-hidden="true"></span><div class="row-text"><div class="row-detail">Sign in to Google once to register tags in your account.</div></div>
        <button class="btn" data-nav="google">Sign in…</button></div>` : ''}
      ${g.enabled && signedIn() ? `
      <div class="row sub ${espRolling ? 'disabled' : ''}"><span class="row-icon neutral">${ICON.refresh}</span>
        <div class="row-text"><div class="row-title">Rolling IDs</div><div class="row-detail">${espRolling ? 'Needs an nRF51/nRF52 tag for now' : 'New ID every 17 minutes'}</div></div>
        ${toggle('google-rolling', g.rolling, espRolling)}</div>` : ''}`;
    const googleFooter = !(g.enabled && signedIn()) ? '' : g.rolling
      ? 'Like a commercial Find Hub tracker, the tag computes a <strong>new ID every 17 minutes</strong> from a secret key and keeps its own clock. If its battery was out for more than a day, flash it again.'
      : 'One fixed ID – works with every findmyhaystack firmware, but the tag can be recognized wherever it goes.';

    const canCreate = (a.enabled || (g.enabled && signedIn())) && !busy;
    return `${pageHead('New Tag', 'Choose the networks and how private the tag should be. You can flash it right after.')}
      ${section('Tag', tagGroup)}
      ${section('Apple', appleGroup, appleFooter)}
      ${section('Google', googleGroup, googleFooter)}
      <section class="section"><div class="group" id="task-create-tag">${taskBlock('create-tag')}
        <div class="actions end">
          <button class="btn" data-nav="home" ${busy ? 'disabled' : ''}>Cancel</button>
          <button class="btn primary" data-action="create" ${canCreate ? '' : 'disabled'}>${busy ? '<span class="spinner"></span>Creating…' : 'Create Tag'}</button>
        </div></div>
        ${g.enabled && signedIn() ? '<div class="footer">Google needs your findmyhaystack endpoint: it announces the tag\'s IDs every 12 hours. Without it, Google stops recognizing the tag after 4 days.</div>' : ''}
      </section>`;
  }

  function roundText(minutes) {
    if (minutes < 120) return `${minutes} minutes`;
    const h = minutes / 60;
    return h < 48 ? `${Math.round(h * 10) / 10} hours` : `${Math.round(h / 24 * 10) / 10} days`;
  }

  // battery estimate ----------------------------------------------------

  /** How often an advertisement is sent while it is the turn of its network. The first one comes right away. */
  function perTurn(seconds, intervalMs) {
    return Math.max(1, Math.round(seconds * 1000 / intervalMs));
  }

  /** Average current in µA and runtime in days for a tag with the given power settings. */
  function estimate(tag, { googleInterval, appleInterval, networkInterval, battery }) {
    const chip = CHIP_POWER[tag.hardware];
    const capacity = S.state.batteries[battery];
    if (!chip || !capacity) return null;
    const both = !!tag.apple && !!tag.google;
    // Both networks share the time, each has every other turn
    const perSecond = (ms) => (both ? perTurn(networkInterval, ms) / (2 * networkInterval) : 1000 / ms);
    let current = chip.sleep;
    if (tag.apple) current += chip.event * perSecond(appleInterval);
    if (tag.google) current += chip.event * perSecond(googleInterval);
    const days = capacity * USABLE_CAPACITY * 1000 / current / 24;
    return { current, days };
  }

  function lifeText(days) {
    const years = days / 365;
    if (years >= SHELF_LIFE_YEARS) return `${SHELF_LIFE_YEARS}+ years`;
    if (years >= 2) return `about ${Math.round(years * 2) / 2} years`.replace('.5', '½');
    if (years >= 1) return `about ${Math.round(years * 10) / 10} years`;
    const months = days / 30.4;
    return months >= 2 ? `about ${Math.round(months)} months` : `about ${Math.round(days / 7)} weeks`;
  }

  function intervalText(ms) {
    return ms < 1000 ? `${ms} ms` : `${ms / 1000} s`;
  }

  /** The options of an interval setting, each with the battery life it leads to. */
  function intervalOptions(tag, name, values, text) {
    return values.map((v) => {
      const e = estimate(tag, { ...tag.power, [name]: v });
      return `<option value="${v}" ${tag.power[name] === v ? 'selected' : ''}>${text(v)}${v === tag.defaultPower[name] ? ' (recommended)' : ''} · ${e ? lifeText(e.days) : ''}</option>`;
    }).join('');
  }

  /** Shows how a tag with both networks shares its time. */
  function turnsHtml({ googleInterval, appleInterval, networkInterval: s }) {
    const turn = (network, n) => `<div class="turn ${network.toLowerCase()}"><b>${network}</b><span>${s} s · ${n === 1 ? 'once' : `about ${n} ×`}</span></div>`;
    const pair = turn('Google', perTurn(s, googleInterval)) + turn('Apple', perTurn(s, appleInterval));
    return `<div class="turns"><div class="turns-bar" aria-hidden="true">${pair}${pair}</div>
      <p>The tag sends only one network at a time. Each interval above applies while it is that network's turn, then follow ${s} seconds
      of silence. A Bluetooth scanner therefore shows a gap of about ${s} seconds, whatever interval you choose.</p></div>`;
  }

  /** The settings that the tag does not have yet because they were changed after flashing. */
  function pendingSettings(tag) {
    const flashed = tag.flashedPower;
    if (!flashed) return [];
    const both = tag.apple && tag.google;
    return [
      tag.google && flashed.googleInterval !== tag.power.googleInterval && `Google every ${intervalText(flashed.googleInterval)}`,
      tag.apple && flashed.appleInterval !== tag.power.appleInterval && `Apple every ${intervalText(flashed.appleInterval)}`,
      both && flashed.networkInterval !== tag.power.networkInterval && `${flashed.networkInterval} s per network`,
    ].filter(Boolean);
  }

  // hardware help popover ---------------------------------------------------

  function hwHelpHtml(key) {
    const h = HW_HELP[key];
    if (!h) return '';
    return `<div class="tip-title">${esc(h.title)}</div>
      <div class="tip-text">${esc(h.chip)}</div>
      <div class="tip-label">For example</div>
      <ul class="tip-list">${h.examples.map((e) => `<li>${esc(e)}</li>`).join('')}</ul>
      <div class="tip-text muted">${esc(h.how)}</div>`;
  }

  function showTip(el) {
    const tip = $('#tip');
    tip.innerHTML = hwHelpHtml(el.dataset.help);
    const r = el.getBoundingClientRect();
    const width = 300;
    const left = Math.max(12, Math.min(window.innerWidth - width - 12, r.left + r.width / 2 - width / 2));
    tip.style.left = `${left}px`;
    tip.style.top = `${r.bottom + 10}px`;
    tip.style.transformOrigin = `${r.left + r.width / 2 - left}px -10px`;
    tip.hidden = false;
    requestAnimationFrame(() => tip.classList.add('show'));
  }

  function hideTip() {
    const tip = $('#tip');
    tip.classList.remove('show');
    tip.hidden = true;
  }

  // tag -----------------------------------------------------------------

  function viewTag() {
    const t = tagById(S.tagId);
    if (!t) return viewHome();
    const st = S.state;
    const nrf = t.hardware !== 'esp32';
    const fwOk = st.firmware[t.hardware];
    const flashTask = S.tasks.flash;
    const checkTask = S.tasks.check;
    const busy = flashTask?.state === 'running' || checkTask?.state === 'running';

    const chips = [
      t.apple ? `<span class="chip apple">${ICON.apple}Apple Find My · ${t.apple.rolling ? `${t.apple.count} rolling keys` : 'fixed key'}</span>` : '',
      t.google ? `<span class="chip google">${ICON.google}Google Find Hub · ${t.google.rolling ? 'rolling IDs' : 'fixed ID'}</span>` : '',
      t.flashed ? `<span class="chip ok">Flashed ${dateText(t.flashed)}</span>` : '<span class="chip warn">Not flashed yet</span>',
    ].join('');
    const sub = `${esc(st.hardware[t.hardware])} · created ${dateText(t.created)}<div class="chips">${chips}</div>`;

    const wiring = nrf ? `
      <div class="pins">
        <div class="pin"><span>Tag</span><b>SWDIO</b><span>ST-Link SWDIO</span></div>
        <div class="pin"><span>Tag</span><b>SWCLK</b><span>ST-Link SWCLK</span></div>
        <div class="pin"><span>Tag</span><b>GND</b><span>ST-Link GND</span></div>
        <div class="pin"><span>Tag</span><b>VDD</b><span>ST-Link 3.3V</span></div>
      </div>
      <details class="disclosure"><summary class="row"><div class="row-text"><div class="row-title">Where are the pins?</div><div class="row-detail">Three common beacon boards</div></div>${ICON.chevron}</summary>
        <div class="wiring">
          <figure><img src="img/pinout_beacon.jpg" alt="Pins of the beacon without case"><figcaption>Beacon without case</figcaption></figure>
          <figure><img src="img/pinout_waterproof.jpg" alt="Pins of the waterproof beacon"><figcaption>Waterproof beacon (YJ-15044)</figcaption></figure>
          <figure><img src="img/pinout_holyiot_21011.svg" alt="Pins of the Holyiot 21011"><figcaption>Holyiot 21011 (nRF52810)</figcaption></figure>
        </div></details>
      <div class="row"><div class="row-text"><div class="row-detail">Remove the battery and power the tag from the ST-Link. Flashing erases the chip completely.</div></div></div>`
      : `
      <div class="row"><span class="row-icon neutral">${ICON.chip}</span><div class="row-text"><div class="row-title">Serial port</div><div class="row-detail">Connect the ESP32 with USB</div></div>
        <select class="select" data-action="port">${S.ports.length ? S.ports.map((p) => `<option value="${esc(p.device)}" ${S.port === p.device ? 'selected' : ''}>${esc(p.device)} – ${esc(p.description)}</option>`).join('') : '<option value="">No port found</option>'}</select>
        <button class="btn plain" data-action="ports" aria-label="Search again">${ICON.refresh}</button></div>`;

    const power = t.power;
    let powerBody = '';
    let powerFooter = '';
    if (nrf) {
      const est = estimate(t, power);
      const both = t.apple && t.google;
      const pending = pendingSettings(t);
      powerBody = `
      <div class="row"><span class="row-icon neutral">${ICON.battery}</span><div class="row-text"><div class="row-title">Battery</div></div>
        <select class="select" data-action="battery">${Object.keys(st.batteries).map((b) => `<option value="${b}" ${power.battery === b ? 'selected' : ''}>${esc(BATTERY_LABEL[b] || b)} · ${st.batteries[b]} mAh</option>`).join('')}</select></div>
      ${t.google ? `
      <div class="row"><span class="row-icon google">${ICON.google}</span><div class="row-text"><div class="row-title">Google sends every</div>
        <div class="row-detail">Shorter is noticed sooner but drains the battery</div></div>
        <select class="select" data-action="power" data-setting="googleInterval">${intervalOptions(t, 'googleInterval', st.googleIntervals, intervalText)}</select></div>` : ''}
      ${t.apple ? `
      <div class="row"><span class="row-icon apple">${ICON.apple}</span><div class="row-text"><div class="row-title">Apple sends every</div>
        <div class="row-detail">Shorter is noticed sooner but drains the battery</div></div>
        <select class="select" data-action="power" data-setting="appleInterval">${intervalOptions(t, 'appleInterval', st.appleIntervals, intervalText)}</select></div>` : ''}
      ${both ? `
      <div class="row"><span class="row-icon neutral">${ICON.refresh}</span><div class="row-text"><div class="row-title">Switch networks every</div>
        <div class="row-detail">How long Google and Apple each take their turn</div></div>
        <select class="select" data-action="power" data-setting="networkInterval">${st.networkIntervals.map((s) => `<option value="${s}" ${power.networkInterval === s ? 'selected' : ''}>${s} s${s === t.defaultPower.networkInterval ? ' (recommended)' : ''}</option>`).join('')}</select></div>
      ${turnsHtml(power)}` : ''}
      <div class="row"><span class="row-icon blue">${ICON.clock}</span><div class="row-text"><div class="row-title">Estimated battery life</div>
        <div class="row-detail">${est ? `≈ ${est.current < 10 ? est.current.toFixed(1) : Math.round(est.current)} µA on average` : ''}</div></div>
        <span class="value-big">${est ? esc(lifeText(est.days)) : '–'}</span></div>
      ${pending.length ? `<div class="callout">${ICON.warn}<div>The tag still uses the old settings (${pending.join(', ')}). Flash it again to apply the new ones. It stays the same tag in the app, you do not have to add it again.</div></div>` : ''}`;
      powerFooter = `A rough estimate from typical ${t.hardware === 'nrf51' ? 'nRF51822' : st.hardware[t.hardware]} currents and ${Math.round(USABLE_CAPACITY * 100)} % of the nominal capacity. Cold, old cells and the battery's own aging shorten it. Changes take effect with the next flashing.`;
    } else {
      powerBody = `<div class="row"><span class="row-icon neutral">${ICON.battery}</span><div class="row-text"><div class="row-title">Power</div>
        <div class="row-detail">The ESP32 wakes up once a minute, sends briefly and sleeps again. Its interval is fixed, and battery life depends too much on the board to estimate it.</div></div></div>`;
    }

    const flashBody = `${wiring}
      ${!fwOk ? `<div class="callout">${ICON.warn}<div>The ${esc(st.hardware[t.hardware])} firmware is missing in this build. Use the Windows build from the release page.</div></div>` : ''}
      ${nrf && !st.firmware.openocd ? `<div class="callout">${ICON.warn}<div>OpenOCD was not found. It comes with the Windows build; on macOS/Linux install it (e.g. <span class="mono">brew install open-ocd</span>).</div></div>` : ''}
      <div id="task-flash">${taskBlock(flashTask?.state && (!checkTask || (flashTask.at || 0) >= (checkTask.at || 0)) ? 'flash' : 'check')}</div>
      <div class="actions">
        <button class="btn" data-action="check" ${busy ? 'disabled' : ''}>${nrf ? 'Check connection' : 'Find ESP32'}</button>
        <button class="btn primary" data-action="flash" ${busy || !fwOk ? 'disabled' : ''}>${flashTask?.state === 'running' ? '<span class="spinner"></span>Flashing…' : `${ICON.bolt}${t.flashed ? 'Flash Again' : 'Flash Tag'}`}</button>
        <button class="btn plain" data-action="save-firmware" ${busy || !fwOk ? 'disabled' : ''}>Save firmware file…</button>
      </div>`;
    const flashFooter = t.google?.rolling
      ? 'Flashing sets the tag\'s clock for its rolling Google IDs. If you save the firmware file instead, flash it right away.'
      : nrf ? 'No ST-Link? Save the firmware file and flash it with any SWD programmer.' : '';

    const appBody = `
      <div class="row"><span class="row-icon blue">${ICON.phone}</span><div class="row-text"><div class="row-title">Import file for the app</div>
        <div class="row-detail">Copy it to your phone, then in the app: + › From JSON file</div></div>
        <button class="btn" data-action="export">${ICON.save}Save…</button></div>`;
    const appFooter = t.google && !t.google.id
      ? 'Google did not list the tag yet – after importing, link it in the app (Tag › Networks › Add Google Find Hub).'
      : `${t.flashed ? 'Only needed once, not after flashing the tag again. ' : ''}The file contains the private keys of the tag. Anyone with it can see where the tag is.`;

    const appleKeys = t.apple ? `
      <details class="disclosure"><summary class="row"><span class="row-icon apple">${ICON.apple}</span><div class="row-text"><div class="row-title">Apple advertisement keys</div><div class="row-detail">${t.apple.count} key${t.apple.count > 1 ? 's' : ''}${t.apple.rolling ? `, switching every ${t.apple.interval} min` : ''}</div></div>${ICON.chevron}</summary>
        <div class="keys-list">${t.apple.keys.map((k, i) => `<div class="key-line"><span class="mono">${t.apple.count > 1 ? `${i + 1}. ` : ''}${esc(k.public)}</span><button class="btn plain" data-action="copy" data-value="${esc(k.public)}" aria-label="Copy">${ICON.copy}</button></div>`).join('')}</div>
      </details>` : '';
    const googleKeys = t.google ? `
      <div class="row"><span class="row-icon google">${ICON.google}</span><div class="row-text"><div class="row-title">Google Find Hub</div>
        <div class="row-detail mono">${t.google.id ? esc(t.google.id) : 'not listed yet'}</div></div>
        ${t.google.id ? `<button class="btn plain" data-action="copy" data-value="${esc(t.google.id)}" aria-label="Copy">${ICON.copy}</button>` : ''}</div>
      <div class="row sub"><span class="row-icon" aria-hidden="true"></span><div class="row-text"><div class="row-detail">${t.google.rolling ? 'Rolling: the ID changes every 1024 seconds' : `ID <span class="mono">${esc(t.google.eid || '')}</span>`}</div></div></div>` : '';

    const look = `
      <button class="row row-button" data-action="edit-look" aria-expanded="${S.editLook}"><div class="row-text"><div class="row-title">Name, color and icon</div>
        <div class="row-detail">How the tag looks here and in the import file for the app</div></div>${ICON.chevron}</button>
      ${S.editLook ? lookRows(t, 'tag-') : ''}`;
    const lookFooter = S.editLook ? 'A tag that is already in the app keeps its look there – change it in the app under Edit.' : '';

    return `${pageHead(esc(t.name), sub, t)}
      ${section('Appearance', look, lookFooter)}
      ${section(nrf ? 'Sending and battery' : 'Battery', powerBody, powerFooter)}
      ${section('Flash', flashBody, flashFooter, 1)}
      ${section('Add to the app', appBody, appFooter, 2)}
      ${section('Keys', appleKeys + googleKeys)}
      <section class="section"><div class="group"><div class="actions"><button class="btn destructive plain" data-action="delete">${ICON.trash}Remove from this computer…</button></div></div></section>`;
  }

  function dateText(ts) {
    if (!ts) return '';
    return new Date(ts * 1000).toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' });
  }

  // google --------------------------------------------------------------

  function viewGoogle() {
    const g = S.state.google;
    const task = S.tasks['google-login'];
    const busy = task?.state === 'running';
    const account = g.signedIn
      ? `<div class="row"><span class="row-icon google">${ICON.google}</span><div class="row-text"><div class="row-title">${esc(g.account || 'Signed in')}</div><div class="row-detail">Signed in · ready to register tags</div></div>
          <span class="chip ok">Connected</span></div>`
      : `<div class="row"><span class="row-icon google">${ICON.google}</span><div class="row-text"><div class="row-title">Not signed in</div><div class="row-detail">Needed to register tags in Google Find Hub</div></div></div>`;
    const body = `${account}
      <div id="task-google-login">${taskBlock('google-login')}</div>
      <div class="actions">${g.signedIn
        ? '<button class="btn destructive" data-action="google-logout">Sign out</button>'
        : `<button class="btn primary" data-action="google-login" ${busy ? 'disabled' : ''}>${busy ? '<span class="spinner"></span>Waiting for Chrome…' : 'Sign in with Google…'}</button>`}</div>`;
    const footer = 'Sign-in uses Google Chrome: first your Google account, then the screen lock PIN of one of your Android devices – that unlocks the keys that encrypt the locations. Nothing of it leaves this computer, except to Google.';

    const endpoint = `
      <div class="row"><span class="row-icon neutral">${ICON.key}</span><div class="row-text"><div class="row-title">Login for the endpoint</div>
        <div class="row-detail">Your server needs the same login to fetch locations</div></div>
        <button class="btn" data-action="google-export" ${g.signedIn ? '' : 'disabled'}>${ICON.save}Save…</button></div>
      <div class="codebox"><code class="mono">${esc(DOCKER_CP)}</code>
        <button class="btn plain" data-action="copy" data-value="${esc(DOCKER_CP)}" aria-label="Copy">${ICON.copy}</button></div>`;
    const endpointFooter = '<strong>Treat this file like a password</strong> – it gives access to your Google account. Do this once; new tags need no new copy.';

    return `${pageHead('Google account', 'Register DIY tags in Google Find Hub.')}
      ${section('Account', body, footer)}
      ${section('Endpoint', endpoint, endpointFooter)}`;
  }

  // help ----------------------------------------------------------------

  function viewHelp() {
    const link = (url, text) => `<button class="btn plain" data-action="open" data-value="${url}">${text}</button>`;
    return `${pageHead('How it works', 'From a blank beacon to a dot on the map.')}
      ${section('Steps', `
        <div class="row"><span class="row-icon blue">${ICON.key}</span><div class="row-text"><div class="row-title">1. New Tag</div><div class="row-detail">Creates the keys. Google tags are registered in your account right away.</div></div></div>
        <div class="row"><span class="row-icon blue">${ICON.bolt}</span><div class="row-text"><div class="row-title">2. Flash</div><div class="row-detail">nRF51/nRF52 with an ST-Link V2 (SWDIO, SWCLK, GND, 3.3 V); ESP32 over USB.</div></div></div>
        <div class="row"><span class="row-icon blue">${ICON.phone}</span><div class="row-text"><div class="row-title">3. Import into the app</div><div class="row-detail">Save the import file, copy it to the phone, import it in FindMyHaystack.</div></div></div>`)}
      ${section('Good to know', `
        <div class="row"><div class="row-text"><div class="row-title">Your endpoint must run</div><div class="row-detail">It fetches Apple and Google reports and keeps announcing Google IDs.</div></div></div>
        <div class="row"><div class="row-text"><div class="row-title">Android coverage</div><div class="row-detail">Phones only report tags if “Find your offline devices” is set to “With network in all areas” – otherwise only in busy places.</div></div></div>
        <div class="row"><div class="row-text"><div class="row-title">Fixed or rolling</div><div class="row-detail">Fixed keys make a tag recognizable. Use them only for your own things, and prefer rolling keys.</div></div></div>
        <div class="row"><div class="row-text"><div class="row-title">ST-Link not found?</div><div class="row-detail">Install the ST-Link USB driver (STSW-LINK009) and plug it in again.</div></div></div>`)}
      ${section('Links', `<div class="actions">
        ${link(REPO, 'Project on GitHub')}
        ${link(`${REPO}/blob/main/firmware/nrf5x/README.md`, 'nRF firmware guide')}
        ${link('https://www.st.com/en/development-tools/stsw-link009.html', 'ST-Link driver')}
        ${link(`${REPO}/releases`, 'Releases')}</div>`)}
      <div class="footer">Tags and keys are stored in <span class="mono">${esc(S.state.dataDir)}</span>.</div>`;
  }

  // ------------------------------------------------------------------ tasks

  function taskBlock(kind) {
    const t = S.tasks[kind];
    if (!t || !t.state) return '';
    let status = '';
    if (t.state === 'running') status = `<div class="status"><span class="spinner"></span>${esc(runningText(kind))}</div>`;
    if (t.state === 'done') status = `<div class="status ok">${ICON.check}${esc(doneText(kind, t.result))}</div>`;
    if (t.state === 'error') status = `<div class="status error">${ICON.error}${esc(t.error)}</div>`;
    return `${status}<pre class="log" id="log-${kind}">${esc(t.lines.join('\n'))}</pre>`;
  }

  function runningText(kind) {
    return { 'create-tag': 'Creating the tag…', check: 'Looking for the chip…', flash: 'Flashing – do not disconnect…', 'google-login': 'Sign in in the Chrome window…' }[kind] || 'Working…';
  }

  function doneText(kind, result) {
    if (kind === 'check') return result?.ok ? 'Connected – ready to flash.' : 'No chip found. Check the wiring and the driver.';
    return { 'create-tag': 'Tag created.', flash: 'Flashed – the tag is advertising now.', 'google-login': 'Signed in.' }[kind] || 'Done.';
  }

  function updateTask() {
    renderView();
  }

  window.fmhEvent = (e) => {
    const t = S.tasks[e.type] || (S.tasks[e.type] = { state: null, lines: [] });
    if (e.state === 'running') {
      Object.assign(t, { state: 'running', lines: [], result: null, error: null, at: Date.now() });
      updateTask(e.type);
    } else if (e.state === 'log') {
      t.lines.push(e.line);
      const log = $(`#log-${e.type}`);
      if (log) { log.textContent = t.lines.join('\n'); log.scrollTop = log.scrollHeight; }
    } else if (e.state === 'done') {
      Object.assign(t, { state: 'done', result: e.result });
      onTaskDone(e.type, e.result);
    } else if (e.state === 'error') {
      Object.assign(t, { state: 'error', error: e.error });
      toast(e.error, 'error');
      updateTask(e.type);
    }
  };

  async function onTaskDone(kind, result) {
    if (kind === 'create-tag') {
      S.draft = null;
      delete S.tasks['create-tag'];
      await refresh();
      toast('Tag created – flash it next.');
      navigate('tag', result.id);
      return;
    }
    if (kind === 'google-login') {
      await refresh();
      toast('Signed in to Google.');
    }
    if (kind === 'flash') {
      await refresh();
      toast('Tag flashed.');
    }
    updateTask(kind);
  }

  // ------------------------------------------------------------------ actions

  async function loadPorts() {
    const ports = await api().serial_ports();
    S.ports = Array.isArray(ports) ? ports : [];
    if (!S.ports.find((p) => p.device === S.port)) S.port = S.ports[0]?.device || null;
    if (S.view === 'tag') renderView();
  }

  function confirmSheet({ title, text, ok, destructive = false }) {
    return new Promise((resolve) => {
      const sheet = $('#sheet');
      const scrim = $('#scrim');
      sheet.innerHTML = `<div class="sheet-body"><h2>${title}</h2>${text}</div>
        <div class="actions"><button class="btn" data-sheet="cancel">Cancel</button>
        <button class="btn primary" data-sheet="ok" ${destructive ? 'style="background:var(--red)"' : ''}>${ok}</button></div>`;
      sheet.hidden = false; scrim.hidden = false;
      requestAnimationFrame(() => { sheet.classList.add('show'); scrim.classList.add('show'); });
      $('[data-sheet="ok"]', sheet).focus();
      const close = (value) => {
        sheet.classList.remove('show'); scrim.classList.remove('show');
        document.removeEventListener('keydown', onKey);
        setTimeout(() => { sheet.hidden = true; scrim.hidden = true; }, 260);
        resolve(value);
      };
      const onKey = (ev) => { if (ev.key === 'Escape') close(false); };
      document.addEventListener('keydown', onKey);
      sheet.onclick = (ev) => {
        const b = ev.target.closest('[data-sheet]');
        if (b) close(b.dataset.sheet === 'ok');
      };
      scrim.onclick = () => close(false);
    });
  }

  function toast(text, kind = 'ok') {
    const el = document.createElement('div');
    el.className = `toast ${kind}`;
    el.innerHTML = `${kind === 'ok' ? ICON.check : ICON.error}<span>${esc(text)}</span>`;
    $('#toasts').appendChild(el);
    setTimeout(() => { el.classList.add('out'); setTimeout(() => el.remove(), 240); }, kind === 'ok' ? 2600 : 5200);
  }

  async function copyText(text) {
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      const area = document.createElement('textarea');
      area.value = text; document.body.appendChild(area); area.select();
      document.execCommand('copy'); area.remove();
    }
    toast('Copied.');
  }

  async function handleAction(el, ev) {
    const action = el.dataset.action;
    const d = S.draft;
    const t = tagById(S.tagId);
    switch (action) {
      // new tag form
      case 'name': d.name = el.value; return;
      case 'color': d.color = el.dataset.value; break;
      case 'icon': d.icon = el.dataset.value; break;
      case 'hardware': d.hardware = el.dataset.value; break;
      case 'apple': d.apple.enabled = el.checked; break;
      case 'apple-rolling': d.apple.rolling = el.checked; break;
      case 'count': d.apple.count = Math.max(2, Math.min(50, d.apple.count + Number(el.dataset.value))); break;
      case 'interval': d.apple.interval = Number(el.value); break;
      case 'google': d.google.enabled = el.checked; break;
      case 'google-rolling': d.google.rolling = el.checked; break;
      case 'create': {
        const res = await api().create_tag({ ...d, google: { ...d.google, enabled: d.google.enabled && signedIn() } });
        if (!res.ok) toast(res.error, 'error');
        return;
      }
      // tag
      case 'edit-look': S.editLook = !S.editLook; break;
      case 'tag-name':
      case 'tag-color':
      case 'tag-icon': {
        const value = el.dataset.value ?? el.value;
        const res = await api().edit_tag(t.id, { [action.slice(4)]: value });
        if (!res.ok) toast(res.error, 'error');
        await refresh();
        break;
      }
      case 'port': S.port = el.value; return;
      case 'battery':
      case 'power': {
        const opts = action === 'battery' ? { battery: el.value } : { [el.dataset.setting]: Number(el.value) };
        const res = await api().set_power(t.id, opts);
        if (!res.ok) { toast(res.error, 'error'); return; }
        await refresh();
        break;
      }
      case 'ports': loadPorts(); return;
      case 'check': {
        const res = await api().check_programmer(t.hardware);
        if (!res.ok) toast(res.error, 'error');
        return;
      }
      case 'flash': {
        if (t.hardware === 'esp32' && !S.port) { toast('Connect the ESP32 and choose its port.', 'error'); return; }
        if (t.flashed) {
          const again = await confirmSheet({
            title: 'Flash this tag again?',
            text: '<p>It gets the current settings and stays the same tag: you do not have to add it to the app again, and its location history stays.</p>',
            ok: 'Flash Again',
          });
          if (!again) return;
        }
        const res = await api().flash_tag(t.id, S.port);
        if (!res.ok) toast(res.error, 'error');
        return;
      }
      case 'save-firmware': {
        const res = await api().save_firmware(t.id);
        if (res.ok) toast('Firmware saved.'); else if (res.error) toast(res.error, 'error');
        return;
      }
      case 'export': {
        const res = await api().export_app_file([t.id]);
        if (res.ok) toast('Import file saved.'); else if (res.error) toast(res.error, 'error');
        return;
      }
      case 'delete': {
        const sure = await confirmSheet({
          title: `Remove “${esc(t.name)}”?`,
          text: '<p>Its keys are deleted from this computer. The tag keeps working – if you have imported it into the app, you can still find it there. Otherwise its keys are lost.</p>',
          ok: 'Remove', destructive: true,
        });
        if (!sure) return;
        await api().delete_tag(t.id);
        await refresh();
        toast('Tag removed.');
        navigate(S.state.tags.length ? 'tag' : 'home', S.state.tags[S.state.tags.length - 1]?.id);
        return;
      }
      case 'copy': copyText(el.dataset.value); return;
      case 'open': api().open_url(el.dataset.value); return;
      // google
      case 'google-login': {
        const go = await confirmSheet({
          title: 'Sign in with Google',
          text: '<p>Google Chrome opens twice: first sign in to your Google account, then enter the screen lock PIN of one of your Android devices.</p><p><strong>All open Chrome windows will be closed.</strong> Save your work in Chrome first.</p>',
          ok: 'Continue',
        });
        if (!go) return;
        const res = await api().google_login();
        if (!res.ok) toast(res.error, 'error');
        return;
      }
      case 'google-logout': {
        const sure = await confirmSheet({
          title: 'Sign out of Google?',
          text: '<p>The Studio forgets the Google login. Your tags and the copy on your endpoint are not affected.</p>',
          ok: 'Sign out', destructive: true,
        });
        if (!sure) return;
        await api().google_logout();
        await refresh();
        break;
      }
      case 'google-export': {
        const res = await api().google_export_secrets();
        if (res.ok) toast('Saved – copy it to your endpoint.'); else if (res.error) toast(res.error, 'error');
        return;
      }
      default: return;
    }
    renderView();
  }

  // ------------------------------------------------------------------ events

  document.addEventListener('click', (ev) => {
    const nav = ev.target.closest('[data-nav]');
    if (nav) { navigate(nav.dataset.nav, nav.dataset.id || null); return; }
    const el = ev.target.closest('[data-action]');
    if (el && el.tagName === 'BUTTON') handleAction(el, ev);
  });
  document.addEventListener('change', (ev) => {
    const el = ev.target.closest('[data-action]');
    if (el && (el.type === 'checkbox' || el.tagName === 'SELECT' || el.dataset.action === 'tag-name')) handleAction(el, ev);
  });
  document.addEventListener('input', (ev) => {
    const el = ev.target.closest('[data-action="name"]');
    if (el) handleAction(el, ev);
  });
  document.addEventListener('pointerover', (ev) => {
    const el = ev.target.closest('[data-help]');
    if (el && ev.pointerType !== 'touch') showTip(el);
  });
  document.addEventListener('pointerout', (ev) => {
    const el = ev.target.closest('[data-help]');
    if (el && !el.contains(ev.relatedTarget)) hideTip();
  });
  document.addEventListener('focusin', (ev) => { const el = ev.target.closest('[data-help]'); if (el && el.matches(':focus-visible')) showTip(el); });
  document.addEventListener('focusout', (ev) => { if (ev.target.closest('[data-help]')) hideTip(); });
  document.addEventListener('keydown', (ev) => {
    if (ev.key === 'Escape') hideTip();
    if ((ev.ctrlKey || ev.metaKey) && ev.key.toLowerCase() === 'n') { ev.preventDefault(); navigate('new'); }
    if (ev.key === 'Enter' && ev.target.matches('[data-action="name"]')) { $('[data-action="create"]')?.click(); }
  });

  window.addEventListener('unhandledrejection', (ev) => toast(ev.reason?.message || ev.reason, 'error'));

  start();
})();
