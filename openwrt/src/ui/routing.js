// Route controls share the existing language selector and settings API.
const routeCopy = {
  chooseHop:["Add a hop…","افزودن مرحله…"], hopsHint:["Choose hops in order from entry to exit. A group can be the first hop.","مراحل را از ورودی به خروجی انتخاب کنید. گروه تنها در مرحله اول مجاز است."],
  chooseMember:["Add a server…","افزودن سرور…"], pathName:["Name","نام"], strategy:["Strategy","روش انتخاب"],
  memberRequired:["Select at least one server.","حداقل یک سرور انتخاب کنید."],
  groupSample:["One request through the selected group member","یک درخواست از مسیر عضو انتخاب‌شدهٔ گروه"],
  chainType:["Chain","زنجیره"], groupType:["Group","گروه"], serverType:["Server","سرور"],
  unavailable:["Unavailable","در دسترس نیست"], failedProbe:["Failed","ناموفق"], untested:["Untested","تست نشده"],
  routeSearch:["Search rules, domains, IPs…","جستجوی قوانین، دامنه‌ها و IP…"],
  options:["Options","گزینه‌ها"], saving:["Saving…","در حال ذخیره…"],
  priorityHint:["First match wins","اولین قانون منطبق اجرا می‌شود"], ruleTitle:["Routing rules","قوانین مسیریابی"],
  inactiveMode:["Custom rules are paused in this mode.","قوانین سفارشی در این حالت غیرفعال‌اند."],
  offRules:["Disabled","غیرفعال"], allRules:["All rules","همه قوانین"], noMatch:["No matching rules","قانونی یافت نشد"],
  match:["Match","شرط"], routeVia:["Send via","ارسال از طریق"], priority:["Priority","اولویت"],
  newRule:["New rule","قانون جدید"], editRule:["Edit rule","ویرایش قانون"], name:["Rule name","نام قانون"],
  custom:["Custom rule","قانون دلخواه"], presets:["Presets","پیش‌تنظیم‌ها"], presetSearch:["Find a preset…","جستجوی پیش‌تنظیم…"],
  common:["Common","پرکاربرد"], chat:["Social & chat","شبکه‌های اجتماعی"], media:["Streaming","پخش آنلاین"],
  work:["Work & AI","کار و هوش مصنوعی"], games:["Gaming","بازی"], services:["Services","سرویس‌ها"],
  iranSites:["Iranian sites & IPs","سایت‌ها و IPهای ایران"], adsPreset:["Ad networks","شبکه‌های تبلیغاتی"],
  gameSites:["Game services","سرویس‌های بازی"], quicPreset:["QUIC · UDP 443","QUIC · UDP 443"],
  drop:["Block","مسدود"], domains:["Domains","دامنه‌ها"],
  destIPs:["Destination IPs / CIDRs","IP یا CIDR مقصد"], sourceIPs:["Devices / source IPs","دستگاه‌ها / IP مبدأ"],
  ports:["Ports","پورت‌ها"], network:["Network","شبکه"], protocols:["Protocols","پروتکل‌ها"], anyNet:["Any","همه"],
  filters:["Devices, ports & protocols","دستگاه‌ها، پورت‌ها و پروتکل‌ها"],
  listHint:["Separate entries with a comma or a new line. A domain or destination IP can match. Other filters must also match.","موارد را با ویرگول یا خط جدید جدا کنید. انطباق دامنه یا IP مقصد کافی است. سایر فیلترها باید هم‌زمان برقرار باشند."],
  enabledLabel:["Enabled","فعال"], beforeAll:["First","اول"], afterAll:["Last","آخر"],
  ruleMissing:["Add a destination, device, port, network or protocol.","مقصد، دستگاه، پورت، شبکه یا پروتکل را وارد کنید."],
  chooseTarget:["Choose a target","مقصد را انتخاب کنید"], goUp:["Move up","انتقال به بالا"], goDown:["Move down","انتقال به پایین"],
  removeRule:["Delete this rule?","این قانون حذف شود؟"], directWarn:["Matching traffic uses your WAN IP, including during Direct-only mode.","ترافیک منطبق حتی در حالت فقط مستقیم با IP اینترنت شما ارسال می‌شود."],
  missingRoute:["Target unavailable","مقصد در دسترس نیست"],
  overlap:["An earlier rule already includes this match. Check the priority.","قانون قبلی این شرط را دارد. اولویت را بررسی کنید."],
  selectDevice:["Add a device…","افزودن دستگاه…"], clearFilter:["Clear filter","حذف فیلتر"],
  invalidPorts:["Use ports between 1 and 65535, such as 443 or 1000-2000.","پورت بین ۱ تا ۶۵۵۳۵ وارد کنید."],
  cancelChanges:["Replace your current conditions with this preset?","شرط‌های فعلی با این الگو جایگزین شوند؟"]
};
for (const [k,[en,fa]] of Object.entries(routeCopy)) {
  I18N.en[k] = en;
  I18N.fa[k] = fa;
}

const routePaths = {
  send:"M2 10 22 3l-5 18-6-5-4 3v-6l9-6-6 7",
  sound:"M9 17V5l12-2v12M9 17a3 3 0 1 1-3-3h3m12 1a3 3 0 1 1-3-3h3",
  code:"m7 6-5 6 5 6m10-12 5 6-5 6m-3-14-4 16",
  camera:"M7 3h10q4 0 4 4v10q0 4-4 4H7q-4 0-4-4V7q0-4 4-4Zm9 9a4 4 0 1 1-8 0 4 4 0 1 1 8 0Zm1-5h.2",
  bot:"M12 3v4m-7 0h14q2 0 2 2v9q0 2-2 2H5q-2 0-2-2V9q0-2 2-2ZM8 12v2m8-2v2m-6 3h4",
  sun:"M12 2v20M2 12h20M5 5l14 14m0-14L5 19M3 8l18 8M3 16l18-8M8 3l8 18M16 3 8 21",
  proxy:"M12 2 3 6v5c0 5 4 9 9 11 5-2 9-6 9-11V6Z M8 12l3 3 5-6",
  direct:"M3 17h3c6 0 6-10 12-10h3m-5-5 5 5-5 5",
  block:"M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0ZM6 6l12 12",
  chain:"M10 14a5 5 0 0 0 7 0l4-4a5 5 0 0 0-7-7l-2 2M14 10a5 5 0 0 0-7 0l-4 4a5 5 0 0 0 7 7l2-2",
  group:"M3 6h7l4 6h7m-18 6h7l4-6m3-4 4 4-4 4",
  node:"M3 4h18v6H3zM3 14h18v6H3zM7 7h.1M7 17h.1",
  arrow:"M3 12h17m-6-6 6 6-6 6", pulse:"M2 12h5l3-9 4 18 3-9h5",
  options:"M3 6h4m4 0h10M3 18h10m4 0h4M7 4h4v4H7zM13 16h4v4h-4z",
  up:"m6 15 6-6 6 6", down:"m6 9 6 6 6-6",
  edit:"m4 16 13-13 4 4L8 20l-5 1zM14 6l4 4",
  trash:"M4 6h16M9 6V3h6v3m3 0-1 15H7L6 6m4 4v7m4-7v7",
  device:"M3 4h18v13H3zM8 21h8m-4-4v4",
  globe:"M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM2 12h20M12 2q-9 10 0 20 9-10 0-20",
  rules:"M4 5h16M4 12h16M4 19h16M7 3v4m9 3v4m-6 3v4",
  media:"M3 5h18v14H3zM10 9l5 3-5 3z",
  games:"M7 6h10q3 0 4 6l1 5q0 4-4 1l-3-3H9l-3 3q-4 3-4-1l1-5q1-6 4-6ZM6 10h4m-2-2v4m7-1h.1m2-2h.1",
  work:"M12 2q0 10 10 10-10 0-10 10 0-10-10-10Q12 12 12 2Zm7 0v5m-2-2h4",
  chat:"M3 4h18v13H9l-6 4zM7 9h10M7 13h6",
  ip:"M8 3 5 21M19 3l-3 18M3 9h18M2 15h18",
  plus:"M12 4v16M4 12h16", close:"M6 6l12 12M6 18 18 6", check:"m4 12 5 5L20 6",
  off:"M8 5v14M16 5v14"
};
function routeIcon(name) {
  return `<svg class="ri ri-${name}" aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="${routePaths[name] || routePaths.globe}"/></svg>`;
}

// Explicit domains instead of geosite:meta-ai: older/alternate geosite.dat builds lack the tag and omit auth/Muse hosts.
const metaAiDomains = [
  "domain:meta.ai","domain:ai.meta.com","domain:aidemos.meta.com","domain:llama.com","domain:llama.meta.com",
  "domain:imagine.meta.com","domain:auth.meta.com","domain:accountscenter.meta.com","domain:muse.ai",
  "domain:museai.com","domain:metaaiusercontent.com","domain:ecto1.ai","domain:ecto1usercontent.com",
  "domain:hatch.club","domain:metaaivm.com","domain:meta-agents-apps.workers.dev","domain:vibes.ai"
];
const routeTemplates = [
  {group:"common", key:"custom", icon:"plus"},
  {group:"common", key:"iranSites", icon:"globe", kind:"direct", domains:["domain:ir","domain:xn--mgba3a4f16a","geosite:category-ir"], ips:["geoip:ir"]},
  {group:"common", key:"adsPreset", kind:"block", icon:"block", domains:["geosite:category-ads-all"]},
  {group:"common", key:"quicPreset", kind:"block", icon:"pulse", network:"udp", ports:"443"},
  {group:"common", key:"gameSites", icon:"games", domains:["geosite:category-games"]},
  ...Object.entries({
    work:{openai:"ChatGPT / OpenAI",anthropic:"Claude","google-gemini":"Gemini","meta-ai":"Meta AI / Muse",github:"GitHub",gitlab:"GitLab",docker:"Docker",notion:"Notion",slack:"Slack",zoom:"Zoom"},
    media:{youtube:"YouTube",netflix:"Netflix",spotify:"Spotify",twitch:"Twitch",disney:"Disney+",hbo:"HBO"},
    chat:{telegram:"Telegram",whatsapp:"WhatsApp",instagram:"Instagram",discord:"Discord",twitter:"X / Twitter",signal:"Signal",reddit:"Reddit",tiktok:"TikTok",facebook:"Facebook",linkedin:"LinkedIn"},
    games:{steam:"Steam",epicgames:"Epic Games",xbox:"Xbox",playstation:"PlayStation"},
    services:{google:"Google","google-play":"Google Play",apple:"Apple",microsoft:"Microsoft",amazon:"Amazon",cloudflare:"Cloudflare",dropbox:"Dropbox",adobe:"Adobe",speedtest:"Speedtest"}
  }).flatMap(([group,items]) => Object.entries(items).map(([key,name]) => ({group,key,name,icon:({telegram:"send",spotify:"sound",tiktok:"sound",instagram:"camera",github:"code",gitlab:"code",openai:"bot",anthropic:"sun"})[key] || (group==="services"?"globe":group),domains:key==="meta-ai"?metaAiDomains:["geosite:"+key]})))
];
const routeEl = id => document.getElementById(id);
const routeLabels = {proxy:"proxyTraffic",direct:"directTraffic",block:"drop",node:"serverType",chain:"chainType"};
function routeTarget(out) {
  const kind = out?.kind || "direct";
  const pinned = kind === "chain" || kind === "node";
  const obj = pinned && (kind === "chain" ? state.chains : state.nodes || []).find(x => x.id === out.id);
  return {
    icon: obj?.strategy ? "group" : Object.hasOwn(routeLabels,kind) ? kind : "rules",
    color: ["block","direct"].includes(kind) ? kind : "proxy",
    text: pinned ? obj?.name || obj?.address || (obj ? t(routeLabels[kind]) : t("missingRoute")) : t(routeLabels[kind]),
    ms: obj?.latencyMs
  };
}

function ruleSummary(r) {
  const items = [];
  for (const [list,icon] of [[r.domains,"globe"],[r.ips,"ip"],[r.sourceIps,"device"]]) {
    if (list?.length) items.push([icon,list[0] + (list.length>1 ? "  +" + (list.length-1) : ""),list.join("\n")]);
  }
  if (r.ports || r.network) items.push(["pulse",[r.network?.toUpperCase(),r.ports].filter(Boolean).join(" ")]);
  if (r.protocols?.length) items.push(["rules",r.protocols.join(", ")]);
  return items.map(([ic,label,title]) => `<span class="condition" title="${esc(title || label)}">${routeIcon(ic)}<bdi>${esc(label)}</bdi></span>`).join("");
}

let routeFilter = "all";
let routeSaving = false;
function toggleRouteOptions() {
  const panel = routeEl("routeOptions");
  panel.hidden = !panel.hidden;
  routeEl("optionsButton").setAttribute("aria-expanded", String(!panel.hidden));
}

function renderRouting() {
  const r = state.routing;
  const mode = r.mode || "rule";
  document.querySelectorAll("#routingModeSeg button").forEach(b => {
    b.classList.toggle("active", b.dataset.mode === mode);
    b.setAttribute("aria-pressed", String(b.dataset.mode === mode));
  });
  routeEl("rDomainStrategy").value = r.domainStrategy || "IPIfNonMatch";
  for (const key of ["BypassLAN","BypassIran","BlockAds","BlockQUIC"]) routeEl("r"+key).checked = !!r[key[0].toLowerCase()+key.slice(1)];
  routeEl("optionsButton").innerHTML = routeIcon("options") + t("options");
  routeEl("routeModeHint").textContent = mode === "rule" ? t("modeRuleDesc") : t(mode==="direct"?"modeDirectDesc":"modeGlobalDesc")+" "+t("inactiveMode");
  routeEl("deviceCount").textContent = devices.length;
  routeEl("devicesList").innerHTML = devices.map((d,i)=>`
    <div class="item-row device-row">
      <div class="item-main">
        <div class="item-title">${routeIcon("device")}<bdi>${esc(d.hostname || d.ip)}</bdi></div>
        <div class="item-sub"><bdi>${esc(d.ip)} · ${esc(d.mac)}</bdi></div>
      </div>
      <div class="row-actions">${["direct","proxy","block"].map(k=>`<button class="btn sm ${k==="block"?"danger":""}" onclick="routeDevice(${i},'${k}')">${t(routeLabels[k])}</button>`).join("")}</div>
    </div>`).join("") || `<div class="muted">${t("noDevices")}</div>`;
  renderRuleList();
}
function routeDevice(idx,kind) {
  const d=devices[idx];
  quickRule({sourceIp:d.ip,outboundKind:kind,name:d.hostname || d.ip});
}

function filterRoute(kind) {
  routeFilter = routeFilter === kind ? "all" : kind;
  renderRuleList();
}

function renderRuleList() {
  const rules = state.routing?.rules || [];
  if (routeFilter==="off" && !rules.some(rule=>!rule.enabled)) routeFilter="all";
  const query = routeEl("routeSearch").value.trim().toLowerCase();
  const buckets = {proxy:0,direct:0,block:0,off:0};
  const cards = [];
  const filtered = !!query || routeFilter !== "all";
  const tool = (icon,label,action,disabled=false) => `<button type="button" class="rule-tool" title="${t(label)}" aria-label="${t(label)}" onclick="${action}" ${disabled?"disabled":""}>${routeIcon(icon)}</button>`;
  rules.forEach((ru,i) => {
    const target = routeTarget(ru.outbound);
    const bucket = ru.enabled ? target.color : "off";
    buckets[bucket]++;
    if (routeFilter !== "all" && bucket !== routeFilter) return;
    if (query && ![ru.name,target.text,ru.ports,ru.network,ru.outbound?.kind,...ru.domains||[],...ru.ips||[],...ru.sourceIps||[],...ru.protocols||[]].join(" ").toLowerCase().includes(query)) return;
    const label = ru.name || ru.domains?.[0] || ru.ips?.[0] || ru.sourceIps?.[0] || t("match");
    cards.push(`<div class="rule-line ${ru.enabled?"":"ru-disabled"}" data-index="${i}">
      <span class="order" draggable="${!filtered}" ondragstart="startRuleDrag(event,${i})"><span>${String(i+1).padStart(2,"0")}</span>${routeIcon("rules")}</span>
      <label class="nx-switch"><input aria-label="${esc(label)}" type="checkbox" ${ru.enabled?"checked":""} onchange="toggleRule(${i},this.checked)"><span class="nx-slider"></span></label>
      <button class="rule-origin" onclick="editRuleAt(${i})"><bdi>${esc(label)}</bdi><span class="conditions">${ruleSummary(ru)}</span></button>
      <button class="route-end tint-${target.color}" onclick="editRuleAt(${i})" title="${esc(target.text)}">${routeIcon("arrow")}<span>${routeIcon(target.icon)}<bdi>${esc(target.text)}</bdi>${target.ms>0?`<small>${Number(target.ms)} ms</small>`:""}</span></button>
      <div class="rule-tools">
        ${tool("up","goUp",`moveRule(${i},-1)`,filtered || !i)}
        ${tool("down","goDown",`moveRule(${i},1)`,filtered || i===rules.length-1)}
        ${tool("edit","edit",`editRuleAt(${i})`)}
        ${tool("trash","del",`deleteRuleAt(${i})`)}
      </div>
    </div>`);
  });
  const tile=(key,icon,label,count)=>`<button class="flow-tile tint-${key}" aria-pressed="${routeFilter===key}" onclick="filterRoute('${key}')">${routeIcon(icon)}<span>${t(label)}</span><strong>${count}</strong></button>`;
  routeEl("routeFlow").innerHTML = tile("all","rules","allRules",rules.length) +
    `<div class="rule-wires"><svg viewBox="0 0 64 96" preserveAspectRatio="none" aria-hidden="true"><path stroke="#649bff" d="M0 48H10C38 48 26 3 56 3H64"/><path stroke="#f0a458" d="M0 48H64"/><path stroke="#f0848f" d="M0 48H10C38 48 26 93 56 93H64"/></svg></div>`+
    `<div class="flow-types">${tile("proxy","proxy","proxyTraffic",buckets.proxy)}${tile("direct","direct","directTraffic",buckets.direct)}${tile("block","block","drop",buckets.block)}</div>`;
  routeEl("ruleCountBadge").innerHTML=`${cards.length} / ${rules.length} · ${t("priorityHint")}${buckets.off ? ` · <button class="off-link" onclick="filterRoute('off')">${buckets.off} ${t("offRules")}</button>` : ""}`;
  const list=routeEl("rulesList");
  list.innerHTML=cards.join("") || `<div class="empty-rules">${t(rules.length?"noMatch":"noRules")} <button class="btn sm" onclick="${filtered?"resetRuleFilters()":"openRuleModal()"}">${t(filtered?"clearFilter":"addRule")}</button></div>`;
  list.classList.toggle("paused",state.routing.mode!=="rule");
  list.ondragover = event => {
    const row=event.target.closest(".rule-line");
    if (filtered || !row || !event.dataTransfer.types.includes("application/x-route-index")) return;
    event.preventDefault();
    list.querySelector(".drop-here")?.classList.remove("drop-here");
    row.classList.add("drop-here");
  };
  list.ondragend = () => list.querySelector(".drop-here")?.classList.remove("drop-here");
  list.ondrop = event => {
    const row=event.target.closest(".rule-line");
    const from = event.dataTransfer.getData("application/x-route-index");
    if (filtered || !row || !/^\d+$/.test(from)) return;
    event.preventDefault();
    list.ondragend();
    moveRule(+from,Number(row.dataset.index)-Number(from));
  };
}
function startRuleDrag(event,index) {
  event.dataTransfer.effectAllowed="move";
  event.dataTransfer.setData("application/x-route-index",String(index));
}
function resetRuleFilters() {
  routeEl("routeSearch").value="";
  routeFilter="all";
  renderRuleList();
}
function editRuleAt(index) { openRuleModal(state.routing.rules[index]); }
async function saveRuleChange(body) {
  if (routeSaving) throw new Error(t("saving"));
  routeSaving=true;
  routeEl("rulesList").inert=true;
  try {
    const res=await api("POST","/api/rules",body);
    state=res.state;
    status=res.status;
    setErr("");
  } finally {
    routeSaving=false;
    routeEl("rulesList").inert=false;
  }
}
async function replaceRules(rules) {
  try { await saveRuleChange({rules}); }
  catch(e){setErr(e.message);}
  renderAll();
}
function toggleRule(i,enabled) {
  const rules=[...state.routing.rules];
  rules[i]={...rules[i],enabled};
  return replaceRules(rules);
}
function moveRule(i,delta) {
  const rules=[...state.routing.rules];
  if (!rules[i] || !rules[i+delta] || !delta) return;
  rules.splice(i+delta,0,rules.splice(i,1)[0]);
  return replaceRules(rules);
}
function deleteRuleAt(i) {
  if (confirm(t("removeRule")+" "+state.routing.rules[i].name)) return replaceRules(state.routing.rules.filter((_,idx)=>idx!==i));
}

let editingRule;
let chosenPreset;
let selectedKind;
let dirtyMatch;
const ruleFields = {domains:"ruDomains",ips:"ruIPs",sourceIps:"ruSources",ports:"ruPorts",network:"ruNet",protocols:"ruProtos"};
const presetTitle = p => p.name || t(p.key);
const splitRuleList = text => text.split(/\r?\n/).flatMap(line => /^regexp:/i.test(line.trim())?[line]:line.split(",")).map(x=>x.trim()).filter(Boolean);

function openRuleModal(rule) {
  editingRule=rule || null;
  chosenPreset=rule ? null : "custom";
  dirtyMatch=false;
  const r=rule || {enabled:true, outbound:{kind:"proxy"}};
  const advanced = r.sourceIps?.length || r.protocols?.length || r.ports || r.network;
  const groupButtons=Object.keys(routeLabels).map(kind=>`<button type="button" class="kind-choice tint-${routeTarget({kind}).color}" data-kind="${kind}" onclick="chooseKind('${kind}')">${routeIcon(kind)}${t(routeLabels[kind])}</button>`).join("");
  const input=(key,id,placeholder,lines=2)=>`<label class="field"><span>${t(key)}</span><textarea rows="${lines}" dir="ltr" spellcheck="false" id="${id}" placeholder="${placeholder}"></textarea></label>`;
  openModal(`
    <div class="rule-builder" role="dialog" aria-modal="true" aria-labelledby="builderTitle">
      <header><h3 id="builderTitle">${t(rule?"editRule":"newRule")}</h3>
        <button class="rule-tool" aria-label="${t("cancel")}" onclick="closeModal()">${routeIcon("close")}</button></header>
      <div class="builder-body">
      <div class="preset-pane">
        <h4>${t("presets")} <span class="badge">${routeTemplates.length-1}</span></h4>
        <input type="search" class="nx-input" id="presetSearch" placeholder="${t("presetSearch")}" aria-label="${t("presetSearch")}" oninput="renderPresets()">
        <div id="presetList"></div>
      </div>
      <div class="editor-pane">
        <div class="builder-title"><strong>${t("match")}</strong>
          <label class="builder-enable">${t("enabledLabel")}<span class="nx-switch"><input id="ruEnabled" type="checkbox" ${r.enabled?"checked":""}><span class="nx-slider"></span></span></label>
        </div>
        <label class="field"><span>${t("name")}</span><input id="ruName" placeholder="${t("custom")}" value="${esc(r.name)}"></label>
        <div class="builder-pair">
          ${input("domains","ruDomains","example.org, geosite:youtube",3)}
          ${input("destIPs","ruIPs","203.0.113.0/24, geoip:ir",3)}
        </div>
        <div class="muted rule-tip">${t("listHint")}</div>
        <details id="ruAdvanced" ${advanced?"open":""}>
          <summary>${t("filters")}</summary>
          <div class="form-stack">
            ${devices.length ? `<select class="nx-select" aria-label="${t("selectDevice")}" onchange="addRouteDevice(this)"><option value="">${t("selectDevice")}</option>${devices.map(d=>`<option value="${esc(d.ip)}">${esc(d.hostname)} · ${esc(d.ip)}</option>`).join("")}</select>`:""}
            ${input("sourceIPs","ruSources","192.168.1.20",1)}
            <div class="builder-pair">
              <label class="field"><span>${t("ports")}</span><input id="ruPorts" dir="ltr" placeholder="443, 1000-2000"></label>
              <label class="field"><span>${t("network")}</span><select id="ruNet">
                <option value="">${t("anyNet")}</option><option value="tcp">TCP</option><option value="udp">UDP</option><option value="tcp,udp">TCP + UDP</option>
              </select></label>
            </div>
            <label class="field"><span>${t("protocols")}</span><input id="ruProtos" dir="ltr" placeholder="http, tls, bittorrent"></label>
          </div>
        </details>
        <strong>${t("routeVia")}</strong>
        <div class="kind-picker">${groupButtons}</div>
        <select id="ruOut" aria-label="${t("chooseTarget")}" class="nx-select"></select>
        <div id="ruWarning"></div>
        <div class="priority-choice"><span>${t("priority")}</span><select id="ruPriority" class="nx-select"></select></div>
        <div class="muted" id="ruOverlap"></div>
      </div></div>
      <footer>
        <div id="ruError" role="alert"></div>
        <div id="ruPreview"></div>
        <div class="row-actions">
          <button class="btn" onclick="closeModal()">${t("cancel")}</button>
          <button id="ruleSave" class="btn primary" onclick="saveRuleModal()">${routeIcon("check")}${t("save")}</button>
        </div>
      </footer>
    </div>`);
  const oldPos=state.routing.rules.findIndex(x=>x.id===rule?.id);
  const maxPos=state.routing.rules.length-(rule?1:0);
  for(let i=0;i<=maxPos;i++) {
    const pos = i===0 ? t("beforeAll") : i===maxPos ? t("afterAll") : "";
    routeEl("ruPriority").add(new Option((i+1)+" "+pos,i));
  }
  routeEl("ruPriority").value=oldPos<0?maxPos:oldPos;
  populateMatch(r);
  renderPresets();
  chooseKind(r.outbound.kind,r.outbound.id);
  const pane=document.querySelector(".editor-pane");
  pane.oninput = ev => {
    if(Object.values(ruleFields).includes(ev.target.id) || ev.target.id==="ruName") dirtyMatch=true;
    updateRulePreview();
  };
  pane.onchange=updateRulePreview;
  if (!matchMedia("(max-width:740px)").matches) routeEl(rule?"ruName":"presetSearch").focus({preventScroll:true});
}

function populateMatch(r) {
  for(const [key,id] of Object.entries(ruleFields)){
    const value=r[key] || "";
    routeEl(id).value=Array.isArray(value)?value.join(key==="protocols"?", ":"\n"):value;
  }
  const network=(r.network||"").toLowerCase().replaceAll(" ","");
  routeEl("ruNet").value=network==="udp,tcp"?"tcp,udp":network;
}

function renderPresets() {
  const q=routeEl("presetSearch").value.trim().toLowerCase();
  let group="";
  const result=[];
  routeTemplates.forEach((p,i)=>{
    const title=presetTitle(p);
    if(q && ![p.key,title,t(p.group),...(p.domains||[])].join(" ").toLowerCase().includes(q)) return;
    if(group!==p.group){
      group=p.group;
      result.push(`<div class="preset-heading">${t(group)}</div>`);
    }
    result.push(`<button type="button" class="preset-item" data-category="${p.group}" aria-pressed="${chosenPreset===p.key}" onclick="pickPreset(${i})">
      <span>${routeIcon(p.icon)}</span><bdi>${esc(title)}</bdi>${chosenPreset===p.key?routeIcon("check"):""}</button>`);
  });
  routeEl("presetList").innerHTML=result.join("") || `<div class="muted">${t("noMatch")}</div>`;
}

function pickPreset(i) {
  if ((dirtyMatch || (editingRule && !chosenPreset)) && !confirm(t("cancelChanges"))) return;
  const p=routeTemplates[i];
  chosenPreset=p.key;
  dirtyMatch=false;
  routeEl("ruName").value=p.key==="custom"?"":presetTitle(p);
  populateMatch(p);
  routeEl("ruAdvanced").open=!!p.ports;
  routeEl("ruError").textContent="";
  chooseKind(p.kind||"proxy");
  renderPresets();
  document.querySelector(".editor-pane").scrollTop=0;
}

function chooseKind(kind,id) {
  selectedKind=kind;
  document.querySelectorAll(".kind-choice").forEach(el=>el.setAttribute("aria-pressed",String(el.dataset.kind===kind)));
  const select=routeEl("ruOut");
  select.hidden=kind!=="chain" && kind!=="node";
  select.replaceChildren(new Option(t("chooseTarget"),""));
  if(!select.hidden){
    for(const obj of (kind==="node"?state.nodes||[]:state.chains)){
      const suffix=obj.latencyMs>0 ? " · "+obj.latencyMs+" ms" : "";
      select.add(new Option((obj.strategy?"⇄ ":"")+(obj.name||obj.address||obj.id)+suffix,obj.id));
    }
    select.value=id||"";
  }
  updateRulePreview();
}

function addRouteDevice(input) {
  if(!input.value)return;
  const field=routeEl("ruSources");
  field.value=[...new Set([...splitRuleList(field.value),input.value])].join("\n");
  input.value="";
  dirtyMatch=true;
  updateRulePreview();
}

function readRule() {
  return {
    id:editingRule?.id||"",name:routeEl("ruName").value.trim(),enabled:routeEl("ruEnabled").checked,
    domains:splitRuleList(routeEl("ruDomains").value),ips:splitRuleList(routeEl("ruIPs").value),
    sourceIps:splitRuleList(routeEl("ruSources").value),ports:routeEl("ruPorts").value.trim(),
    network:routeEl("ruNet").value,protocols:splitRuleList(routeEl("ruProtos").value),
    outbound:{kind:selectedKind,id:routeEl("ruOut").hidden?"":routeEl("ruOut").value}
  };
}

function updateRulePreview() {
  const rule=readRule();
  const target=routeTarget(rule.outbound);
  const position=Number(routeEl("ruPriority").value);
  const matches=[...rule.domains,...rule.ips];
  const duplicate=state.routing.rules.filter(x=>x.id!==rule.id).slice(0,position).some(x=>
    x.enabled && [...(x.domains||[]),...(x.ips||[])].some(term=>matches.includes(term)));
  routeEl("ruOverlap").textContent=duplicate?t("overlap"):"";
  routeEl("ruWarning").textContent=state.routing.mode!=="rule"?t("inactiveMode"):selectedKind==="direct"?t("directWarn"):"";
  const label=rule.domains[0] || rule.ips[0] || rule.sourceIps[0] || rule.ports || rule.network || rule.protocols[0] || t("match");
  routeEl("ruPreview").innerHTML=`<span class="badge">#${position+1}</span><bdi>${esc(label)}${matches.length>1?" +"+(matches.length-1):""}</bdi>${routeIcon("arrow")}<bdi class="tint-${target.color}">${esc(rule.enabled?target.text:t("offRules"))}</bdi>`;
}

async function saveRuleModal() {
  const r=readRule();
  const error=routeEl("ruError");
  if(!r.domains.length&&!r.ips.length&&!r.sourceIps.length&&!r.ports&&!r.network&&!r.protocols.length) {
    error.textContent=t("ruleMissing");return;
  }
  if(!routeEl("ruOut").hidden && !r.outbound.id){error.textContent=t("chooseTarget");return;}
  if(r.ports && !r.ports.split(",").every(spec=>{
    const parts=spec.trim().match(/^(\d+)(?:\s*-\s*(\d+))?$/);
    return parts && +parts[1]>0 && +(parts[2]||parts[1])<=65535 && +(parts[2]||parts[1])>=+parts[1];
  })) {error.textContent=t("invalidPorts");return;}
  if(!r.name) r.name=r.domains[0] || r.ips[0] || r.sourceIps[0] || t("custom");
  const button=routeEl("ruleSave");
  button.disabled=true;
  try {
    await saveRuleChange({rule:r,position:Number(routeEl("ruPriority").value)});
    if (button.isConnected) closeModal();
    resetRuleFilters();
    renderAll();
  } catch(e){error.textContent=e.message;}
  finally{button.disabled=false;}
}
