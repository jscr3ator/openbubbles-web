# OpenBubbles Web guide

[Overview](../README.md) · [Screenshots](layouts/README.md) · [Quick start](../README.md#quick-start)

## Running the host

Your browser talks to a Dart server on a computer you control. The server uses the OpenBubbles native library to register with Apple, process messages, and keep a private SQLite inbox and media cache. Closing the browser is fine. Sleeping or shutting down the host takes the inbox offline.

### Desktop launchers

[Download the desktop preview](https://github.com/jscr3ator/openbubbles-web/releases/tag/v0.2.0-preview.3). Both launchers contain the Linux server. They use port 8741 on the host’s loopback interface. They need internet for first-time setup. They do not install Docker or start automatically at login.

**Preview status** — The launchers are unsigned and the Mac app is not notarized. Their setup logic was tested with simulated OS commands on Linux. Native launch, Apple sign-in and OS prompts still need testing on these platforms. If the OS blocks a download, keep its protections enabled and use the command-line or Docker option below. Compare the download to the release’s SHA256SUMS with `Get-FileHash .\OpenBubbles-Web-Windows.exe` in PowerShell or `shasum -a 256 OpenBubbles-Web-Mac.zip` in Terminal.

**Windows x64 and ARM64** — Check Settings → System → About → System type. Choose the ARM64 download for an ARM-based processor. Its launcher runs natively on Windows ARM64. The Linux server uses QEMU inside ARM64 Ubuntu. The EXE looks for a WSL 2 distribution named Ubuntu. If missing, it offers to start Microsoft’s installer with administrator approval. Windows may require virtualization support, a reboot and completion of Ubuntu setup. Run the EXE as your usual Windows user. It uses the same data as the [prebuilt installer](#prebuilt-installer) under that Ubuntu user. Press Ctrl+C to stop. Removing the Ubuntu distribution deletes that inbox.

**Mac** — Requires macOS 14 or later with Apple virtualization support. Keep the unzipped app in Applications. The launcher downloads [Lima](https://github.com/lima-vm/lima) 2.3.1, checks its SHA-256 digest, then provisions Debian 12 with 2 GB of RAM and a growable 32 GB virtual disk. It uses Rosetta on Apple silicon. The VM does not mount your Mac home directory. Use **Stop Server** before shutting down. The VM, its private inbox and startup log live under `~/.openbubbles-web/`. Deleting that folder deletes the inbox. Replacing just the app preserves it.

Existing Docker and source installations use separate storage. To keep using an existing inbox, leave its server running and [connect a browser](../README.md#connect-another-device). Never paste server keys or setup logs into a public issue.

### Prebuilt installer

The [one-command install](../README.md#quick-start) runs on x86-64 and ARM64 Linux with glibc 2.34 or newer, including Ubuntu 22.04 or newer in WSL 2. It uses Bash, curl, tar, gzip, coreutils, SQLite, zlib, and system CA certificates. On minimal Ubuntu systems, install missing packages with `sudo apt install curl ca-certificates libsqlite3-0 zlib1g`. FFmpeg and HEIC tools are optional for media features. The Mac preview manages a dedicated Linux VM.

**ARM64** — Use a 64-bit Linux installation with Bash, curl, dpkg-deb, GNU tar, coreutils and CA certificates. The installer downloads about 65 MB from Debian on first launch, checks pinned SHA-256 hashes, and extracts QEMU and x86-64 runtime libraries into an `arm64-…` directory under `~/.local/share/openbubbles-web/`. It uses the Debian snapshot archive if the mirror removes a package. No system-wide architecture changes or root access are needed. Restarting reuses these files. Update through the installer to pick up pinned runtime changes. Emulation can be slower than x86-64. The Mac launcher continues to use Rosetta on Apple silicon.

[Ubuntu 24.04 ARM64 tests](https://github.com/jscr3ator/openbubbles-web/actions/runs/48943424832) cover first launch, HTTP availability, anonymous access rejection, restart, reinstall, key preservation and a corrupted download. They use empty storage. Real Apple registration, live delivery and FaceTime on ARM64 remain unverified. Source builds still require x86-64.

The command downloads executable code from this project's latest GitHub release. To check it first, [download both release files](https://github.com/jscr3ator/openbubbles-web/releases/latest) into an empty folder. Run `sha256sum -c SHA256SUMS` there, then `bash OpenBubbles-Web.sh` as your regular user. The installer checks the embedded archive before extracting it. No system services are installed.

- **Stop** with Ctrl+C. **Restart** with `~/.local/share/openbubbles-web/start`. If port 8741 is busy, use `OBWEB_PORT=8742 ~/.local/share/openbubbles-web/start`.
- **Find the key** by choosing Y at startup or running `cat ~/.local/share/openbubbles-web/data/access-key; echo` in a private Linux terminal.
- **Update** by stopping the server and rerunning the install command. App versions live under `~/.local/share/openbubbles-web/`. Your private registration and messages stay in its `data/` directory. Deleting that directory deletes your local inbox.
- **Existing Docker or source install** uses separate storage. Keep using your existing host to access that inbox. Installing here starts a new inbox.
- **Remote host** users can [forward the port privately](#remote-access). Keep the terminal running, including on WSL. Closing the terminal can stop the server.

### Docker Desktop

The Windows and Mac launchers use Docker Compose to build and start the Linux x86-64 server. Docker provides the build tools, SQLite, FFmpeg, and HEIC decoder. Keep Docker Desktop running after you close the launcher. With Docker Desktop set to start at login, the server restarts automatically unless you stopped it manually.

- **Windows** — Use Docker Desktop with Linux containers. Enable WSL 2 if Docker’s installer requests it. Extract the full ZIP before running `Start-Windows.cmd`.
- **Mac** — Use Docker Desktop for your processor. On Apple silicon, the Compose file requests `linux/amd64` emulation. If the build fails with an architecture error, check Docker Desktop’s amd64 emulation settings. If Finder won’t launch the file, open Terminal in the extracted folder, review the script, then run `bash Start-Mac.command`.
- **Existing server** — If another computer already hosts your inbox, [connect to it](../README.md#connect-another-device). A new Docker volume starts with a separate, empty inbox.

These commands work in the extracted folder on Windows, macOS and Linux with Docker Compose v2 or later.

| Task | Command |
| --- | --- |
| Build and start | `docker compose up --build --detach --wait` |
| Show the private access key | `docker compose exec -T inbox cat /data/access-key` |
| Check status | `docker compose ps` |
| Stop | `docker compose stop` |
| Resume | `docker compose start` |

Open [the local inbox](http://127.0.0.1:8741). If the port is busy, create a file named `.env` alongside `compose.yaml` containing `OBWEB_PORT=8742`, then rerun the launcher. Use that port for any remote forwarding too. If you lose the key, reopen the launcher and choose **Y**, or use the command above.

The Compose project binds to `127.0.0.1` and keeps the account in the named volume `openbubbles-web_inbox-data` at `/data`. To update, extract the latest ZIP and start it with the same Docker context and project name. **Deleting the volume or running `docker compose down -v` deletes the local registration and inbox.** Keep the volume private. Do not paste the key or private logs into bug reports.

### Native Linux source build

`./run.sh` runs in the foreground until you press Ctrl+C. To run in the background for the current login session, stop the foreground process and run these commands in the project directory on a systemd host.

```sh
systemd-run --user --unit=obweb --working-directory="$PWD" "$PWD/run.sh"
systemctl --user status obweb
```

Stop it with `systemctl --user stop obweb`. After a reboot, run the `systemd-run` command again. Set `OBWEB_STATE` to change the private state directory or `OBWEB_PORT` to change the listener port.

### Remote access

The host exposes the inbox on loopback. On another device, `127.0.0.1` points back to that device. Use [private Tailscale HTTPS](../README.md#connect-another-device) for everyday access. In a remote browser, **Settings → Connect another device → Copy Address** copies the site address alone. Get the key separately from the host.

If you already use Tailscale Serve on the host, run `tailscale serve status` before changing routes. On macOS, if Terminal can’t find `tailscale`, install the CLI from Tailscale’s settings or use `/Applications/Tailscale.app/Contents/MacOS/Tailscale` in place of `tailscale`. Follow any HTTPS approval link Tailscale prints.

For a server you reach over SSH, run the following command on your laptop, replacing `user@your-server` with your SSH destination.

```sh
ssh -N -L 8741:127.0.0.1:8741 user@your-server
```

Keep the SSH connection open and visit [the forwarded inbox](http://127.0.0.1:8741). Avoid exposing this personal messaging service to the public internet.

## Privacy and sessions

Protect the state directory (`~/.local/share/openbubbles-web/data/` for the installer, `/data` in Docker, or `.obweb/` for source builds) like a signed-in messaging device. It contains the access key, native Apple registration, message history, and private sync material. Keep your hardware code, Apple password, verification codes, and device passcode private.

- **Log out of this browser** in Settings. That revokes the session for all tabs at this hostname. Other devices remain signed in and the server continues receiving messages.
- **Sign out every browser** by rotating the key. Stop the service, move `access-key` out of the state directory to a private location, then restart. The server generates a new key.
- **Remembered sign-in** uses a random HttpOnly, SameSite=Strict cookie. The server stores a keyed digest and renews the session for up to 400 days when you return. Clearing cookies, closing private browsing, or browser privacy limits can end a session sooner.

## Notifications

Open **Settings → Notifications → Messages and FaceTime**, choose **Allow** in the browser, then use **Send Test Notification**. The test stays on this browser and sends no iMessage. Enable alerts separately for localhost and your private HTTPS address on each device.

- Alerts appear for new incoming messages and FaceTime calls when no inbox tab has focus. Click a message alert to open its conversation. Clicking a call alert brings up the call controls.
- **Show names and previews** starts off. Turning it on can show names and message text on your lock screen. Invisible Ink stays covered. History imports, outgoing messages and typing indicators do not trigger alerts.
- Keep a signed-in tab open. A closed or suspended tab cannot receive live updates. There is no external push service. Browsers and operating systems can silence notifications through site permissions, Focus or Do Not Disturb.
- If blocked, allow notifications in the browser’s site settings and enable them again in OpenBubbles. If a message alert is too old or the host has restarted, open the conversation from the inbox instead.

## Sync and appearance

Open the gear above Search on desktop or **Settings** below the mobile conversation list. Choose System, Light, or Dark. Outgoing read receipts for direct chats start off. To enable them, use **Messages → Send read receipts**.

**Sync Now** imports available iMessage history, reply links, attachment references, and names and JPEG/PNG photos from iCloud Contacts address books available over CardDAV. If Apple requests approval for encrypted history, choose a trusted device and enter its passcode in the local form. The server keeps a recovery passcode in `cloud-device-passcode` inside the private state directory.

After the first completed sync, the server checks for changes every 15 minutes. Settings shows local counts and import issues. **Recheck all history** starts from the beginning and preserves local messages, including records later deleted from iCloud.

**Unmatched Messages** is a read-only, searchable list of imported messages whose conversation couldn’t be identified. A later match moves the message into its conversation. A direct iMessage address can help restore a missing chat.

## Conversations

| Task | How |
| --- | --- |
| Start a chat | Select New Message and type a name, email, or phone number. Pick a suggestion or use **+** to add a recipient. Arrow keys and Enter work too. |
| Search history | Press **⌘F** or **Ctrl+F**. Search names, addresses, messages, or attachment filenames. Select a result to jump to its bubble. Press **Esc** to clear. |
| Pin a chat | Right-click the conversation or drag it onto the pin grid. **Edit Pins** also lets you pin, unpin, or move chats with arrows. |
| Reorder pins | Drag one pin onto another or focus a pin and press **Alt+Left** or **Alt+Right**. Pins show typing and unread previews. Pin order follows this server across browsers, independently of Apple’s pins. |
| Change a portrait | Open **Conversation details** and select the portrait. Choose artwork, upload an image, or use initials. **Automatic** restores the default. Groups can show a collage of members. |
| Edit a name locally | Select **Edit** beside an address. Clear the name to restore the synced contact. Suggested names appear with “Maybe”. |
| Rename a group | **Change group name** changes the name for everyone and records who changed it. Clear it to show the member list again. |

## Replies and Tapbacks

Swipe left to see timestamps or right to reply. Select a quoted message to jump to its original bubble. Open a reply count to follow a live thread, replay an effect, or open an attachment. Use the down arrow to return to the latest messages.

Press and hold, double-click, or right-click a message for actions. Keyboard users can tab to **Message actions** and press Enter. Click outside or press Escape to dismiss.

- **Tapbacks** — Pick a classic reaction or use **+** to choose or paste an emoji. Select your reaction again to remove it. A clock indicates pending confirmation. If delivery is unconfirmed, check the conversation before retrying.
- **Edit** — Change a text message you sent up to five times within 15 minutes.
- **Undo Send** — Available for two minutes. In multipart messages, edits, retractions, replies, and Tapbacks target the selected part.

## Effects

Open **Apps → Message Effects** or hold Send. On mobile, use **+** beside the composer. **Send** sends directly from the preview. **Apply to draft** keeps the effect while you write. Remove it above the composer to send plain text.

| Tab | What to try |
| --- | --- |
| Bubble | Slam, Loud, Gentle, or Invisible Ink. Invisible Ink stays covered until revealed. |
| Screen | Confetti, balloons, fireworks, and more. Try sending “happy birthday”, “congratulations”, “happy new year”, “happy lunar new year”, or “pew pew” on its own to select a matching effect. |
| Text | Select a word or style the entire draft. Choose Big, Small, Shake, Nod, Explode, Ripple, Bloom, Jitter, bold, italic, underline, or strikethrough. Combine word and screen effects. |

Incoming effects have a replay control. Animations respect Reduce Motion. The web client draws its own effects.

## Photos, files, and audio

Send files up to 50 MB through **Apps → Photos → Choose file…**, drop them into the conversation, or paste an image. Review attachments before sending. Multiple files send separately in order. If a site provides only a link when dragging, use **Copy image** and paste instead. If an upload fails, check the chat before retrying.

- **Shared Photos & Files** in Conversation details shows photos, videos, and files by date. Open an image to view it at full size or download the original. Older messages may need an iCloud import to recover attachment and reply metadata.
- **GIFs and stickers** — With Reduce Motion, tap to play GIFs. **#images → Search GIFs** opens Tenor reactions. The server requests public Tenor pages for search terms and previews. No API key is needed. Select ↗ to view the original on Tenor. With Reduce Motion, search thumbnails stay still. If Tenor changes its page layout, search may stop working. **Shared GIFs** searches locally. Make a sticker from an emoji or import one. Memoji creation requires Apple software.
- **Media support** — Install `heif-dec` from libheif on the host for HEIC/HEIF previews. FFmpeg enables web voice messages and playback of received CAF audio. Use the waveform button to record. Other audio and video playback depends on browser support.

## FaceTime

Select the camera beside a conversation. **Call** rings the conversation. Use **Answer** or **Decline** for an incoming call. Calling or answering opens Apple’s FaceTime page in a separate window for camera and microphone controls. If the browser blocks it, select **Join in FaceTime**.

Return to the inbox to admit your browser’s join request. Guest names are self-reported. Deny unexpected requests. Minimize the controls to keep messaging. The green bar shows call status, duration, and join requests. Select it to return or end the call. Keep the inbox open and unlocked for alerts. A suspended tab may miss a ring.

## Build and test

[Build and run](../README.md#quick-start) from the project root. The build downloads the [pinned Linux release](https://github.com/OpenBubbles/openbubbles-app/releases/tag/v1.15.0%2B205) and matching source, verifies the runtime digest, installs a local Dart SDK, and compiles the host. Set `DART` to an existing compatible SDK executable if preferred.

After building, use the Dart SDK on your path or the copy at `.runtime/dart-sdk/bin/dart`.

```sh
dart test/server_test.dart
dart test/native_test.dart
```

These checks cover the HTTP API, sessions, message construction and decoding, persistence, and duplicate handling. Native checks require the built release library and FFmpeg. Live delivery needs your own hardware activation and Apple Account.

For desktop and mobile regression tests, install `playwright-core`, set `PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH` to Chromium, and run `node test/browser_test.cjs`. Run `node test/notifications_test.cjs` with the same setup for the notification service worker. For screenshots, see [Recreate the gallery](layouts/README.md#recreate-the-gallery).

### Package a Linux release

From a clean Git checkout, run `./build.sh` first. Then use Python 3 to bundle the compiled server, pinned native library, tracked browser assets and licenses.

```sh
python3 packaging/build.py OpenBubbles-Web.sh "${DART:-.runtime/dart-sdk/bin/dart}"
sha256sum OpenBubbles-Web.sh > SHA256SUMS
```

Run `bash test/installer_test.sh OpenBubbles-Web.sh` before attaching both files to a GitHub release. The test uses a temporary home directory and an automatically selected port.

With Go, zip and unzip on Linux, run `bash packaging/desktop/build.sh OpenBubbles-Web.sh /tmp/obweb-desktop` and `bash test/desktop_test.sh /tmp/obweb-desktop` to package and check the desktop previews. Verify the native OS setup and sign the applications before a stable desktop release.

## Credits

Built with [OpenBubbles](https://github.com/OpenBubbles/openbubbles-app). Portraits use [Microsoft Fluent Emoji](https://github.com/microsoft/fluentui-emoji) under the [MIT license](../web/portraits/LICENSE). The interface includes [Inter](https://rsms.me/inter/) under the [SIL Open Font License](../web/fonts/OFL.txt).
