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

**Run one server. Open your inbox from any of your devices.** Choose a Windows PC, Mac, or Linux computer that can stay awake and online. Your phone, Chromebook, and other computers only need a browser and a connection to that server.

## On mobile

<p align="center">
  <a href="docs/layouts/inbox-mobile-dark.webp"><img width="32%" src="docs/layouts/inbox-mobile-dark.webp" alt="Mobile inbox with pinned contacts"></a>
  <a href="docs/layouts/group-chat-mobile-dark.webp"><img width="32%" src="docs/layouts/group-chat-mobile-dark.webp" alt="Group conversation with a shared postcard and heart reactions"></a>
  <a href="docs/layouts/effects-mobile-dark.webp"><img width="32%" src="docs/layouts/effects-mobile-dark.webp" alt="Confetti preview in Message Effects"></a>
</p>

[Browse all 60 screenshots](docs/layouts/README.md) · [Light mode](docs/layouts/conversation-mobile-light.webp) · [Dark mode](docs/layouts/conversation-mobile-dark.webp)

<details>
<summary><strong>What’s included</strong></summary>

This unofficial client uses the [OpenBubbles native library](https://github.com/OpenBubbles/openbubbles-app). Each server handles one Apple Account. You don’t need to keep a separate OpenBubbles app or Mac relay running.

- **Messages** — Start chats, reply in threads, react with Tapbacks, and edit or undo recent sends.
- **Photos and effects** — Paste or drop images, record voice messages, and preview text, bubble, and screen effects.
- **Inbox** — Pin conversations, search older messages, customize portraits, and import available iCloud history and contacts.
- **[Notifications](docs/guide.md#notifications)** — Get message and FaceTime alerts while a signed-in tab is in the background. Names and previews stay hidden by default.
- **FaceTime** — Start or answer calls from a chat. Video opens in Apple’s FaceTime window.

</details>

## Quick start

**Already have a server?** [Connect another device](#connect-another-device). Skip installation.

**First time?** Have your Apple Account and a [Mac Hardware Info code or OABS export](https://github.com/OpenBubbles/Mac-Hardware-Info) ready. Activation needs that code even on Windows and Linux.

### Download a desktop launcher

[**Windows x64 · EXE**](https://github.com/jscr3ator/openbubbles-web/releases/download/v0.2.0-preview.3/OpenBubbles-Web-Windows.exe) &nbsp; · &nbsp; [**Windows ARM64 · EXE**](https://github.com/jscr3ator/openbubbles-web/releases/download/v0.2.0-preview.3/OpenBubbles-Web-Windows-ARM64.exe) &nbsp; · &nbsp; [**Mac · ZIP**](https://github.com/jscr3ator/openbubbles-web/releases/download/v0.2.0-preview.3/OpenBubbles-Web-Mac.zip) &nbsp; · &nbsp; [Checksums](https://github.com/jscr3ator/openbubbles-web/releases/tag/v0.2.0-preview.3)

These unsigned previews bundle the server. They still need testing on Windows and macOS. Your OS may block them. [Setup details and alternatives](docs/guide.md#desktop-launchers)

- **Windows** — Choose ARM64 for Snapdragon PCs or x64 for Intel and AMD. Open the EXE. Approve WSL 2 and Ubuntu setup if prompted. You may need to restart, create an Ubuntu user, then reopen the EXE.
- **Mac** — Unzip, open **OpenBubbles Web**, and click **Install**. The app downloads a private Linux VM. Apple silicon also needs Rosetta.

When your browser opens, press **Y** in the Windows window or choose **Show Key** on Mac. [Sign in](#sign-in).
Leave the launcher running. Reopen it after restarting your computer.

<details>
<summary><strong>Linux or Windows with WSL 2 · command-line install</strong></summary>

Paste this into a terminal on **x86-64 or ARM64 Linux** or Ubuntu in WSL 2. The installer runs as your regular user. ARM64 downloads about 65 MB of verified compatibility files on first use to run the x86-64 messaging library through QEMU.

```sh
file=$(mktemp) && curl -fL https://github.com/jscr3ator/openbubbles-web/releases/latest/download/OpenBubbles-Web.sh -o "$file" && bash "$file"
```

Press **Y** to show your private key, then open [your inbox](http://127.0.0.1:8741) and [sign in](#sign-in). Keep the terminal open. To restart, run `~/.local/share/openbubbles-web/start`.

**Windows setup, Linux requirements, and updates**

On Windows without WSL, open PowerShell as administrator, run `wsl --install -d Ubuntu`, restart if prompted, then open Ubuntu and create your Linux user. Run the command above **inside Ubuntu**. WSL 2 and Windows localhost forwarding must be enabled.

Use Ubuntu 22.04 or newer, or [check Linux requirements and update steps](docs/guide.md#prebuilt-installer). [Installer tests passed on x86-64 and ARM64 Linux](https://github.com/jscr3ator/openbubbles-web/actions/runs/48943424832). Windows with WSL 2 and live Apple delivery on ARM64 still need testing.

[Download manually or check SHA256SUMS](https://github.com/jscr3ator/openbubbles-web/releases/latest)

</details>

<details>
<summary><strong>Mac and Windows with Docker Desktop</strong></summary>

1. Install [Docker Desktop](https://www.docker.com/products/docker-desktop/) and wait for it to start. On Windows, use Linux containers.
2. [Download the ZIP](https://github.com/jscr3ator/openbubbles-web/archive/refs/heads/main.zip) and extract the whole folder.
3. Double-click **Start-Windows.cmd** on Windows or **Start-Mac.command** on Mac. The first build needs internet and can take several minutes.
4. When the browser opens, return to the launcher and press **Y** to see your private key. [Finish signing in](#sign-in).

Keep Docker running. Windows and Mac launchers still need testing on real devices.

Docker runs the Linux x86-64 library internally. The container has been tested on Linux x86-64. Apple silicon Macs need amd64 emulation.

[Launcher help, port conflicts, updates, and storage](docs/guide.md#docker-desktop)

</details>

<details>
<summary><strong>Linux with amd64 Docker support</strong></summary>

The container requires amd64 support or configured amd64 emulation. On ARM64, the command-line installer above handles emulation automatically. Install Docker Engine and the Compose plugin. [Download the ZIP](https://github.com/jscr3ator/openbubbles-web/archive/refs/heads/main.zip), extract it, and run these commands in the extracted folder.

```sh
docker compose up --build --detach --wait
docker compose exec -T inbox cat /data/access-key
```

Open [the local inbox](http://127.0.0.1:8741) or use [SSH forwarding](docs/guide.md#remote-access) for a remote server. Keep the printed key private.

</details>

<details>
<summary><strong>Build from source on Linux x86-64</strong></summary>

Install Git, curl, tar, unzip, and `libsqlite3.so.0` (`libsqlite3-0` on Debian or Ubuntu). Then run these commands.

```sh
git clone https://github.com/jscr3ator/openbubbles-web.git
cd openbubbles-web
./build.sh
./run.sh
```

Open [127.0.0.1:8741](http://127.0.0.1:8741) on the host. Your key is in `.obweb/access-key`.

</details>

### Sign in

1. Enter your server key in the browser.
2. Enter your hardware code or base64 OABS export. Sign in and complete Apple’s verification.
3. To import existing messages and contacts, open **Settings → Messages in iCloud → Sync Now**.

> [!IMPORTANT]
> Your host can read your messages. Protect the access key and the Docker data volume or local `.obweb/` folder. Anyone with the key or access to a signed-in browser can use your account.

## More options

<a name="connect-another-device"></a>
<details>
<summary><strong>Connect another device</strong></summary>

On the host, open **Settings → Connect another device** for instructions using your current port.

1. Install [Tailscale](https://tailscale.com/download) on the host and the other device. Sign in to the same private network.
2. On the host, paste the command from Settings into Terminal or PowerShell. With the default port it looks like this.

   ```sh
   tailscale serve --bg http://127.0.0.1:8741
   ```

3. Open the **HTTPS address Tailscale prints** on the other device and enter the server key. Bookmark that address. Sessions survive reloads and restarts.

If Chrome can’t find the host, enable Tailscale DNS. Keep port 8741 private. You don’t need router port forwarding.

[SSH forwarding and background service setup](docs/guide.md#running-the-host)

</details>

<details>
<summary><strong>Browser sessions and logout</strong></summary>

**Settings → Log Out** signs out all tabs in this browser. Other devices stay signed in and the server keeps receiving messages.

[Session expiry and key rotation](docs/guide.md#privacy-and-sessions)

</details>

<a name="limits"></a>
<details>
<summary><strong>Limits and unsupported features</strong></summary>

iCloud history imports are one-way. Pins and local contact edits stay on your server. SMS forwarding, group membership changes, Apple Pay, and third-party iMessage apps are unsupported.

</details>

[User guide](docs/guide.md) · [Build and test](docs/guide.md#build-and-test) · [Credits](docs/guide.md#credits)
