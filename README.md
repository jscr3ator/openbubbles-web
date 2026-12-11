# OpenBubbles Web

A private, single-account iMessage server for Linux x86-64. Open the site in a browser to activate, sign in to your Apple Account, complete verification, start conversations and send text messages. The server runs OpenBubbles’ native library directly and receives messages while the browser is closed.

## Run

On Linux x86-64 with Git, curl, tar, unzip and the SQLite shared library installed, run:

```sh
./build.sh
./run.sh
```

The build downloads the official Linux release and matching source, verifies the runtime digest, installs the pinned Dart SDK locally, and compiles the server. To build with an existing compatible Dart SDK, set `DART` to its executable path. [Upstream release](https://github.com/OpenBubbles/openbubbles-app/releases/tag/v1.15.0%2B205)

Open [the local inbox](http://127.0.0.1:8741). The first screen asks for the server access key, generated in `.obweb/access-key`. Next, enter a genuine Mac Hardware Info code or a base64 OABS export, then sign in and complete Apple's verification. Keep the code, account password and verification code private. [OpenBubbles hardware setup](https://github.com/OpenBubbles/Mac-Hardware-Info)

The service on this workstation can be stopped with `systemctl --user stop obweb`. For a subsequent foreground launch, run `./run.sh`. The server machine must stay powered on for messaging.

## Open from another device

The server listens on loopback. From a device with SSH, forward its port and open the same local inbox URL:

```sh
ssh -N -L 8741:127.0.0.1:8741 user@your-server
```

For a browser-only device, put a private HTTPS reverse proxy in front of the loopback listener. On an existing Tailscale network, `tailscale serve --bg http://127.0.0.1:8741` prints a private HTTPS URL. The server key is required on every browser reload.

## Data and scope

The server processes Apple sign-in and stores native registration material and message history in `.obweb/`. Protect that directory like a signed-in messaging device. Everyone with its access key can use the same account. **Settings → Lock inbox** clears the browser session. The server continues receiving messages. To rotate the access key, stop the service, move the access-key file out of the state directory, and restart.

Open **Settings** at the bottom of the conversation list to choose an appearance or sync Messages in iCloud. **Sync Now** imports iCloud contact names and available JPEG/PNG contact photos, iMessage conversations, message history, reply links, and attachment references. If Apple requests approval for encrypted history, choose a trusted device and enter its passcode in the local form. The server keeps its own recovery passcode in the private state directory as `cloud-device-passcode`. After the first completed import, the server checks for changes every 15 minutes. Imports preserve existing local history, including records later deleted from iCloud.

Use **Edit Pins** above Search to pin or unpin conversations. Use the arrows in Edit Pins to change their order. On desktop, drag a pin onto another to move it before that contact. Focus a pin and press Alt+Left or Alt+Right to reorder with the keyboard. Pin order lives on this server and follows the account across browsers. Apple's pinned-conversation list is unavailable through the current OpenBubbles binding.

Start a new message by typing a name, email, or phone number. Use the plus in the recipient field to address a group. Suggestions come from the local iCloud Contacts import. **Settings → Messages** controls outgoing read receipts for direct conversations. They start off. Incoming typing indicators appear above the composer.

Select a quoted message to jump to its original. Select a reply count to open its thread. Hover over a bubble, tap it on a touchscreen, or open its context menu for replies and Tapbacks. For recent messages you sent, **Edit** supports up to five edits within 15 minutes and **Undo Send** is available for two minutes. The web editor handles single text bodies.

Use **+ → Message Effects** or hold Send to preview bubble and screen effects. Apply an effect to the draft, then send. Incoming effects have a replay control. Invisible Ink stays covered until revealed, and animations respect reduced motion.

The composer also offers photos, stickers, GIFs, audio messages and file uploads up to 50 MB. **#images → Search GIFs** sends the search term to Wikimedia Commons through your server. **Shared GIFs** searches the local inbox. Each web result links to its source and license. Create an emoji sticker, import a sticker image, or reuse stickers from shared media. Memoji creation requires Apple software. With FFmpeg installed on the host, the browser can record and review voice messages and play received CAF audio.

The camera beside the conversation name opens FaceTime. Confirm **Call** to ring the conversation, then choose **Join in FaceTime** to use Apple's web call page. Return to the inbox to admit your browser's join request or deny an unfamiliar guest. Incoming calls show Answer and Decline. A live call needs a reachable FaceTime recipient.

Photos and animated GIFs load inline as you scroll. Select one to view it at full size or download the original. With reduced motion enabled, GIFs wait for a tap. Install `heif-dec` from libheif for HEIC/HEIF photo previews on Linux. Audio and video offer playback when the browser supports the format. Other files open as downloads. New messages appear as soon as the local database commits them while the inbox is open. Older messages received before reply or attachment metadata was saved may need an iCloud history import to recover it.

The server sends iMessages through OpenBubbles. iCloud history sync imports into SQLite in one direction. SMS forwarding, Apple Pay, third-party iMessage apps, and Apple's original effect artwork are outside this port.

Set `OBWEB_STATE` to choose a private state directory and `OBWEB_PORT` to change the listener port. After building, run `dart test/server_test.dart` for HTTP checks and `dart test/native_test.dart` for native message construction, decoding, persistence and duplicate handling. Live registration and delivery require the user's own hardware activation and Apple Account.


For browser regression checks, install `playwright-core` and set `PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH` to Chromium. Run `node test/browser_test.cjs`. The suite uses fixture recipients on desktop and mobile. The native test requires the built release library and FFmpeg.
