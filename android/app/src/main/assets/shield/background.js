"use strict";
/*
 * Netline Shield — built-in WebExtension (MV2).
 *
 * Network blocking with EasyList + EasyPrivacy (bundled gzipped in lists/,
 * auto-updated from easylist.to into IndexedDB), cosmetic filtering,
 * cookie-banner hiding, per-site rules, HTTPS upgrade, tracking-parameter
 * stripping, Global Privacy Control, forced dark mode, userscripts/custom
 * CSS, element zapper, login-form + media detection, eval in the active tab.
 *
 * Talks to the Android app over native messaging (app name "netline",
 * requires the privileged geckoViewAddons permission — verified in the
 * GeckoView 162 omni.ja: ExtensionParent.openNative checks that permission).
 */

const NATIVE_APP = "netline";
const LIST_DEFS = {
  easylist: {
    title: "EasyList",
    bundled: "lists/easylist.txt.gz",
    updateUrl: "https://easylist.to/easylist/easylist.txt",
  },
  easyprivacy: {
    title: "EasyPrivacy",
    bundled: "lists/easyprivacy.txt.gz",
    updateUrl: "https://easylist.to/easylist/easyprivacy.txt",
  },
};
const UPDATE_INTERVAL_MS = 4 * 24 * 3600 * 1000; // lists say Expires: 4 days

const DEFAULT_SETTINGS = {
  aggressive: false,
  listsEnabled: { easylist: true, easyprivacy: true },
  darkMode: false,
  gpc: true,
  httpsUpgrade: true,
  stripQuery: true,
  cookieBanners: true,
  dataSaverMode: "off", // off | lite | strict
  textReflow: false,
  autoplayDefault: false,
  siteRules: {}, // host -> {shieldOff, aggressive, cookies:"allow"|"block", scripts:bool, darkMode, autoplay}
  userscripts: [], // {id,name,code,match,enabled}
  customCss: "",
  zapRules: {}, // host -> [selector]
  privacyPrefs: {
    doh: true,
    webrtc: true, // true = WebRTC allowed; false = peerConnection disabled
    resistFingerprint: true,
    gpc: true,
    httpsUpgrade: true,
    stripQuery: true,
  },
  // VPN SOCKS routing (browser.proxy.onRequest). Kill switch = enabled
  // with a dead port (10809): fail-closed, never a direct failover.
  proxy: { enabled: false, host: "127.0.0.1", port: 10808 },
};

let settings = JSON.parse(JSON.stringify(DEFAULT_SETTINGS));
let stats = {
  totalBlocked: 0,
  byHost: {},
  since: Date.now(),
  dataSaver: { blockedRequests: 0, deferred: 0, estimatedSavedBytes: 0, byKind: {} },
};
const mediaAllowUntil = {}; // pageHost -> epoch ms (user tapped media in lite mode)
const DATA_SAVER_ESTIMATES = {
  image: 120 * 1024,
  media: 3 * 1024 * 1024,
  font: 60 * 1024,
  other: 50 * 1024,
};
let listsMeta = {}; // key -> {version, updatedAt, source, ruleCount}
let engine = null; // compiled filter engine
let nativePort = null;

// ---------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------

function hostOf(url) {
  try {
    return new URL(url).hostname.toLowerCase();
  } catch (e) {
    return "";
  }
}

function isSubdomain(host, domain) {
  return host === domain || host.endsWith("." + domain);
}

/** Site rule lookup: exact host first, then parent domains. */
function siteRuleFor(host) {
  if (!host) return null;
  let h = host;
  while (h.includes(".")) {
    if (settings.siteRules[h]) return settings.siteRules[h];
    h = h.slice(h.indexOf(".") + 1);
  }
  return settings.siteRules[h] || null;
}

function sendNative(message) {
  try {
    if (nativePort) {
      nativePort.postMessage(message);
      return;
    }
  } catch (e) { /* fall through */ }
  try {
    const p = browser.runtime.sendNativeMessage(NATIVE_APP, message);
    if (p && p.catch) p.catch(() => {});
  } catch (e) { /* app side not listening */ }
}

function connectNative() {
  try {
    nativePort = browser.runtime.connectNative(NATIVE_APP);
  } catch (e) {
    nativePort = null;
    return;
  }
  nativePort.onMessage.addListener(async (message) => {
    if (!message || !message.command) return;
    const requestId = message.requestId;
    try {
      const result = await handleCommand(message.command, message.args || {});
      nativePort.postMessage({ type: "response", requestId, result });
    } catch (e) {
      nativePort.postMessage({
        type: "response",
        requestId,
        error: String((e && e.message) || e),
      });
    }
  });
  nativePort.onDisconnect.addListener(() => {
    nativePort = null;
    setTimeout(connectNative, 2000);
  });
  sendNative({ type: "ready", version: browser.runtime.getManifest().version });
}

// ---------------------------------------------------------------------------
// IndexedDB for list texts (storage.local quota is too small for ~3.6 MB)
// ---------------------------------------------------------------------------

function idb() {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open("netline-shield", 1);
    req.onupgradeneeded = () => req.result.createObjectStore("lists");
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

async function idbGet(key) {
  const db = await idb();
  return new Promise((resolve, reject) => {
    const req = db.transaction("lists").objectStore("lists").get(key);
    req.onsuccess = () => resolve(req.result || null);
    req.onerror = () => reject(req.error);
  });
}

async function idbPut(key, value) {
  const db = await idb();
  return new Promise((resolve, reject) => {
    const req = db.transaction("lists", "readwrite").objectStore("lists").put(value, key);
    req.onsuccess = () => resolve();
    req.onerror = () => reject(req.error);
  });
}

// ---------------------------------------------------------------------------
// Filter engine (Adblock Plus syntax subset, token-indexed like uBO-lite)
// ---------------------------------------------------------------------------

const TYPE_ALIASES = {
  script: "script",
  image: "image",
  stylesheet: "stylesheet",
  xmlhttprequest: "xmlhttprequest",
  subdocument: "sub_frame",
  document: "main_frame",
  font: "font",
  media: "media",
  websocket: "websocket",
  ping: "ping",
  other: "other",
  object: "object",
  popup: "popup",
};

function escapeRegExp(s) {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

/** Convert an ABP network pattern to a RegExp. Returns null if unsupported. */
function patternToRegExp(pattern) {
  let p = pattern;
  let anchorStart = false;
  let anchorHost = false;
  let anchorEnd = false;
  if (p.startsWith("||")) {
    anchorHost = true;
    p = p.slice(2);
  } else if (p.startsWith("|")) {
    anchorStart = true;
    p = p.slice(1);
  }
  if (p.endsWith("|")) {
    anchorEnd = true;
    p = p.slice(0, -1);
  }
  if (p.startsWith("/") && p.endsWith("/") && p.length > 2) {
    try {
      return new RegExp(p.slice(1, -1), "i");
    } catch (e) {
      return null;
    }
  }
  let re = "";
  for (const ch of p) {
    if (ch === "*") re += ".*";
    else if (ch === "^") re += "(?:[^a-zA-Z0-9_\\-.%]|$)";
    else re += escapeRegExp(ch);
  }
  if (anchorHost) re = "^[a-z][a-z0-9+.-]*://(?:[^/?#]*\\.)?" + re;
  else if (anchorStart) re = "^" + re;
  if (anchorEnd) re += "$";
  try {
    return new RegExp(re, "i");
  } catch (e) {
    return null;
  }
}

/** Longest alphanumeric token of a pattern, used as the index key. */
function indexToken(pattern) {
  const cleaned = pattern.replace(/^\|{1,2}/, "").replace(/[*^|]/g, " ");
  const tokens = cleaned.split(/[^a-zA-Z0-9]+/).filter((t) => t.length >= 3);
  if (!tokens.length) return null;
  tokens.sort((a, b) => b.length - a.length);
  return tokens[0].toLowerCase();
}

function parseOptions(optionString) {
  const opts = {
    types: null, // Set of allowed request types
    notTypes: new Set(),
    thirdParty: null, // true | false | null
    domains: null, // {include:[], exclude:[]}
    important: false,
    generichide: false,
    elemhide: false,
    badfilter: false,
    unsupported: false,
  };
  if (!optionString) return opts;
  for (const raw of optionString.split(",")) {
    const opt = raw.trim();
    if (!opt) continue;
    const negated = opt.startsWith("~");
    const name = negated ? opt.slice(1) : opt;
    const eq = name.indexOf("=");
    const key = eq >= 0 ? name.slice(0, eq) : name;
    const value = eq >= 0 ? name.slice(eq + 1) : null;
    if (TYPE_ALIASES[key]) {
      if (negated) opts.notTypes.add(TYPE_ALIASES[key]);
      else {
        if (!opts.types) opts.types = new Set();
        opts.types.add(TYPE_ALIASES[key]);
      }
    } else if (key === "third-party" || key === "3p") {
      opts.thirdParty = !negated;
    } else if (key === "first-party" || key === "1p") {
      opts.thirdParty = negated;
    } else if (key === "domain" && value) {
      const include = [];
      const exclude = [];
      for (const d of value.split("|")) {
        if (d.startsWith("~")) exclude.push(d.slice(1).toLowerCase());
        else if (d) include.push(d.toLowerCase());
      }
      opts.domains = { include, exclude };
    } else if (key === "important") {
      opts.important = true;
    } else if (key === "generichide") {
      opts.generichide = true;
    } else if (key === "elemhide" || key === "ehide") {
      opts.elemhide = true;
    } else if (key === "badfilter") {
      opts.badfilter = true;
    } else if (
      key === "popup" || key === "redirect" || key === "redirect-rule" ||
      key === "csp" || key === "removeparam" || key === "rewrite" ||
      key === "generichide" || key === "specifichide" || key === "match-case" ||
      key === "denyallow" || key === "from" || key === "to" || key === "all"
    ) {
      // Known but not implemented: treat redirect/csp/removeparam as plain
      // block (close enough), match-case ignored.
      if (key === "redirect" || key === "csp") opts.unsupported = false;
    } else {
      // Unknown option: safest is to skip the rule entirely.
      opts.unsupported = true;
    }
  }
  return opts;
}

class FilterEngine {
  constructor() {
    this.blockIndex = new Map(); // token -> [rule]
    this.allowIndex = new Map();
    this.genericCosmetic = []; // selectors
    this.cosmeticByDomain = new Map(); // domain -> [selector]
    this.cosmeticExceptions = new Map(); // domain -> Set(selector)
    this.generichideDomains = new Set();
    this.elemhideDomains = new Set();
    this.ruleCount = 0;
    this.unsupportedCount = 0;
    this.badfilters = new Set();
  }

  addList(text) {
    const lines = text.split("\n");
    // First pass: collect badfilters so they can disable their target rules.
    for (const line of lines) {
      const trimmed = line.trim();
      if (trimmed.includes("$badfilter")) {
        this.badfilters.add(trimmed.replace(/,?badfilter/, "").replace(/\$$/, ""));
      }
    }
    for (const rawLine of lines) {
      const line = rawLine.trim();
      if (!line || line.startsWith("!") || line.startsWith("[")) continue;
      if (this.badfilters.has(line)) continue;
      try {
        this.addRule(line);
      } catch (e) {
        this.unsupportedCount++;
      }
    }
  }

  addRule(line) {
    // Cosmetic rules: [domains]##selector / #@# exception / #$# style (skip)
    const cosmeticMatch = line.match(/^([^#]*)#(@|#|\$#|\?#)(.+)$/);
    if (cosmeticMatch && !line.startsWith("||") && !line.startsWith("|")) {
      const [, domainPart, kind, selector] = cosmeticMatch;
      if (kind === "$#" || kind === "?#") {
        this.unsupportedCount++; // style/procedural rules not implemented
        return;
      }
      if (selector.includes(":has-text") || selector.includes(":contains") ||
          selector.includes(":xpath") || selector.includes(":matches-css")) {
        this.unsupportedCount++; // procedural cosmetic not implemented
        return;
      }
      const domains = domainPart
        ? domainPart.split(",").map((d) => d.trim().toLowerCase()).filter(Boolean)
        : [];
      const positive = domains.filter((d) => !d.startsWith("~"));
      const negative = domains.filter((d) => d.startsWith("~")).map((d) => d.slice(1));
      if (kind === "@") {
        for (const d of positive.length ? positive : ["*"]) {
          if (!this.cosmeticExceptions.has(d)) this.cosmeticExceptions.set(d, new Set());
          this.cosmeticExceptions.get(d).add(selector);
        }
        this.ruleCount++;
        return;
      }
      if (!positive.length) {
        this.genericCosmetic.push(selector);
        for (const d of negative) {
          if (!this.cosmeticExceptions.has(d)) this.cosmeticExceptions.set(d, new Set());
          this.cosmeticExceptions.get(d).add(selector);
        }
      } else {
        for (const d of positive) {
          if (!this.cosmeticByDomain.has(d)) this.cosmeticByDomain.set(d, []);
          this.cosmeticByDomain.get(d).push(selector);
        }
      }
      this.ruleCount++;
      return;
    }

    // Network rules
    let exception = false;
    let body = line;
    if (body.startsWith("@@")) {
      exception = true;
      body = body.slice(2);
    }
    let pattern = body;
    let options = null;
    const dollar = body.lastIndexOf("$");
    if (dollar > 0) {
      pattern = body.slice(0, dollar);
      options = parseOptions(body.slice(dollar + 1));
    } else {
      options = parseOptions(null);
    }
    if (options.unsupported || options.badfilter) {
      this.unsupportedCount++;
      return;
    }
    if (options.generichide || options.elemhide) {
      // @@||domain^$generichide style exceptions
      const m = pattern.match(/^\|\|([^/^]+)\^?$/);
      if (m) {
        if (options.generichide) this.generichideDomains.add(m[1].toLowerCase());
        if (options.elemhide) this.elemhideDomains.add(m[1].toLowerCase());
        this.ruleCount++;
        return;
      }
    }
    const regex = patternToRegExp(pattern);
    if (!regex) {
      this.unsupportedCount++;
      return;
    }
    const token = indexToken(pattern);
    // Fast path: ||domain^ rules can be rejected by a suffix check on the
    // request host without running the regex.
    let anchorDomain = null;
    const anchorMatch = pattern.match(/^\|\|([a-z0-9.-]+)(?:\^|\/|:|$)/i);
    if (anchorMatch && anchorMatch[1].includes(".")) {
      anchorDomain = anchorMatch[1].toLowerCase();
    }
    const rule = { regex, options, exception, pattern, anchorDomain };
    const index = exception ? this.allowIndex : this.blockIndex;
    const key = token || "*";
    if (!index.has(key)) index.set(key, []);
    index.get(key).push(rule);
    this.ruleCount++;
  }

  candidates(index, url) {
    const out = [];
    const tokens = new Set(
      url.toLowerCase().split(/[^a-z0-9]+/).filter((t) => t.length >= 3)
    );
    for (const token of tokens) {
      const rules = index.get(token);
      if (rules) out.push(...rules);
    }
    const star = index.get("*");
    if (star) out.push(...star);
    return out;
  }

  ruleMatches(rule, url, type, pageHost, requestHost) {
    if (rule.anchorDomain && !isSubdomain(requestHost, rule.anchorDomain)) {
      return false;
    }
    const opts = rule.options;
    if (opts.types && !opts.types.has(type)) return false;
    if (opts.notTypes.has(type)) return false;
    if (opts.thirdParty !== null) {
      const thirdParty = pageHost && requestHost
        ? registrableDomain(pageHost) !== registrableDomain(requestHost)
        : false;
      if (opts.thirdParty !== thirdParty) return false;
    }
    if (opts.domains && pageHost) {
      const { include, exclude } = opts.domains;
      if (exclude.some((d) => isSubdomain(pageHost, d))) return false;
      if (include.length && !include.some((d) => isSubdomain(pageHost, d))) return false;
    }
    return rule.regex.test(url);
  }

  /** Returns "block" | "allow" | null. */
  match(url, type, pageHost) {
    const requestHost = hostOf(url);
    let blocked = null;
    for (const rule of this.candidates(this.blockIndex, url)) {
      if (this.ruleMatches(rule, url, type, pageHost, requestHost)) {
        blocked = rule;
        if (rule.options.important) return "block";
        break;
      }
    }
    if (!blocked) return null;
    for (const rule of this.candidates(this.allowIndex, url)) {
      if (this.ruleMatches(rule, url, type, pageHost, requestHost)) return "allow";
    }
    return "block";
  }

  cosmeticFor(host) {
    if (!host) return { selectors: [], generic: [] };
    if ([...this.elemhideDomains].some((d) => isSubdomain(host, d))) {
      return { selectors: [], generic: [] };
    }
    const specific = [];
    let h = host;
    while (h.includes(".")) {
      const list = this.cosmeticByDomain.get(h);
      if (list) specific.push(...list);
      h = h.slice(h.indexOf(".") + 1);
    }
    const exceptions = new Set();
    h = host;
    while (h.includes(".")) {
      const set = this.cosmeticExceptions.get(h);
      if (set) set.forEach((s) => exceptions.add(s));
      h = h.slice(h.indexOf(".") + 1);
    }
    const starExceptions = this.cosmeticExceptions.get("*");
    if (starExceptions) starExceptions.forEach((s) => exceptions.add(s));
    const generichide = [...this.generichideDomains].some((d) => isSubdomain(host, d));
    return {
      selectors: specific.filter((s) => !exceptions.has(s)),
      generic: generichide
        ? []
        : this.genericCosmetic.filter((s) => !exceptions.has(s)),
    };
  }
}

function registrableDomain(host) {
  const parts = host.split(".");
  if (parts.length <= 2) return host;
  // Approximation (no public-suffix list): last two labels, three for
  // common second-level suffixes like co.uk / com.eg.
  const sld = parts[parts.length - 2];
  if (sld.length <= 3 && parts[parts.length - 1].length === 2) {
    return parts.slice(-3).join(".");
  }
  return parts.slice(-2).join(".");
}

// ---------------------------------------------------------------------------
// List loading / updating
// ---------------------------------------------------------------------------

async function fetchBundledList(def) {
  const url = browser.runtime.getURL(def.bundled);
  const response = await fetch(url);
  if (!response.ok) throw new Error("bundled list fetch failed: " + response.status);
  if (typeof DecompressionStream !== "undefined") {
    const stream = response.body.pipeThrough(new DecompressionStream("gzip"));
    return await new Response(stream).text();
  }
  // Very old engine without DecompressionStream: the gzipped bytes are
  // unusable; report empty so the update path can fetch plain text.
  throw new Error("DecompressionStream unavailable");
}

function parseListVersion(text) {
  const m = text.match(/^!\s*Version:\s*(\S+)/m);
  return m ? m[1] : "";
}

async function loadLists() {
  const next = new FilterEngine();
  for (const [key, def] of Object.entries(LIST_DEFS)) {
    if (!settings.listsEnabled[key]) continue;
    let text = null;
    let source = "bundled";
    try {
      const stored = await idbGet("list:" + key);
      if (stored && stored.text) {
        text = stored.text;
        source = "updated";
        listsMeta[key] = {
          version: stored.version || parseListVersion(text),
          updatedAt: stored.updatedAt || 0,
          source,
        };
      }
    } catch (e) { /* IndexedDB unavailable: fall back to bundled */ }
    if (!text) {
      try {
        text = await fetchBundledList(def);
        listsMeta[key] = {
          version: parseListVersion(text),
          updatedAt: 0,
          source,
        };
      } catch (e) {
        listsMeta[key] = { version: "", updatedAt: 0, source: "missing", error: String(e) };
        continue;
      }
    }
    const before = next.ruleCount;
    next.addList(text);
    listsMeta[key].ruleCount = next.ruleCount - before;
  }
  engine = next;
}

async function updateLists(force) {
  const results = {};
  for (const [key, def] of Object.entries(LIST_DEFS)) {
    const meta = listsMeta[key] || {};
    if (!force && meta.updatedAt && Date.now() - meta.updatedAt < UPDATE_INTERVAL_MS) {
      results[key] = "fresh";
      continue;
    }
    try {
      const response = await fetch(def.updateUrl, { cache: "no-cache" });
      if (!response.ok) throw new Error("HTTP " + response.status);
      const text = await response.text();
      if (!text.includes("[Adblock") && !text.includes("! Title:")) {
        throw new Error("unexpected list content");
      }
      await idbPut("list:" + key, {
        text,
        version: parseListVersion(text),
        updatedAt: Date.now(),
      });
      results[key] = "updated";
    } catch (e) {
      results[key] = "error: " + String((e && e.message) || e);
    }
  }
  await loadLists();
  return results;
}

// ---------------------------------------------------------------------------
// Settings / stats persistence
// ---------------------------------------------------------------------------

async function loadState() {
  try {
    const stored = await browser.storage.local.get(["settings", "stats"]);
    if (stored.settings) {
      settings = Object.assign(
        JSON.parse(JSON.stringify(DEFAULT_SETTINGS)),
        stored.settings
      );
      settings.listsEnabled = Object.assign(
        { easylist: true, easyprivacy: true },
        stored.settings.listsEnabled || {}
      );
      settings.privacyPrefs = Object.assign(
        {},
        DEFAULT_SETTINGS.privacyPrefs,
        stored.settings.privacyPrefs || {}
      );
      settings.proxy = Object.assign(
        {},
        DEFAULT_SETTINGS.proxy,
        stored.settings.proxy || {}
      );
    }
    if (stored.stats) {
      stats = Object.assign(stats, stored.stats);
      stats.dataSaver = Object.assign(
        { blockedRequests: 0, deferred: 0, estimatedSavedBytes: 0, byKind: {} },
        stored.stats.dataSaver || {}
      );
    }
  } catch (e) { /* defaults */ }
}

let saveTimer = null;
function saveState() {
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    browser.storage.local.set({ settings, stats }).catch(() => {});
  }, 500);
}

function recordBlocked(pageHost, category) {
  stats.totalBlocked++;
  if (pageHost) stats.byHost[pageHost] = (stats.byHost[pageHost] || 0) + 1;
  saveState();
  sendNative({ type: "blocked", host: pageHost || "", category });
}

function recordDataSaver(pageHost, kind, deferred) {
  if (!stats.dataSaver) {
    stats.dataSaver = { blockedRequests: 0, deferred: 0, estimatedSavedBytes: 0, byKind: {} };
  }
  const estimate = DATA_SAVER_ESTIMATES[kind] || DATA_SAVER_ESTIMATES.other;
  if (deferred) stats.dataSaver.deferred++;
  else stats.dataSaver.blockedRequests++;
  stats.dataSaver.estimatedSavedBytes += estimate;
  stats.dataSaver.byKind[kind] = (stats.dataSaver.byKind[kind] || 0) + 1;
  saveState();
  sendNative({
    type: "dataSaver",
    host: pageHost || "",
    kind,
    deferred: !!deferred,
    estimatedSavedBytes: estimate,
    totalEstimatedSavedBytes: stats.dataSaver.estimatedSavedBytes,
    blockedRequests: stats.dataSaver.blockedRequests,
    deferredCount: stats.dataSaver.deferred,
  });
}

// ---------------------------------------------------------------------------
// Tracking-parameter stripping + HTTPS upgrade
// ---------------------------------------------------------------------------

const TRACKING_PARAMS = new Set([
  "fbclid", "gclid", "dclid", "gclsrc", "msclkid", "mc_eid", "mc_cid",
  "igshid", "igsh", "_ga", "_gl", "yclid", "twclid", "ttclid", "li_fat_id",
  "vero_id", "vero_conv", "wickedid", "oly_anon_id", "oly_enc_id",
  "__s", "rb_clickid", "s_cid", "mkt_tok", "trk", "trkCampaign",
  "hsa_acc", "hsa_cam", "hsa_grp", "hsa_ad", "hsa_src", "hsa_tgt",
  "hsa_kw", "hsa_mt", "hsa_net", "hsa_ver", "gad_source", "gbraid",
  "wbraid", "srsltid", "ef_id", "zanpid", "irclickid", "irgwc",
]);

function stripTrackingParams(urlString) {
  try {
    const url = new URL(urlString);
    let changed = false;
    for (const key of [...url.searchParams.keys()]) {
      const lower = key.toLowerCase();
      if (
        lower.startsWith("utm_") ||
        lower.startsWith("pk_") ||
        lower.startsWith("mtm_") ||
        TRACKING_PARAMS.has(lower)
      ) {
        url.searchParams.delete(key);
        changed = true;
      }
    }
    return changed ? url.toString() : null;
  } catch (e) {
    return null;
  }
}

function httpsUpgradeUrl(urlString) {
  try {
    const url = new URL(urlString);
    if (url.protocol !== "http:") return null;
    const host = url.hostname.toLowerCase();
    if (
      host === "localhost" || host.endsWith(".local") || host.endsWith(".onion") ||
      /^\d+\.\d+\.\d+\.\d+$/.test(host) || host.includes(":")
    ) {
      return null;
    }
    url.protocol = "https:";
    return url.toString();
  } catch (e) {
    return null;
  }
}

// ---------------------------------------------------------------------------
// webRequest: network blocking, upgrades, stripping, aggressive mode
// ---------------------------------------------------------------------------

browser.webRequest.onBeforeRequest.addListener(
  (details) => {
    const url = details.url;
    if (!/^https?:/i.test(url)) return {};
    const pageHost = hostOf(details.documentUrl || details.originUrl || url);
    const rule = siteRuleFor(pageHost);
    if (rule && rule.shieldOff) return {};

    // HTTPS upgrade + tracking-parameter stripping on navigations.
    if (details.type === "main_frame" || details.type === "sub_frame") {
      let target = url;
      if (settings.stripQuery) {
        target = stripTrackingParams(target) || target;
      }
      if (settings.httpsUpgrade) {
        target = httpsUpgradeUrl(target) || target;
      }
      if (target !== url) return { redirectUrl: target };
    }

    // Per-site: scripts off.
    if (rule && rule.scripts === false && details.type === "script") {
      recordBlocked(pageHost, "site-rule");
      return { cancel: true };
    }

    // Data saver. Strict blocks image/media/font requests outright. Lite
    // blocks media until the user actually taps a player (content script
    // sends userMediaGesture, opening a 10-minute window for that host);
    // lite image deferral happens in the content script (lazy loading).
    const dataSaverMode = rule && rule.dataSaverOff ? "off" : settings.dataSaverMode;
    if (dataSaverMode === "strict") {
      const kind = details.type === "image" ? "image"
        : details.type === "media" ? "media"
        : details.type === "font" ? "font" : null;
      const isFavicon = kind === "image" && /favicon/i.test(url);
      if (kind && !isFavicon) {
        recordDataSaver(pageHost, kind, false);
        return { cancel: true };
      }
    } else if (dataSaverMode === "lite" && details.type === "media") {
      if (!(mediaAllowUntil[pageHost] > Date.now())) {
        recordDataSaver(pageHost, "media", true);
        return { cancel: true };
      }
    }

    // Aggressive mode: block third-party scripts/frames/xhr outright
    // (exceptions in the lists still win via engine.match === "allow").
    const aggressive = settings.aggressive || (rule && rule.aggressive);
    const requestHost = hostOf(url);
    const thirdParty = pageHost && requestHost &&
      registrableDomain(pageHost) !== registrableDomain(requestHost);
    if (
      aggressive && thirdParty &&
      (details.type === "script" || details.type === "sub_frame" ||
        details.type === "xmlhttprequest" || details.type === "websocket")
    ) {
      if (!engine || engine.match(url, details.type, pageHost) !== "allow") {
        recordBlocked(pageHost, "aggressive");
        return { cancel: true };
      }
    }

    if (engine && details.type !== "main_frame") {
      const verdict = engine.match(url, details.type, pageHost);
      if (verdict === "block") {
        recordBlocked(pageHost, "filter");
        return { cancel: true };
      }
    }
    return {};
  },
  { urls: ["<all_urls>"] },
  ["blocking"]
);

browser.webRequest.onBeforeSendHeaders.addListener(
  (details) => {
    const pageHost = hostOf(details.documentUrl || details.originUrl || details.url);
    const rule = siteRuleFor(pageHost);
    if (rule && rule.shieldOff) return {};
    const headers = details.requestHeaders || [];
    let changed = false;
    if (settings.gpc) {
      if (!headers.some((h) => h.name.toLowerCase() === "sec-gpc")) {
        headers.push({ name: "Sec-GPC", value: "1" });
        changed = true;
      }
    }
    const requestHost = hostOf(details.url);
    const thirdParty = pageHost && requestHost &&
      registrableDomain(pageHost) !== registrableDomain(requestHost);
    const aggressive = settings.aggressive || (rule && rule.aggressive);
    const blockCookies = (rule && rule.cookies === "block") ||
      (aggressive && thirdParty);
    if (blockCookies) {
      const before = headers.length;
      for (let i = headers.length - 1; i >= 0; i--) {
        if (headers[i].name.toLowerCase() === "cookie") headers.splice(i, 1);
      }
      if (headers.length !== before) changed = true;
    }
    if (aggressive && thirdParty) {
      // Trim Referer to origin only.
      for (const h of headers) {
        if (h.name.toLowerCase() === "referer") {
          try {
            h.value = new URL(h.value).origin + "/";
            changed = true;
          } catch (e) { /* keep */ }
        }
      }
    }
    return changed ? { requestHeaders: headers } : {};
  },
  { urls: ["<all_urls>"] },
  ["blocking", "requestHeaders"]
);

browser.webRequest.onHeadersReceived.addListener(
  (details) => {
    const pageHost = hostOf(details.documentUrl || details.originUrl || details.url);
    const rule = siteRuleFor(pageHost);
    if (!rule || rule.cookies !== "block") return {};
    const headers = (details.responseHeaders || []).filter(
      (h) => h.name.toLowerCase() !== "set-cookie"
    );
    return { responseHeaders: headers };
  },
  { urls: ["<all_urls>"] },
  ["blocking", "responseHeaders"]
);

// ---------------------------------------------------------------------------
// VPN proxy routing (browser.proxy.onRequest; browser.proxy.settings does
// not exist on GeckoView). Fail-closed: when enabled, the ONLY entry is
// the socks proxy — never a direct failover after it, or traffic would
// silently leak when the VPN core dies. The kill switch relies on this
// by pointing the proxy at a dead port (10809).
// ---------------------------------------------------------------------------

if (browser.proxy && browser.proxy.onRequest) {
  browser.proxy.onRequest.addListener(
    (details) => {
      const p = settings.proxy;
      if (!p || !p.enabled) return [{ type: "direct" }];
      // Loopback itself must never be proxied.
      try {
        const u = new URL(details.url);
        if (u.hostname === "127.0.0.1" || u.hostname === "localhost") {
          return [{ type: "direct" }];
        }
      } catch (e) { /* fall through to proxy */ }
      return [{
        type: "socks", // SOCKS5 in Firefox ProxyInfo
        host: p.host,
        port: p.port,
        proxyDNS: true, // DNS resolved by the SOCKS server
        failoverTimeout: 5,
      }];
    },
    { urls: ["<all_urls>"] }
  );
}

// ---------------------------------------------------------------------------
// Privacy preferences via browser.privacy (where the API exists).
// DoH has no extension API: it is applied natively via GeckoRuntimeSettings
// TRR settings in Kotlin. WebRTC / fingerprinting / GPC / HTTPS-only are
// real browser.privacy settings (verified in omni.ja privacy.json schema).
// ---------------------------------------------------------------------------

async function applyPrivacyPrefs(prefs) {
  const applied = {};
  const set = async (name, setting, value) => {
    try {
      if (setting && setting.set) {
        await setting.set({ value });
        applied[name] = true;
      } else {
        applied[name] = false;
      }
    } catch (e) {
      applied[name] = false;
    }
  };
  if (typeof prefs.webrtc === "boolean") {
    await set(
      "webrtc",
      browser.privacy && browser.privacy.network &&
        browser.privacy.network.peerConnectionEnabled,
      prefs.webrtc
    );
    if (!prefs.webrtc) {
      await set(
        "webrtcPolicy",
        browser.privacy && browser.privacy.network &&
          browser.privacy.network.webRTCIPHandlingPolicy,
        "disable_non_proxied_udp"
      );
    }
  }
  if (typeof prefs.resistFingerprint === "boolean") {
    await set(
      "resistFingerprint",
      browser.privacy && browser.privacy.websites &&
        browser.privacy.websites.resistFingerprinting,
      prefs.resistFingerprint
    );
  }
  if (typeof prefs.gpc === "boolean") {
    settings.gpc = prefs.gpc;
    await set(
      "gpc",
      browser.privacy && browser.privacy.network &&
        browser.privacy.network.globalPrivacyControl,
      prefs.gpc
    );
  }
  if (typeof prefs.httpsUpgrade === "boolean") {
    settings.httpsUpgrade = prefs.httpsUpgrade;
    await set(
      "httpsOnlyMode",
      browser.privacy && browser.privacy.network &&
        browser.privacy.network.httpsOnlyMode,
      prefs.httpsUpgrade ? "enabled" : "disabled"
    );
  }
  if (typeof prefs.stripQuery === "boolean") {
    settings.stripQuery = prefs.stripQuery;
    applied.stripQuery = true;
  }
  applied.doh = "native"; // applied in Kotlin via TRR runtime settings
  settings.privacyPrefs = Object.assign({}, settings.privacyPrefs, prefs);
  saveState();
  return applied;
}

// ---------------------------------------------------------------------------
// Commands from the app (native port) + content-script messages
// ---------------------------------------------------------------------------

async function activeTab() {
  const tabs = await browser.tabs.query({ active: true, currentWindow: true });
  if (tabs && tabs.length) return tabs[0];
  const all = await browser.tabs.query({ active: true });
  return all && all.length ? all[0] : null;
}

async function sendToActiveTab(message) {
  const tab = await activeTab();
  if (!tab) throw new Error("no active tab");
  return browser.tabs.sendMessage(tab.id, message);
}

function userscriptMatches(script, url) {
  if (!script.enabled) return false;
  const match = script.match || "*";
  if (match === "*" || match === "<all_urls>") return true;
  // Accept a host, a glob with *, or a full match pattern-ish string.
  const host = hostOf(url);
  if (!match.includes("/") && !match.includes("*")) {
    return isSubdomain(host, match.toLowerCase());
  }
  const regex = new RegExp(
    "^" + match.split("*").map(escapeRegExp).join(".*") + "$", "i"
  );
  return regex.test(url);
}

async function handleCommand(command, args) {
  switch (command) {
    case "getStats":
      return {
        totalBlocked: stats.totalBlocked,
        byHost: stats.byHost,
        since: stats.since,
        lists: listsMeta,
        engineRules: engine ? engine.ruleCount : 0,
        unsupportedRules: engine ? engine.unsupportedCount : 0,
        settings: {
          aggressive: settings.aggressive,
          listsEnabled: settings.listsEnabled,
          darkMode: settings.darkMode,
          gpc: settings.gpc,
          httpsUpgrade: settings.httpsUpgrade,
          stripQuery: settings.stripQuery,
          cookieBanners: settings.cookieBanners,
          dataSaverMode: settings.dataSaverMode,
          textReflow: settings.textReflow,
          autoplayDefault: settings.autoplayDefault,
          dataSaver: stats.dataSaver,
          siteRules: settings.siteRules,
          privacyPrefs: settings.privacyPrefs,
          proxy: settings.proxy,
        },
      };

    case "setSiteRule": {
      const host = (args.host || "").toLowerCase();
      if (!host) throw new Error("setSiteRule needs host");
      if (args.rule === null || args.clear) {
        delete settings.siteRules[host];
      } else {
        const incoming = Object.assign({}, args.rule || args);
        delete incoming.host;
        const merged = Object.assign({}, settings.siteRules[host] || {}, incoming);
        // Translate Dart's UI-shaped booleans into shield semantics.
        if ("enabled" in incoming) merged.shieldOff = !incoming.enabled;
        if ("cookies" in incoming && typeof incoming.cookies === "boolean") {
          merged.cookies = incoming.cookies ? "block" : "allow";
        }
        if ("scripts" in incoming && typeof incoming.scripts === "boolean") {
          merged.scripts = !incoming.scripts; // Dart: block scripts; shield: scripts allowed
        }
        if ("dark" in incoming) merged.darkMode = !!incoming.dark;
        settings.siteRules[host] = merged;
      }
      saveState();
      return { host, rule: settings.siteRules[host] || null };
    }

    case "setAggressive":
      settings.aggressive = !!args.enabled;
      saveState();
      return { aggressive: settings.aggressive };

    case "setListsEnabled": {
      settings.listsEnabled = Object.assign({}, settings.listsEnabled, args);
      saveState();
      await loadLists();
      return { listsEnabled: settings.listsEnabled, lists: listsMeta };
    }

    case "updateLists":
      return updateLists(true);

    case "setDarkMode":
      settings.darkMode = !!(args.enabled ?? args.dark);
      saveState();
      try { await sendToActiveTab({ type: "applyDarkMode", enabled: settings.darkMode }); }
      catch (e) { /* no content script yet */ }
      return { darkMode: settings.darkMode };

    case "setCookieBanners":
      settings.cookieBanners = !!args.enabled;
      saveState();
      return { cookieBanners: settings.cookieBanners };

    case "zapElement": {
      if (args.selector) {
        return sendToActiveTab({ type: "zapSelector", selector: args.selector });
      }
      return sendToActiveTab({ type: "zapPick" });
    }

    case "setUserscripts":
      settings.userscripts = Array.isArray(args.userscripts)
        ? args.userscripts
        : Array.isArray(args.scripts)
          ? args.scripts
          : [];
      saveState();
      return { count: settings.userscripts.length };

    case "setCustomCss":
      settings.customCss = args.css || "";
      saveState();
      try { await sendToActiveTab({ type: "applyCustomCss", css: settings.customCss }); }
      catch (e) { /* ignore */ }
      return { ok: true };

    case "fillForm":
      return sendToActiveTab({
        type: "fillForm",
        username: args.username || "",
        password: args.password || "",
      });

    case "setPrivacyPrefs":
      return applyPrivacyPrefs(args);

    case "eval": {
      const tab = await activeTab();
      if (!tab) throw new Error("no active tab");
      const code = args.code || "";
      // Wrap so the result is always a JSON string (SPEC: evalActive -> String?).
      const wrapped =
        "(function(){try{var __r=eval(" + JSON.stringify(code) + ");" +
        "return JSON.stringify(__r===undefined?null:__r);}catch(e){" +
        "return JSON.stringify({error:String(e&&e.message||e)});}})()";
      const results = await browser.tabs.executeScript(tab.id, { code: wrapped });
      const value = results && results.length ? results[0] : null;
      return value === undefined ? null : value;
    }

    case "getSiteInfo": {
      const host = (args.host || "").toLowerCase();
      return {
        host,
        rule: siteRuleFor(host),
        blocked: stats.byHost[host] || 0,
      };
    }

    case "setDataSaver":
      settings.dataSaverMode = ["off", "lite", "strict"].includes(args.mode)
        ? args.mode : "off";
      saveState();
      return { mode: settings.dataSaverMode, dataSaver: stats.dataSaver };

    case "getDataSaverStats":
      return { mode: settings.dataSaverMode, dataSaver: stats.dataSaver };

    case "setTextReflow":
      settings.textReflow = !!args.enabled;
      saveState();
      try {
        await sendToActiveTab({ type: "applyTextReflow", enabled: settings.textReflow });
      } catch (e) { /* no content script yet */ }
      return { textReflow: settings.textReflow };

    case "setAutoplayDefault":
      settings.autoplayDefault = !!args.allowed;
      saveState();
      return { autoplayDefault: settings.autoplayDefault };

    case "mediaControl": {
      const tabs = await browser.tabs.query({});
      const tab = tabs.find((t) => t.url === args.url) ||
        tabs.find((t) => hostOf(t.url) === hostOf(args.url || ""));
      if (!tab) throw new Error("media tab not found");
      const action = args.action === "play" ? "play" : "pause";
      await browser.tabs.executeScript(tab.id, {
        code: "(()=>{const v=document.querySelector('video,audio');" +
          "if(!v)return false; if('" + action + "'==='play'){v.play();}else{v.pause();}" +
          "return true;})()",
      });
      return { ok: true, action };
    }

    case "scanMedia":
      return sendToActiveTab({ type: "scanMedia" });

    case "evalTab": {
      const tabs = await browser.tabs.query({});
      const tab = tabs.find((t) => t.url === args.url) ||
        tabs.find((t) => hostOf(t.url) === hostOf(args.url || ""));
      if (!tab) throw new Error("tab not found");
      const wrapped =
        "(function(){try{var __r=eval(" + JSON.stringify(args.code || "") + ");" +
        "return JSON.stringify(__r===undefined?null:__r);}catch(e){" +
        "return JSON.stringify({error:String(e&&e.message||e)});}})()";
      const results = await browser.tabs.executeScript(tab.id, { code: wrapped });
      return results && results.length ? results[0] : null;
    }

    case "setProxy": {
      settings.proxy = {
        enabled: !!args.enabled,
        host: args.host || "127.0.0.1",
        port: args.port || 10808,
      };
      saveState();
      return { ok: true, proxy: settings.proxy };
    }

    case "clearStats":
      stats = { totalBlocked: 0, byHost: {}, since: Date.now() };
      saveState();
      return { ok: true };

    default:
      throw new Error("unknown shield command: " + command);
  }
}

browser.runtime.onMessage.addListener((message, sender) => {
  if (!message || !message.type) return undefined;
  const pageUrl = (sender && sender.tab && sender.tab.url) || message.url || "";
  const host = hostOf(pageUrl);
  switch (message.type) {
    case "getPageConfig": {
      const rule = siteRuleFor(host);
      const cosmetic = engine && !(rule && rule.shieldOff)
        ? engine.cosmeticFor(host)
        : { selectors: [], generic: [] };
      return Promise.resolve({
        host,
        shieldOff: !!(rule && rule.shieldOff),
        darkMode: settings.darkMode || !!(rule && (rule.darkMode || rule.dark)),
        dataSaverMode: rule && rule.dataSaverOff ? "off" : settings.dataSaverMode,
        textReflow: !!settings.textReflow,
        autoplayAllowed: rule && typeof rule.autoplay === "boolean"
          ? rule.autoplay : !!settings.autoplayDefault,
        gpc: settings.gpc,
        cookieBanners: settings.cookieBanners &&
          !(rule && rule.cookies === "allow"),
        cosmeticSelectors: cosmetic.selectors,
        genericSelectors: cosmetic.generic,
        zapSelectors: settings.zapRules[host] || [],
        customCss: settings.customCss,
        userscripts: settings.userscripts
          .filter((s) => userscriptMatches(s, pageUrl))
          .map((s) => ({ name: s.name, code: s.code })),
      });
    }
    case "mediaDetected":
      sendNative({
        type: "mediaDetected",
        url: pageUrl,
        items: message.items || [],
      });
      return undefined;
    case "loginForm":
      sendNative({
        type: "loginForm",
        url: pageUrl,
        host,
        username: message.username || "",
        password: message.password || "",
      });
      return undefined;
    case "zapRule": {
      if (host && message.selector) {
        if (!settings.zapRules[host]) settings.zapRules[host] = [];
        if (!settings.zapRules[host].includes(message.selector)) {
          settings.zapRules[host].push(message.selector);
        }
        saveState();
      }
      return Promise.resolve({ ok: true });
    }
    case "userMediaGesture":
      if (host) mediaAllowUntil[host] = Date.now() + 10 * 60 * 1000;
      return Promise.resolve({ ok: true });
    case "dataSaverDeferred":
      recordDataSaver(host, message.kind || "image", true);
      return undefined;
    case "cosmeticBlocked":
      recordBlocked(host, "cosmetic");
      return undefined;
    default:
      return undefined;
  }
});

// ---------------------------------------------------------------------------
// Boot
// ---------------------------------------------------------------------------

(async function boot() {
  await loadState();
  await loadLists();
  connectNative();
  // Refresh lists in the background if stale; bundled lists already work.
  updateLists(false).catch(() => {});
  try {
    browser.alarms.create("netline-list-update", { periodInMinutes: 24 * 60 });
    browser.alarms.onAlarm.addListener((alarm) => {
      if (alarm.name === "netline-list-update") updateLists(false).catch(() => {});
    });
  } catch (e) { /* alarms optional */ }
})();
