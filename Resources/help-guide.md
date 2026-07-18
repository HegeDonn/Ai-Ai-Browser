# Ai-Ai Browser — Help Guide

This is the knowledge the in-app help assistant answers from. If a question is
not covered here, the assistant says it doesn't know rather than guessing.

---

## What's new

Newest first. When asked "what's new" or "what changed", summarize from here.

- **v1.4 — Detachable chrome.** The address bar can be dragged out of the browser window and into the Ai-Ai Tabs window, so the browser window shows nothing but the page. The top title bar is off by default now.
- **v1.3 — Split-view fixes** for links and address-bar loads showing the right page in each pane.
- **v1.2 — Security and privacy hardening**, and a free language check so the AI chip only appears on pages the model can actually read.
- **v1.1 — Proactive AI chip** with four states (available, ready, paused, hidden) and always-on skills.
- **v1.0 — Per-site private containers** and the Skills feature.

---

## What Ai-Ai is

A minimalist macOS browser. There is no tab bar, no toolbar, no menus you never open. The web page fills the whole window. Everything you can do lives in the address bar at the bottom. It is private by default: sites are forgotten when you close their tab unless you tell Ai-Ai to remember them.

## Why Ai-Ai works the way it does

The ideas behind the design, so the choices make sense:

- **Minimise decisions, not capability.** Most browsers bury power in menus and settings. Ai-Ai puts everything in one place — the address bar — so there is little to learn and nothing to hunt for.
- **Forgetting is the default.** Normal browsers remember everything about you forever unless you go clean it up. Ai-Ai flips that: it forgets everything by default, and remembering is a deliberate command (`/remember`). Privacy is the starting point, not a mode you switch on.
- **Why tabs rot.** Open tabs pile up and you never close them. Ai-Ai lets unused tabs quietly close themselves, so you don't have to be a tab janitor. Anything you care about, you remember or pause.
- **Why the AI is on-device.** The AI runs on your Mac, never in the cloud, so your browsing is never sent anywhere. It is meant to be a helpful seed, not the whole point — the browser works fully without it.
- **Playful, never noisy.** The aye-aye mascot, the little clocks and pills — small character, but it never nags or interrupts.

## Bookmark vs Remember (they are different)

New users often confuse these. They do different things:

- **A bookmark** is just a saved link so you can find a site again. It has nothing to do with privacy or logins. Use `/bookmark`.
- **Remember** (`/remember`) is about privacy and staying signed in. It tells Ai-Ai to keep this site's cookies and login on disk, in its own private container, so you are still signed in after a restart. Without it, the site is wiped when you close the tab. Use it for sites you log into (email, social, your bank). `/forget` undoes it and deletes the data.

In short: bookmark = "help me find this again"; remember = "keep me signed in and keep this site's data".

---

## The address bar

The bar at the bottom is the whole interface. Type into it to:
- go to a web address (e.g. `yle.fi`),
- search (anything that isn't a URL is sent to your search engine),
- run a command (anything starting with `/`).

Clicking the bar selects the whole address so you can type over it immediately.

### Commands

- `/ai` — ask the on-device AI about the current page, or pick a skill.
- `/skills` — view, edit and add AI skills.
- `/remember` — let the current site keep you signed in across restarts.
- `/forget` — wipe the current site's saved data.
- `/tabs` — open the floating Ai-Ai Tabs window.
- `/bookmark` or `/bookmarks` — your bookmarks.
- `/settings` — the browser's settings.
- `/help` — this help.
- `/pause` — stop the current tab from auto-closing (rotting).
- `/resume` — let the current tab rot again.

---

## Privacy

Ai-Ai is private by default. With tab isolation on (the default):
- A normal site's data (cookies, history, storage) lives only in memory and vanishes when you close the tab. Nothing is written to disk.
- `/remember` gives a site its own private on-disk container so it keeps your login and data across restarts. Each remembered site is isolated from every other.
- `/forget` deletes that site's container from disk.
- Clicking a link that leaves a remembered site opens a fresh tab, so a logged-in site's cookies never follow you elsewhere.
- Everything not remembered is wiped at launch and quit.

Remembering a site does not grant it pop-ups; pop-ups are blocked by default.

---

## Tabs

- **New tab:** Cmd+T. **Close tab:** Cmd+W. **Next/previous tab:** Ctrl+Tab / Ctrl+Shift+Tab.
- **The timer / clock on a tab (tab rot).** The little pizza-slice clock on a tab is a countdown timer. A tab you leave unused for 20 minutes quietly closes itself, so open tabs don't pile up and you never have to tidy them — that is why the timer is there. There are three ways to stop a tab's timer: click the clock on the tab, type `/pause`, or `/remember` the site — remembered sites (and the start page) never rot and show no clock. `/resume` starts a paused timer again.
- **The Ai-Ai Tabs window:** a floating window showing a preview card of every tab. Click a card to jump to it. Drag cards to reorder. It follows you between Spaces. There are two ways to open it: type `/tabs`, or drag the grabber (the little handle under the address bar) out of the browser window (see "The grabber" below).

---

## Split view (ultrawide)

When the window is very wide, Ai-Ai splits into two side-by-side panes automatically. A link clicked in one pane opens in the other. You can turn this off or change the width threshold in `/settings`. Drag tab cards in the Ai-Ai Tabs window to change which sites are paired.

---

## The AI

The AI runs entirely on your Mac using Apple's on-device model. No cloud, no API key. It needs Apple Intelligence turned on in System Settings. It only handles languages Apple's model supports, so on some pages it stays hidden.

- **Ask about a page:** `/ai`, then type a question. The answer appears in a small card.
- **Skills:** small reusable instructions (like "summarize" or "key points"). Open the palette with `/ai` or the AI chip, pick a skill, then press Return.
- **`/skills`:** view, edit, add or delete skills. Skills are plain markdown files stored in Application Support.
- **Always-on skills:** on a remembered site, pick a skill and choose "always on this site". It then runs in the background each time you open that page.
- **The AI chip** (in the address bar) has states: "AI available" (click to open the palette), "<skill> ready" (a background result is waiting — click to see it), and "AI paused" (a background run was blocked — click to check). It hides when the AI can't help the page.
- **Safety blocks:** Apple's on-device model refuses some content. When it does, Ai-Ai says so plainly and offers to retry without the flagged words. This is Apple's filter, not Ai-Ai's.

---

## The grabber, and detaching the address bar (v1.4)

Under the address bar is a small handle called the **grabber** (some people call it the hinge or pill). You can:

- **Click it** to slide the address bar down out of the way, and click again to bring it back.
- **Drag it out of the browser window.** This opens the Ai-Ai Tabs window (if it isn't already open) and moves the whole address bar into that window, leaving the browser window showing only the page. So dragging the grabber out is a second way to open the Ai-Ai Tabs window. Click the grabber inside the tabs window to send the bar back to the browser.

The top title bar is off by default and can be turned on in `/settings`.

---

## Settings (`/settings`)

- Isolate tabs from each other (private-by-default; on).
- Block pop-up windows (on).
- Warn about fraudulent websites (on).
- Top title bar (off by default).
- Ultrawide split view and its width threshold.
- Search engine (Qwant, DuckDuckGo, Google, Bing).

---

## Keyboard shortcuts

- Cmd+B — show/hide the toolbar and focus the address bar.
- Cmd+T — new tab. Cmd+W — close tab. Cmd+R — reload.
- Cmd+F — find in page.
- Ctrl+Tab / Ctrl+Shift+Tab — next / previous tab.
- Cmd+Option+Left/Right — back / forward (or swipe).
- Cmd+Plus / Cmd+Minus / Cmd+0 — zoom in / out / reset.
- F1 — toggle help. Cmd+Q — quit.
