# Ai-Ai Browser

A minimalist, chromeless macOS browser with an aye-aye as its mascot. Built in Swift on WKWebView, AppKit and SwiftUI. No tab bar, no toolbar clutter, no menus you never open. The address bar is the whole UI.

![Ai-Ai Browser](docs/screenshot.png)

## Ideas it is built on

- **Minimise decisions, not capability.** One shortcut (Cmd+B) toggles the chrome. One address bar does everything: URLs, search, find, commands, AI.
- **Forgetting is the default.** Every tab is private. All site data lives in memory and evaporates when the tab closes. `/remember` is the only way a site keeps you signed in, and each remembered site gets its own isolated on-disk container, so one site's cookies never follow you to another.
- **Tabs rot.** Leave a tab unused for 20 minutes and it quietly closes itself. Remembered sites and paused tabs are immune.
- **The AI is a seed, not glue.** Apple's on-device model (no network, no API key) answers questions about the page, runs small user-written skills, and can stand watch on remembered sites. The browser works fully without it.
- **Playful, never noisy.** Liquid Glass chrome, Dr. Mario suggestion pills, a pizza clock on rotting tabs, and the aye-aye peeking in when it has something for you.

## Everything is in the address bar

Type a URL, a search, or a command:

| Command | What it does |
|---|---|
| `/ai` | Ask the on-device AI about the current page, or pick a skill |
| `/skills` | View, edit and add AI skills (plain markdown files) |
| `/remember` `/forget` | Let this site keep you signed in, or wipe it |
| `/tabs` | The floating vertical tabs window |
| `/bookmarks` `/settings` `/help` | What they say |
| `/pause` `/resume` | Freeze or resume this tab's rot clock |
| `/mcp` | Configure MCP access (`ask`, `allow-all`, `public`, `off`) |
| `/antigravity` `/claude` | Summon a persistent companion chat linked to your desktop AI |

On an ultrawide window the browser splits into two panes on its own. Links clicked in one pane open in the other.

## Requirements

- **macOS 26** on Apple Silicon.
- **Apple Intelligence enabled** in System Settings if you want the `/ai` features. Everything else works without it. The on-device model only handles certain languages; the AI chip hides itself on pages it cannot read.

## Building

No Xcode project. One script compiles and bundles the app:

```
./build.sh
```

The app is written to `~/Library/Caches/aiai-build/Ai-Ai Browser.app`. Drag it to /Applications.

The build is ad-hoc signed. There is no notarization, so build it yourself rather than passing binaries around. Downloads made through the browser are quarantined normally.

## Privacy model, in short

With tab isolation on (the default):

- Non-remembered sites: ephemeral in-memory data store per tab. Nothing touches disk.
- Remembered sites: one persistent `WKWebsiteDataStore` container per site, holding its cookies, logins and IndexedDB. Deleted from disk on `/forget`.
- Clicking a link that leaves a remembered site opens a fresh tab in a fresh store, so a logged-in identity cannot ride along to the next site.
- The default store is purged of anything non-remembered at every launch and quit.

## MCP server

The app bundles a native `stdio` MCP bridge (`aiai-mcp`) that talks to Ai-Ai Browser over a `0600` user-only Unix socket — giving local MCP clients (Claude Desktop, Antigravity, etc.) tab management, DOM reading, element clicking/typing, and zero-permission background tab screenshots:

```json
{
  "mcpServers": {
    "aiai-browser": {
      "command": "/Applications/Ai-Ai Browser.app/Contents/MacOS/aiai-mcp"
    }
  }
}
```

- **Remembered-site gating:** By default (`Ask per site`), public tabs work silently while signed-in `/remember` sites raise an in-browser Liquid Glass banner (`Allow session` · `Always on <site>` · `Deny`). Switch globally in `/settings` or via `/mcp allow-all`, `/mcp public`, `/mcp off`.
- **Private sign-in handoff (`wait_for_human`):** When an agent hits an SSO/password/2FA wall, it hands the tab to you and blindfolds itself (blocking screenshots and DOM reads while you enter credentials) until you click **Continue**.
- **Two-way companion chat (`/antigravity`, `/claude`):** Type `/antigravity check what's going on in this page` or `/claude, help me with this…` to open a persistent chat drawer backed by your desktop AI (with all its skills and other MCP servers). Tuck or summon the chat anytime via the **Antigravity chat** / **Claude chat** pill in the address bar.

## License

MIT. See [LICENSE](LICENSE).
