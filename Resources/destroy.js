// destroy.js — "/destroy" mode: point at an annoying element (cookie frame,
// sticky banner, newsletter popup) and poof it into dust.
//
// The app arms this via evaluateJavaScript(AiAiDestroy.arm()). While armed, the
// element under the cursor is outlined; a click puffs it into smoke and hides
// it. Esc leaves the mode. Stays armed so you can clear several in a row.
//
// First slice: no persistence yet — this just hides for the current view.
// (We hide rather than delete so a future "restore" in Settings is possible.)

(function () {
  "use strict";

  const NS = "__aiai_destroy";
  if (window.AiAiDestroy && window.AiAiDestroy.__v === 1) return;

  let armed = false;
  let hovered = null;
  let box = null;   // the hover outline overlay
  let hint = null;  // the "destroy mode" banner

  function ensureStyle() {
    if (document.getElementById(NS + "_css")) return;
    const s = document.createElement("style");
    s.id = NS + "_css";
    s.textContent = `
      .${NS}_box { position: fixed; z-index: 2147483644; pointer-events: none;
        border: 2px dashed rgba(220,50,50,.9); background: rgba(220,50,50,.10);
        border-radius: 6px; transition: all .04s linear; }
      .${NS}_hint { position: fixed; left: 50%; bottom: 26px; transform: translateX(-50%);
        z-index: 2147483646; pointer-events: none; background: #111; color: #fff;
        border-radius: 999px; padding: 8px 16px; font: 500 13px -apple-system, system-ui, sans-serif;
        box-shadow: 0 6px 24px rgba(0,0,0,.35); }
      .${NS}_puff { position: fixed; z-index: 2147483645; pointer-events: none;
        border-radius: 50%; background: radial-gradient(circle, rgba(160,160,165,.85), rgba(160,160,165,0) 70%);
        animation: ${NS}_puff 620ms ease-out forwards; }
      @keyframes ${NS}_puff {
        0%   { opacity: .75; transform: translate(0,0) scale(.5); }
        100% { opacity: 0;   transform: translate(var(--dx), var(--dy)) scale(2.3); }
      }
      html.${NS}_on, html.${NS}_on * { cursor: crosshair !important; }
    `;
    document.head.appendChild(s);
  }

  function skip(el) {
    return !el || el === document.body || el === document.documentElement ||
           el.classList.contains(NS + "_box") || el.classList.contains(NS + "_hint") ||
           el.classList.contains(NS + "_puff");
  }

  function moveBox(el) {
    if (!box) { box = document.createElement("div"); box.className = NS + "_box"; document.body.appendChild(box); }
    const r = el.getBoundingClientRect();
    box.style.left = r.left + "px"; box.style.top = r.top + "px";
    box.style.width = r.width + "px"; box.style.height = r.height + "px";
    box.style.display = "block";
  }

  function onMove(e) {
    if (!armed) return;
    const el = document.elementFromPoint(e.clientX, e.clientY);
    if (skip(el)) { if (box) box.style.display = "none"; hovered = null; return; }
    if (el !== hovered) { hovered = el; moveBox(el); }
  }

  // --- persistence: a single stylesheet of hidden selectors --------------
  // Hiding via CSS (not removing nodes) means re-renders and later-injected
  // popups matching the selector stay hidden too, and it's reversible.
  const hidden = new Set();
  let sheet = null;
  function rebuildSheet() {
    if (!hidden.size) { if (sheet) { sheet.remove(); sheet = null; } return; }
    if (!sheet) {
      sheet = document.createElement("style");
      sheet.id = NS + "_hide";
      (document.head || document.documentElement).appendChild(sheet);
    }
    sheet.textContent = [...hidden].map((s) => s + "{display:none!important}").join("\n");
  }
  function addHide(sel) { hidden.add(sel); rebuildSheet(); }

  // A best-effort stable selector: an id if present, else a structural path.
  function cssPath(el) {
    if (!el || el.nodeType !== 1) return "";
    if (el.id) return "#" + CSS.escape(el.id);
    const parts = [];
    let node = el;
    while (node && node.nodeType === 1 && node !== document.body && node !== document.documentElement) {
      if (node.id) { parts.unshift("#" + CSS.escape(node.id)); break; }
      let n = 1, sib = node;
      while ((sib = sib.previousElementSibling)) { if (sib.tagName === node.tagName) n++; }
      parts.unshift(node.tagName.toLowerCase() + ":nth-of-type(" + n + ")");
      node = node.parentElement;
    }
    return parts.join(" > ");
  }

  function report(sel) {
    try { window.webkit.messageHandlers.aiaiDestroy.postMessage(sel); } catch (e) {}
  }

  // Turn an element to dust, then hide it (via the stylesheet if we have a
  // selector, so it stays hidden; otherwise just this node).
  function poof(el, sel) {
    ensureStyle(); // so the smoke animates even when armed mode never ran (the pill)
    const r = el.getBoundingClientRect();
    const n = Math.max(8, Math.min(28, Math.round((r.width * r.height) / 3500)));
    for (let i = 0; i < n; i++) {
      const p = document.createElement("div");
      p.className = NS + "_puff";
      const size = 16 + Math.random() * 26;
      p.style.width = p.style.height = size + "px";
      p.style.left = (r.left + Math.random() * r.width - size / 2) + "px";
      p.style.top = (r.top + Math.random() * r.height - size / 2) + "px";
      p.style.setProperty("--dx", (Math.random() * 60 - 30) + "px");
      p.style.setProperty("--dy", (-40 - Math.random() * 70) + "px");
      document.body.appendChild(p);
      setTimeout(() => p.remove(), 700);
    }
    el.style.transition = "opacity .34s ease, filter .34s ease, transform .34s ease";
    el.style.opacity = "0";
    el.style.filter = "blur(6px)";
    el.style.transform = "scale(.92)";
    // Hide only after the animation, so the poof is visible (a display:none
    // stylesheet rule would otherwise snap it away instantly).
    setTimeout(() => { if (sel) addHide(sel); else el.style.display = "none"; }, 340);
  }

  // Fire on pointerdown (before any click/navigation) and swallow the event so
  // links and buttons don't activate while you're clearing the page.
  function onDown(e) {
    if (!armed) return;
    e.preventDefault(); e.stopPropagation();
    if (e.stopImmediatePropagation) e.stopImmediatePropagation();
    const el = hovered || document.elementFromPoint(e.clientX, e.clientY);
    if (skip(el)) return;
    if (box) box.style.display = "none";
    hovered = null;
    const sel = cssPath(el);
    poof(el, sel);
    if (sel) report(sel); // the app persists this for remembered sites
  }

  function onKey(e) { if (armed && e.key === "Escape") { e.stopPropagation(); disarm(); } }

  // While armed, swallow every other interaction so the page cannot react — no
  // navigations, no button presses, no form submits. Purely click-to-destroy.
  const BLOCK = ["click", "mousedown", "mouseup", "auxclick", "dblclick",
                 "contextmenu", "submit", "pointerup", "touchstart", "touchend"];
  function swallow(e) {
    if (!armed) return;
    e.preventDefault(); e.stopPropagation();
    if (e.stopImmediatePropagation) e.stopImmediatePropagation();
  }

  function arm() {
    if (armed) return;
    armed = true;
    ensureStyle();
    document.documentElement.classList.add(NS + "_on");
    document.addEventListener("mousemove", onMove, true);
    document.addEventListener("pointerdown", onDown, true);
    document.addEventListener("keydown", onKey, true);
    BLOCK.forEach((ev) => document.addEventListener(ev, swallow, { capture: true, passive: false }));
    hint = document.createElement("div");
    hint.className = NS + "_hint";
    hint.textContent = "🐒 destroy mode — click anything to poof it · Esc to stop";
    document.body.appendChild(hint);
  }

  function disarm() {
    armed = false; hovered = null;
    document.documentElement.classList.remove(NS + "_on");
    document.removeEventListener("mousemove", onMove, true);
    document.removeEventListener("pointerdown", onDown, true);
    document.removeEventListener("keydown", onKey, true);
    BLOCK.forEach((ev) => document.removeEventListener(ev, swallow, true));
    if (box) { box.remove(); box = null; }
    if (hint) { hint.remove(); hint = null; }
  }

  // destroyAll(): the pill calls this to re-clear a remembered site's saved
  // selectors on demand — poofing each match, so it's a visible batch cleanup.
  function destroyAll(list) {
    (list || []).forEach((sel) => {
      let nodes;
      try { nodes = document.querySelectorAll(sel); } catch (e) { return; }
      nodes.forEach((el) => { if (!skip(el)) poof(el, sel); });
    });
  }

  window.AiAiDestroy = { __v: 1, arm, disarm, destroyAll, get armed() { return armed; } };
})();
