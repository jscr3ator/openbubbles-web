# OpenBubbles Web

An unofficial, self-hosted web client for one iMessage account. Use it from a desktop or mobile browser, including devices without an OpenBubbles app. Each person runs their own server and supplies their own activation and Apple Account.

## How it works

```text
Browser  ←→  Your Linux computer running obweb  ←→  Apple
              ├─ Dart web server and API
              ├─ OpenBubbles native library
              └─ Private SQLite inbox and media cache
```

The browser displays conversations and sends commands to the server. The server registers with Apple, receives pushes, processes iMessages, and syncs available iCloud history. It can read the messages it serves. Use a computer you control and trust with a signed-in Apple account.

The host can be your Linux x86-64 desktop or an always-on Linux x86-64 machine at home. You can close the browser while it runs. Sleeping or shutting down the host takes the inbox offline. The Mac hardware information is used during activation. The runtime connects directly to Apple without a BlueBubbles Mac relay or a separate running OpenBubbles app.

## Run

Install Git, curl, tar, unzip and the SQLite shared library on the Linux x86-64 host. From the project folder, run the following commands.

```sh
./build.sh
./run.sh
```

The build downloads the official Linux release and matching source, verifies the runtime digest, installs the pinned Dart SDK locally, and compiles the server. To build with an existing compatible Dart SDK, set `DART` to its executable path. [Upstream release](https://github.com/OpenBubbles/openbubbles-app/releases/tag/v1.15.0%2B205)

Open [the local inbox](http://127.0.0.1:8741). The first screen asks for the server access key, generated in `.obweb/access-key`. Next, enter a genuine Mac Hardware Info code or a base64 OABS export, then sign in and complete Apple's verification. Keep the code, account password and verification code private. [OpenBubbles hardware setup](https://github.com/OpenBubbles/Mac-Hardware-Info)

The foreground process runs until you stop it with Ctrl+C. To run it in the background for the current login session on a systemd host, start this from the project folder with the foreground process stopped.

```sh
systemd-run --user --unit=obweb --working-directory="$PWD" "$PWD/run.sh"
systemctl --user status obweb
```

Stop the service with `systemctl --user stop obweb`. This transient unit can be started again with the same `systemd-run` command after reboot.

## Open from another device

The server listens on loopback, so `127.0.0.1` points to the device running the browser. To reach the server from another device, run this on that device, keeping the SSH connection open. Then open [the forwarded inbox](http://127.0.0.1:8741).

```sh
ssh -N -L 8741:127.0.0.1:8741 user@your-server
```

For a browser-only device, put a private HTTPS reverse proxy in front of the loopback listener. On an existing Tailscale network, `tailscale serve --bg http://127.0.0.1:8741` prints a private HTTPS URL. Enter the server key once per browser profile and hostname. Localhost and your Tailscale address have separate sessions.

## Data and scope

The server processes Apple sign-in and stores native registration material and message history in `.obweb/`. Protect that directory like a signed-in messaging device. Everyone with its access key or access to a signed-in browser can use the same account. **Settings → Log Out** revokes the current browser session across tabs. Other devices stay signed in and the server continues receiving messages.

The browser keeps a random session token in an HttpOnly, SameSite=Strict cookie. The server stores a keyed digest and renews the session for up to 400 days when you reopen the site. Clearing cookies, closing a private browsing session, or browser privacy limits can end a session sooner. To sign out every browser, rotate the access key by stopping the service, moving the access-key file out of the state directory, and restarting.

Open the **Settings** gear above Search on desktop, or **Settings** at the bottom of the conversation list on mobile, to choose an appearance or sync Messages in iCloud. **Sync Now** imports iCloud contact names and available JPEG/PNG contact photos, iMessage conversations, message history, reply links, and attachment references. If Apple requests approval for encrypted history, choose a trusted device and enter its passcode in the local form. The server keeps its own recovery passcode in the private state directory as `cloud-device-passcode`. Settings shows local conversation, message and attachment-reference counts, with a breakdown of any import issues. After the first completed import, the server checks for changes every 15 minutes. **Recheck all history** reads the available records from the beginning and preserves the inbox while it runs. A direct iMessage address can restore a missing conversation. **Settings → Unmatched Messages** opens a searchable, read-only list of iCloud records whose conversation could not be identified. A later match moves the item into the correct conversation. Imports preserve existing local history, including records later deleted from iCloud.

Right-click a conversation and choose **Pin conversation** or **Unpin conversation**. You can also drag a conversation onto the pin grid or use **Edit Pins** above Search. Pinned conversations show incoming typing and unread previews. Use the arrows in Edit Pins to change their order. On desktop, drag a pin onto another to move it before that contact. Focus a pin and press Alt+Left or Alt+Right to reorder with the keyboard. Pin order lives on this server and follows the account across browsers. Apple's pinned-conversation list is unavailable through the current OpenBubbles binding.

An empty pin grid offers **Add a pin**. Conversations use imported contact or group photos when available. When someone shares their iMessage name and photo, the server fetches the profile from Apple. A saved contact name or photo takes priority. A shared name appears with “Maybe:” if the address is missing from Contacts. Contacts without photos get a consistent illustrated portrait, and groups without a photo show a collage of their members. In **Conversation details**, select the portrait to upload your own photo, pick an illustration or use initials. **Automatic** restores the default. The choice follows the conversation across browsers connected to this server. The bundled illustrations come from Microsoft Fluent Emoji under the MIT license. The interface includes [Inter under the SIL Open Font License](web/fonts/OFL.txt). [Artwork](https://github.com/microsoft/fluentui-emoji/tree/1ffb34c752ecf5d402f04cfb4b392c77f57c54bc) · [License](web/portraits/LICENSE)

Search the local inbox by name, address, message text, or attachment filename. Click a message result to jump to its bubble, including in older history. Use **⌘F** or **Ctrl+F** to focus Search and **Esc** to clear it. Search covers messages already received or imported on this server.

Select **Conversation details → Edit** beside an address to set a local display name. The name applies to that address across conversations and browsers on the server. Clear it to restore the synced name. iCloud Contacts sync covers the address books available through Apple's CardDAV service.

In a group, **Conversation details → Change group name** updates the name for everyone. Clearing it restores the list of members. The transcript records who changed the name.

Start a new message by typing a name, email, or phone number. Choose a result by tapping it or using the arrow keys and Enter. Add more recipients by searching again or using **+** with a typed address. Suggestions come from the local iCloud Contacts import. **Settings → Messages** controls outgoing read receipts for direct conversations. They start off. Incoming typing indicators appear above the composer. Read and mark-unread events from your own Apple devices update the inbox badge when their target message is in local history.

Swipe left on a message to see times, swipe right to reply, or double-click to open actions including Copy. The down arrow takes you back to the latest messages. Select a quoted message to jump to its original bubble. Select a reply count to open that bubble’s thread. New replies appear while the thread is open. You can replay effects there. Open a photo, play an audio message, or download a file directly from a reply. For recent messages you sent, **Edit** supports up to five edits within 15 minutes and **Undo Send** is available for two minutes. In a multipart message, replies, Tapbacks, edits, and retractions target the selected part. The editor handles text parts.

Open the **Apps** button beside the composer (**+** on mobile) and choose **Message Effects**, or hold Send to preview bubble and screen effects. Choose **Send** to send directly from the picker or **Apply to draft** to keep composing. A standalone “happy birthday”, “congratulations”, “happy new year”, “happy lunar new year”, or “pew pew” selects its corresponding screen effect automatically. Remove the effect above the composer to send plain text. Incoming effects have a replay control. Invisible Ink stays covered until revealed, and animations respect reduced motion.

For word effects, select text in the composer, open **Message Effects → Text**, and choose Big, Small, Shake, Nod, Explode, Ripple, Bloom, or Jitter. The same tab offers bold, italic, underline, and strikethrough. Without a selection the style applies to the whole draft. You can combine a word effect with a screen effect.

Press and hold, double-click, or right-click a message to bring up the Tapback strip. Keyboard users can tab to **Message actions** and press Enter. Select **+** beside the six classic Tapbacks to pick or paste an emoji. Select your current reaction again to remove it. A small clock on the reaction means iMessage confirmation is pending. If delivery is unconfirmed, check the conversation before retrying. Tap outside the menu or press Escape to dismiss it. Enable Reduce Motion on the device to skip interface animations.

The composer also offers photos, stickers, GIFs, audio messages and file uploads up to 50 MB. Record audio with the waveform button. Use **Apps → Photos → Choose file…**, drop files into the conversation, or paste an image with the conversation open. Review the attachments before sending. Multiple files send as separate messages in order. If an upload fails, check the chat before retrying. If a site only supplies a link when dragging, use **Copy image** and paste instead. **#images → Search GIFs** sends the search term to Wikimedia Commons through your server. **Shared GIFs** searches the local inbox. Each web result links to its source and license. Create an emoji sticker, import a sticker image, or reuse stickers from shared media. Memoji creation requires Apple software. With FFmpeg installed on the host, the browser can record and review voice messages and play received CAF audio.

The camera beside a conversation opens FaceTime controls. **Call** rings the conversation. For incoming calls, choose **Answer** or **Decline**. Calling or answering opens Apple's FaceTime page in a separate window or tab. If your browser blocks the window, choose **Join in FaceTime**. Use Apple's page for the camera and microphone, then return to the inbox to admit your browser's join request. Guest names are self-reported. Deny unexpected requests.

Use the down arrow to minimize the controls and keep texting. The green bar shows the call status, elapsed time after connection, and pending join requests. Select it to return to the controls or end the call. Keep the inbox open and unlocked to receive alerts. A suspended browser tab may miss a ring.

Photos and animated GIFs load inline as you scroll. Open **Conversation details → Shared Photos & Files** to browse that conversation’s photos, videos and other files by date. The Videos tab offers playback, and the Files tab includes documents and audio. Select an image to view it at full size or download the original. With reduced motion enabled, GIFs wait for a tap. Install `heif-dec` from libheif for HEIC/HEIF photo previews on Linux. Audio and video offer playback when the browser supports the format. Other files open as downloads. New messages appear as soon as the local database commits them while the inbox is open. Older messages received before reply or attachment metadata was saved may need an iCloud history import to recover it.

The server sends iMessages through OpenBubbles. iCloud history sync imports into SQLite in one direction. Group membership changes, SMS forwarding, Apple Pay, third-party iMessage apps, and Apple's original effect artwork are outside this port.

Set `OBWEB_STATE` to choose a private state directory and `OBWEB_PORT` to change the listener port. After building, run `dart test/server_test.dart` for HTTP checks and `dart test/native_test.dart` for native message construction, decoding, persistence and duplicate handling. Live registration and delivery require the user's own hardware activation and Apple Account.

For browser regression checks, install `playwright-core` and set `PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH` to Chromium. Run `node test/browser_test.cjs`. The suite uses fixture recipients on desktop and mobile. The native test requires the built release library and FFmpeg.
