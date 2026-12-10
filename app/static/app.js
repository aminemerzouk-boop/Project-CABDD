const $ = (selector) => document.querySelector(selector);
const $$ = (selector) => document.querySelectorAll(selector);
const number = (value) => Number(value).toLocaleString("fr-FR");
const state = { site: "centre", kpi: null, zones: null, stations: null, xml: null, refreshId: 0, stationRequest: 0, isolationRequest: 0, motif: "tous", offset: 0 };

async function get(url, options = {}) {
  let response;
  try { response = await fetch(url, { cache: "no-store", ...options }); }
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
  if (view === "isolees") loadIsolees();
  if (view === "mesures" || view === "routage") loadSensorOptions();
  if (view === "operations") loadStationOptions();
  $("#breadcrumb").textContent = { network: "Vue du r\u00e9seau", mesures: "Mesures", operations: "Op\u00e9rations objet", lots: "Lots XML", routage: "Test de routage", isolees: "Mesures isol\u00e9es", bilan: "Bilan journalier", plans: "Plans d'ex\u00e9cution" }[view];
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
    const stationButton = document.createElement("button");
    stationButton.type = "button"; stationButton.className = "station-link";
    stationButton.textContent = item.nom;
    stationButton.addEventListener("click", () => openStation(item.code));
    const code = document.createElement("small"); code.textContent = item.code; station.append(stationButton, code);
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
$("#refresh").addEventListener("click", () => { loadNetwork(); if ($("#view-isolees").classList.contains("active")) loadIsolees(); });

const sensorTypes = {temperature: "Temp\u00e9rature", air: "Qualit\u00e9 de l'air", hydro: "Hydrom\u00e9trie"};
const sensorStates = {actif: "Actif", hors_service: "Hors service", maintenance: "Maintenance", retire: "Retir\u00e9", defaillant: "D\u00e9faillant"};
const motifs = {
  tous: "Tous les motifs", valeur_impossible: "Valeur impossible", valeur_manquante: "Valeur manquante",
  format_invalide: "Format invalide", capteur_inconnu: "Capteur inconnu", doublon: "Doublon"
};

function cell(text) {
  const td = document.createElement("td");
  td.textContent = text == null || text === "" ? "\u2014" : String(text);
  return td;
}

async function openStation(code) {
  const request = ++state.stationRequest;
  const dialog = $("#station-dialog"), content = $("#station-dialog-content");
  message("#station-dialog-error", "");
  $("#station-dialog-title").textContent = "Station " + code;
  $("#station-dialog-subtitle").textContent = "Consultation du r\u00e9f\u00e9rentiel du centre";
  content.replaceChildren(note("Chargement des capteurs\u2026"));
  if (!dialog.open) dialog.showModal();
  try {
    const data = await get(`/api/station?${new URLSearchParams({code})}`);
    if (request !== state.stationRequest || !dialog.open) return;
    $("#station-dialog-title").textContent = data.nom;
    $("#station-dialog-subtitle").textContent = `${data.code}  \u00b7  ${data.wilaya}  \u00b7  Zone ${data.zone}`;
    content.replaceChildren();
    const heading = document.createElement("div"); heading.className = "dialog-section-title";
    const title = document.createElement("h3"); title.textContent = "Capteurs de la station";
    const count = document.createElement("span"); count.textContent = `${number(data.capteurs.length)} CAPTEUR(S)`;
    heading.append(title, count); content.append(heading);
    if (!data.capteurs.length) { content.append(note("Aucun capteur rattach\u00e9.")); return; }
    const wrap = document.createElement("div"); wrap.className = "table-wrap";
    const table = document.createElement("table"), head = document.createElement("thead"), header = document.createElement("tr");
    ["CODE", "TYPE", "\u00c9TAT", "MISE EN SERVICE", "RETRAIT", "MESURES"].forEach((label) => { const th = document.createElement("th"); th.textContent = label; header.append(th); });
    head.append(header); table.append(head);
    const body = document.createElement("tbody");
    data.capteurs.forEach((capteur) => {
      const tr = document.createElement("tr");
      tr.append(cell(capteur.code), cell(sensorTypes[capteur.type] || capteur.type), cell(sensorStates[capteur.etat] || capteur.etat), cell(capteur.mise_en_service), cell(capteur.retrait));
      const action = document.createElement("td"), button = document.createElement("button");
      button.type = "button"; button.className = "subtle-button"; button.textContent = "Voir";
      button.setAttribute("aria-label", `Voir les mesures du capteur ${capteur.code}`);
      button.addEventListener("click", () => { dialog.close(); showView("mesures"); chooseMeasureSensor(capteur.code); measureOffset = 0; measureQuery = {capteur: capteur.code, debut: $("#measure-start").value, fin: $("#measure-end").value}; loadMeasures(); });
      action.append(button); tr.append(action); body.append(tr);
    });
    table.append(body); wrap.append(table); content.append(wrap, note("Dates issues du r\u00e9f\u00e9rentiel ma\u00eetre. La date de retrait, si pr\u00e9sente, est inclusive."));
  } catch (error) {
    if (request !== state.stationRequest || !dialog.open) return;
    content.replaceChildren(); message("#station-dialog-error", error.message);
  }
}
$("#station-dialog").addEventListener("close", () => { state.stationRequest++; });
$$("[data-close]").forEach((button) => button.addEventListener("click", () => document.getElementById(button.dataset.close).close()));

function renderFilters(counts) {
  const filters = $("#motif-filters"); filters.replaceChildren();
  Object.entries(motifs).forEach(([key, label]) => {
    const button = document.createElement("button"), name = document.createElement("span"), count = document.createElement("strong");
    button.type = "button"; button.className = "motif-filter"; button.classList.toggle("selected", state.motif === key);
    button.setAttribute("aria-pressed", String(state.motif === key));
    name.textContent = label;
    count.textContent = number(key === "tous" ? Object.values(counts).reduce((sum, n) => sum + n, 0) : (counts[key] || 0));
    button.append(name, count);
    button.addEventListener("click", () => { state.motif = key; state.offset = 0; loadIsolees(); });
    filters.append(button);
  });
}

async function loadIsolees() {
  const request = ++state.isolationRequest;
  const params = new URLSearchParams({motif: state.motif, offset: String(state.offset)});
  message("#isolees-error", "");
  $("#isolees-rows").replaceChildren();
  $("#isolees-total").textContent = "CHARGEMENT";
  $("#isolees-range").textContent = "Chargement\u2026";
  $("#isolees-empty").hidden = true;
  $("#isolees-prev").disabled = true; $("#isolees-next").disabled = true;
  try {
    const data = await get(`/api/isolees?${params}`);
    if (request !== state.isolationRequest) return;
    renderFilters(data.comptes);
    $("#isolees-total").textContent = `${number(data.total)} MESURE(S)`;
    $("#isolees-range").textContent = data.total && data.lignes.length ? `${number(data.offset + 1)}\u2013${number(data.offset + data.lignes.length)} sur ${number(data.total)}` : `0 sur ${number(data.total)}`;
    $("#isolees-prev").disabled = data.offset === 0;
    $("#isolees-next").disabled = data.offset + data.lignes.length >= data.total;
    $("#isolees-empty").textContent = "Aucune mesure pour ce motif.";
    $("#isolees-empty").hidden = data.lignes.length !== 0;
    const rows = $("#isolees-rows");
    data.lignes.forEach((item) => {
      const tr = document.createElement("tr");
      tr.append(cell(item.id_lot), cell(item.code_station_lot), cell(item.code_capteur_txt), cell(item.instant_txt), cell(motifs[item.motif] || item.motif));
      const detail = document.createElement("td"), button = document.createElement("button");
      button.type = "button"; button.className = "subtle-button"; button.textContent = "D\u00e9tail";
      button.setAttribute("aria-label", `D\u00e9tail de la mesure isol\u00e9e ${item.id_rejet}`);
      button.addEventListener("click", () => openIsolee(item)); detail.append(button); tr.append(detail); rows.append(tr);
    });
  } catch (error) {
    if (request !== state.isolationRequest) return;
    $("#motif-filters").replaceChildren();
    $("#isolees-total").textContent = "INDISPONIBLE";
    $("#isolees-range").textContent = "\u2014";
    message("#isolees-error", error.message);
  }
}
function openIsolee(item) {
  $("#isolee-dialog-title").textContent = `Mesure #${item.id_rejet}`;
  $("#isolee-dialog-subtitle").textContent = `Lot ${item.id_lot}  \u00b7  ${item.code_station_lot || "Station inconnue"}`;
  $("#isolee-dialog-detail").textContent = `${motifs[item.motif] || item.motif} \u2014 ${item.detail_motif || "Aucun d\u00e9tail."}`;
  $("#isolee-dialog-xml").textContent = item.mesure_xml;
  $("#isolee-dialog").showModal();
}
$("#open-isolees").addEventListener("click", () => showView("isolees"));
$("#isolees-prev").addEventListener("click", () => { state.offset = Math.max(0, state.offset - 20); loadIsolees(); });
$("#isolees-next").addEventListener("click", () => { state.offset += 20; loadIsolees(); });

let measureOffset = 0, measureRequest = 0, measureQuery = null;

let sensorRecords = [], sensorPromise = null;

function updateCustomSensor(prefix) {
  const custom = $(`#${prefix}-sensor`).value === "__custom__";
  $(`#${prefix}-custom-label`).hidden = !custom;
  $(`#${prefix}-custom-sensor`).disabled = !custom;
  $(`#${prefix}-custom-sensor`).required = custom;
}
function selectedSensor(prefix) {
  return $(`#${prefix}-sensor`).value === "__custom__" ? $(`#${prefix}-custom-sensor`).value.trim() : $(`#${prefix}-sensor`).value;
}
function renderSensorSelect(prefix, sensors) {
  const select = $(`#${prefix}-sensor`), previous = select.dataset.pending || select.value;
  select.replaceChildren();
  const placeholder = document.createElement("option"); placeholder.value = ""; placeholder.textContent = "Choisir un capteur..."; select.append(placeholder);
  [1, 2].forEach((zone) => {
    const group = document.createElement("optgroup"); group.label = `Zone ${zone}`;
    sensors.filter((sensor) => sensor.zone === zone).forEach((sensor) => {
      const option = document.createElement("option"); option.value = sensor.code;
      option.textContent = `${sensor.code} \u00b7 ${sensorTypes[sensor.type] || sensor.type}`; group.append(option);
    });
    if (group.children.length) select.append(group);
  });
  const custom = document.createElement("option"); custom.value = "__custom__"; custom.textContent = "Autre code (test)"; select.append(custom);
  if (previous && sensors.some((sensor) => sensor.code === previous)) select.value = previous;
  else if (previous && previous !== "__custom__") { select.value = "__custom__"; $(`#${prefix}-custom-sensor`).value = previous; }
  else select.value = previous || "";
  delete select.dataset.pending;
  updateCustomSensor(prefix);
}
function chooseMeasureSensor(code) {
  const select = $("#measure-sensor");
  if ([...select.options].some((option) => option.value === code)) { select.value = code; updateCustomSensor("measure"); }
  else select.dataset.pending = code;
}
async function loadSensorOptions() {
  try {
    if (!sensorPromise) sensorPromise = get("/api/capteurs").finally(() => { sensorPromise = null; });
    sensorRecords = await sensorPromise;
    ["measure", "route"].forEach((prefix) => renderSensorSelect(prefix, sensorRecords));
    message("#measure-error", ""); message("#route-error", "");
  } catch (error) {
    ["measure", "route"].forEach((prefix) => {
      renderSensorSelect(prefix, []);
      message(`#${prefix}-error`, `${error.message} La liste est indisponible ; le code personnalis\u00e9 reste possible.`);
    });
  }
}
$("#measure-sensor").addEventListener("change", () => updateCustomSensor("measure"));
$("#route-sensor").addEventListener("change", () => {
  updateCustomSensor("route");
  const sensor = sensorRecords.find((item) => item.code === $("#route-sensor").value);
  if (sensor && ["temperature", "air", "hydro"].includes(sensor.type)) { $("#route-type").value = sensor.type; updateRouteFields(); }
});
function updateRouteFields() {
  const kind = $("#route-type").value;
  $$("[data-route-fields]").forEach((group) => {
    const active = group.dataset.routeFields === kind; group.hidden = !active;
    group.querySelectorAll("input").forEach((input) => { input.disabled = !active; input.required = active; });
  });
}
$("#route-type").addEventListener("change", updateRouteFields);

async function loadStationOptions() {
  try {
    const stations = await get("/api/stations");
    ["#op-station1", "#op-station2"].forEach((id, index) => {
      const select = $(id), previous = select.value; select.replaceChildren();
      stations.forEach((station) => { const option = document.createElement("option"); option.value = station.code; option.textContent = `${station.code} \u00b7 ${station.nom}`; select.append(option); });
      select.value = stations.some((station) => station.code === previous) ? previous : (index === 0 ? "BJ-01" : "SE-01");
      if (!select.value && stations.length) select.selectedIndex = 0;
    });
    message("#operation-error", "");
  } catch (error) { message("#operation-error", error.message); }
}

function formatValues(values) {
  const names = {temperature: "Temp\u00e9rature", pm25: "PM2.5", pm10: "PM10", no2: "NO2", humidite: "Humidit\u00e9", pluie: "Pluie"};
  const units = {temperature: "\u00b0C", pm25: "\u00b5g/m\u00b3", pm10: "\u00b5g/m\u00b3", no2: "\u00b5g/m\u00b3", humidite: "%", pluie: "mm"};
  return Object.entries(values || {}).map(([key, value]) => `${names[key] || key} : ${value == null ? "\u2014" : value} ${units[key] || ""}`).join(" \u00b7 ");
}

function lotButton(id) {
  const button = document.createElement("button"); button.type = "button"; button.className = "station-link";
  button.textContent = String(id); button.addEventListener("click", () => { showView("lots"); $("#lot-id").value = String(id); loadLot(); });
  return button;
}

async function loadMeasures() {
  const request = ++measureRequest;
  const params = new URLSearchParams({...measureQuery, offset: String(measureOffset)});
  if (!measureQuery) return;
  message("#measure-error", ""); $("#measure-rows").replaceChildren();
  $("#measure-empty").hidden = false; $("#measure-empty").textContent = "Chargement\u2026";
  $("#measure-range").textContent = "\u2014"; $("#measure-context").textContent = `${measureQuery.capteur} \u00b7 ${measureQuery.debut} au ${measureQuery.fin}`; $("#measure-prev").disabled = true; $("#measure-next").disabled = true;
  try {
    const data = await get(`/api/mesures?${params}`);
    if (request !== measureRequest) return;
    $("#measure-empty").textContent = "Aucune mesure pour ce capteur et cette p\u00e9riode.";
    $("#measure-empty").hidden = data.lignes.length !== 0;
    $("#measure-range").textContent = data.lignes.length ? `${number(data.offset + 1)}\u2013${number(data.offset + data.lignes.length)}` : "Aucun r\u00e9sultat";
    $("#measure-prev").disabled = data.offset === 0; $("#measure-next").disabled = !data.suivant;
    data.lignes.forEach((row) => {
      const tr = document.createElement("tr"); tr.append(cell(row.instant_mesure.replace("T", " ")), cell(sensorTypes[row.type] || row.type), cell(formatValues(row.valeurs)), cell(`Zone ${row.zone}`));
      const lot = document.createElement("td"); if (row.id_lot == null) lot.textContent = "Hors lot"; else lot.append(lotButton(row.id_lot));
      tr.append(lot); $("#measure-rows").append(tr);
    });
  } catch (error) { if (request === measureRequest) { $("#measure-empty").textContent = "Mesures indisponibles."; message("#measure-error", error.message); } }
}
$("#measure-form").addEventListener("submit", (event) => {
  event.preventDefault(); measureOffset = 0;
  measureQuery = {capteur: selectedSensor("measure"), debut: $("#measure-start").value, fin: $("#measure-end").value};
  loadMeasures();
});
$("#measure-prev").addEventListener("click", () => { measureOffset = Math.max(0, measureOffset - 20); loadMeasures(); });
$("#measure-next").addEventListener("click", () => { measureOffset += 20; loadMeasures(); });

$("#operation-form").addEventListener("submit", async (event) => {
  event.preventDefault(); message("#operation-error", "");
  ["#op-distance", "#op-fahrenheit", "#op-threshold"].forEach((id) => { $(id).textContent = "\u2014"; });
  $("#op-threshold-detail").textContent = "Seuils du r\u00e9f\u00e9rentiel";
  const params = new URLSearchParams({station1: $("#op-station1").value, station2: $("#op-station2").value, temperature: $("#op-temp").value});
  try {
    const result = await get(`/api/operations?${params}`);
    $("#op-distance").textContent = result.distance_km == null ? "Station inconnue" : `${result.distance_km} km`;
    $("#op-fahrenheit").textContent = `${result.fahrenheit} \u00b0F`;
    $("#op-threshold").textContent = !result.seuils.length ? "Non configur\u00e9" : result.depasse ? "D\u00e9pass\u00e9" : "Non d\u00e9pass\u00e9";
    $("#op-threshold").className = `operation-status ${result.seuils.length && result.depasse ? "over" : ""}`;
    $("#op-threshold-detail").textContent = result.seuils.length ? result.seuils.map((item) => `${item.borne} : ${item.valeur} ${item.unite}`).join(" \u00b7 ") : "Aucun seuil de temp\u00e9rature configur\u00e9";
  } catch (error) { message("#operation-error", error.message); }
});

$("#position-form").addEventListener("submit", async (event) => {
  event.preventDefault(); message("#position-error", ""); $("#position-result").textContent = "Calcul en cours\u2026";
  try {
    const result = await get(`/api/distance-positions?${new URLSearchParams(new FormData(event.currentTarget))}`);
    $("#position-result").textContent = `Distance : ${result.distance_km} km (latitude et longitude).`;
  } catch (error) { $("#position-result").textContent = "Calcul indisponible."; message("#position-error", error.message); }
});

$("#object-form").addEventListener("submit", async (event) => {
  event.preventDefault(); message("#object-error", ""); $("#object-results").hidden = true;
  try {
    const result = await get(`/api/operations-objets?${new URLSearchParams(new FormData(event.currentTarget))}`);
    const summary = $("#object-summary"); summary.replaceChildren();
    [["Temp\u00e9rature", "temperature", result.temperature_depasse], ["Qualit\u00e9 de l'air", "air", result.air_depasse], ["Hydrom\u00e9trie", "hydro", result.hydro_depasse]].forEach(([label, type, exceeded]) => {
      const relevant = result.configures.some((entry) => entry.type === type &&
        (type === "temperature" ? entry.grandeur === "valeur" : type === "air" ? ["pm25", "pm10", "no2"].includes(entry.grandeur) && entry.borne === "max" :
          (entry.grandeur === "pluie" && entry.borne === "max") || (entry.grandeur === "humidite" && ["min", "max"].includes(entry.borne))));
      const row = document.createElement("div"); row.className = "object-value";
      const name = document.createElement("span"), value = document.createElement("strong"); name.textContent = `Seuil ${label}`;
      value.textContent = !relevant ? "Non configur\u00e9" : exceeded ? "D\u00e9pass\u00e9" : "Non d\u00e9pass\u00e9";
      if (relevant && exceeded) value.classList.add("over"); row.append(name, value); summary.append(row);
    });
    [["Pluie en pouces", `${result.pluie_pouces} pouces`], ["Point de ros\u00e9e", result.point_rosee == null ? "Non d\u00e9fini (humidit\u00e9 nulle)" : `${result.point_rosee} \u00b0C`]].forEach(([label, val]) => {
      const row = document.createElement("div"), name = document.createElement("span"), value = document.createElement("strong");
      row.className = "object-value"; name.textContent = label; value.textContent = val; row.append(name, value); summary.append(row);
    });
    const list = $("#object-thresholds"); list.replaceChildren();
    if (!result.franchis.length) list.append(note("Aucun seuil franchi parmi les seuils configur\u00e9s."));
    result.franchis.forEach((item) => {
      const row = document.createElement("div"); row.className = "threshold-line";
      row.textContent = `${sensorTypes[item.type] || item.type} \u00b7 ${item.grandeur} : ${item.borne} ${item.seuil} ${item.unite}`; list.append(row);
    });
    const configured = $("#object-configured"); configured.replaceChildren();
    if (!result.configures.length) configured.append(note("Aucun seuil configur\u00e9."));
    result.configures.forEach((item) => {
      const row = document.createElement("div"); row.className = "threshold-line";
      row.textContent = `${sensorTypes[item.type] || item.type} \u00b7 ${item.grandeur} : ${item.borne} ${item.valeur} ${item.unite}`; configured.append(row);
    });
    $("#object-results").hidden = false;
  } catch (error) { message("#object-error", error.message); }
});

let lotRequest = 0;
async function loadLot() {
  const request = ++lotRequest, id = $("#lot-id").value;
  message("#lot-error", ""); $("#lot-result").hidden = true;
  try {
    const lot = await get(`/api/lot?${new URLSearchParams({id})}`);
    if (request !== lotRequest) return;
    $("#lot-heading").textContent = `#${lot.id} \u00b7 ${lot.station}`;
    $("#lot-sent").textContent = `Envoi : ${lot.envoi.replace("T", " ")}`;
    $("#lot-valid-count").textContent = number(lot.valides_total); $("#lot-reject-count").textContent = number(lot.isolees_total);
    $("#lot-valid-shown").textContent = `(${lot.valides.length} / ${lot.valides_total})`;
    $("#lot-reject-shown").textContent = `(${lot.isolees.length} / ${lot.isolees_total})`;
    $("#lot-xml").textContent = lot.xml;
    const valid = $("#lot-valid-rows"), rejected = $("#lot-reject-rows"); valid.replaceChildren(); rejected.replaceChildren();
    lot.valides.forEach((item) => { const tr = document.createElement("tr"); tr.append(cell(item.code_capteur), cell(item.instant_mesure.replace("T", " ")), cell(formatValues(item.valeurs))); valid.append(tr); });
    lot.isolees.forEach((item) => { const tr = document.createElement("tr"); tr.append(cell(item.code_capteur_txt), cell(item.instant_txt), cell(motifs[item.motif] || item.motif)); rejected.append(tr); });
    $("#lot-valid-empty").hidden = lot.valides.length !== 0; $("#lot-reject-empty").hidden = lot.isolees.length !== 0;
    $("#lot-result").hidden = false;
  } catch (error) { if (request === lotRequest) message("#lot-error", error.message); }
}
$("#lot-form").addEventListener("submit", (event) => { event.preventDefault(); loadLot(); });

$("#route-form").addEventListener("submit", async (event) => {
  event.preventDefault(); message("#route-error", ""); $("#route-submit").disabled = true;
  $("#route-result").textContent = "Test en cours\u2026";
  const type = $("#route-type").value, valeurs = {};
  document.querySelectorAll(`[data-route-fields="${type}"] [data-route-value]`).forEach((input) => { valeurs[input.dataset.routeValue] = input.value; });
  const payload = {capteur: selectedSensor("route"), instant: $("#route-instant").value, type, valeurs};
  try {
    const result = await get("/api/test-routage", {method: "POST", headers: {"Content-Type": "application/json"}, body: JSON.stringify(payload)});
    const container = $("#route-result"); container.replaceChildren();
    const status = document.createElement("p");
    const detail = document.createElement("p"); detail.className = "route-detail";
    if (result.acceptee) {
      const verified = result.zone1 !== result.zone2;
      status.className = `route-status ${verified ? "success" : "rejected"}`;
      const where = verified ? (result.zone1 ? "zone 1" : "zone 2") : "stockage incoh\u00e9rent ou introuvable";
      status.textContent = `Mesure accept\u00e9e temporairement \u00b7 ${where}`;
      detail.textContent = `Identifiant attribu\u00e9 : ${result.id}. L'insertion a ensuite \u00e9t\u00e9 annul\u00e9e ; la s\u00e9quence peut avoir avanc\u00e9.`;
    } else {
      status.className = "route-status rejected";
      const reasons = {"23514": "Une contrainte est viol\u00e9e : v\u00e9rifiez le type, la date et les bornes.", "23503": "Le capteur est inconnu ou une r\u00e9f\u00e9rence est absente.", "23505": "Une mesure pour ce capteur et cet instant existe d\u00e9j\u00e0.", "23502": "Une donn\u00e9e obligatoire manque.", "22003": "La valeur est hors de la plage num\u00e9rique."};
      status.textContent = `Mesure refus\u00e9e \u00b7 SQLSTATE ${result.sqlstate}`;
      detail.textContent = `${reasons[result.sqlstate] || "La base a refus\u00e9 la mesure."} Transaction annul\u00e9e. D\u00e9tail PostgreSQL : ${result.message}`;
    }
    container.append(status, detail);
  } catch (error) { $("#route-result").textContent = "Le test n'a pas pu \u00eatre confirm\u00e9. V\u00e9rifiez la connexion."; message("#route-error", error.message); }
  finally { $("#route-submit").disabled = false; }
});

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

// Help panels describe only evidence visible in the current plan text.
$$(".plan-help-button").forEach((button) => {
  button.addEventListener("click", () => {
    const panel = document.getElementById(button.getAttribute("aria-controls"));
    const open = button.getAttribute("aria-expanded") !== "true";
    button.setAttribute("aria-expanded", String(open));
    panel.hidden = !open;
  });
});

function planObservation(kind, plan) {
  let text;
  if (kind === "global") {
    const zones = [];
    if (plan.includes("z1_mes.mesure_hydro")) zones.push("zone 1");
    if (plan.includes("z2_mes.mesure_hydro")) zones.push("zone 2");
    text = zones.length ? `Le plan mentionne : ${zones.join(" et ")}. V\u00e9rifiez les branches et leurs boucles.` :
      "Les noms de zones n'ont pas \u00e9t\u00e9 rep\u00e9r\u00e9s automatiquement ; lisez le plan ci-dessous.";
  } else if (kind === "zone1") {
    text = plan.includes("z1_mes.mesure_hydro") ? "Le plan mentionne la table distante de la zone 1." :
      "Le nom de la table distante n'a pas \u00e9t\u00e9 rep\u00e9r\u00e9 automatiquement ; lisez le plan ci-dessous.";
    if (/Remote SQL:.*SELECT\s+count\s*\(/i.test(plan)) text += " Le comptage appara\u00eet dans Remote SQL.";
  } else {
    const parts = [...new Set(plan.match(/\bmesure_hydro_(?:[0-9]{4}_[0-9]{2}|default)\b/g) || [])];
    text = parts.length ? `Noms de partitions rep\u00e9r\u00e9s : ${parts.join(", ")}. V\u00e9rifiez les lignes de scan et leurs boucles.` :
      "Aucun nom de partition rep\u00e9r\u00e9 automatiquement ; lisez les lignes de scan du plan.";
  }
  const time = plan.match(/Execution Time:\s*([0-9]+(?:\.[0-9]+)?)\s*ms/i);
  if (time) text += ` Temps d'ex\u00e9cution indiqu\u00e9 : ${time[1]} ms.`;
  return text;
}

function planObservations(text) {
  ["global", "zone1", "local"].forEach((kind) => { $(`#observation-${kind}`).textContent = text; });
}

$("#run-plans").addEventListener("click", async () => {
  message("#plans-error", "");
  planObservations("Ex\u00e9cution des plans en cours\u2026");
  $("#run-plans").disabled = true;
  ["#plan-global", "#plan-zone1", "#plan-local"].forEach((id) => { $(id).textContent = "Ex\u00e9cution en cours\u2026"; });
  try {
    const plans = await get("/api/explain");
    $("#plan-global").textContent = plans.global;
    $("#plan-zone1").textContent = plans.zone1;
    $("#plan-local").textContent = plans.local;
    ["global", "zone1", "local"].forEach((kind) => { $(`#observation-${kind}`).textContent = planObservation(kind, plans[kind]); });
  } catch (error) {
    message("#plans-error", error.message);
    planObservations("Plan indisponible : aucune observation ne peut \u00eatre tir\u00e9e de cette ex\u00e9cution.");
    ["#plan-global", "#plan-zone1", "#plan-local"].forEach((id) => { $(id).textContent = "Plan indisponible."; });
  } finally { $("#run-plans").disabled = false; }
});

loadNetwork();
