"use strict";
/*
 * Netline Shield content script (document_start, all frames).
 * Cosmetic filtering, cookie-banner hiding, forced dark mode, GPC signal,
 * userscripts, custom CSS, element zapper, login-form detection/filling,
 * media detection, data-saver deferral, autoplay control and text reflow.
 * Page config comes from the background script.
 */
(function () {
  if (window.__netlineShield) return;
  window.__netlineShield = true;
  const isTop = window.top === window;

  // --- Global Privacy Control JS signal (header is set in background) ---
  try {
    Object.defineProperty(navigator, "globalPrivacyControl", {
      get: () => true,
      configurable: true,
    });
  } catch (e) { /* read-only in some contexts */ }

  const COOKIE_BANNER_SELECTORS = [
    "#onetrust-banner-sdk", "#onetrust-consent-sdk", ".onetrust-pc-dark-filter",
    "#CybotCookiebotDialog", "#CybotCookiebotDialogBodyUnderlay",
    ".qc-cmp2-container", "#qc-cmp2-container", ".qc-cmp-cleanslate",
    "#didomi-host", ".didomi-popup-container",
    ".osano-cm-window", ".osano-cm-dialog",
    "#cookie-notice", ".cookie-notice", "#cookieNotice", ".cookieNotice",
    "#cookie-banner", ".cookie-banner", "#cookieBanner", ".cookieBanner",
    "#cookie-consent", ".cookie-consent", "#cookieConsent", ".cookieConsent",
    "#gdpr-banner", ".gdpr-banner", "#gdpr-consent", ".gdpr-consent",
    "#consent-banner", ".consent-banner", "#consentBanner",
    "[id*='cookie-banner']", "[class*='cookie-banner']",
    "[id*='cookie-consent']", "[class*='cookie-consent']",
    "[id*='cookie-notice']", "[class*='cookie-notice']",
    "[id*='gdpr']", "[class*='gdpr']",
    ".cc-window", ".cc-banner", ".cc-overlay",
    "#truste-consent-track", ".truste_overlay", ".truste_box_overlay",
    "#evidon-banner", ".evidon-banner", "#_evidon_banner",
    ".sp-message-container", "div[id^='sp_message_container']",
    "#usercentrics-root", "#uc-center-container",
    ".klaro .cookie-notice", ".cmplz-cookiebanner", "#cmplz-cookiebanner-container",
    "#iubenda-cs-banner", ".iubenda-cs-container",
    "#axeptio_overlay", "#axeptio_main_button",
    ".fc-consent-root", ".fc-dialog-container",
    "#termly-code-snippet-support", ".termly-styles-root",
    "[aria-label*='cookie' i][role='dialog']",
    "[aria-label*='consent' i][role='dialog']",
    "[aria-label*='privacy' i][role='dialog']",
  ];

  let config = null;
  let styleElement = null;
  let darkStyleElement = null;
  let customCssElement = null;
  let reflowStyleElement = null;
  let dataSaverStyleElement = null;

  function ensureStyle(id) {
    let el = document.getElementById(id);
    if (!el) {
      el = document.createElement("style");
      el.id = id;
      (document.head || document.documentElement).appendChild(el);
    }
    return el;
  }

  function applyCosmetic() {
    if (!config || config.shieldOff) return;
    const selectors = [];
    if (config.cosmeticSelectors) selectors.push(...config.cosmeticSelectors);
    if (config.genericSelectors) selectors.push(...config.genericSelectors);
    if (config.zapSelectors) selectors.push(...config.zapSelectors);
    if (config.cookieBanners) selectors.push(...COOKIE_BANNER_SELECTORS);
    if (!selectors.length) return;
    styleElement = ensureStyle("netline-shield-cosmetic");
    // Chunk selectors so one invalid selector cannot kill the whole sheet:
    // invalid selectors in a comma list invalidate that rule only per chunk.
    const chunks = [];
    const CHUNK = 200;
    for (let i = 0; i < selectors.length; i += CHUNK) {
      chunks.push(
        selectors.slice(i, i + CHUNK).join(",\n") +
          " { display: none !important; visibility: hidden !important; }"
      );
    }
    styleElement.textContent = chunks.join("\n");
    // Restore scrolling that cookie banners often lock.
    const unlock = document.createElement("style");
    unlock.id = "netline-shield-unlock";
    unlock.textContent =
      "html,body{overflow:auto !important;position:static !important;}";
    if (config.cookieBanners && !document.getElementById(unlock.id)) {
      (document.head || document.documentElement).appendChild(unlock);
    }
  }

  function pageLooksDark() {
    try {
      const bg = getComputedStyle(document.body || document.documentElement)
        .backgroundColor;
      const m = bg.match(/rgba?\((\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?\)/);
      if (!m) return false;
      const alpha = m[4] === undefined ? 1 : parseFloat(m[4]);
      if (alpha === 0) return false;
      const luminance =
        (0.2126 * +m[1] + 0.7152 * +m[2] + 0.0722 * +m[3]) / 255;
      return luminance < 0.35;
    } catch (e) {
      return false;
    }
  }

  function applyDarkMode(enabled) {
    if (!enabled) {
      if (darkStyleElement) darkStyleElement.remove();
      darkStyleElement = null;
      return;
    }
    const apply = () => {
      if (pageLooksDark()) return; // already dark: leave it alone
      darkStyleElement = ensureStyle("netline-shield-dark");
      darkStyleElement.textContent = [
        "html{filter:invert(1) hue-rotate(180deg) !important;background:#fff !important;}",
        "img,video,canvas,picture,svg image,[style*='background-image']{filter:invert(1) hue-rotate(180deg) !important;}",
        ":root{color-scheme:dark !important;}",
      ].join("\n");
    };
    if (document.body) apply();
    else document.addEventListener("DOMContentLoaded", apply, { once: true });
  }

  function applyCustomCss(css) {
    if (!css) {
      if (customCssElement) customCssElement.remove();
      customCssElement = null;
      return;
    }
    customCssElement = ensureStyle("netline-shield-custom-css");
    customCssElement.textContent = css;
  }

  function runUserscripts(scripts) {
    for (const script of scripts || []) {
      try {
        // Inject into page context so userscripts see page globals.
        const el = document.createElement("script");
        el.textContent =
          "(function(){\n" + script.code + "\n})();";
        (document.head || document.documentElement).appendChild(el);
        el.remove();
      } catch (e) { /* broken userscript must not break the page */ }
    }
  }

  function applyTextReflow(enabled) {
    if (!enabled) {
      if (reflowStyleElement) reflowStyleElement.remove();
      reflowStyleElement = null;
      return;
    }
    reflowStyleElement = ensureStyle("netline-shield-reflow");
    reflowStyleElement.textContent = [
      "html,body{max-width:100vw !important;overflow-x:hidden !important;}",
      "body,p,li,td,th,span,div{overflow-wrap:break-word !important;word-break:break-word !important;}",
      "img,video,canvas,iframe,table{max-width:100% !important;height:auto !important;}",
      "pre,code{white-space:pre-wrap !important;overflow-wrap:anywhere !important;}",
      "table{display:block !important;overflow-x:auto !important;}",
    ].join("\n");
  }

  function smallestSrcsetCandidate(srcset) {
    const candidates = String(srcset || "")
      .split(",")
      .map((part) => part.trim().split(/\s+/))
      .filter((parts) => parts[0]);
    if (!candidates.length) return "";
    candidates.sort((a, b) => {
      const score = (parts) => {
        const descriptor = parts[1] || "";
        const n = parseFloat(descriptor);
        return Number.isFinite(n) ? n : 99999;
      };
      return score(a) - score(b);
    });
    return candidates[0][0];
  }

  function applyDataSaver() {
    if (!config || config.shieldOff) return;
    const mode = config.dataSaverMode || "off";
    if (mode === "off") return;
    if (mode === "strict") {
      dataSaverStyleElement = ensureStyle("netline-shield-data-saver");
      dataSaverStyleElement.textContent =
        "img,video,audio{outline:1px dashed rgba(127,127,127,.45) !important;" +
        "background:rgba(127,127,127,.08) !important;min-height:24px !important;}";
    }
    document.querySelectorAll("img").forEach((img) => {
      if (img.__netlineDataSaver) return;
      img.__netlineDataSaver = true;
      img.loading = "lazy";
      img.decoding = "async";
      if (mode === "lite" && img.srcset) {
        const smallest = smallestSrcsetCandidate(img.srcset);
        if (smallest) {
          img.removeAttribute("srcset");
          img.removeAttribute("sizes");
          if (!img.src || img.currentSrc !== smallest) img.src = smallest;
        }
      }
      browser.runtime
        .sendMessage({ type: "dataSaverDeferred", url: location.href, kind: "image" })
        .catch(() => {});
    });
    document.querySelectorAll("video, audio").forEach((media) => {
      media.removeAttribute("autoplay");
      media.autoplay = false;
      if (mode === "lite" || mode === "strict") media.preload = "none";
      if (!media.__netlineGesture) {
        media.__netlineGesture = true;
        const allow = () => {
          browser.runtime
            .sendMessage({ type: "userMediaGesture", url: location.href })
            .catch(() => {});
        };
        media.addEventListener("pointerdown", allow, true);
        media.addEventListener("click", allow, true);
        media.addEventListener("play", allow, true);
      }
    });
  }

  function applyAutoplayPolicy() {
    if (!config || config.autoplayAllowed) return;
    document.querySelectorAll("video, audio").forEach((media) => {
      media.removeAttribute("autoplay");
      media.autoplay = false;
      if (!media.paused && !media.__netlineUserPlayed) {
        try { media.pause(); } catch (e) { /* ignore */ }
      }
      if (!media.__netlineAutoplayGuard) {
        media.__netlineAutoplayGuard = true;
        media.addEventListener("pointerdown", () => {
          media.__netlineUserPlayed = true;
        }, true);
        media.addEventListener("play", () => {
          if (!media.__netlineUserPlayed) {
            try { media.pause(); } catch (e) { /* ignore */ }
          }
        }, true);
      }
    });
  }

  // --- Login form detection + filling ---
  function findLoginFields() {
    const password = document.querySelector(
      "input[type='password']:not([disabled])"
    );
    if (!password) return null;
    let username = null;
    const form = password.closest("form");
    const scope = form || document;
    username =
      scope.querySelector(
        "input[autocomplete='username'], input[type='email'], " +
          "input[name*='user' i], input[name*='email' i], input[id*='user' i], " +
          "input[id*='email' i], input[type='text']"
      ) || null;
    return { form, username, password };
  }

  let loginReported = "";
  function watchLoginForm() {
    if (!isTop) return;
    const fields = findLoginFields();
    if (!fields || !fields.form) return;
    if (fields.form.__netlineWatched) return;
    fields.form.__netlineWatched = true;
    fields.form.addEventListener(
      "submit",
      () => {
        const username = fields.username ? fields.username.value : "";
        const password = fields.password.value;
        if (!password) return;
        const key = location.hostname + "|" + username;
        if (key === loginReported) return;
        loginReported = key;
        browser.runtime
          .sendMessage({
            type: "loginForm",
            url: location.href,
            username,
            password,
          })
          .catch(() => {});
      },
      true
    );
  }

  function fillForm(username, password) {
    const fields = findLoginFields();
    if (!fields) return { ok: false, error: "no login form on this page" };
    const setValue = (input, value) => {
      if (!input || value === undefined) return;
      const setter = Object.getOwnPropertyDescriptor(
        window.HTMLInputElement.prototype,
        "value"
      ).set;
      setter.call(input, value);
      input.dispatchEvent(new Event("input", { bubbles: true }));
      input.dispatchEvent(new Event("change", { bubbles: true }));
    };
    setValue(fields.username, username);
    setValue(fields.password, password);
    return { ok: true };
  }

  // --- Media detection ---
  let mediaReported = new Set();
  const MEDIA_EXT = /\.(mp4|webm|mov|m4v|mkv|mp3|m4a|ogg|oga|opus|wav|flac|aac|m3u8|mpd)(\?|#|$)/i;
  function mediaKindFor(url, fallback) {
    const m = String(url || "").match(MEDIA_EXT);
    if (!m) return fallback || "video";
    const ext = m[1].toLowerCase();
    if (ext === "m3u8" || ext === "mpd") return "stream";
    if (["mp3", "m4a", "ogg", "oga", "opus", "wav", "flac", "aac"].includes(ext)) {
      return "audio";
    }
    return "video";
  }
  function detectMedia(force) {
    if (!isTop) return [];
    if (force) mediaReported = new Set();
    const items = [];
    const push = (url, kind, title) => {
      if (!url) return;
      try {
        const absolute = new URL(url, location.href).toString();
        if (!/^https?:/i.test(absolute) || mediaReported.has(absolute)) return;
        mediaReported.add(absolute);
        const resolvedKind = mediaKindFor(absolute, kind);
        items.push({
          url: absolute,
          kind: resolvedKind,
          title: title || document.title || "",
          downloadable: resolvedKind !== "stream" && MEDIA_EXT.test(absolute),
        });
      } catch (e) { /* ignore */ }
    };
    document.querySelectorAll("video, audio").forEach((el) => {
      const kind = el.tagName.toLowerCase() === "video" ? "video" : "audio";
      push(el.currentSrc || el.src, kind, el.title);
      el.querySelectorAll("source").forEach((s) => push(s.src, kind, el.title));
    });
    document
      .querySelectorAll(
        "meta[property='og:video'], meta[property='og:video:url'], " +
          "meta[property='og:audio'], meta[name='twitter:player:stream']"
      )
      .forEach((meta) => {
        const kind = (meta.getAttribute("property") || "").includes("audio")
          ? "audio"
          : "video";
        push(meta.getAttribute("content"), kind, document.title);
      });
    document.querySelectorAll("a[href]").forEach((a) => {
      if (MEDIA_EXT.test(a.href)) {
        push(a.href, mediaKindFor(a.href), (a.textContent || "").trim() || document.title);
      }
    });
    try {
      performance.getEntriesByType("resource").forEach((entry) => {
        if (MEDIA_EXT.test(entry.name)) {
          push(entry.name, mediaKindFor(entry.name), document.title);
        }
      });
    } catch (e) { /* performance timeline unavailable */ }
    if (items.length) {
      browser.runtime
        .sendMessage({ type: "mediaDetected", url: location.href, items })
        .catch(() => {});
    }
    return items;
  }

  // --- Element zapper ---
  function selectorFor(el) {
    if (el.id) return "#" + CSS.escape(el.id);
    const parts = [];
    let node = el;
    while (node && node.nodeType === 1 && parts.length < 5) {
      let part = node.tagName.toLowerCase();
      if (node.classList && node.classList.length) {
        part +=
          "." +
          [...node.classList]
            .slice(0, 3)
            .map((c) => CSS.escape(c))
            .join(".");
      }
      const parent = node.parentElement;
      if (parent) {
        const siblings = [...parent.children].filter(
          (c) => c.tagName === node.tagName
        );
        if (siblings.length > 1) {
          part += ":nth-of-type(" + (siblings.indexOf(node) + 1) + ")";
        }
      }
      parts.unshift(part);
      node = parent;
      if (node && node.id) {
        parts.unshift("#" + CSS.escape(node.id));
        break;
      }
    }
    return parts.join(" > ");
  }

  let zapCleanup = null;
  function startZapper() {
    if (zapCleanup) zapCleanup();
    let highlighted = null;
    const previousOutline = new WeakMap();
    const onMove = (event) => {
      const el = document.elementFromPoint(event.clientX, event.clientY);
      if (!el || el === highlighted) return;
      if (highlighted) {
        highlighted.style.outline = previousOutline.get(highlighted) || "";
      }
      highlighted = el;
      previousOutline.set(el, el.style.outline || "");
      el.style.outline = "3px solid #e53935";
    };
    const onClick = (event) => {
      event.preventDefault();
      event.stopPropagation();
      const el = highlighted || event.target;
      const selector = selectorFor(el);
      el.style.display = "none";
      browser.runtime
        .sendMessage({ type: "zapRule", url: location.href, selector })
        .catch(() => {});
      cleanup();
    };
    const onKey = (event) => {
      if (event.key === "Escape") cleanup();
    };
    function cleanup() {
      document.removeEventListener("mousemove", onMove, true);
      document.removeEventListener("click", onClick, true);
      document.removeEventListener("keydown", onKey, true);
      if (highlighted) {
        highlighted.style.outline = previousOutline.get(highlighted) || "";
      }
      zapCleanup = null;
    }
    zapCleanup = cleanup;
    document.addEventListener("mousemove", onMove, true);
    document.addEventListener("click", onClick, true);
    document.addEventListener("keydown", onKey, true);
    return { ok: true, picking: true };
  }

  // --- Messages from background ---
  browser.runtime.onMessage.addListener((message) => {
    if (!message || !message.type) return undefined;
    switch (message.type) {
      case "zapPick":
        return Promise.resolve(startZapper());
      case "zapSelector": {
        let count = 0;
        document.querySelectorAll(message.selector).forEach((el) => {
          el.style.display = "none";
          count++;
        });
        browser.runtime
          .sendMessage({
            type: "zapRule",
            url: location.href,
            selector: message.selector,
          })
          .catch(() => {});
        return Promise.resolve({ ok: true, removed: count });
      }
      case "fillForm":
        return Promise.resolve(fillForm(message.username, message.password));
      case "applyDarkMode":
        applyDarkMode(!!message.enabled);
        return Promise.resolve({ ok: true });
      case "applyCustomCss":
        applyCustomCss(message.css || "");
        return Promise.resolve({ ok: true });
      case "applyTextReflow":
        if (config) config.textReflow = !!message.enabled;
        applyTextReflow(!!message.enabled);
        return Promise.resolve({ ok: true });
      case "scanMedia": {
        const items = detectMedia(true);
        return Promise.resolve({ ok: true, items });
      }
      default:
        return undefined;
    }
  });

  // --- Boot: fetch config, apply everything, watch for late content ---
  browser.runtime
    .sendMessage({ type: "getPageConfig", url: location.href })
    .then((cfg) => {
      config = cfg || {};
      if (config.shieldOff) return;
      if (!config.gpc) {
        try {
          Object.defineProperty(navigator, "globalPrivacyControl", {
            get: () => false,
            configurable: true,
          });
        } catch (e) { /* ignore */ }
      }
      applyCosmetic();
      applyDarkMode(!!config.darkMode);
      applyCustomCss(config.customCss || "");
      applyTextReflow(!!config.textReflow);
      const onReady = () => {
        applyCosmetic();
        applyDataSaver();
        applyAutoplayPolicy();
        watchLoginForm();
        detectMedia();
        runUserscripts(config.userscripts);
      };
      if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", onReady, { once: true });
      } else {
        onReady();
      }
      let mutationTimer = null;
      const observer = new MutationObserver(() => {
        clearTimeout(mutationTimer);
        mutationTimer = setTimeout(() => {
          applyDataSaver();
          applyAutoplayPolicy();
          watchLoginForm();
          detectMedia();
        }, 800);
      });
      const startObserving = () => {
        if (document.documentElement) {
          observer.observe(document.documentElement, {
            childList: true,
            subtree: true,
          });
        }
      };
      if (document.documentElement) startObserving();
      else document.addEventListener("DOMContentLoaded", startObserving, { once: true });
      setTimeout(() => observer.disconnect(), 60000);
    })
    .catch(() => {});
})();
