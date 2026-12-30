let state = {
  nodes: [], subscriptions: [], chains: [],
  target: { kind: "", id: "" },
  routing: { mode: "rule", domainStrategy: "IPIfNonMatch", bypassLAN: true, bypassIran: false, blockAds: true, blockQUIC: false, rules: [] },
  settings: {
    language: "en", autoConnect: true,
    dns: { remoteServer: "https://1.1.1.1/dns-query", directServer: "", splitDNS: false, queryStrategy: "UseIPv4", hosts: "" },
    fragment: { enabled: false, packets: "tlshello", lengths: "100-200", delays: "10-20" },
    mux: { enabled: false, concurrency: 8, xudpConcurrency: 16, xudpProxyUDP443: "reject" },
    inbound: { mixedEnabled: false, mixedPort: 10808, allowLAN: false, sniffing: true, logLevel: "warning", accessLog: true, extraMixedPorts: [] },
    killSwitch: { enabled: false, keepOnDisconnect: true },
    latencyTestURL: "https://www.gstatic.com/generate_204", latencyTimeout: 6,
    subscriptionUserAgent: "v2rayN/7.0", geoSource: "loyalsoldier", geoipURL: "", geositeURL: "", geoUpdateDays: 7, configTemplate: ""
  }
};
let status = {};
let devices = [];
let connections = [];
let logs = [];
let activeSec = "dashboard";
let connPaused = false;
let logPaused = false;
let globalError = "";
let serverFilter = "all"; // "all" | "manual" | "sub:<id>"
let serverGroupMode = "sub"; // "sub" | "flat"
const collapsedServerGroups = new Set();

const SECTIONS = ["dashboard", "servers", "subscriptions", "chains", "routing", "connections", "logs", "settings"];

async function api(method, path, body, signal) {
  const opts = { method, signal, headers: {} };
  if (body !== undefined) {
    opts.headers["Content-Type"] = "application/json";
    opts.body = JSON.stringify(body);
  }
  const res = await fetch(path, opts);
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || ("HTTP " + res.status));
  return data;
}

function esc(s) {
  return String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

function fmtBytes(b) {
  if (!b || b < 0) return "0 B";
  const u = ["B", "KB", "MB", "GB", "TB"];
  let i = 0;
  while (b >= 1024 && i < u.length - 1) { b /= 1024; i++; }
  return (i === 0 ? b : (b >= 10 ? b.toFixed(1) : b.toFixed(2))) + " " + u[i];
}

function fmtElapsed(sec) {
  sec = Math.max(0, sec | 0);
  const h = Math.floor(sec / 3600), m = Math.floor((sec % 3600) / 60), s = sec % 60;
  const pad = v => String(v).padStart(2, "0");
  if (h > 0) return `${h}:${pad(m)}:${pad(s)}`;
  return `${m}:${pad(s)}`;
}

function fmtTime(unixSec) {
  if (!unixSec) return "";
  return new Date(unixSec * 1000).toLocaleTimeString([], { hour12: false });
}

function setErr(msg) {
  globalError = msg || "";
  renderAlerts();
}

const MORE_SECTIONS = ["subscriptions", "logs", "settings"];

function navButtons(nav) {
  return [...nav.querySelectorAll("button[data-sec]")];
}

function navTarget(nav, override) {
  if (override) return override;
  const buttons = navButtons(nav);
  return buttons.find(button => button.dataset.sec === activeSec) ||
    (nav.id === "bottomNav" && MORE_SECTIONS.includes(activeSec)
      ? document.getElementById("mobileMoreBtn")
      : null);
}

function syncNavLens(nav, override) {
  const lens = nav?.querySelector(":scope > .nav-lens");
  const target = navTarget(nav, override);
  if (!lens || !target) return;
  const navRect = nav.getBoundingClientRect();
  const targetRect = target.getBoundingClientRect();
  if (nav.id === "bottomNav") {
    nav.style.setProperty("--nav-lens-x", `${targetRect.left - navRect.left}px`);
    nav.style.setProperty("--nav-lens-width", `${targetRect.width}px`);
  } else {
    nav.style.setProperty("--nav-lens-y", `${target.offsetTop}px`);
    lens.style.height = `${target.offsetHeight}px`;
  }
}

function syncNavLenses() {
  syncNavLens(document.getElementById("sideNav"));
  syncNavLens(document.getElementById("bottomNav"));
}

function setupNavTabs() {
  const navs = [document.getElementById("sideNav"), document.getElementById("bottomNav")].filter(Boolean);
  for (const nav of navs) {
    for (const button of navButtons(nav)) {
      button.setAttribute("role", "tab");
      button.setAttribute("aria-controls", "page-" + button.dataset.sec);
      const active = button.dataset.sec === activeSec ||
        (nav.id === "bottomNav" && button.id === "mobileMoreBtn" && MORE_SECTIONS.includes(activeSec));
      button.setAttribute("aria-selected", String(active));
      button.tabIndex = active ? 0 : -1;
    }
    let pointer = null;
    let suppressClick = false;
    nav.addEventListener("click", e => {
      if (!suppressClick) return;
      suppressClick = false;
      e.preventDefault();
      e.stopPropagation();
    }, true);
    nav.addEventListener("pointerdown", e => {
      const button = e.target.closest("button[data-sec], #mobileMoreBtn");
      if (!button || !nav.contains(button)) return;
      pointer = { id: e.pointerId, button, moved: false, target: button };
      nav.classList.add("is-pressed");
      syncNavLens(nav, button);
    });
    nav.addEventListener("pointermove", e => {
      if (!pointer || pointer.id !== e.pointerId) return;
      const button = document.elementFromPoint(e.clientX, e.clientY)?.closest("button[data-sec], #mobileMoreBtn");
      if (!button || !nav.contains(button)) return;
      if (button !== pointer.button) pointer.moved = true;
      pointer.target = button;
      syncNavLens(nav, button);
    });
    const release = e => {
      if (!pointer || pointer.id !== e.pointerId) return;
      const moved = pointer.moved;
      const target = pointer.target;
      pointer = null;
      nav.classList.remove("is-pressed");
      syncNavLens(nav);
      if (moved) {
        suppressClick = true;
        e.preventDefault();
        e.stopPropagation();
        if (target.dataset.sec) go(target.dataset.sec);
      }
    };
    nav.addEventListener("pointerup", release);
    nav.addEventListener("pointercancel", release);
    nav.addEventListener("lostpointercapture", () => {
      nav.classList.remove("is-pressed");
      syncNavLenses();
    });
  }
  window.addEventListener("resize", syncNavLenses, { passive: true });
  syncNavLenses();
}

function openMoreSheet() {
  const bg = document.getElementById("moreSheetBg");
  const btn = document.getElementById("mobileMoreBtn");
  if (!bg) return;
  bg.classList.add("open");
  document.querySelector(".shell").inert = true;
  bg.querySelector("button").focus({preventScroll: true});
  if (btn) btn.setAttribute("aria-expanded", "true");
}

function closeMoreSheet() {
  const bg = document.getElementById("moreSheetBg");
  const btn = document.getElementById("mobileMoreBtn");
  if (!bg) return;
  if (!bg.classList.contains("open")) return;
  bg.classList.remove("open");
  document.querySelector(".shell").inert = false;
  btn?.focus({preventScroll: true});
  if (btn) btn.setAttribute("aria-expanded", "false");
}

function go(sec) {
  if (!SECTIONS.includes(sec)) return;
  closeMoreSheet();
  if (sec !== activeSec) window.scrollTo(0, 0);
  activeSec = sec;
  renderAlerts();
  document.querySelectorAll(".page").forEach(p => p.classList.toggle("active", p.id === "page-" + sec));
  document.querySelectorAll("#sideNav .nav-item, #bottomNav button[data-sec], #moreSheetNav .more-sheet-item").forEach(b => {
    const active = b.dataset.sec === sec;
    b.classList.toggle("active", active);
    if (b.getAttribute("role") === "tab") {
      b.setAttribute("aria-selected", String(active));
      b.tabIndex = active ? 0 : -1;
    }
  });
  const moreBtn = document.getElementById("mobileMoreBtn");
  if (moreBtn) moreBtn.classList.toggle("active", MORE_SECTIONS.includes(sec));
  syncNavLenses();
  if (sec === "routing") loadDevices();
  if (sec === "connections") loadConnections();
  if (sec === "logs") loadLogs();
  if (sec === "settings") fillSettingsForm();
}

document.querySelectorAll("#sideNav .nav-item, #bottomNav button[data-sec], #moreSheetNav .more-sheet-item").forEach(btn => {
  btn.addEventListener("click", () => go(btn.dataset.sec));
});
setupNavTabs();
const mobileMoreBtn = document.getElementById("mobileMoreBtn");
if (mobileMoreBtn) {
  mobileMoreBtn.addEventListener("click", () => {
    const bg = document.getElementById("moreSheetBg");
    if (bg && bg.classList.contains("open")) closeMoreSheet();
    else openMoreSheet();
  });
}
document.addEventListener("keydown", e => {
  const moreBg = document.getElementById("moreSheetBg");
  if (moreBg && moreBg.classList.contains("open")) {
    if (e.key === "Escape") closeMoreSheet();
    return;
  }
  if (document.getElementById("modalBg").classList.contains("open")) {
    if (e.key === "Escape") closeModal();
    return;
  }
  if (e.target.tagName === "INPUT" || e.target.tagName === "TEXTAREA" || e.target.tagName === "SELECT") return;
  const tab = e.target.closest?.("[role=tab][data-sec]");
  if (tab) {
    const nav = tab.closest("#sideNav, #bottomNav");
    const buttons = navButtons(nav);
    const current = buttons.indexOf(tab);
    const delta = e.key === "ArrowDown" || e.key === "ArrowRight" ? 1 : e.key === "ArrowUp" || e.key === "ArrowLeft" ? -1 : 0;
    const next = e.key === "Home" ? 0 : e.key === "End" ? buttons.length - 1 : current + delta;
    if (delta || e.key === "Home" || e.key === "End") {
      const target = buttons[Math.max(0, Math.min(buttons.length - 1, next))];
      e.preventDefault();
      go(target.dataset.sec);
      target.focus({ preventScroll: true });
      return;
    }
  }
  const idx = Number(e.key) - 1;
  if (idx >= 0 && idx < SECTIONS.length) go(SECTIONS[idx]);
});

async function toggleLang() {
  const next = currentLang === "fa" ? "en" : "fa";
  applyLang(next);
  renderAll();
  state.settings.language = next;
  try {
    const res = await api("POST", "/api/settings", { settings: state.settings });
    state = res.state; status = res.status;
    renderAll();
  } catch (e) { setErr(e.message); }
}

function selectedTargetInfo() {
  const tgt = status.connected && status.activeTarget?.kind ? status.activeTarget : state.target;
  if (!tgt || !tgt.kind) return { name: t("noServerSelected"), proto: "", latencyMs: 0, nodeId: "" };
  if (tgt.kind === "auto") return { name: t("autoTitle"), proto: "AUTO · leastPing", latencyMs: 0, nodeId: "" };
  if (tgt.kind === "node") {
    const n = (state.nodes || []).find(x => x.id === tgt.id);
    if (!n) return { name: t("noServerSelected"), proto: "", latencyMs: 0, nodeId: "" };
    const meta = [n.proto.toUpperCase(), n.summary].filter(Boolean).join(" · ");
    return { name: n.name || n.address || n.proto, proto: meta, latencyMs: n.latencyMs || 0, nodeId: n.id };
  }
  if (tgt.kind === "chain") {
    const c = (state.chains || []).find(x => x.id === tgt.id);
    if (!c) return { name: t("noServerSelected"), proto: "", latencyMs: 0, nodeId: "" };
    const meta = c.strategy ? `Group · ${c.strategy}` : `Chain · ${(c.hops || []).length} hops`;
    return { name: c.name || t("chainType"), proto: meta, latencyMs: c.latencyMs || 0, chainId: c.id };
  }
  return { name: t("noServerSelected"), proto: "", latencyMs: 0, nodeId: "" };
}

// Status polling should leave unchanged nodes, focus and selections alone.
function setText(el, value) {
  const text = String(value ?? "");
  if (el.textContent !== text) el.textContent = text;
}

function setClass(el, value) {
  if (el.className !== value) el.className = value;
}

const lastHTML = new WeakMap();
function updateHTML(el, html) {
  if (lastHTML.get(el) === html) return;
  el.innerHTML = html;
  lastHTML.set(el, html);
}

function renderAlerts() {
  let html = "";
  if (globalError) {
    html += `<div class="notice err"><span>${esc(globalError)}</span><button class="btn sm" onclick="setErr('')">×</button></div>`;
  }
  if (status.degraded && status.degradedReason) {
    const retryPart = status.nextRetrySec > 0 ? ` (${t("retryingIn")} ${status.nextRetrySec}s)` : "";
    html += `<div class="notice warn"><span><strong>${esc(t("degradedState"))}:</strong> ${esc(status.degradedReason)}${esc(retryPart)}</span></div>`;
  }
  if (status.lastError) {
    html += `<div class="notice err"><span>${esc(status.lastError)}</span></div>`;
  }
  for (const w of (status.warnings || [])) {
    html += `<div class="notice warn"><span>${esc(w)}</span></div>`;
  }
  const update = status.update;
  if (activeSec === "dashboard" && update?.available && update.latest?.version && !update.installing && !updateRestartTarget) {
    html += `<div class="notice info"><span>${esc(updateVersionText("updateAvailable", update.latest.version))}</span><button class="btn sm" type="button" onclick="openUpdateSettings()">${esc(t("viewUpdate"))}</button></div>`;
  }
  updateHTML(document.getElementById("globalAlerts"), html);

  let acc = "";
  for (const a of (status.alerts || [])) {
    acc += `<div class="notice ${a.urgent ? "err" : "warn"}"><span>${esc(a.message)}</span></div>`;
  }
  updateHTML(document.getElementById("accountAlerts"), acc);
}

function renderFoxRing(mode) {
  const svg = document.getElementById("foxRingSvg");
  if (svg.dataset.mode === mode) return;
  svg.dataset.mode = mode;
  if (mode === "connected") {
    // Split ring: left half Signal Blue, right half Blaze Orange (matches fox.dart)
    svg.innerHTML = `
      <path d="M 74 5 A 69 69 0 0 0 74 143" fill="none" stroke="#1e6bff" stroke-width="5.5" stroke-linecap="round"/>
      <path d="M 74 5 A 69 69 0 0 1 74 143" fill="none" stroke="#ff8a00" stroke-width="5.5" stroke-linecap="round"/>
    `;
  } else if (mode === "connecting") {
    svg.innerHTML = `
      <circle cx="74" cy="74" r="69" fill="none" stroke="rgba(255,255,255,0.10)" stroke-width="5"/>
      <path d="M 74 5 A 69 69 0 0 1 138 48" fill="none" stroke="#1e6bff" stroke-width="5.5" stroke-linecap="round"/>
      <path d="M 74 143 A 69 69 0 0 1 10 100" fill="none" stroke="#ff8a00" stroke-width="5.5" stroke-linecap="round"/>
    `;
  } else {
    svg.innerHTML = `<circle cx="74" cy="74" r="69" fill="none" stroke="rgba(255,255,255,0.14)" stroke-width="4.5"/>`;
  }
}

let lastFaviconMode = "";

function updateFavicon(mode) {
  if (mode === lastFaviconMode) return;
  lastFaviconMode = mode;
  const link = document.getElementById("favicon");
  if (!link) return;
  let ring = `<circle cx="32" cy="32" r="29" fill="none" stroke="rgba(255,255,255,0.22)" stroke-width="4"/>`;
  let dot = "";
  let foxOpacity = ` opacity="0.48"`;
  if (mode === "connecting") {
    ring = `<circle cx="32" cy="32" r="29" fill="none" stroke="#FFB347" stroke-width="4.5" stroke-dasharray="10 6" stroke-linecap="round"/>`;
    foxOpacity = "";
  } else if (mode === "connected") {
    ring = `<path d="M 32 3 A 29 29 0 0 0 32 61" fill="none" stroke="#1E6BFF" stroke-width="4.5" stroke-linecap="round"/>`
      + `<path d="M 32 3 A 29 29 0 0 1 32 61" fill="none" stroke="#FF8A00" stroke-width="4.5" stroke-linecap="round"/>`;
    dot = `<circle cx="54" cy="54" r="6" fill="#2FD388" stroke="#0B1222" stroke-width="2"/>`;
    foxOpacity = "";
  } else if (mode === "killswitch") {
    ring = `<circle cx="32" cy="32" r="29" fill="none" stroke="#F0848F" stroke-width="4.5"/>`;
    dot = `<circle cx="54" cy="54" r="6" fill="#F0848F" stroke="#0B1222" stroke-width="2"/>`;
    foxOpacity = ` opacity="0.55"`;
  }
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">`
    + `<circle cx="32" cy="32" r="31" fill="#0B1222"/>` + ring
    + `<g transform="translate(13,13) scale(0.374)"${foxOpacity}>`
    + `<path fill="#1E6BFF" fill-rule="evenodd" d="M12.59,0 L13.95,36.9 L0,60.03 L26.7,71.6 L50.85,100 L51.19,71.43 L40.31,71.26 L45.92,28.74 L39.63,26.53 Z M23.47,46.43 L24.32,46.43 L41.32,53.4 L33.16,56.97 Z"/>`
    + `<path fill="#E8EEF9" d="M18.54,11.22 L18.03,34.35 L34.87,26.87 Z"/>`
    + `<path fill="#E8EEF9" d="M0.17,60.2 L27.04,71.77 L50.68,100 L51.02,71.43 L40.48,71.43 L40.31,69.56 L17.69,58.5 Z"/>`
    + `<path fill="#FF8A00" fill-rule="evenodd" d="M88.94,0 L62.08,26.53 L59.86,27.21 L55.78,56.46 L65.48,56.46 L65.65,56.97 L53.4,96.94 L74.83,71.6 L101.53,60.03 L87.58,36.73 Z M78.06,46.43 L68.37,56.97 L60.21,53.4 L77.72,46.26 Z"/>`
    + `<path fill="#E8EEF9" d="M83.16,11.22 L66.84,26.87 L83.5,34.35 Z"/>`
    + `<path fill="#E8EEF9" d="M101.36,60.2 L83.84,58.5 L62.08,69.22 L61.4,70.58 L53.4,96.94 L74.83,71.6 Z"/>`
    + `</g>${dot}</svg>`;
  link.href = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(svg);
}

// One sample per second from the engine's existing 60-second history.
const graph = document.getElementById("trafficGraph");
const cursor = document.getElementById("trafficCursor");
const readout = document.getElementById("trafficReadout");
let samples = [];

function showSample() {
  const index = Number(cursor.value);
  const point = samples[index - Number(cursor.min)];
  if (!point) return;
  graph.style.setProperty("--sample", (index / 59 * 100) + "%");
  const text = fmtTime(point.time) + " · " + t("throughProxy") + " " + fmtBytes(point.proxy) + "/s · " +
    t("directTraffic") + " " + fmtBytes(point.direct) + "/s";
  setText(readout, text);
  cursor.setAttribute("aria-valuetext", text);
}

cursor.addEventListener("input", showSample);
function renderTraffic() {
  samples = status.connected ? (status.history || []).slice(-60).map(p => ({
    time:p.time, proxy:p.proxyUp + p.proxyDown, direct:p.directUp + p.directDown
  })) : [];
  graph.toggleAttribute("hidden", !samples.length);
  if (!samples.length) return;
  const max = Math.max(1, ...samples.flatMap(p => [p.proxy,p.direct]));
  const offset = 60 - samples.length;
  const focused = document.activeElement === cursor;
  cursor.min = offset;
  cursor.style.insetInlineStart = (offset / 59 * 100) + "%";
  cursor.style.width = ((59 - offset) / 59 * 100) + "%";
  if (!focused) cursor.value = 59;
  cursor.setAttribute("aria-label",t("trafficTitle"));
  for (const kind of ["proxy", "direct"]) {
    const line = samples.map((p, i) => (i ? "L" : "M") + (offset+i)*10 + " " + (77 - 72*p[kind]/max).toFixed(2)).join(" ");
    document.getElementById(kind+"Trace").setAttribute("d", line);
  }
  showSample();
}

function renderStatus() {
  const info = selectedTargetInfo();
  const isConn = !!status.connected;
  const isBusy = !!status.connecting;
  const isKS = !!status.killSwitchLockdown && !isConn;
  const idleLabel = isKS ? t(status.directRulesActive ? "directOnly" : "ksActive") : t("disconnected");
  updateFavicon(isBusy ? "connecting" : (isConn ? "connected" : (isKS ? "killswitch" : "idle")));

  // Sidebar footer status card + counts
  setText(document.getElementById("navNodeCount"), (state.nodes || []).length);
  setText(document.getElementById("navSubCount"), (state.subscriptions || []).length);
  setText(document.getElementById("navChainCount"), (state.chains || []).length);
  const moreSubCount = document.getElementById("moreSubCount");
  if (moreSubCount) setText(moreSubCount, (state.subscriptions || []).length);

  setClass(document.getElementById("sideDot"), "dot" + (isConn ? " on" : (isKS ? " ks" : "")));
  setText(document.getElementById("sideStateText"), isBusy ? t("connecting") : (isConn ? t("connected") : idleLabel));
  setText(document.getElementById("sideTargetText"), info.name);
  const sideSw = document.getElementById("sideConnSwitch");
  sideSw.checked = isConn || isBusy;
  sideSw.disabled = isBusy;
  const dashSw = document.getElementById("dashSvcSwitch");
  if (dashSw) {
    dashSw.checked = isConn || isBusy;
    dashSw.disabled = isBusy;
    setClass(document.getElementById("dashSvcDot"), "dot" + (isConn ? " on" : (isBusy ? " mid" : (isKS ? " ks" : ""))));
    setText(document.getElementById("dashSvcLabel"), isBusy ? t("connecting") : (isConn ? t("serviceOn") : (isKS ? idleLabel : t("serviceOff"))));
  }

  // Hero FoxConnectButton
  const foxBtn = document.getElementById("foxConnBtn");
  foxBtn.disabled = isBusy;
  setClass(foxBtn, "fox-connect-btn " + (isBusy ? "connecting" : (isConn ? "connected" : "idle")));
  renderFoxRing(isBusy ? "connecting" : (isConn ? "connected" : "idle"));
  setText(document.getElementById("foxBtnLabel"), isBusy ? t("connecting") : (isConn ? t("disconnect") : t("connect")));

  // Hero text
  setText(document.getElementById("heroName"), info.name);
  setClass(document.getElementById("heroDot"), "dot" + (isConn ? " on" : (isKS ? " ks" : "")));
  setText(document.getElementById("heroStateLabel"), isBusy ? t("connecting") : (isConn ? t("connected") : idleLabel));
  setText(document.getElementById("heroProtoLabel"), info.proto ? "·  " + info.proto : "");

  const elapsed = document.getElementById("heroElapsed");
  if (isConn) {
    setText(elapsed, (currentLang === "fa" ? "مدت اتصال: " : "Connected for ") + fmtElapsed(status.uptimeSec));
  } else {
    setText(elapsed, "");
  }

  const latPill = document.getElementById("heroLatPill");
  if (info.latencyMs > 0) {
    latPill.style.display = "inline-flex";
    setText(latPill, info.latencyMs + " ms");
    setClass(latPill, "lat-pill " + latencyClass(info.latencyMs));
  } else if (info.latencyMs < 0) {
    latPill.style.display = "inline-flex";
    setText(latPill, t("failedProbe"));
    setClass(latPill, "lat-pill bad");
  } else {
    latPill.style.display = "none";
  }
  const testBtn = document.getElementById("heroTestBtn");
  testBtn.style.display = info.nodeId || info.chainId ? "inline-flex" : "none";
  testBtn.disabled = info.chainId ? pendingChains.has(info.chainId) : heroNodeBusy;
  if (info.chainId) {
    if (testBtn.disabled) {
      latPill.style.display = "inline-flex";
      setClass(latPill, "lat-pill");
      setText(latPill, t("testing"));
    }
  }

  // Dashboard Routing card
  const mode = state.routing?.mode || "rule";
  document.querySelectorAll("#dashModeSeg button").forEach(b => b.classList.toggle("active", b.dataset.mode === mode));
  setText(document.getElementById("dashModeDesc"),
    mode === "global" ? t("modeGlobalDesc") : (mode === "direct" ? t("modeDirectDesc") : t("modeRuleDesc")));
  document.getElementById("pillBypassIran").classList.toggle("on", !!state.routing?.bypassIran);
  document.getElementById("pillBypassLAN").classList.toggle("on", !!state.routing?.bypassLAN);
  document.getElementById("pillBlockAds").classList.toggle("on", !!state.routing?.blockAds);

  // Dashboard Kill Switch card
  document.getElementById("dashKsSwitch").checked = !!state.settings?.killSwitch?.enabled;
  const g = status.geo || {};
  setText(document.getElementById("ksMetaText"),
    `OpenWrt nftables · Xray ${status.coreVersion || "—"} · Geo ${g.geoipOk && g.geositeOk ? "OK" : "missing"}`);

  renderTraffic();
  // Traffic stats & ShareBar
  const pUpRate = status.proxyUpRate || 0;
  const pDownRate = status.proxyDownRate || 0;
  const dRate = (status.directUpRate || 0) + (status.directDownRate || 0);
  const pTot = (status.proxyUp || 0) + (status.proxyDown || 0);
  const dTot = (status.directUp || 0) + (status.directDown || 0);
  const total = pTot + dTot;

  setText(document.getElementById("statUpload"), fmtBytes(pUpRate) + "/s");
  setText(document.getElementById("statDownload"), fmtBytes(pDownRate) + "/s");
  setText(document.getElementById("statDirect"), fmtBytes(dRate) + "/s");
  setText(document.getElementById("statSession"), fmtBytes(total));

  const pPct = total > 0 ? Math.round((pTot * 100) / total) : 0;
  const dPct = total > 0 ? 100 - pPct : 0;
  document.getElementById("shareProxyBar").style.width = pPct + "%";
  document.getElementById("shareDirectBar").style.width = dPct + "%";
  setText(document.getElementById("shareProxyText"),
    currentLang === "fa" ? `${pPct}% از طریق پروکسی` : `${pPct}% through the proxy`);
  setText(document.getElementById("shareDirectText"),
    currentLang === "fa" ? `${dPct}% مستقیم` : `${dPct}% direct`);

  // Local proxy summary
  const ports = [];
  if (state.settings?.inbound?.mixedEnabled) ports.push("Mixed :" + state.settings.inbound.mixedPort);
  for (const mp of (state.settings?.inbound?.extraMixedPorts || [])) {
    if (mp.enabled) ports.push(":" + mp.port);
  }
  setText(document.getElementById("localProxySummary"),
    "TPROXY :12345" + (ports.length ? "  ·  " + ports.join("  ·  ") : ""));

  renderRouterHealth();
  renderUpdateCard();
  renderAlerts();
}

function renderRouterHealth() {
  const grid = document.getElementById("routerHealthGrid");
  if (!grid) return;
  const h = status.health || {};
  const mem = h.memory || {};

  const memTone = mem.pressure === "critical" ? "bad" : (mem.pressure === "warn" ? "warn" : "ok");
  const memState = mem.pressure === "critical" ? t("healthMemCrit") : (mem.pressure === "warn" ? t("healthMemWarn") : t("healthMemOk"));
  const memDetail = mem.detail || (mem.goAllocBytes ? fmtBytes(mem.goAllocBytes) : "—");

  const nftStatus = h.nftTableStatus || (status.nftTablePresent ? "present" : "disabled");
  const nftTone = nftStatus === "missing" ? "bad" : (nftStatus === "present" ? "ok" : "muted");
  const nftLabel = nftStatus === "missing" ? t("healthNftMissing") : (nftStatus === "present" ? t("healthNftPresent") : t("healthNftOff"));

  const flowTone = h.flowOffloading ? "bad" : "ok";
  const flowLabel = h.flowOffloading ? t("healthFlowConflict") : t("healthFlowOk");
  const flowDetail = h.flowOffloadHw ? "SW/HW" : (h.flowOffloading ? "SW" : "—");

  const rebindState = h.dnsRebind || "unknown";
  const rebindTone = rebindState === "warn" ? "warn" : (rebindState === "ok" ? "ok" : "muted");
  const rebindLabel = rebindState === "warn" ? t("healthRebindWarn") : (rebindState === "ok" ? t("healthRebindOk") : t("healthRebindUnknown"));

  const tsKey = h.tailscaleKey || "none";
  const tsTone = tsKey === "expired" ? "bad" : (tsKey === "expiring" ? "warn" : (tsKey === "ok" ? "ok" : "muted"));
  const tsLabel = tsKey === "expired" ? t("healthTsExpired") : (tsKey === "expiring" ? t("healthTsExpiring") : (tsKey === "ok" ? t("healthTsOk") : t("healthTsNone")));

  const degradedBadge = document.getElementById("degradedBadge");
  if (degradedBadge) {
    if (status.degraded) {
      degradedBadge.style.display = "inline-flex";
      setClass(degradedBadge, "badge orange");
      setText(degradedBadge, t("healthDegraded"));
    } else {
      degradedBadge.style.display = "inline-flex";
      setClass(degradedBadge, "badge blue");
      setText(degradedBadge, t("healthHealthy"));
    }
  }
  const summarySub = document.getElementById("healthSummarySub");
  if (summarySub) {
    if (status.degraded && status.degradedReason) {
      setText(summarySub, status.degradedReason);
    } else {
      setText(summarySub, `NoXray v${status.appVersion || "—"} · Xray ${status.coreVersion || "—"}`);
    }
  }
  const reapplyBtn = document.getElementById("reapplyFwBtn");
  if (reapplyBtn) {
    reapplyBtn.style.display = nftStatus === "missing" ? "inline-flex" : "none";
  }

  const items = [
    { label: t("healthMemory"), val: memState, detail: memDetail, tone: memTone },
    { label: t("healthNft"), val: nftLabel, detail: "table inet noxray", tone: nftTone },
    { label: t("healthFlow"), val: flowLabel, detail: flowDetail, tone: flowTone },
    { label: t("healthRebind"), val: rebindLabel, detail: h.dnsRebindNote || "", tone: rebindTone },
    { label: t("healthTsKey"), val: tsLabel, detail: h.tailscaleNote || "", tone: tsTone },
  ];
  updateHTML(grid, items.map(it => `
    <div class="health-tile ${it.tone}">
      <div class="health-label"><span class="health-dot"></span><span>${esc(it.label)}</span></div>
      <div class="health-val">${esc(it.val)}</div>
      ${it.detail ? `<div class="health-detail">${esc(it.detail)}</div>` : ""}
    </div>
  `).join(""));
}

async function reapplyFirewall() {
  const btn = document.getElementById("reapplyFwBtn");
  if (btn) btn.disabled = true;
  try {
    status = await api("POST", "/api/firewall/reapply");
    renderStatus();
  } catch (e) { setErr(e.message); }
  finally { if (btn) btn.disabled = false; }
}

function setServerFilter(f) {
  serverFilter = f;
  renderServers();
}

function setServerGroupMode(mode) {
  serverGroupMode = mode === "flat" ? "flat" : "sub";
  renderServers();
}

function toggleServerGroup(key, header) {
  if (collapsedServerGroups.has(key)) collapsedServerGroups.delete(key);
  else collapsedServerGroups.add(key);
  header.closest(".group-card").classList.toggle("collapsed", collapsedServerGroups.has(key));
  header.setAttribute("aria-expanded", !collapsedServerGroups.has(key));
}

function subDisplayName(sub) {
  if (!sub) return "";
  if (sub.name) return sub.name;
  try {
    const u = new URL(sub.url || "");
    if (u.host) return u.host;
  } catch {}
  return t("navSubscriptions");
}

// Direct measurements belong to this page only. Never feed them to Use Fastest.
const directResults = new Map();
const pingPending = new Set();
const delayPending = new Set();
let pingBatch = null;
let pingNodes = [];
const pingKey = n => JSON.stringify([n.id, n.address, n.port, n.proto, n.transport?.network]);

function pingLabel(n) {
  const key = pingKey(n);
  if (pingPending.has(key)) return '<span class="probe-spinner"></span>' + t("testing");
  const result = directResults.get(key);
  if (!result) return routeIcon("pulse") + t("ping");
  if (result.failure) {
    const label = {locked:"ksActive", dns:"pingDNS", timeout:"pingTimeout", unsupported:"unavailable"}[result.failure] || "failedProbe";
    return '<span class="ping-failed">' + t(label) + '</span>';
  }
  const level = result.ms < 150 ? "good" : (result.ms < 350 ? "fair" : "slow");
  return `<span class="ping-signal ${level}"><i></i><i></i><i></i></span><bdi>${result.ms} ms</bdi>`;
}

function paintPing(n) {
  const btn = document.querySelector(`#serversList [data-ping="${CSS.escape(n.id)}"]`);
  if (!btn) return;
  const busy = pingPending.has(pingKey(n));
  btn.disabled = busy || !!pingBatch;
  btn.setAttribute("aria-busy", busy);
  btn.innerHTML = pingLabel(n);
}

async function pingNode(n, signal) {
  const key = pingKey(n);
  if (pingPending.has(key)) return;
  pingPending.add(key);
  paintPing(n);
  try {
    const result = await api("POST", "/api/nodes/" + encodeURIComponent(n.id) + "/ping", undefined, signal);
    if (!signal?.aborted) {
      directResults.set(key, result);
      return result;
    }
  } catch (e) {
    if (!signal?.aborted) {
      directResults.set(key, {failure:"failed"});
      setErr(e.message);
    }
  } finally {
    pingPending.delete(key);
    if (!pingBatch && document.getElementById("serverSort").value === "ping") renderServers();
    else paintPing(n);
    updatePingBar();
  }
}

function updatePingBar() {
  const btn = document.getElementById("pingAll");
  btn.disabled = !pingBatch && (!pingNodes.length || pingPending.size > 0);
  btn.textContent = t(pingBatch ? "cancel" : (pingNodes.length === (state.nodes?.length || 0) ? "pingAll" : "pingFiltered"));
  const summary = document.getElementById("pingSummary");
  const meter = document.getElementById("pingProgress");
  meter.hidden = !pingBatch;
  if (pingBatch) {
    const {done, total} = pingBatch;
    meter.firstElementChild.style.width = (100 * done / total) + "%";
    summary.textContent = done + " / " + total;
  } else {
    const tested = pingNodes.map(n => directResults.get(pingKey(n))).filter(Boolean);
    const reached = tested.filter(r => r.ms > 0);
    summary.textContent = tested.length ? reached.length + " / " + tested.length + " " + t("reachable") : "";
  }
}

async function pingAll() {
  if (pingBatch) {
    pingBatch.controller.abort();
    return;
  }
  const queue = pingNodes.slice();
  if (!queue.length || pingPending.size) return;
  const batch = pingBatch = {controller:new AbortController(), total:queue.length, done:0};
  const signal = batch.controller.signal;
  document.querySelectorAll("[data-ping]").forEach(b => b.disabled = true);
  updatePingBar();
  let next = 0;
  async function worker() {
    while (!signal.aborted && next < queue.length) {
      await pingNode(queue[next++], signal);
      batch.done++;
      updatePingBar();
    }
  }
  try {
    await Promise.all(Array.from({length:Math.min(4, queue.length)}, worker));
  } finally {
    pingBatch = null;
    renderServers();
  }
}

function sortServerNodes(list, sort) {
  if (sort === "ping") {
    const ms = n => directResults.get(pingKey(n))?.ms || Infinity;
    return [...list].sort((a,b) => ms(a) - ms(b));
  }
  if (sort === "latency") {
    return [...list].sort((a, b) => (a.latencyMs > 0 ? a.latencyMs : 999999) - (b.latencyMs > 0 ? b.latencyMs : 999999));
  }
  if (sort === "name") {
    return [...list].sort((a, b) => (a.name || a.address || "").localeCompare(b.name || b.address || ""));
  }
  return list;
}

function renderNodeRow(n, subName) {
  const sel = (state.target?.kind === "node" && state.target?.id === n.id) || (status.connected && status.activeTarget?.kind === "node" && status.activeTarget?.id === n.id);
  const busy = pingPending.has(pingKey(n));
  const delay = delayPending.has(n.id) ? t("testing") : (n.latencyMs > 0 ? n.latencyMs + " ms" : n.latencyMs < 0 ? t("failedProbe") : t("testDelay"));
  const ts = n.proto === "tailscale" ? (status.tailscale?.[n.id] || {}) : null;
  const tsMetaParts = [];
  if (ts) {
    if (n.address) tsMetaParts.push(n.address);
    if (n.controlURL) tsMetaParts.push(n.controlURL);
    if (ts.magicDnsSuffix || n.magicDNSSuffix) tsMetaParts.push(ts.magicDnsSuffix || n.magicDNSSuffix);
    if (ts.relay) tsMetaParts.push("DERP " + ts.relay);
    if (ts.peers?.length) tsMetaParts.push(`${ts.peers.filter(p => p.online).length}/${ts.peers.length} ${t("tsPeers")}`);
  }
  return `
    <div class="item-row ${sel ? "selected" : ""}" onclick="connectTarget('node', '${esc(n.id)}')">
      <div class="item-main">
        <div class="item-title">
          <span class="badge">${esc(n.proto)}</span>
          <span>${esc(n.name || n.address || n.proto)}</span>
          ${ts?.keyExpiry && new Date(ts.keyExpiry) <= new Date() ? `<span class="badge red">${esc(t("healthTsExpired"))}</span>` : ""}
        </div>
        <div class="item-sub">
          <span>${n.proto === "tailscale" ? esc(tsMetaParts.join(" · ")) : `${esc(n.address)}:${n.port || ""}`}</span>
          ${subName ? `<span class="badge blue">${esc(subName)}</span>` : ""}
          ${n.summary ? `<span>${esc(n.summary)}</span>` : ""}
        </div>
      </div>
      <div class="row-actions node-tools" onclick="event.stopPropagation()">
        ${n.proto === "tailscale" ? signInButton(n) + `<button class="btn sm" onclick="openTailscaleModal('${esc(n.id)}')">${esc(t("tsDetails"))}</button>` : `
        <button class="btn sm ping-btn" data-ping="${esc(n.id)}" title="${esc(t('pingHint'))}" aria-live="polite" aria-busy="${busy}" ${busy || pingBatch ? "disabled" : ""} onclick="pingNode(state.nodes.find(n => n.id === this.dataset.ping))">${pingLabel(n)}</button>
        <button class="btn sm delay-btn ${latencyClass(n.latencyMs)}" data-delay="${esc(n.id)}" title="${esc(t('testDelay'))}" ${delayPending.has(n.id) ? "disabled" : ""} onclick="testSingle(this.dataset.delay)">${routeIcon("arrow")}<bdi>${esc(delay)}</bdi></button>`}
        <button class="btn sm" onclick="openNodeModal('${esc(n.id)}')">${esc(t("edit"))}</button>
        ${n.proto === "tailscale" ? "" : `<button class="btn sm" onclick="copyNodeLink('${esc(n.id)}')">${esc(t("copyLink"))}</button>`}
        <button class="btn sm" onclick="duplicateNode('${esc(n.id)}')">${esc(t("duplicate"))}</button>
        <button class="btn sm danger" onclick="deleteNode('${esc(n.id)}')">×</button>
      </div>
    </div>
  `;
}

function signInButton(n) {
  const s = status.tailscale?.[n.id] || {};
  if (s.state === "signed-in") return `<span class="badge blue">${esc(t("tsSignedIn"))}</span>`;
  if (s.state === "sign-in" && s.url) return `<a class="btn sm primary" href="${esc(s.url)}" target="_blank" rel="noopener noreferrer">${esc(t("tsOpen"))}</a>`;
  const busy = signingIn.has(n.id);
  return `<button class="btn sm primary" ${busy ? "disabled" : ""} onclick="signIn('${esc(n.id)}')">${esc(t(busy ? "tsWaiting" : "tsSignIn"))}</button>`;
}

function openTailscaleModal(id) {
  const n = (state.nodes || []).find(x => x.id === id);
  if (!n) return;
  const s = status.tailscale?.[id] || {};
  const suffix = s.magicDnsSuffix || n.magicDNSSuffix || "ts.net";
  const peers = s.peers || [];
  const exitCandidates = peers.filter(p => p.exitNodeOption);
  const keyExpiryText = s.keyExpiry ? new Date(s.keyExpiry).toLocaleString() : t("tsKeyNoExpiry");
  const selfInfo = [s.selfName, ...(s.selfIps || [])].filter(Boolean).join(" · ");
  const exitRows = `
    <div class="ts-peer-row">
      <div class="item-main">
        <div class="item-title"><span>${esc(t("tsExitAuto"))}</span>${!n.address ? `<span class="badge blue">${esc(t("tsActiveExit"))}</span>` : ""}</div>
      </div>
      <button class="btn sm" ${!n.address ? "disabled" : ""} onclick="selectTailscaleExit('${esc(id)}', '')">${esc(t("tsUseExit"))}</button>
    </div>
    ${exitCandidates.map(p => {
      const targetVal = (p.ips && p.ips[0]) || (p.dnsName || "").replace(/\.$/, "") || p.hostName || p.id;
      const isActive = p.exitNode || (n.address && (n.address === targetVal || n.address === p.hostName || n.address === p.dnsName));
      return `
        <div class="ts-peer-row">
          <div class="item-main">
            <div class="item-title">
              <span>${esc(p.hostName || p.dnsName || p.id)}</span>
              <span class="badge ${p.online ? "blue" : ""}">${esc(t(p.online ? "tsOnline" : "tsOffline"))}</span>
              ${isActive ? `<span class="badge orange">${esc(t("tsActiveExit"))}</span>` : ""}
            </div>
            <div class="item-sub">
              <span>${esc((p.ips || []).join(", "))}</span>
              ${p.direct && p.curAddr ? `<span class="badge blue">${esc(t("tsDirect"))}: ${esc(p.curAddr)}</span>` : (p.relay ? `<span class="badge">${esc(t("tsRelay"))}: ${esc(p.relay)}</span>` : "")}
            </div>
          </div>
          <button class="btn sm" ${isActive ? "disabled" : ""} onclick="selectTailscaleExit('${esc(id)}', '${esc(targetVal)}')">${esc(t("tsUseExit"))}</button>
        </div>
      `;
    }).join("")}
  `;
  const peerRows = peers.length ? peers.map(p => {
    const connBadge = p.direct && p.curAddr
      ? `<span class="badge blue">${esc(t("tsDirect"))} (${esc(p.curAddr)})</span>`
      : (p.relay ? `<span class="badge">${esc(t("tsRelay"))} (${esc(p.relay)})</span>` : "");
    return `
      <div class="ts-peer-row">
        <div class="item-main">
          <div class="item-title">
            <span>${esc(p.hostName || p.dnsName || p.id)}</span>
            <span class="badge ${p.online ? "blue" : ""}">${esc(t(p.online ? "tsOnline" : "tsOffline"))}</span>
            ${p.exitNodeOption ? `<span class="badge orange">exit</span>` : ""}
            ${connBadge}
          </div>
          <div class="item-sub">
            ${p.dnsName ? `<span>${esc(p.dnsName)}</span>` : ""}
            ${p.ips?.length ? `<span>${esc(p.ips.join(", "))}</span>` : ""}
          </div>
        </div>
      </div>
    `;
  }).join("") : `<div class="muted">${esc(t("tsNoPeers"))}</div>`;

  openModal(`
    <div class="card-head">
      <h3>${esc(n.name || "Tailscale")}</h3>
      <button class="btn sm" onclick="closeModal()">×</button>
    </div>
    <div class="form-stack">
      <div class="sub-box ts-meta-grid">
        <div><small class="muted">${esc(t("tsSelf"))}</small><div>${esc(selfInfo || "—")}</div></div>
        <div><small class="muted">${esc(t("tsMagicDNS"))}</small><div><bdi>${esc(suffix)}</bdi></div></div>
        <div><small class="muted">${esc(t("tsRelay"))}</small><div>${esc(s.relay || "—")}</div></div>
        <div><small class="muted">${esc(t("tsKeyExpiry"))}</small><div>${esc(keyExpiryText)}</div></div>
      </div>
      <div>
        <strong style="font-size:13px">${esc(t("tsExitCandidates"))}</strong>
        <div class="sub-box" style="margin-top:6px">${exitRows}</div>
      </div>
      <div>
        <strong style="font-size:13px">${esc(t("tsPeers"))} (${peers.length})</strong>
        <div class="sub-box" style="margin-top:6px">${peerRows}</div>
      </div>
      <div class="row-actions" style="justify-content:space-between">
        <button class="btn danger" type="button" onclick="logoutTailscale('${esc(id)}')">${esc(t("tsLogout"))}</button>
        <div class="row-actions">
          ${signInButton(n)}
          <button class="btn" onclick="closeModal()">${esc(t("cancel"))}</button>
        </div>
      </div>
    </div>
  `);
}

async function selectTailscaleExit(id, exitNode) {
  try {
    const res = await api("POST", `/api/nodes/${encodeURIComponent(id)}/tailscale/exit-node`, { exitNode });
    state = res.state;
    status = res.status;
    renderAll();
    openTailscaleModal(id);
  } catch (e) { setErr(e.message); }
}

async function logoutTailscale(id) {
  if (!confirm(t("tsLogoutConfirm"))) return;
  try {
    const res = await api("POST", `/api/nodes/${encodeURIComponent(id)}/tailscale/logout`, {});
    state = res.state;
    status = res.status;
    closeModal();
    renderAll();
  } catch (e) { setErr(e.message); }
}

const signingIn = new Set();
async function signIn(id) {
  signingIn.add(id);
  renderServers();
  try {
    const s = await api("POST", "/api/nodes/" + encodeURIComponent(id) + "/sign-in");
    status.tailscale = {...status.tailscale, [id]: s};
    if (s.state === "error") setErr(s.message);
  } catch (e) { setErr(e.message); }
  signingIn.delete(id);
  renderServers();
}

function renderGroupChevron() {
  return `<svg class="group-chev" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polyline points="6 9 12 15 18 9"/></svg>`;
}

function subGroupMeta(sub) {
  const parts = [];
  if (sub.total > 0) {
    const used = (sub.upload || 0) + (sub.download || 0);
    parts.push(`${fmtBytes(used)} / ${fmtBytes(sub.total)}`);
  }
  if (sub.lastError) {
    parts.push(t("updateFailed") + ": " + sub.lastError);
  } else if (sub.updatedUnix > 0) {
    parts.push(new Date(sub.updatedUnix * 1000).toLocaleDateString());
  }
  return parts.join(" · ");
}

function renderServers() {
  const nodes = state.nodes || [];
  const subs = state.subscriptions || [];
  const q = (document.getElementById("serverSearch").value || "").trim().toLowerCase();
  const sort = document.getElementById("serverSort").value;

  const subMap = new Map(subs.map(s => [s.id, s]));
  const bySub = new Map(subs.map(s => [s.id, []]));
  const manual = [];
  for (const n of nodes) {
    if (n.subscriptionId && bySub.has(n.subscriptionId)) {
      bySub.get(n.subscriptionId).push(n);
    } else {
      manual.push(n);
    }
  }

  if (serverFilter.startsWith("sub:") && !subMap.has(serverFilter.slice(4))) serverFilter = "all";
  if (serverFilter === "manual" && manual.length === 0) serverFilter = "all";

  const chips = [{ key: "all", label: t("filterAll"), count: nodes.length }];
  for (const s of subs) {
    chips.push({ key: "sub:" + s.id, label: subDisplayName(s), count: bySub.get(s.id).length });
  }
  if (manual.length > 0) {
    chips.push({ key: "manual", label: t("groupManual"), count: manual.length });
  }
  document.getElementById("serverFilterChips").innerHTML = chips.map(c => `
    <button type="button" class="chip-btn ${serverFilter === c.key ? "active" : ""}" onclick="setServerFilter('${esc(c.key)}')">
      <span>${esc(c.label)}</span>
      <span class="chip-count">${c.count}</span>
    </button>
  `).join("");

  document.querySelectorAll("#serverGroupSeg button").forEach(btn => {
    btn.classList.toggle("active", btn.dataset.group === serverGroupMode);
  });

  const matches = n => {
    if (!q) return true;
    const subLabel = n.subscriptionId && subMap.has(n.subscriptionId) ? subDisplayName(subMap.get(n.subscriptionId)).toLowerCase() : "";
    return (n.name || "").toLowerCase().includes(q)
      || (n.address || "").toLowerCase().includes(q)
      || (n.proto || "").toLowerCase().includes(q)
      || subLabel.includes(q);
  };

  let html = "";
  const isAutoSelected = state.target?.kind === "auto" || (status.connected && status.activeTarget?.kind === "auto");
  if (nodes.length > 0 && serverFilter === "all" && (!q || t("autoTitle").toLowerCase().includes(q))) {
    html += `
      <div class="nx-card list-card">
        <div class="item-row ${isAutoSelected ? "selected" : ""}" onclick="connectTarget('auto', '')">
          <div class="item-main">
            <div class="item-title"><span class="badge blue">AUTO</span> ${esc(t("autoTitle"))}</div>
            <div class="item-sub">${esc(t("autoSub"))}</div>
          </div>
          <div class="row-actions" onclick="event.stopPropagation()">
            <button class="btn sm primary" onclick="connectTarget('auto', '')">${esc(t("connect"))}</button>
          </div>
        </div>
      </div>
    `;
  }

  let groupCount = 0;
  if (serverGroupMode === "sub" && (subs.length > 0 || manual.length > 0)) {
    for (const s of subs) {
      if (serverFilter !== "all" && serverFilter !== "sub:" + s.id) continue;
      const rows = sortServerNodes(bySub.get(s.id).filter(matches), sort);
      if (q && rows.length === 0) continue;
      groupCount++;
      const gKey = "sub:" + s.id;
      const collapsed = collapsedServerGroups.has(gKey);
      const meta = subGroupMeta(s);
      html += `
        <div class="nx-card list-card group-card ${collapsed ? "collapsed" : ""}">
          <div class="group-head" role="button" tabindex="0" aria-expanded="${!collapsed}" onkeydown="if(event.target===this && ['Enter',' '].includes(event.key)){event.preventDefault();this.click()}" onclick="toggleServerGroup('${esc(gKey)}',this)">
            <div class="group-head-left">
              ${renderGroupChevron()}
              <div style="min-width:0">
                <div class="group-title">
                  <span>${esc(subDisplayName(s))}</span>
                  <span class="badge blue">${rows.length}</span>
                </div>
                ${meta ? `<div class="group-meta ${s.lastError ? "err" : ""}">${esc(meta)}</div>` : ""}
              </div>
            </div>
            <div class="row-actions" onclick="event.stopPropagation()">
              <button class="btn sm" onclick="refreshSub('${esc(s.id)}')">${esc(t("updateBtn"))}</button>
            </div>
          </div>
          <div class="group-body">
            ${rows.length ? rows.map(n => renderNodeRow(n, "")).join("") : `<div class="muted" style="padding:12px 14px">${esc(t("subServersEmpty"))}</div>`}
          </div>
        </div>
      `;
    }
    if ((serverFilter === "all" || serverFilter === "manual") && manual.length > 0) {
      const rows = sortServerNodes(manual.filter(matches), sort);
      if (!q || rows.length > 0) {
        groupCount++;
        const collapsed = collapsedServerGroups.has("manual");
        html += `
          <div class="nx-card list-card group-card ${collapsed ? "collapsed" : ""}">
            <div class="group-head" role="button" tabindex="0" aria-expanded="${!collapsed}" onkeydown="if(event.target===this && ['Enter',' '].includes(event.key)){event.preventDefault();this.click()}" onclick="toggleServerGroup('manual',this)">
              <div class="group-head-left">
                ${renderGroupChevron()}
                <div style="min-width:0">
                  <div class="group-title">
                    <span>${esc(t("groupManual"))}</span>
                    <span class="badge">${rows.length}</span>
                  </div>
                  <div class="group-meta">${esc(t("groupManualSub"))}</div>
                </div>
              </div>
            </div>
            <div class="group-body">
              ${rows.map(n => renderNodeRow(n, "")).join("")}
            </div>
          </div>
        `;
      }
    }
  } else {
    let pool = nodes;
    if (serverFilter === "manual") pool = manual;
    else if (serverFilter.startsWith("sub:")) pool = bySub.get(serverFilter.slice(4)) || [];
    const rows = sortServerNodes(pool.filter(matches), sort);
    if (rows.length > 0) {
      groupCount = 1;
      html += `<div class="nx-card list-card">${rows.map(n => {
        const subName = n.subscriptionId && subMap.has(n.subscriptionId) ? subDisplayName(subMap.get(n.subscriptionId)) : "";
        return renderNodeRow(n, subName);
      }).join("")}</div>`;
    }
  }

  if (groupCount === 0) {
    html += `<div class="nx-card list-card"><div class="muted" style="padding:14px">${esc(q ? t("noMatchingServers") : t("noServers"))}</div></div>`;
  }
  document.getElementById("serversList").innerHTML = html;
  const filtered = serverFilter === "manual" ? manual : (serverFilter === "all" ? nodes : bySub.get(serverFilter.slice(4)));
  pingNodes = filtered.filter(matches);
  updatePingBar();
}

function renderSubscriptions() {
  const subs = state.subscriptions || [];
  if (subs.length === 0) {
    document.getElementById("subsList").innerHTML = `<div class="muted" style="padding:14px">${esc(t("noSubs"))}</div>`;
    return;
  }
  document.getElementById("subsList").innerHTML = subs.map(s => {
    const used = (s.upload || 0) + (s.download || 0);
    const pct = s.total > 0 ? Math.min(100, Math.round(used * 100 / s.total)) : 0;
    const quota = s.total > 0 ? `${fmtBytes(used)} / ${fmtBytes(s.total)} (${pct}%)` : "";
    const exp = s.expireUnix > 0 ? `Exp: ${new Date(s.expireUnix * 1000).toLocaleDateString()}` : "";
    const upd = s.updatedUnix > 0 ? `Updated: ${new Date(s.updatedUnix * 1000).toLocaleString()}` : "";
    const count = (state.nodes || []).filter(n => n.subscriptionId === s.id).length;
    return `
      <div class="item-row" style="cursor:default">
        <div class="item-main">
          <div class="item-title">
            <span class="badge ${s.enabled ? "blue" : ""}">${count} servers</span>
            <span>${esc(s.name)}</span>
            ${s.autoUpdateHours > 0 ? `<span class="badge">every ${s.autoUpdateHours}h</span>` : ""}
          </div>
          <div class="item-sub">
            ${quota ? `<span>${esc(quota)}</span>` : ""}
            ${exp ? `<span>${esc(exp)}</span>` : ""}
            ${upd ? `<span>${esc(upd)}</span>` : ""}
            ${s.lastError ? `<span style="color:var(--alert)">${esc(s.lastError)}</span>` : ""}
          </div>
          ${s.total > 0 ? `<div class="bar"><i style="width:${pct}%"></i></div>` : ""}
        </div>
        <div class="row-actions">
          <button class="btn sm" onclick="refreshSub('${esc(s.id)}')">${esc(t("refresh"))}</button>
          <button class="btn sm" onclick="openSubModal('${esc(s.id)}')">${esc(t("edit"))}</button>
          <button class="btn sm danger" onclick="deleteSub('${esc(s.id)}')">${esc(t("del"))}</button>
        </div>
      </div>
    `;
  }).join("");
}

const pendingChains = new Set();

function renderChains() {
  const chains = state.chains || [];
  const allBtn = document.getElementById("testChainsBtn");
  allBtn.disabled = !chains.length || pendingChains.size > 0;
  allBtn.textContent = pendingChains.size > 1 ? t("testing") : t("testAll");
  const list = document.getElementById("chainsList");
  if (!chains.length) {
    list.innerHTML = `<div class="muted" style="padding:14px">${esc(t("noChains"))}</div>`;
    return;
  }
  list.innerHTML = chains.map((c, i) => {
    const target = status.connected ? status.activeTarget : state.target;
    const sel = target?.kind === "chain" && target.id === c.id;
    const hops = (c.hops || []).map(id => {
      const n = (state.nodes || []).find(x => x.id === id);
      const group = chains.find(x => x.id === id && x.strategy);
      const name = n?.name || n?.address || group?.name || t("unavailable");
      return `<span class="hop-label" title="${esc(name)}">${routeIcon(group ? "group" : "node")}${esc(name)}</span>`;
    }).join(c.strategy ? "" : routeIcon("arrow"));
    const ms = c.latencyMs;
    const busy = pendingChains.has(c.id);
    const id = "state.chains[" + i + "].id";
    return `
      <div class="item-row chain-row ${sel ? "selected" : ""}">
        <div class="item-main">
          <div class="item-title">
            <span class="badge ${c.strategy ? "blue" : "orange"}">${esc(c.strategy || t("chainType"))}</span>
            <bdi>${esc(c.name || t(c.strategy ? "groupType" : "chainType"))}</bdi>
            <span class="lat-pill ${busy ? "" : latencyClass(ms)}" aria-live="polite">${busy ? t("testing") : latencyText(ms)}</span>
          </div>
          <div class="hop-row">${hops}</div>
        </div>
        <div class="row-actions">
          <button class="btn sm" title="${c.strategy?t("groupSample"):t("testDelay")}" onclick="testChains(${id})" ${busy ? "disabled" : ""}>${routeIcon("pulse")}${t("testDelay")}</button>
          <button class="btn sm primary" onclick="connectTarget('chain', ${id})">${t("connect")}</button>
          <button class="btn sm" onclick="openChainModal('${c.strategy ? "group" : "chain"}', ${id})">${t("edit")}</button>
          <button class="btn sm danger" onclick="deleteChain(${id})">${t("del")}</button>
        </div>
      </div>`;
  }).join("");
}

function latencyClass(ms) {
  return !ms ? "untested" : ms < 0 ? "bad" : ms < 500 ? "ok" : ms < 1000 ? "good" : "mid";
}

function latencyText(ms) {
  return ms > 0 ? Number(ms) + " ms" : t(ms < 0 ? "failedProbe" : "untested");
}

async function testChains(id) {
  if (id ? pendingChains.has(id) : pendingChains.size) return;
  const ids = id ? [id] : state.chains.map(c => c.id);
  ids.forEach(key => pendingChains.add(key));
  renderChains();
  renderStatus();
  try {
    const path = id ? "/api/chains/" + encodeURIComponent(id) + "/test" : "/api/chains/test";
    const {latencies} = await api("POST", path, {});
    for (const chain of state.chains) {
      if (Number.isInteger(latencies[chain.id])) chain.latencyMs = latencies[chain.id];
    }
    setErr("");
  } catch (e) { setErr(e.message); }
  finally {
    ids.forEach(key => pendingChains.delete(key));
    renderChains();
    renderStatus();
    renderRuleList();
  }
}

function renderConnections() {
  const q = (document.getElementById("connSearch").value || "").toLowerCase();
  const f = document.getElementById("connFilter").value;
  const rows = connections.filter(c => {
    const out = (c.outbound || "").toLowerCase();
    if (f !== "all" && !out.includes(f)) return false;
    if (!q) return true;
    return (c.host || "").toLowerCase().includes(q) || (c.sourceIp || "").includes(q) || (c.sourceHost || "").toLowerCase().includes(q) || out.includes(q);
  });
  if (rows.length === 0) {
    updateHTML(document.getElementById("connsBody"), `<tr><td colspan="5" class="muted">${esc(t("noConns"))}</td></tr>`);
    return;
  }
  updateHTML(document.getElementById("connsBody"), rows.slice(0, 200).map(c => {
    const out = c.outbound || "";
    const cls = out.includes("block") || out === "rejected" ? "red" : (out === "direct" ? "orange" : "blue");
    const dev = c.sourceHost ? `${c.sourceHost} (${c.sourceIp})` : (c.sourceIp || "router");
    const dest = `${c.host}:${c.port}`;
    const isDomain = c.host && !/^[0-9.:]+$/.test(c.host);
    const ruleArgs = isDomain ? `domain:'${esc(c.host)}'` : `ip:'${esc(c.host)}'`;
    return `
      <tr>
        <td>${esc(fmtTime(c.time))}</td>
        <td>${esc(dev)}</td>
        <td class="wrap-cell">${esc(c.network)}://${esc(dest)}</td>
        <td><span class="badge ${cls}">${esc(out)}</span></td>
        <td>
          <button class="btn sm" onclick="quickRule({${ruleArgs}, outboundKind:'direct'})">${esc(t("directTraffic"))}</button>
          <button class="btn sm" onclick="quickRule({${ruleArgs}, outboundKind:'proxy'})">${esc(t("proxyTraffic"))}</button>
          <button class="btn sm danger" onclick="quickRule({${ruleArgs}, outboundKind:'block'})">${esc(t("blocked"))}</button>
        </td>
      </tr>
    `;
  }).join(""));
}

function renderLogs() {
  const q = (document.getElementById("logSearch").value || "").toLowerCase();
  const lvl = document.getElementById("logLevelFilter").value;
  const filtered = logs.filter(l => {
    if (lvl !== "all" && l.level !== lvl) return false;
    if (q && !(l.message || "").toLowerCase().includes(q)) return false;
    return true;
  });
  const box = document.getElementById("logsBox");
  if (filtered.length === 0) {
    updateHTML(box, `<div class="muted">${esc(t("noLogs"))}</div>`);
    return;
  }
  updateHTML(box, filtered.slice(-400).map(l =>
    `<div class="log-line ${esc(l.level)}">[${esc(fmtTime(l.time))}] [${esc(l.source)}/${esc(l.level)}] ${esc(l.message)}</div>`
  ).join(""));
}

function fillSettingsForm() {
  const s = state.settings;
  document.getElementById("sLanguage").value = s.language || "en";
  document.getElementById("sAutoConnect").checked = !!s.autoConnect;
  document.getElementById("sKsEnabled").checked = !!s.killSwitch?.enabled;
  document.getElementById("sKsLockdown").checked = !!s.killSwitch?.keepOnDisconnect;

  document.getElementById("sRemoteDNS").value = s.dns?.remoteServer || "";
  document.getElementById("sSplitDNS").checked = !!s.dns?.splitDNS;
  document.getElementById("sDirectDNS").value = s.dns?.directServer || "";
  document.getElementById("sQueryStrategy").value = s.dns?.queryStrategy || "UseIPv4";
  document.getElementById("sDnsHosts").value = s.dns?.hosts || "";

  document.getElementById("sMixedEnabled").checked = !!s.inbound?.mixedEnabled;
  document.getElementById("sMixedPort").value = s.inbound?.mixedPort || 10808;
  document.getElementById("sLogLevel").value = s.inbound?.logLevel || "warning";
  document.getElementById("sAllowLAN").checked = !!s.inbound?.allowLAN;
  document.getElementById("sSniffing").checked = s.inbound?.sniffing !== false;
  document.getElementById("sAccessLog").checked = s.inbound?.accessLog !== false;
  renderExtraPorts(s.inbound?.extraMixedPorts || []);

  document.getElementById("sFragEnabled").checked = !!s.fragment?.enabled;
  document.getElementById("sFragPackets").value = s.fragment?.packets || "tlshello";
  document.getElementById("sFragLengths").value = s.fragment?.lengths || "100-200";
  document.getElementById("sFragDelays").value = s.fragment?.delays || "10-20";

  document.getElementById("sMuxEnabled").checked = !!s.mux?.enabled;
  document.getElementById("sMuxConc").value = s.mux?.concurrency ?? 8;
  document.getElementById("sMuxXudp").value = s.mux?.xudpConcurrency ?? 16;
  document.getElementById("sMuxUdp443").value = s.mux?.xudpProxyUDP443 || "reject";

  document.getElementById("sGeoSource").value = s.geoSource || "loyalsoldier";
  document.getElementById("sGeoIPURL").value = s.geoipURL || "";
  document.getElementById("sGeoSiteURL").value = s.geositeURL || "";
  document.getElementById("sGeoDays").value = s.geoUpdateDays ?? 7;
  toggleCustomGeoFields();
  const g = status.geo || {};
  setText(document.getElementById("geoStatusText"),
    `GeoIP: ${g.geoipOk ? fmtBytes(g.geoipBytes) : "missing"} · GeoSite: ${g.geositeOk ? fmtBytes(g.geositeBytes) : "missing"}${g.ageDays >= 0 ? " · Age: " + g.ageDays + "d" : ""}`);

  document.getElementById("sLatURL").value = s.latencyTestURL || "";
  document.getElementById("sLatTimeout").value = s.latencyTimeout || 6;
  document.getElementById("sSubUA").value = s.subscriptionUserAgent || "v2rayN/7.0";
  document.getElementById("sConfigTemplate").value = s.configTemplate || "";
}

function toggleCustomGeoFields() {
  document.getElementById("customGeoFields").style.display = document.getElementById("sGeoSource").value === "custom" ? "block" : "none";
}

function targetOptionsHTML(selectedKind, selectedID) {
  const cur = selectedKind + ":" + selectedID;
  let html = `<option value="auto:" ${cur === "auto:" ? "selected" : ""}>Auto (Fastest)</option>`;
  html += `<option value="direct:" ${cur === "direct:" ? "selected" : ""}>Direct</option>`;
  for (const c of (state.chains || [])) {
    const val = "chain:" + c.id;
    html += `<option value="${esc(val)}" ${cur === val ? "selected" : ""}>${c.strategy ? "⇄ " : "⛓ "}${esc(c.name || "Chain")}</option>`;
  }
  for (const n of (state.nodes || [])) {
    const val = "node:" + n.id;
    html += `<option value="${esc(val)}" ${cur === val ? "selected" : ""}>${esc(n.name || n.address)}</option>`;
  }
  return html;
}

let tempExtraPorts = [];
function renderExtraPorts(list) {
  tempExtraPorts = JSON.parse(JSON.stringify(list || []));
  const el = document.getElementById("extraPortsList");
  if (tempExtraPorts.length === 0) {
    el.innerHTML = `<div class="muted">None</div>`;
    return;
  }
  el.innerHTML = tempExtraPorts.map((mp, i) => `
    <div class="row-fields" style="margin-top:8px">
      <label class="nx-switch" style="transform:scale(0.82)"><input type="checkbox" ${mp.enabled ? "checked" : ""} onchange="tempExtraPorts[${i}].enabled=this.checked"><span class="nx-slider"></span></label>
      <input type="number" class="nx-input" value="${mp.port || 10810}" min="1" max="65535" onchange="tempExtraPorts[${i}].port=Number(this.value)" style="width:92px">
      <select class="nx-select" style="flex:1;border-radius:11px" onchange="const p=this.value.split(':');tempExtraPorts[${i}].target={kind:p[0],id:p[1]||''}">
        ${targetOptionsHTML(mp.target?.kind || "node", mp.target?.id || "")}
      </select>
      <button class="btn sm danger" type="button" onclick="tempExtraPorts.splice(${i},1);renderExtraPorts(tempExtraPorts)">×</button>
    </div>
  `).join("");
}

function addExtraPortRow() {
  const id = state.nodes?.[0]?.id;
  const target = id ? { kind: "node", id } : { kind: "auto", id: "" };
  tempExtraPorts.push({ id: "", port: 10810 + tempExtraPorts.length, target, enabled: true });
  renderExtraPorts(tempExtraPorts);
}

async function saveAllSettings() {
  const s = {
    language: document.getElementById("sLanguage").value,
    autoConnect: document.getElementById("sAutoConnect").checked,
    killSwitch: {
      enabled: document.getElementById("sKsEnabled").checked,
      keepOnDisconnect: document.getElementById("sKsLockdown").checked,
    },
    dns: {
      remoteServer: document.getElementById("sRemoteDNS").value.trim(),
      splitDNS: document.getElementById("sSplitDNS").checked,
      directServer: document.getElementById("sDirectDNS").value.trim(),
      queryStrategy: document.getElementById("sQueryStrategy").value,
      hosts: document.getElementById("sDnsHosts").value,
    },
    inbound: {
      mixedEnabled: document.getElementById("sMixedEnabled").checked,
      mixedPort: Number(document.getElementById("sMixedPort").value) || 10808,
      logLevel: document.getElementById("sLogLevel").value,
      allowLAN: document.getElementById("sAllowLAN").checked,
      sniffing: document.getElementById("sSniffing").checked,
      accessLog: document.getElementById("sAccessLog").checked,
      extraMixedPorts: tempExtraPorts,
    },
    fragment: {
      enabled: document.getElementById("sFragEnabled").checked,
      packets: document.getElementById("sFragPackets").value.trim(),
      lengths: document.getElementById("sFragLengths").value.trim(),
      delays: document.getElementById("sFragDelays").value.trim(),
    },
    mux: {
      enabled: document.getElementById("sMuxEnabled").checked,
      concurrency: Number(document.getElementById("sMuxConc").value) || 8,
      xudpConcurrency: Number(document.getElementById("sMuxXudp").value) || 16,
      xudpProxyUDP443: document.getElementById("sMuxUdp443").value,
    },
    geoSource: document.getElementById("sGeoSource").value,
    geoipURL: document.getElementById("sGeoIPURL").value.trim(),
    geositeURL: document.getElementById("sGeoSiteURL").value.trim(),
    geoUpdateDays: Number(document.getElementById("sGeoDays").value) || 0,
    latencyTestURL: document.getElementById("sLatURL").value.trim(),
    latencyTimeout: Number(document.getElementById("sLatTimeout").value) || 6,
    subscriptionUserAgent: document.getElementById("sSubUA").value.trim(),
    configTemplate: document.getElementById("sConfigTemplate").value,
  };
  try {
    const res = await api("POST", "/api/settings", { settings: s });
    state = res.state; status = res.status;
    applyLang(state.settings.language);
    renderAll();
  } catch (e) { setErr(e.message); }
}

// Actions
async function toggleConnect() {
  try {
    if (status.connected) {
      status = await api("POST", "/api/disconnect");
      state = await api("GET", "/api/state");
    } else {
      const res = await api("POST", "/api/connect", state.target || {});
      status = res.status; state = res.state;
    }
    renderAll();
  } catch (e) { setErr(e.message); refreshAll().catch(() => {}); }
}

async function connectTarget(kind, id) {
  try {
    const res = await api("POST", "/api/connect", { kind, id });
    status = res.status; state = res.state;
    renderAll();
  } catch (e) { setErr(e.message); refreshAll().catch(() => {}); }
}

function connectAuto() { return connectTarget("auto", ""); }

let heroNodeBusy = false;
async function testActive() {
  const info = selectedTargetInfo();
  if (info.chainId) return testChains(info.chainId);
  if (!info.nodeId) return;
  heroNodeBusy = true;
  const btn = document.getElementById("heroTestBtn");
  btn.disabled = true;
  try {
    const res = await api("POST", "/api/test", { nodeId: info.nodeId });
    state = res.state;
    renderAll();
  } catch (e) { setErr(e.message); }
  finally { heroNodeBusy=false; btn.disabled = false; }
}

async function useFastest() {
  const btn = document.getElementById("fastestBtn");
  btn.disabled = true; setText(btn.querySelector("span"), t("testing"));
  try {
    const res = await api("POST", "/api/fastest", {});
    status = res.status; state = res.state;
    renderAll();
  } catch (e) { setErr(e.message); }
  finally { btn.disabled = false; setText(btn.querySelector("span"), t("useFastest")); }
}

let testingAll = false;
async function testAll() {
  if (testingAll || !state.nodes?.length) return;
  testingAll = true;
  const b1 = document.getElementById("testAllBtn");
  const b2 = document.getElementById("dashTestAllBtn");
  if (b1) b1.disabled = true;
  if (b2) b2.disabled = true;
  try {
    const res = await api("POST", "/api/test", {});
    state = res.state;
    renderAll();
  } catch (e) { setErr(e.message); }
  finally {
    testingAll = false;
    if (b1) b1.disabled = !state.nodes?.length;
    if (b2) b2.disabled = !state.nodes?.length;
  }
}

async function testSingle(id) {
  if (delayPending.has(id)) return;
  delayPending.add(id);
  renderServers();
  try {
    const res = await api("POST", "/api/test", { nodeId: id });
    state = res.state;
  } catch (e) { setErr(e.message); }
  finally { delayPending.delete(id); renderServers(); }
}

async function copyNodeLink(id) {
  try {
    const res = await api("GET", `/api/nodes/${encodeURIComponent(id)}/export`);
    if (navigator.clipboard) await navigator.clipboard.writeText(res.link);
    else openTextModal("Export Link", res.link);
  } catch (e) { setErr(e.message); }
}

async function duplicateNode(id) {
  try {
    const res = await api("POST", `/api/nodes/${encodeURIComponent(id)}/duplicate`);
    state = res.state;
    renderServers();
  } catch (e) { setErr(e.message); }
}

async function deleteNode(id) {
  try {
    state = await api("DELETE", `/api/nodes/${encodeURIComponent(id)}`);
    await refreshAll();
  } catch (e) { setErr(e.message); }
}

async function refreshSub(id) {
  try {
    const res = await api("POST", `/api/subscriptions/${encodeURIComponent(id)}/refresh`);
    state = res.state;
    renderAll();
  } catch (e) { setErr(e.message); }
}

async function refreshAllSubs() {
  const btn = document.getElementById("refreshAllSubsBtn");
  btn.disabled = true;
  try {
    const res = await api("POST", "/api/subscriptions/refresh-all");
    state = res.state;
    if (res.errors?.length) setErr(res.errors.join("; "));
    renderAll();
  } catch (e) { setErr(e.message); }
  finally { btn.disabled = false; }
}

async function deleteSub(id) {
  try {
    state = await api("DELETE", `/api/subscriptions/${encodeURIComponent(id)}`);
    await refreshAll();
  } catch (e) { setErr(e.message); }
}

async function deleteChain(id) {
  try {
    state = await api("DELETE", `/api/chains/${encodeURIComponent(id)}`);
    await refreshAll();
  } catch (e) { setErr(e.message); }
}

async function toggleQuickFlag(key) {
  const routing = { ...state.routing, [key]: !state.routing[key] };
  try {
    const res = await api("POST", "/api/settings", { routing });
    state = res.state; status = res.status;
    renderAll();
  } catch (e) { setErr(e.message); }
}

async function toggleDashKillSwitch() {
  const enabled = document.getElementById("dashKsSwitch").checked;
  const settings = { ...state.settings, killSwitch: { ...state.settings.killSwitch, enabled } };
  try {
    const res = await api("POST", "/api/settings", { settings });
    state = res.state; status = res.status;
    renderAll();
  } catch (e) { setErr(e.message); }
}

async function setRoutingMode(mode) {
  await saveRoutingSettings(mode);
}

async function saveRoutingSettings(mode = state.routing.mode) {
  const routing = {
    ...state.routing, mode,
    domainStrategy: document.getElementById("rDomainStrategy").value,
    bypassLAN: document.getElementById("rBypassLAN").checked,
    bypassIran: document.getElementById("rBypassIran").checked,
    blockAds: document.getElementById("rBlockAds").checked,
    blockQUIC: document.getElementById("rBlockQUIC").checked,
  };
  try {
    const res = await api("POST", "/api/settings", { routing });
    state = res.state; status = res.status;
    renderAll();
  } catch (e) { setErr(e.message); }
}

async function quickRule(payload) {
  try {
    const res = await api("POST", "/api/rules/quick", payload);
    state = res.state; status = res.status;
    renderAll();
  } catch (e) { setErr(e.message); }
}

let updatePending = "";
let updateConfirmation = "";
let updateError = "";
let updateRestartTarget = "";
let updateRestartDeadline = 0;

const updateErrors = {
  "connect to a proxy first": "updateProxy",
  "automatic installation unavailable": "updateManual",
  "downloaded archive checksum mismatch": "updateChecksum",
  "invalid update archive": "updateInvalid",
  "incompatible update binary": "updateInvalid",
  "restart NoXray manually": "updateRestartFailed",
  "could not write update files": "updateStorage",
  "update already in progress": "updateBusy",
};

function updateVersionText(key, version) {
  return t(key).replace("{version}", `\u2066v${version}\u2069`);
}

function openUpdateSettings() {
  if (activeSec !== "settings") go("settings");
  document.getElementById("aboutUpdateCard").scrollIntoView({ block: "center" });
  const apply = document.getElementById("applyUpdateBtn");
  (apply.hidden ? document.getElementById("checkUpdateBtn") : apply).focus();
}

function renderUpdateCard() {
  const u = status.update || {};
  const latest = u.latest;
  const version = latest?.version;
  const timedOut = updateError === "updateTimeout";
  const stage = updateRestartTarget ? "restarting" : u.stage || updatePending;
  const busy = !!stage && !timedOut;
  const available = u.available && !!version;
  const installable = available && u.canInstall && latest.canInstall;
  if (busy || !installable || updateConfirmation !== version) updateConfirmation = "";
  const el = id => document.getElementById(id);
  setText(el("aboutAppVersion"), `NoXray v${status.appVersion || "—"}`);
  setText(el("aboutArchBadge"), status.arch || "—");
  setText(el("aboutCoreVersion"), `Xray ${status.coreVersion || "—"}`);
  el("checkUpdateBtn").disabled = busy || !!updateConfirmation;
  el("applyUpdateBtn").toggleAttribute("hidden", !installable || timedOut);
  el("applyUpdateBtn").disabled = busy || !!updateConfirmation;
  const expanded = String(!!updateConfirmation);
  if (el("applyUpdateBtn").getAttribute("aria-expanded") !== expanded) {
    el("applyUpdateBtn").setAttribute("aria-expanded", expanded);
  }
  el("updateConfirmBox").toggleAttribute("hidden", !updateConfirmation);
  if (updateConfirmation) setText(el("updateWarning"), updateVersionText("updateWarning", version));
  const link = el("releaseNotesLink");
  link.toggleAttribute("hidden", !latest?.url?.startsWith("https://github.com/ChownYourLife/NoXray/releases/tag/"));
  if (!link.hidden) {
    if (link.href !== latest.url) link.href = latest.url;
    setText(link, t(available && !installable ? "updateDownload" : "releaseNotes"));
  }
  el("updateProgress").toggleAttribute("hidden", !busy);
  const error = updateError || (u.lastError && (updateErrors[u.lastError] || "updateRequestFailed"));
  let message = "";
  if (busy) message = t(`update_${stage}`);
  else if (error) message = t(error);
  else if (available) {
    message = updateVersionText("updateAvailable", version);
    if (!installable) message += " " + t("updateManual");
  } else if (latest) message = t("updateCurrent");
  const region = el("updateStatusText");
  region.classList.toggle("error", !busy && !!error);
  setText(region, message);
  setText(el("updateMetaText"), u.lastCheckedUnix
    ? `${t("updateChecked")} ${new Date(u.lastCheckedUnix * 1000).toLocaleString(currentLang)}` : "");
}

async function checkUpdates() {
  updatePending = "checking";
  updateError = "";
  renderUpdateCard();
  try {
    status.update = await api("POST", "/api/update/check");
  } catch (err) {
    updateError = updateErrors[err.message] || "updateRequestFailed";
  } finally {
    updatePending = "";
    renderUpdateCard();
    renderAlerts();
  }
}

function promptApplyUpdate() {
  updateConfirmation = status.update.latest.version;
  renderUpdateCard();
  document.getElementById("cancelUpdateBtn").focus();
}

function cancelApplyUpdate() {
  updateConfirmation = "";
  renderUpdateCard();
  document.getElementById("applyUpdateBtn").focus();
}

async function confirmApplyUpdate() {
  if (!updateConfirmation || updateConfirmation !== status.update?.latest?.version) return;
  const version = updateConfirmation;
  updatePending = "downloading";
  updateError = "";
  renderUpdateCard();
  try {
    const result = await api("POST", "/api/update/apply");
    status.update = result.update;
    updateRestartTarget = result.update.latest?.version || version;
    updateRestartDeadline = Date.now() + 90000;
  } catch (err) {
    updateError = updateErrors[err.message] || "updateRequestFailed";
  } finally {
    updatePending = "";
    renderUpdateCard();
    renderAlerts();
  }
}

async function updateGeo() {
  const btn = document.getElementById("geoUpdateBtn");
  btn.disabled = true; btn.textContent = "Downloading…";
  try {
    status = await api("POST", "/api/geo/update");
    renderStatus();
    if (activeSec === "settings") fillSettingsForm();
  } catch (e) { setErr(e.message); }
  finally { btn.disabled = false; btn.textContent = t("updateGeoNow"); }
}

async function restoreBackup(input) {
  const file = input.files?.[0];
  if (!file) return;
  try {
    const text = await file.text();
    const res = await api("POST", "/api/restore", JSON.parse(text));
    state = res.state; status = res.status;
    applyLang(state.settings.language);
    renderAll();
    fillSettingsForm();
  } catch (e) { setErr(e.message); }
  input.value = "";
}

async function runLeakTest() {
  const btn = document.getElementById("leakBtn");
  const out = document.getElementById("leakResult");
  btn.disabled = true;
  out.innerHTML = `<div class="muted" style="margin-top:10px">Running bash.ws, proxycheck.io, RIPEstat, and DNSBL checks…</div>`;
  try {
    const r = await api("POST", "/api/leak-test", {});
    const scoreVal = r.score?.score ?? "—";
    const grade = r.score?.grade || "?";
    const dnsHTML = (r.dnsServers || []).map(d =>
      `<span class="badge ${d.countryCode === "IR" ? "red" : ""}">${esc(d.ip)} (${esc(d.countryCode || "?")})</span>`
    ).join(" ") || `<span class="muted">None detected</span>`;
    out.innerHTML = `
      <div class="leak-grid">
        <div class="grade-ring"><strong>${esc(grade)}</strong><small>${esc(scoreVal)}/100</small></div>
        <div>
          <div class="item-title">
            <span>${esc(r.ip || "Unknown IP")}</span>
            <span class="badge ${r.ipInIran ? "red" : "blue"}">${esc(r.country || r.countryCode || "?")}</span>
            ${r.ipType ? `<span class="badge">${esc(r.ipType)}</span>` : ""}
            <span class="badge ${r.dnsLeak ? "red" : "blue"}">${esc(t(r.dnsLeak ? "dnsIran" : r.dnsServers?.length ? "dnsObserved" : "dnsUnknown"))}</span>
          </div>
          <div class="item-sub">${esc(r.provider || "")}</div>
          <div style="margin-top:6px">DNS: ${dnsHTML}</div>
        </div>
      </div>
    `;
  } catch (e) {
    out.innerHTML = `<div class="notice err" style="margin-top:10px">${esc(e.message)}</div>`;
  } finally {
    btn.disabled = false;
  }
}

// Modals
let modalTrigger;
function openModal(html) {
  const bg = document.getElementById("modalBg");
  const box = document.getElementById("modalBox");
  const content = document.getElementById("modalContent");
  if (!bg.classList.contains("open")) modalTrigger = document.activeElement;
  content.innerHTML = html;
  box.setAttribute("aria-label", content.querySelector("h3")?.textContent || "NoXray");
  bg.classList.add("open");
  document.querySelector(".shell").inert = true;
  content.scrollTop = 0;
  (content.querySelector("textarea, input:not([type=hidden]), button") || box).focus({preventScroll: true});
}
function closeModal() {
  document.getElementById("modalBg").classList.remove("open");
  document.querySelector(".shell").inert = false;
  if (modalTrigger?.isConnected) modalTrigger.focus({preventScroll: true});
  modalTrigger = null;
}
function openTextModal(title, text) {
  openModal(`
    <div class="card-head"><h3>${esc(title)}</h3><button class="btn sm" onclick="closeModal()">×</button></div>
    <pre>${esc(text)}</pre>
  `);
}

async function openInspect(kind) {
  try {
    const data = await api("GET", "/api/inspect");
    openTextModal(kind === "nft" ? "nftables (table inet noxray)" : "Generated Xray JSON", kind === "nft" ? data.nftRules : data.xrayConfig);
  } catch (e) { setErr(e.message); }
}

function openImportModal() {
  openModal(`
    <div class="card-head"><h3>${esc(t("importBtn"))}</h3><button class="btn sm" onclick="closeModal()">×</button></div>
    <div class="form-stack">
      <textarea id="mImportText" rows="6" class="nx-textarea" placeholder="Subscription URL (https://...), share links (vless://, vmess://, trojan://, ss://, hy2://, wg://), or Xray JSON"></textarea>
      <div class="row-actions" style="justify-content:space-between">
        <button class="btn" type="button" onclick="importPassWall2(true)">${esc(t("importPW2"))}</button>
        <div class="row-actions">
          <button class="btn" onclick="closeModal()">${esc(t("cancel"))}</button>
          <button class="btn primary" onclick="submitImport()">${esc(t("importBtn"))}</button>
        </div>
      </div>
    </div>
  `);
}

async function importPassWall2(fromModal) {
  const btn = document.getElementById("pw2ImportBtn");
  if (btn) btn.disabled = true;
  try {
    const res = await api("POST", "/api/import/passwall2", {});
    state = res.state;
    status = res.status;
    if (fromModal) closeModal();
    renderAll();
    if (activeSec === "settings") fillSettingsForm();
    if (res.warnings && res.warnings.length) {
      setErr(res.warnings.join(" · "));
    } else {
      setErr("");
    }
  } catch (e) {
    setErr(e.message);
  } finally {
    if (btn) btn.disabled = false;
  }
}

async function submitImport() {
  const text = document.getElementById("mImportText").value;
  try {
    const res = await api("POST", "/api/import", { text });
    state = res.state;
    closeModal();
    renderAll();
  } catch (e) { setErr(e.message); }
}

function openNodeModal(id) {
  const n = id ? (state.nodes || []).find(x => x.id === id) : {
    proto: "vless", name: "", address: "", port: 443, uuid: "", encryption: "none", flow: "",
    transport: { network: "tcp", headerType: "none" },
    tls: { security: "reality", fingerprint: "chrome" },
    hysteria: {}, wireguard: { mtu: 1420 }
  };
  if (!n) return;
  openModal(`
    <div class="card-head"><h3>${n.id ? "Edit Server" : "Add Server"}</h3><button class="btn sm" onclick="closeModal()">×</button></div>
    <div class="form-stack">
      <div class="row-2">
        <label class="field"><span>Protocol</span>
          <select id="nProto" onchange="toggleNodeFields()">
            ${["vless", "vmess", "trojan", "shadowsocks", "socks", "http", "hysteria2", "wireguard", "tailscale", "custom"].map(p => `<option value="${p}" ${n.proto === p ? "selected" : ""}>${p}</option>`).join("")}
          </select>
        </label>
        <label class="field"><span>Name</span><input id="nName" value="${esc(n.name || "")}"></label>
      </div>
      <div id="nStdFields">
        <div class="row-2">
          <label class="field"><span>Address</span><input id="nAddr" value="${esc(n.address || "")}"></label>
          <label class="field"><span>Port</span><input id="nPort" type="number" value="${n.port || 443}"></label>
        </div>
        <div class="row-2" style="margin-top:8px">
          <label class="field"><span>UUID / Username</span><input id="nUUID" value="${esc(n.proto === "socks" || n.proto === "http" ? (n.username || "") : (n.uuid || ""))}"></label>
          <label class="field"><span>Password / Flow</span><input id="nPass" value="${esc(n.proto === "vless" ? (n.flow || "") : (n.password || ""))}"></label>
        </div>
        <div class="row-2" style="margin-top:8px">
          <label class="field"><span>Method (SS/VMess)</span><input id="nMethod" value="${esc(n.method || "")}"></label>
          <label class="field"><span>Transport</span>
            <select id="nNet">
              ${["tcp", "ws", "grpc", "httpupgrade", "xhttp", "kcp"].map(t => `<option value="${t}" ${(n.transport?.network || "tcp") === t ? "selected" : ""}>${t}</option>`).join("")}
            </select>
          </label>
        </div>
        <div class="row-2" style="margin-top:8px">
          <label class="field"><span>Host / Authority</span><input id="nHost" value="${esc(n.transport?.host || n.transport?.authority || "")}"></label>
          <label class="field"><span>Path / ServiceName</span><input id="nPath" value="${esc(n.transport?.path || n.transport?.serviceName || "")}"></label>
        </div>
        <div class="row-3" style="margin-top:8px">
          <label class="field"><span>Security</span>
            <select id="nSec">
              ${["none", "tls", "reality"].map(s => `<option value="${s}" ${(n.tls?.security || "none") === s ? "selected" : ""}>${s}</option>`).join("")}
            </select>
          </label>
          <label class="field"><span>SNI</span><input id="nSNI" value="${esc(n.tls?.sni || "")}"></label>
          <label class="field"><span>Fingerprint</span><input id="nFP" value="${esc(n.tls?.fingerprint || "chrome")}"></label>
        </div>
        <div class="row-3" style="margin-top:8px">
          <label class="field"><span>REALITY pbk</span><input id="nPBK" value="${esc(n.tls?.realityPublicKey || "")}"></label>
          <label class="field"><span>REALITY sid</span><input id="nSID" value="${esc(n.tls?.realityShortId || "")}"></label>
          <label class="field"><span>Pinned SHA-256</span><input id="nPin" value="${esc(n.tls?.pinnedPeerCertSha256 || "")}"></label>
        </div>
        <div id="nHyFields" class="row-3" style="margin-top:8px">
          <label class="field"><span>Hy2 Hop Ports</span><input id="nHyPorts" value="${esc(n.hysteria?.hopPorts || "")}"></label>
          <label class="field"><span>Salamander Pass</span><input id="nHyObfs" value="${esc(n.hysteria?.obfsPassword || "")}"></label>
          <label class="field"><span>Up/Down Mbps</span><input id="nHyMbps" placeholder="50/100" value="${n.hysteria?.upMbps || n.hysteria?.downMbps ? `${n.hysteria?.upMbps || 0}/${n.hysteria?.downMbps || 0}` : ""}"></label>
        </div>
        <div id="nWgFields" class="form-stack" style="margin-top:8px">
          <div class="row-3">
            <label class="field"><span>WG Private Key</span><input id="nWgPriv" value="${esc(n.wireguard?.secretKey || "")}"></label>
            <label class="field"><span>WG Public Key</span><input id="nWgPub" value="${esc(n.wireguard?.publicKey || "")}"></label>
            <label class="field"><span>WG Addresses</span><input id="nWgAddrs" value="${esc(n.wireguard?.addresses || "")}" placeholder="172.16.0.2/32"></label>
          </div>
          <div class="row-3">
            <label class="field"><span>${esc(t("wgPsk"))}</span><input id="nWgPsk" value="${esc(n.wireguard?.preSharedKey || "")}"></label>
            <label class="field"><span>${esc(t("wgMtu"))}</span><input id="nWgMtu" type="number" min="0" value="${n.wireguard?.mtu || ""}"></label>
            <label class="field"><span>${esc(t("wgKeepAlive"))}</span><input id="nWgKeepAlive" type="number" min="0" value="${n.wireguard?.keepAlive || ""}"></label>
          </div>
          <label class="field"><span>${esc(t("wgReserved"))}</span><input id="nWgReserved" value="${esc(n.wireguard?.reserved || "")}" placeholder="1,2,3"></label>
        </div>
      </div>
      <div id="nTsFields" class="form-stack" style="display:none">
        <label class="field"><span>${esc(t("tsExit"))}</span><input id="nTsExit" value="${esc(n.proto === "tailscale" ? n.address : "")}" placeholder="home-server"></label>
        <label class="field"><span>${esc(t("tsKey"))}</span><input id="nTsKey" value="${esc(n.proto === "tailscale" ? n.password : "")}" placeholder="tskey-auth-…"></label>
        <label class="field"><span>${esc(t("tsControl"))}</span><input id="nTsControl" value="${esc(n.controlURL || "")}" placeholder="https://headscale.example.com"></label>
        <label class="field"><span>${esc(t("tsMagicDNS"))}</span><input id="nTsMagicDNS" value="${esc(n.magicDNSSuffix || "")}" placeholder="tailnet.example.com"></label>
        <div class="muted">${esc(t("tsHint"))}</div>
      </div>
      <div id="nCustomFields" style="display:none">
        <label class="field"><span>Custom Xray Outbound / Config JSON</span><textarea id="nCustomJSON" rows="10">${esc(n.customJSON || "")}</textarea></label>
      </div>
      <div class="row-actions" style="justify-content:flex-end">
        <button class="btn" onclick="closeModal()">${esc(t("cancel"))}</button>
        <button class="btn primary" onclick="saveNodeModal('${esc(n.id || "")}')">${esc(t("save"))}</button>
      </div>
    </div>
  `);
  toggleNodeFields();
}

function toggleNodeFields() {
  const p = document.getElementById("nProto").value;
  document.getElementById("nStdFields").style.display = p === "custom" || p === "tailscale" ? "none" : "block";
  document.getElementById("nTsFields").style.display = p === "tailscale" ? "grid" : "none";
  document.getElementById("nCustomFields").style.display = p === "custom" ? "block" : "none";
  document.getElementById("nHyFields").style.display = p === "hysteria2" ? "grid" : "none";
  document.getElementById("nWgFields").style.display = p === "wireguard" ? "flex" : "none";
}

async function saveNodeModal(id) {
  const existing = id ? (state.nodes || []).find(x => x.id === id) : null;
  const proto = document.getElementById("nProto").value;
  const sameProto = existing && existing.proto === proto;
  const base = sameProto ? JSON.parse(JSON.stringify(existing)) : {};
  const mbps = (document.getElementById("nHyMbps").value || "").split("/");
  const obfsPass = document.getElementById("nHyObfs").value;
  const net = document.getElementById("nNet").value;
  const pathVal = document.getElementById("nPath").value;
  const hostVal = document.getElementById("nHost").value.trim();

  const node = {
    ...base,
    id,
    proto,
    name: document.getElementById("nName").value.trim(),
  };

  if (proto === "tailscale") {
    node.address = document.getElementById("nTsExit").value.trim();
    node.password = document.getElementById("nTsKey").value.trim();
    node.controlURL = document.getElementById("nTsControl").value.trim();
    node.magicDNSSuffix = document.getElementById("nTsMagicDNS").value.trim();
  } else if (proto === "custom") {
    node.customJSON = document.getElementById("nCustomJSON").value;
  } else {
    node.address = document.getElementById("nAddr").value.trim();
    node.port = Number(document.getElementById("nPort").value) || 443;
    if (proto === "socks" || proto === "http") {
      node.username = document.getElementById("nUUID").value.trim();
      node.password = document.getElementById("nPass").value;
    } else if (proto === "vless") {
      node.uuid = document.getElementById("nUUID").value.trim();
      node.flow = document.getElementById("nPass").value.trim();
      node.encryption = sameProto ? (base.encryption || "none") : "none";
    } else {
      node.uuid = document.getElementById("nUUID").value.trim();
      node.password = document.getElementById("nPass").value;
    }
    node.method = document.getElementById("nMethod").value.trim();

    if (proto === "vless" || proto === "vmess" || proto === "trojan") {
      const prevT = sameProto ? (base.transport || {}) : {};
      node.transport = {
        ...prevT,
        network: net,
        headerType: prevT.headerType || "none",
        host: net === "grpc" ? (prevT.host || "") : hostVal,
        authority: net === "grpc" ? hostVal : (prevT.authority || ""),
        path: net === "grpc" ? (prevT.path || "") : pathVal,
        serviceName: net === "grpc" ? pathVal : (prevT.serviceName || ""),
      };
    }

    if (proto === "vless" || proto === "vmess" || proto === "trojan" || proto === "socks" || proto === "http" || proto === "hysteria2") {
      const prevTLS = sameProto ? (base.tls || {}) : {};
      node.tls = {
        ...prevTLS,
        security: document.getElementById("nSec").value,
        sni: document.getElementById("nSNI").value.trim(),
        fingerprint: document.getElementById("nFP").value.trim(),
        realityPublicKey: document.getElementById("nPBK").value.trim(),
        realityShortId: document.getElementById("nSID").value.trim(),
        pinnedPeerCertSha256: document.getElementById("nPin").value.trim(),
      };
    }

    if (proto === "hysteria2") {
      const prevHy = sameProto ? (base.hysteria || {}) : {};
      node.hysteria = {
        ...prevHy,
        hopPorts: document.getElementById("nHyPorts").value.trim(),
        obfsType: obfsPass ? (prevHy.obfsType || "salamander") : "",
        obfsPassword: obfsPass,
        upMbps: Number(mbps[0]) || 0,
        downMbps: Number(mbps[1]) || 0,
      };
    }

    if (proto === "wireguard") {
      const prevWg = sameProto ? (base.wireguard || {}) : {};
      const mtuRaw = document.getElementById("nWgMtu").value.trim();
      const kaRaw = document.getElementById("nWgKeepAlive").value.trim();
      node.wireguard = {
        ...prevWg,
        secretKey: document.getElementById("nWgPriv").value.trim(),
        publicKey: document.getElementById("nWgPub").value.trim(),
        addresses: document.getElementById("nWgAddrs").value.trim(),
        preSharedKey: document.getElementById("nWgPsk").value.trim(),
        reserved: document.getElementById("nWgReserved").value.trim(),
        mtu: mtuRaw !== "" ? Number(mtuRaw) : (prevWg.mtu || 1420),
        keepAlive: kaRaw !== "" ? Number(kaRaw) : 0,
      };
    }
  }
  try {
    const res = await api("POST", "/api/nodes", node);
    state = res.state;
    closeModal();
    renderAll();
  } catch (e) { setErr(e.message); }
}

function openSubModal(id) {
  const s = id ? (state.subscriptions || []).find(x => x.id === id) : {
    name: "", url: "", enabled: true, autoUpdateHours: 12, userAgent: "", includeFilter: "", excludeFilter: "", updateViaProxy: false
  };
  if (!s) return;
  openModal(`
    <div class="card-head"><h3>${s.id ? "Edit Subscription" : "Add Subscription"}</h3><button class="btn sm" onclick="closeModal()">×</button></div>
    <div class="form-stack">
      <label class="field"><span>URL</span><input id="subURL" value="${esc(s.url)}"></label>
      <div class="row-2">
        <label class="field"><span>Name</span><input id="subName" value="${esc(s.name)}"></label>
        <label class="field"><span>Auto-update (hours, 0=manual)</span><input id="subHours" type="number" min="0" value="${s.autoUpdateHours ?? 12}"></label>
      </div>
      <div class="row-2">
        <label class="field"><span>Include regex</span><input id="subInc" value="${esc(s.includeFilter || "")}"></label>
        <label class="field"><span>Exclude regex</span><input id="subExc" value="${esc(s.excludeFilter || "")}"></label>
      </div>
      <label class="field"><span>Custom User-Agent (empty = default)</span><input id="subUA" value="${esc(s.userAgent || "")}"></label>
      <div class="setting-row"><div class="setting-info"><strong>Enabled</strong></div><label class="nx-switch"><input type="checkbox" id="subEnabled" ${s.enabled !== false ? "checked" : ""}><span class="nx-slider"></span></label></div>
      <div class="setting-row"><div class="setting-info"><strong>Update through the proxy</strong><small>On: only while connected. Off: directly over WAN, unless the kill switch is on.</small></div><label class="nx-switch"><input type="checkbox" id="subViaProxy" ${s.updateViaProxy ? "checked" : ""}><span class="nx-slider"></span></label></div>
      <div class="row-actions" style="justify-content:flex-end">
        <button class="btn" onclick="closeModal()">${esc(t("cancel"))}</button>
        <button class="btn primary" onclick="saveSubModal('${esc(s.id || "")}')">${esc(t("save"))}</button>
      </div>
    </div>
  `);
}

async function saveSubModal(id) {
  const sub = {
    id,
    url: document.getElementById("subURL").value.trim(),
    name: document.getElementById("subName").value.trim(),
    autoUpdateHours: Number(document.getElementById("subHours").value) || 0,
    includeFilter: document.getElementById("subInc").value,
    excludeFilter: document.getElementById("subExc").value,
    userAgent: document.getElementById("subUA").value.trim(),
    enabled: document.getElementById("subEnabled").checked,
    updateViaProxy: document.getElementById("subViaProxy").checked,
  };
  try {
    const res = await api("POST", "/api/subscriptions", sub);
    state = res.state;
    closeModal();
    renderAll();
  } catch (e) { setErr(e.message); }
}

let hopDraft;
function openChainModal(kind, id) {
  const group = kind === "group";
  const c = id ? state.chains.find(x=>x.id===id) : {name:"", strategy:group?"leastPing":""};
  if (!c) return;
  hopDraft = {id:c.id||"", group, hops:[...c.hops||[]]};
  openModal(`
    <div class="card-head"><h3>${t(group?"groupType":"chainType")}</h3><button class="btn sm" onclick="closeModal()">×</button></div>
    <div class="form-stack">
      <label class="field"><span>${t("pathName")}</span><input id="chName" value="${esc(c.name)}"></label>
      ${group ? `<label class="field"><span>${t("strategy")}</span><select id="chStrategy">
        ${["leastPing","leastLoad","roundRobin","random"].map(s=>`<option ${s===c.strategy?"selected":""}>${s}</option>`).join("")}
      </select></label>` : `<div class="muted">${t("hopsHint")}</div>`}
      <div id="chainPath"></div>
      <select class="nx-select" id="chAdd" onchange="if(this.value){hopDraft.hops.splice(hopDraft.hops.length-(endsInTailscale()?1:0),0,this.value);renderHopDraft()}"></select>
      <div id="hopError" role="alert"></div>
      <div class="row-actions" style="justify-content:flex-end">
        <button class="btn" onclick="closeModal()">${t("cancel")}</button>
        <button class="btn primary" onclick="saveChainModal()">${t("save")}</button>
      </div>
    </div>`);
  renderHopDraft();
}

// Tailscale stays last: nothing can run behind it.
const isTailscale = id => !!state.nodes?.some(n => n.id === id && n.proto === "tailscale");
const endsInTailscale = () => isTailscale(hopDraft.hops.at(-1));

function renderHopDraft() {
  const {hops,group}=hopDraft;
  const groups=(state.chains || []).filter(x=>x.strategy);
  const items=[...state.nodes||[],...groups];
  const add=routeEl("chAdd");
  add.replaceChildren(new Option(t(group?"chooseMember":"chooseHop"),""));
  for (const n of items) {
    if (n.proto === "tailscale" && (group || endsInTailscale())) continue;
    if ((n.strategy && (group || hops.length)) || (group && hops.includes(n.id))) continue;
    add.add(new Option([n.name||n.address||n.id,n.strategy||n.proto,n.latencyMs>0?n.latencyMs+" ms":""].filter(Boolean).join(" · "),n.id));
  }
  const fixedEntry=groups.some(g=>g.id===hops[0]);
  const last=hops.length-(endsInTailscale()?2:1);
  routeEl("chainPath").innerHTML=hops.map((id,i)=>{
    const n=items.find(n=>n.id===id);
    return `<div class="setting-row">
      <span class="badge">${i+1}</span><div class="setting-info" style="flex:1"><strong>${esc(n?.name||n?.address||t("unavailable"))}</strong><small>${esc(n?.strategy||n?.proto)}</small></div>
      <div class="row-actions">
        <button class="rule-tool" aria-label="${t("goUp")}" onclick="changeHop(${i},-1)" ${i<=(fixedEntry?1:0)||i>last?"disabled":""}>${routeIcon("up")}</button>
        <button class="rule-tool" aria-label="${t("goDown")}" onclick="changeHop(${i},1)" ${(!i&&fixedEntry)||i>=last?"disabled":""}>${routeIcon("down")}</button>
        <button class="rule-tool" aria-label="${t("del")}" onclick="changeHop(${i},0)">${routeIcon("trash")}</button>
      </div></div>`;
  }).join("")+(endsInTailscale()&&hops.length>1?`<div class="muted">${t("tsLast")}</div>`:"");
}
function changeHop(i,delta) {
  const hops=hopDraft.hops;
  const [id]=hops.splice(i,1);
  if(delta)hops.splice(i+delta,0,id);
  renderHopDraft();
}

async function saveChainModal() {
  const {id,hops,group}=hopDraft;
  const error=routeEl("hopError");
  if (!hops.length) {error.textContent=t("memberRequired");return;}
  const chain={id,hops,name:routeEl("chName").value.trim(),strategy:group?routeEl("chStrategy").value:""};
  try {
    const res = await api("POST","/api/chains",chain);
    state=res.state;
    closeModal();
    renderAll();
  } catch(e) {error.textContent=e.message;}
}

// Live polling
function toggleConnPause() {
  connPaused = !connPaused;
  document.getElementById("connPauseBtn").textContent = connPaused ? t("resume") : t("pause");
}
function toggleLogPause() {
  logPaused = !logPaused;
  document.getElementById("logPauseBtn").textContent = logPaused ? t("resume") : t("pause");
}

async function loadDevices() {
  try {
    const res = await api("GET", "/api/devices");
    devices = res.devices || [];
    if (activeSec === "routing") renderRouting();
  } catch (_) {}
}
async function loadConnections() {
  if (connPaused) return;
  try {
    const res = await api("GET", "/api/connections");
    connections = res.connections || [];
    renderConnections();
  } catch (_) {}
}
async function clearConnections() {
  await api("DELETE", "/api/connections");
  connections = [];
  renderConnections();
}
async function loadLogs() {
  if (logPaused) return;
  try {
    const res = await api("GET", "/api/logs");
    logs = res.logs || [];
    renderLogs();
  } catch (_) {}
}
async function clearLogs() {
  await api("DELETE", "/api/logs");
  logs = [];
  renderLogs();
}

function renderAll() {
  const disabled = testingAll || !state.nodes?.length;
  document.getElementById("dashTestAllBtn").disabled = disabled;
  document.getElementById("testAllBtn").disabled = disabled;
  renderStatus();
  renderServers();
  renderSubscriptions();
  renderChains();
  renderRouting();
  syncNavLenses();
}

async function refreshAll() {
  const [st, s] = await Promise.all([api("GET", "/api/status"), api("GET", "/api/state")]);
  status = st; state = s;
  applyLang(state.settings?.language || "en");
  renderAll();
  if (activeSec === "settings") fillSettingsForm();
}

refreshAll().catch(err => setErr(err.message));
setInterval(async () => {
  if (updateRestartTarget && Date.now() >= updateRestartDeadline) {
    updateRestartTarget = "";
    updateError = "updateTimeout";
    renderUpdateCard();
  }
  try {
    const devices = JSON.stringify(status.tailscale);
    status = await api("GET", "/api/status");
    if (updateRestartTarget && status.appVersion === updateRestartTarget && !status.update?.installing) {
      window.location.reload();
      return;
    }
    renderStatus();
    if (devices !== JSON.stringify(status.tailscale)) renderServers();
    if (activeSec === "connections") await loadConnections();
    if (activeSec === "logs") await loadLogs();
  } catch (_) {}
}, 1500);
