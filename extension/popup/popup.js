const message = (key, ...values) => chrome.i18n.getMessage(key, values.map(String)) || key;
const element = (id) => document.getElementById(id);
const ask = (op, values = {}) => chrome.runtime.sendMessage({ op, ...values });

document.documentElement.lang = chrome.i18n.getUILanguage();
for (const node of document.querySelectorAll("[data-text]")) node.textContent = message(node.dataset.text);
document.getElementById("reason").setAttribute("aria-label", message("reason"));

const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
let address = null;
try {
  address = new URL(tab?.url ?? "");
} catch { /* The address of this tab is not ours to know. */ }
const isPage = /^https?:$/.test(address?.protocol ?? "");
const host = isPage ? address.hostname : "";

const requestSites = async (origins) => {
  // First and at once: the browser only asks while the click counts.
  const isGranted = await chrome.permissions.request({ origins });
  if (!isGranted) return;
  await ask("sitesChanged");
  if (tab?.id && isPage) chrome.tabs.reload(tab.id);
  await show();
};

async function show() {
  const status = await ask("status", { url: isPage ? address.origin + address.pathname : "", tab: tab?.id });
  element("enabled").checked = status.enabled;
  element("enabled").disabled = status.locked;

  const site = !isPage ? "siteNone" : !status.isCovered ? "siteOther"
    : status.active ? "siteOn" : "siteOff";
  element("site").textContent = message(site, host);
  element("add").hidden = !(isPage && !status.isCovered);
  element("add").textContent = message("addSite", host);
  element("add").onclick = () => requestSites([`${address.protocol}//${host}/*`]);

  const problems = status.engine ? status.problems : [message("whyEngine")];
  element("problem").hidden = !problems.length;
  element("problem").textContent = status.engine
    ? message("policyProblem", problems.join("; ")) : problems[0];

  element("counts").replaceChildren(...["protected", "restored", "blocked", "original"].flatMap((key) => {
    const term = document.createElement("dt");
    const value = document.createElement("dd");
    term.textContent = message(`${key}Count`);
    value.textContent = status.today[key];
    value.id = `count-${key}`;
    return [term, value];
  }));

  element("last").replaceChildren(...status.last.map(({ label, number, time }) => {
    const item = document.createElement("li");
    const name = document.createElement("code");
    const when = document.createElement("time");
    name.textContent = number > 1 ? `${label} × ${number}` : label;
    when.textContent = new Date(time).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
    item.append(name, when);
    return item;
  }));
  if (!status.last.length) element("last").textContent = message("nothingYet");

  element("original").disabled = status.original === "forbidden" || !status.active || !status.isCovered;
  element("reason").hidden = status.original !== "reason" || element("original").disabled;
  if (status.isArmed) element("answer").textContent = message("originalArmed");
  element("keep").checked = status.keep;
  element("keep").disabled = status.locked;
  element("hint").checked = status.hint;
  element("log").checked = status.log;
  element("log").disabled = status.isManaged && status.locked;
  element("managed").hidden = !status.isManaged;
  element("managed").textContent = message("managedBy", status.organisation || message("yourOrganisation"));
}

for (const [id, op] of [["enabled", "setEnabled"], ["keep", "setKeep"], ["log", "setLog"], ["hint", "setHint"]]) {
  element(id).addEventListener("change", async (event) => {
    await ask(op, { value: event.target.checked });
    await show();
  });
}

element("original").addEventListener("click", async () => {
  const reason = element("reason").hidden ? undefined : element("reason").value;
  if (reason === "") return element("reason").focus();
  await ask("originalOnce", { tab: tab.id, reason });
  await show();
});

element("forget").addEventListener("click", async () => {
  const { ok } = await ask("forget");
  await show();
  element("answer").textContent = message(ok ? "forgotten" : "whyEngine");
});

element("export").addEventListener("click", async () => {
  const { lines } = await ask("readLog");
  const link = document.createElement("a");
  link.href = URL.createObjectURL(new Blob([lines.map((line) => line + "\n").join("")], { type: "application/x-ndjson" }));
  link.download = `safe-paste-${new Date().toISOString().slice(0, 10)}.jsonl`;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 10_000);
});

await show();
document.body.dataset.ready = "true";
