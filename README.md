<h1 align="center">OpenBubbles Web</h1>

<p align="center">
  A self-hosted iMessage inbox for desktop and mobile browsers.
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> &nbsp;·&nbsp;
  <a href="docs/layouts/README.md">Screenshot gallery</a> &nbsp;·&nbsp;
  <a href="#connect-another-device">Remote access</a> &nbsp;·&nbsp;
  <a href="docs/guide.md">User guide</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/layouts/conversation-desktop-dark.webp">
  <img src="docs/layouts/conversation-desktop-light.webp" width="100%" alt="OpenBubbles Web on desktop with pinned chats and a conversation about a trip to Big Sur">
</picture>

Run OpenBubbles on one **Linux x86-64** computer. Open the same inbox on your Chromebook, phone, or laptop. The host stays connected to Apple while your browser is closed. It needs to stay awake and online.

This unofficial client uses the [OpenBubbles native library](https://github.com/OpenBubbles/openbubbles-app). Each server handles one Apple Account. You don’t need to keep a separate OpenBubbles app or Mac relay running.

## On mobile

<p align="center">
  <a href="docs/layouts/inbox-mobile-dark.webp"><img width="32%" src="docs/layouts/inbox-mobile-dark.webp" alt="Mobile inbox with pinned contacts"></a>
  <a href="docs/layouts/group-chat-mobile-dark.webp"><img width="32%" src="docs/layouts/group-chat-mobile-dark.webp" alt="Group conversation with a shared postcard and heart reactions"></a>
  <a href="docs/layouts/effects-mobile-dark.webp"><img width="32%" src="docs/layouts/effects-mobile-dark.webp" alt="Confetti preview in Message Effects"></a>
</p>

[Browse all 60 screenshots](docs/layouts/README.md) · [Light mode](docs/layouts/conversation-mobile-light.webp) · [Dark mode](docs/layouts/conversation-mobile-dark.webp)

- **Messages** — Start chats, reply in threads, react with Tapbacks, and edit or undo recent sends.
- **Photos and effects** — Paste or drop images, record voice messages, and preview text, bubble, and screen effects.
- **Inbox** — Pin conversations, search older messages, customize portraits, and import available iCloud history and contacts.
- **FaceTime** — Start or answer calls from a chat. Video opens in Apple’s FaceTime window.

## Quick start

You’ll need a Linux x86-64 host with Git, curl, tar, unzip, and the SQLite shared library. Have your Apple Account and a [Mac Hardware Info code or OABS export](https://github.com/OpenBubbles/Mac-Hardware-Info) ready for activation.

```sh
git clone https://github.com/jscr3ator/openbubbles-web.git
cd openbubbles-web
./build.sh
./run.sh
```

1. Open [127.0.0.1:8741](http://127.0.0.1:8741) on the host. Enter the server key from `.obweb/access-key`.
2. Enter your hardware code or base64 OABS export. Sign in and complete Apple’s verification.
3. To import existing messages and contacts, open **Settings → Messages in iCloud → Sync Now**.

> [!IMPORTANT]
> Your host can read your messages. Keep `.obweb/` and the access key private. Anyone with the key or access to a signed-in browser can use your account. **Settings → Log Out** signs out that browser’s tabs while the server keeps receiving messages.

## Connect another device

For a Chromebook or phone, connect both devices to the same private Tailscale network. Run this on the host.

```sh
tailscale serve --bg http://127.0.0.1:8741
```

Open the **HTTPS address Tailscale prints** on the other device. If Chrome can’t find the host, check that Tailscale DNS is enabled. Enter the key once per browser profile and hostname. Sessions survive reloads and restarts.

[SSH forwarding and background service setup](docs/guide.md#running-the-host) · [How sessions work](docs/guide.md#privacy-and-sessions)

## Limits

iCloud history imports are one-way. Pins and local contact edits stay on your server. SMS forwarding, group membership changes, Apple Pay, and third-party iMessage apps are unsupported.

[User guide](docs/guide.md) · [Build and test](docs/guide.md#build-and-test) · [Credits](docs/guide.md#credits)
