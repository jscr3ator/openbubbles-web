# OpenBubbles Web guide

[Overview](../README.md) · [Screenshots](layouts/README.md) · [Quick start](../README.md#quick-start)

## Running the host

Your browser talks to a Dart web server on a Linux x86-64 computer you control. The server registers with Apple through the OpenBubbles native library, processes messages, and keeps a private SQLite inbox and media cache. You can close the browser. Sleeping or shutting down the host takes the inbox offline.

`./run.sh` runs in the foreground until you press Ctrl+C. To run in the background for the current login session, stop the foreground process and run these commands in the project directory on a systemd host.

```sh
systemd-run --user --unit=obweb --working-directory="$PWD" "$PWD/run.sh"
systemctl --user status obweb
```

Stop it with `systemctl --user stop obweb`. After a reboot, run the `systemd-run` command again. Set `OBWEB_STATE` to change the private state directory or `OBWEB_PORT` to change the listener port.

The server listens on loopback. On another device, `127.0.0.1` points back to that device. Use [private Tailscale HTTPS](../README.md#connect-another-device) or run the following command on the other device, replacing `user@your-server` with your SSH destination.

```sh
ssh -N -L 8741:127.0.0.1:8741 user@your-server
```

Keep the SSH connection open and visit [the forwarded inbox](http://127.0.0.1:8741). Avoid exposing this personal messaging service to the public internet.

## Privacy and sessions

Protect `.obweb/` like a signed-in messaging device. It contains the access key, native Apple registration, message history, and private sync material. Keep your hardware code, Apple password, verification codes, and device passcode private.

- **Log out of this browser** in Settings. That revokes the session for all tabs at this hostname. Other devices remain signed in and the server continues receiving messages.
- **Sign out every browser** by rotating the key. Stop the service, move `access-key` out of the state directory to a private location, then restart. The server generates a new key.
- **Remembered sign-in** uses a random HttpOnly, SameSite=Strict cookie. The server stores a keyed digest and renews the session for up to 400 days when you return. Clearing cookies, closing private browsing, or browser privacy limits can end a session sooner.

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
- **GIFs and stickers** — With Reduce Motion, tap to play GIFs. **#images → Search GIFs** sends your search term to Wikimedia Commons through the server. Each result links to its source and license. **Shared GIFs** searches locally. Make a sticker from an emoji or import one. Memoji creation requires Apple software.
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

For desktop and mobile regression tests, install `playwright-core`, set `PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH` to Chromium, and run `node test/browser_test.cjs`. For screenshots, see [Recreate the gallery](layouts/README.md#recreate-the-gallery).

## Credits

Built with [OpenBubbles](https://github.com/OpenBubbles/openbubbles-app). Portraits use [Microsoft Fluent Emoji](https://github.com/microsoft/fluentui-emoji) under the [MIT license](../web/portraits/LICENSE). The interface includes [Inter](https://rsms.me/inter/) under the [SIL Open Font License](../web/fonts/OFL.txt).
