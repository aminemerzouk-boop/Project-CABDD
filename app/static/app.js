const $ = (selector) => document.querySelector(selector);
const $$ = (selector) => document.querySelectorAll(selector);
const number = (value) => Number(value).toLocaleString("fr-FR");
const state = { site: "centre", kpi: null, zones: null, stations: null, xml: null, refreshId: 0 };

async function get(url) {
  let response;
  try { response = await fetch(url, { cache: "no-store" }); }
  catch (_) { throw new Error("Serveur de l'interface inaccessible. Relancez l'application."); }
  let data;
  try { data = await response.json(); }
  catch (_) { throw new Error("R\u00e9ponse illisible du serveur."); }
  if (!response.ok) throw new Error(data.error || "La requ\u00eate a \u00e9chou\u00e9.");
  return data;
}

function message(id, text) {
  const el = $(id);
  el.textContent = text || "";
  el.hidden = !text;
}

function showView(view) {
  $$(".view").forEach((el) => el.classList.toggle("active", el.id === `view-${view}`));
  $$(".nav-item").forEach((el) => {
    const active = el.dataset.view === view;
    el.classList.toggle("active", active);
    if (active) el.setAttribute("aria-current", "page");
    else el.removeAttribute("aria-current");
  });
  $("#breadcrumb").textContent = { network: "Vue du r\u00e9seau", bilan: "Bilan journalier", plans: "Plans d'ex\u00e9cution" }[view];
}
$$(".nav-item").forEach((button) => button.addEventListener("click", () => showView(button.dataset.view)));

function setStatus(type, text) {
  const status = $("#connection");
  status.className = `connection ${type}`;
  status.querySelector("b").textContent = text;
}

function clearNetwork() {
  ["#k-valides", "#k-isolees", "#k-stations", "#k-capteurs"].forEach((id) => { $(id).textContent = "\u2014"; });
  $("#k-lot-note").textContent = "Donn\u00e9es indisponibles";
  $("#node-zone1").textContent = "Donn\u00e9es indisponibles";
  $("#node-zone2").textContent = "Donn\u00e9es indisponibles";
  $("#detail-metrics").replaceChildren();
  $("#station-rows").replaceChildren();
  $("#station-count").textContent = "\u2014";
  $("#station-empty").textContent = "Donn\u00e9es de stations indisponibles.";
  $("#station-empty").hidden = false;
}

async function loadNetwork() {
  const requestId = ++state.refreshId;
  setStatus("pending", "Actualisation en cours");
  message("#app-error", "");
  try {
    const [kpi, zones, stations] = await Promise.all([get("/api/kpi"), get("/api/zones"), get("/api/stations")]);
    if (requestId !== state.refreshId) return;
    Object.assign(state, { kpi, zones, stations });
    $("#k-valides").textContent = number(kpi.valides);
    $("#k-isolees").textContent = number(kpi.isolees);
    $("#k-stations").textContent = number(kpi.stations);
    $("#k-capteurs").textContent = number(kpi.capteurs);
    const outside = kpi.valides - kpi.valides_lots;
    $("#k-lot-note").textContent = `${number(kpi.valides_lots)} issues des lots${outside ? ` + ${number(outside)} hors lots` : ""}`;
    $("#node-zone1").textContent = `${number(zones.zone1.total)} mesures`;
    $("#node-zone2").textContent = `${number(zones.zone2.total)} mesures`;
    setStatus("online", "PostgreSQL connect\u00e9");
    $(".live-tag").hidden = false;
    renderSite();
  } catch (error) {
    if (requestId !== state.refreshId) return;
    Object.assign(state, { kpi: null, zones: null, stations: null });
    clearNetwork();
    setStatus("offline", "Donn\u00e9es indisponibles");
    $(".live-tag").hidden = true;
    message("#app-error", `${error.message} V\u00e9rifiez la base centre et les deux zones, puis actualisez.`);
  }
}

function metric(label, value) {
  const row = document.createElement("div");
  row.className = "metric";
  const name = document.createElement("span");
  const count = document.createElement("b");
  name.textContent = label;
  count.textContent = number(value);
  row.append(name, count);
  return row;
}
function note(text) {
  const p = document.createElement("p");
  p.className = "metric-note";
  p.textContent = text;
  return p;
}
function renderSite() {
  const {site, kpi, zones, stations} = state;
  const centre = site === "centre";
  const zone = site === "zone1" ? 1 : 2;
  $$(".node").forEach((button) => {
    const selected = button.dataset.site === site;
    button.classList.toggle("selected", selected);
    button.setAttribute("aria-pressed", String(selected));
  });
  $("#detail-title").textContent = centre ? "Centre" : `Zone ${zone}`;
  $("#detail-subtitle").textContent = centre ? "R\u00e9f\u00e9rentiel ma\u00eetre et vue globale du r\u00e9seau." : zone === 1 ? "Mesures stock\u00e9es pour B\u00e9ja\u00efa et Jijel." : "Mesures stock\u00e9es pour S\u00e9tif et Bordj Bou Arr\u00e9ridj.";
  $("#detail-badge").textContent = centre ? "SITE PRINCIPAL" : "ZONE DE STOCKAGE";
  $("#station-title").textContent = centre ? "Stations du r\u00e9seau" : `Stations de la zone ${zone}`;
  if (!kpi || !zones || !stations) { clearNetwork(); return; }
  const list = $("#detail-metrics");
  list.replaceChildren();
  if (centre) {
    list.append(metric("Stations du r\u00e9seau", kpi.stations), metric("Capteurs du r\u00e9f\u00e9rentiel", kpi.capteurs), metric("Lots XML bruts", kpi.lots), metric("Mesures isol\u00e9es", kpi.isolees), metric("Mesures via les vues globales", kpi.valides));
    list.append(note("Les mesures sont stock\u00e9es dans les zones et consult\u00e9es au centre via postgres_fdw."));
  } else {
    const z = zones[site];
    const filtered = stations.filter((item) => item.zone === zone);
    list.append(metric("Stations rattach\u00e9es", filtered.length), metric("Capteurs rattach\u00e9s", filtered.reduce((total, item) => total + item.capteurs, 0)), metric("Mesures de temp\u00e9rature", z.types.temperature), metric("Mesures de qualit\u00e9 de l'air", z.types.air), metric("Mesures hydrom\u00e9triques", z.types.hydro), metric("Total des mesures", z.total));
    list.append(note("Tables locales partitionn\u00e9es par mois. Chaque zone poss\u00e8de aussi une copie du r\u00e9f\u00e9rentiel complet."));
  }
  const rows = $("#station-rows");
  rows.replaceChildren();
  const shown = centre ? stations : stations.filter((item) => item.zone === zone);
  $("#station-count").textContent = `${number(shown.length)} STATION(S)`;
  $("#station-empty").textContent = "Aucune station pour ce site.";
  $("#station-empty").hidden = shown.length !== 0;
  shown.forEach((item) => {
    const tr = document.createElement("tr");
    const station = document.createElement("td");
    station.textContent = item.nom;
    const code = document.createElement("small"); code.textContent = item.code; station.append(code);
    const wilaya = document.createElement("td"); wilaya.textContent = item.wilaya;
    const sensors = document.createElement("td"); sensors.textContent = number(item.capteurs);
    const zoneCell = document.createElement("td"), pill = document.createElement("span");
    pill.className = `zone-pill ${item.zone === 2 ? "z2" : ""}`;
    pill.textContent = `Zone ${item.zone}`; zoneCell.append(pill);
    tr.append(station, wilaya, sensors, zoneCell); rows.append(tr);
  });
}
$$(".node").forEach((button) => button.addEventListener("click", () => {
  state.site = button.dataset.site;
  renderSite();
  $(".details-heading").scrollIntoView({behavior: "smooth", block: "center"});
}));
$("#refresh").addEventListener("click", loadNetwork);

function formatXml(xml) {
  let depth = 0;
  return xml.replace(/></g, ">\n<").split("\n").map((line) => {
    if (/^<\//.test(line)) depth = Math.max(0, depth - 1);
    const result = "  ".repeat(depth) + line;
    if (/^<[^!?/][^>]*>$/.test(line) && !/\/>$/.test(line) && !/<\/[^>]+>$/.test(line)) depth++;
    return result;
  }).join("\n");
}

$("#bilan-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const debut = $("#b-debut").value, fin = $("#b-fin").value;
  state.xml = null;
  $("#download-xml").disabled = true;
  $("#bilan-resume").textContent = "En attente d'un bilan valide.";
  $("#bilan-xml").textContent = "Le rapport appara\u00eetra ici.";
  message("#bilan-error", "");
  if (!debut || !fin || debut > fin) {
    message("#bilan-error", "Choisissez des dates valides : le d\u00e9but doit pr\u00e9c\u00e9der ou \u00eatre \u00e9gal \u00e0 la fin.");
    return;
  }
  $("#b-go").disabled = true;
  $("#bilan-resume").textContent = "G\u00e9n\u00e9ration en cours\u2026";
  try {
    const params = new URLSearchParams({debut, fin});
    const result = await get(`/api/bilan?${params}`);
    const doc = new DOMParser().parseFromString(result.xml, "application/xml");
    if (doc.querySelector("parsererror")) throw new Error("Le rapport retourn\u00e9 n'est pas un XML valide.");
    const stationNodes = [...doc.querySelectorAll("station")];
    const uniqueStations = new Set(stationNodes.map((station) => station.getAttribute("code")));
    const summary = $("#bilan-resume"); summary.replaceChildren();
    summary.append(metric("Jours", doc.querySelectorAll("jour").length), metric("Stations distinctes", uniqueStations.size), metric("Entr\u00e9es station-jour", stationNodes.length), metric("Grandeurs", doc.querySelectorAll("grandeur").length), note("Les statistiques portent sur les mesures valides de la p\u00e9riode."));
    $("#bilan-xml").textContent = formatXml(result.xml);
    state.xml = result.xml;
    $("#download-xml").disabled = false;
  } catch (error) {
    message("#bilan-error", error.message);
    $("#bilan-resume").textContent = "Le bilan n'a pas pu \u00eatre g\u00e9n\u00e9r\u00e9.";
  } finally { $("#b-go").disabled = false; }
});

$("#download-xml").addEventListener("click", () => {
  if (!state.xml) return;
  const url = URL.createObjectURL(new Blob([state.xml], {type: "application/xml;charset=utf-8"}));
  const link = document.createElement("a"); link.href = url; link.download = "bilan_journalier.xml";
  link.click(); setTimeout(() => URL.revokeObjectURL(url), 1000);
});

$("#run-plans").addEventListener("click", async () => {
  message("#plans-error", "");
  $("#run-plans").disabled = true;
  ["#plan-global", "#plan-zone1", "#plan-local"].forEach((id) => { $(id).textContent = "Ex\u00e9cution en cours\u2026"; });
  try {
    const plans = await get("/api/explain");
    $("#plan-global").textContent = plans.global;
    $("#plan-zone1").textContent = plans.zone1;
    $("#plan-local").textContent = plans.local;
  } catch (error) {
    message("#plans-error", error.message);
    ["#plan-global", "#plan-zone1", "#plan-local"].forEach((id) => { $(id).textContent = "Plan indisponible."; });
  } finally { $("#run-plans").disabled = false; }
});

loadNetwork();
