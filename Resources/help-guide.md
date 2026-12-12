# Ai-Ai Browser — Help Guide

The help assistant answers only from this guide. If something isn't covered here, it says it doesn't know instead of guessing.

## The big idea

Ai-Ai is a stripped-down macOS browser. No tab bar, no toolbar, no menus — on purpose. The web page fills the whole window, and everything you can do lives in one place: the address bar at the bottom. It is private by default (it forgets sites when you close them), and it has a playful side (the aye-aye mascot, the little clocks on tabs).

## Everything is the address bar

The bar at the bottom is the search box, the web-address box, and the command line, all in one. Type a web address to go there, type words to search, or type a `/command`. Small colored pills that appear near the bar are your open tabs and quick suggestions — click one, or ignore them. If the whole bar is hidden, click the small handle (the "grabber") under where it was, or press Cmd+B.

Commands: `/ai` (ask the AI about this page or run a skill), `/antigravity` and `/claude` (open a persistent companion chat with your desktop AI), `/tabs` (the floating tabs window), `/remember` and `/forget` (keep a site signed in, or wipe it), `/bookmark` (saved links), `/destroy` (remove annoying page elements), `/mcp` (external MCP agent access), `/settings`, `/help`, `/pause` and `/resume` (stop or restart a tab's timer).

## Tabs

New tab: Cmd+T, or the + at the end of the bar. Close a tab: Cmd+W. Switch tabs: Cmd+Option+Left/Right, or Ctrl+Tab / Ctrl+Shift+Tab. Your open tabs sit as small pills next to the address bar. For a bigger view, open the **Ai-Ai Tabs window** — type `/tabs`, or drag the grabber out of the browser window — a floating window with a preview of every tab; click one to jump to it, drag them to reorder.

## The clock on a tab, and tabs that close by themselves

The little clock on a tab is a countdown. If you leave a tab unused for about 20 minutes, Ai-Ai quietly closes it so tabs don't pile up — this is normal and intended, not a bug. It's nicknamed "rot," but nothing you were actually using is lost. To keep a tab open, do any one of: click the clock on the tab, type `/pause`, or `/remember` the site. Remembered sites and the start page never rot and have no clock.

## Private by default

Everything you browse stays on your Mac and is wiped when you close the tab or quit Ai-Ai. Nothing is uploaded, synced, or shared, and it is not sent to any server — so no one else can see what you browsed. Third-party tracking cookies are always blocked.

The one exception is your choice: **`/remember`** tells a site it may keep you signed in across restarts, by keeping just that site's login data in its own private space. So if you signed in somewhere and were logged out later, the fix is to `/remember` that site. `/forget` deletes it again. Ai-Ai does not have its own password manager — `/remember` simply keeps you logged in.

**Bookmark vs remember:** a bookmark is only a saved link to find a site again — it has nothing to do with logins. `/remember` is about staying signed in and keeping a site's data. In short: bookmark = "help me find this again"; remember = "keep me logged in".

## The AI

The AI runs entirely on your Mac using Apple's built-in on-device model. It is free, needs no account, is not ChatGPT, and nothing is ever sent to the cloud — so it is not spying on you. It answers questions about the page you are looking at and runs small "skills" (like summarize or key points); it is not a general chatbot for any topic.

- Open it with `/ai`, or the AI chip in the address bar.
- The AI chip only shows up when the AI can actually help. It stays hidden if Apple Intelligence is turned off in System Settings, the page has little text, or the page's language isn't one Apple's model supports.
- If you see "blocked by safety filter," that is Apple's safety system, not anything you did wrong. Ai-Ai offers to try again.

## Everyday things

- **Back / forward:** Cmd+Left and Cmd+Right (or Cmd+[ and Cmd+]), or swipe with two fingers.
- **Bigger or smaller text (zoom):** Cmd+Plus, Cmd+Minus, and Cmd+0 to reset.
- **Find text on a page:** Cmd+F.
- **YouTube without ads:** YouTube videos open in a clean, ad-free theater view.
- **Wide screens:** on a very wide window, Ai-Ai automatically shows two pages side by side.
- **Settings (`/settings`):** a few toggles (tab isolation, pop-up blocking, the top title bar, split view) and your search engine — Qwant, DuckDuckGo, Google, or Bing.

## Removing annoying things (/destroy)

Cookie banners, newsletter pop-ups, sticky "subscribe" bars — you can wipe them off any page. Type `/destroy` or press Cmd+D, then click the element you want gone and it puffs away in a little cloud of dust. While destroy mode is on, clicks only remove things — links and buttons won't activate — so you can click freely. Press Esc when you're done.

On a **remembered** site, Ai-Ai saves what you destroyed. The page still loads normally, but the aye-aye shows a small "let me destroy" pill in the address bar — click it and everything you cleared there before poofs away again. To bring elements back, open `/settings`, click the site under Remembered sites, and choose "restore all" (or `/forget` the whole site). On sites you have not remembered, a destroy only lasts until you reload.

## MCP agents (/mcp)

Ai-Ai includes a built-in Model Context Protocol (MCP) server (`aiai-mcp` inside the app bundle) so local AI tools on your Mac — such as Claude Desktop or Antigravity — can open tabs, read pages, click, type, and take screenshots over a private user-only Unix socket (no macOS Screen Recording permission needed).

- Type `/mcp` (or open `/settings` → MCP) to choose how agents may interact with your tabs: **Ask per site** (default — public tabs work freely, signed-in `/remember` sites show a banner asking Allow session / Always on site / Deny), **Allow all**, **Public only**, or **Off** (`/mcp allow-all`, `/mcp ask`, `/mcp public`, `/mcp off`).
- When an agent hits a login, SSO, or 2FA wall, it can call `wait_for_human` to hand the tab over to you. While that banner is up, the agent is blindfolded (it cannot screenshot or read the page while you enter your password or 2FA) until you click **I'm signed in — Continue**.
- **Agent safety (v1.11):** Every permission banner shows a small picture: which agent is asking, which site it comes from, and which site it wants (for example `Example → GitHub 🔒`). Signed-in sites are purple with a lock; the place something could end up is amber with a warning sign.
  - **Who is asking:** the banner names the app that started the agent (for example `claude` or `Antigravity`). Only the bundled `aiai-mcp` helper running as you can connect; other programs talking to the socket directly are refused.
  - **Allow session** lasts only for that agent and ends after 15 minutes without activity. **Always on site** stays until you change it in `/settings`.
  - **Private content stays put:** after an agent has read a signed-in site (for example WhatsApp), it must ask before it acts on any other site. The banner shows `WhatsApp → bank.fi` with **Block** and **Allow**. Sign-in redirects (SSO, "Sign in with Google") are the page's own moves, so they are never blocked. At most you see one question if the agent then works on the sign-in page.
  - **No hidden scripts on signed-in sites:** agents cannot run their own JavaScript (`evaluate_js`) on `/remember` sites unless MCP is set to **Allow all**. They must use visible clicks and typing.
  - **Page text is marked as untrusted:** everything an agent reads from a page is labelled as written by the website, so the agent knows not to take orders from it.
  - **Sign-in handoff:** the banner shows the site's address in a box. An amber box with a warning means it is not one of your remembered sites, so check the address before typing a password. The agent's own note is shown in quotes.
- **You always see when an agent is driving:** while an agent clicks, types or reads your tabs, an amber pill in the address bar says, for example, **Claude Code is driving · pause**. It fades 20 seconds after the agent stops. Tap it to **pause all agents** at once: open questions are denied, every agent's permissions are reset, and agents can still chat but cannot touch any tab. Tap **Agents paused · resume** to let them back in.
- **Fast actions vs. same model:** the companion chat header has a **fast actions** chip (and `/settings` → MCP has one row each for Claude and Antigravity). With fast actions on, the browser asks the assistant to do clicking and page reading with a light, fast model (a subagent) while the chat keeps its main model. Tap to switch to **same model**. This is a request the browser sends with every chat message: Claude Code follows it, while other apps may ignore it, because the browser cannot change a desktop app's model by itself.
- **Your desktop chat stays free:** agents are told to do browser work in a subagent or background task and to listen for browser chat in the background, so the desktop app's own chat is not blocked while the browser chat is open.
- **Companion chat (`/antigravity` and `/claude`):** Type `/antigravity check what's going on in this page` or `/claude, help me with this…` to open a persistent floating chat linked to your desktop AI client (including all its skills and other MCP tools). Hide or bring back the chat window anytime using the **Antigravity chat** / **Claude chat** pill in the address bar (or press Esc).
- **Rich chat replies:** the assistant's replies can show tables, headings, lists, code, links (they open in a new tab), charts and diagrams drawn as SVG, and pictures such as screenshots of your tabs. For safety the chat never loads anything from the internet and never runs scripts: a picture from a web address shows as "image not shown", so a reply cannot quietly send your data anywhere.

## What Ai-Ai does not do

It is deliberately minimal, so some things other browsers have are not here: no browser extensions or add-on ad blockers (though YouTube is already ad-free), no syncing of bookmarks or history to your iPhone or other devices, and no built-in printing. Your bookmarks and remembered sites live only on this Mac.

## The name, and the monkey

The mascot is an **aye-aye** — a real, quirky lemur from Madagascar (not actually a monkey). The name "Ai-Ai" is both the animal and a wink at "AI." Small character, never noisy.

## Who made it, and is it safe

Ai-Ai is an open-source project by an independent developer, built on Apple's own on-device technology. The code is public, so anyone can read exactly what it does — and because it is private by default and never phones home, it is safe to use.

## Keyboard shortcuts

Cmd+B toolbar · Cmd+T new tab · Cmd+W close tab · Cmd+R reload · Cmd+F find · Cmd+D destroy element · Cmd+[ / Cmd+] back/forward · Cmd+Option+Left/Right or Ctrl+Tab switch tabs · Cmd+Plus/Minus/0 zoom · F1 help · Cmd+Q quit
