# orbit on Apple Watch

A watchOS companion that answers the one question a wrist is good at: **is my agent waiting on me?**

It is the same code as the phone app. `Shared/` holds everything that talks to the server — the
Hermes client, the gateway conversation and the transcript model — so the watch is a second UI over
one implementation instead of a second client that drifts.

![The watch app: setup, chat list, a conversation, and an approval card](watch/02-chats.png)

## What it does

- **Your chats**, newest first, with the last message time. Tap one to read it and reply.
- **Dictation replies.** Type or dictate in the input line; the reply streams in as it arrives, and
  Stop interrupts the turn exactly like the phone.
- **Approvals.** When the agent stops on a dangerous command (or asks for a sandbox folder or site),
  the watch buzzes and shows a card: the command, what it is for, and Allow once / Always / Deny.
  This is the reason the app exists — the turn on the host is blocked until someone answers, and the
  wrist is where you already are.
- **Pairing from the phone.** The server address, username and password are typed once in orbit on the
  iPhone and mirrored over WatchConnectivity.

## Why approvals only work here

The Hermes gateway asks the *client* about a dangerous command over the same WebSocket as the chat:
a JSON-RPC request (`method: "approval"`) that the client answers with `{"result": {"choice": …}}`.
A client only ever gets those questions after it declares `client.capabilities {server_requests: true}`.
The phone app deliberately does not declare it (it has no card to show), so it keeps behaving exactly
as before. The watch declares it and:

- shows the `approval` card, answering with the frame's own JSON-RPC id;
- answers **every other** server request — clarify, sudo, secret, vault, desktop bridges — with the
  gateway's "not shown here" code (`4404`). That hands the question to a surface that *can* show it
  instead of leaving the agent waiting out its deadline;
- replays anything still open when it attaches, because `session.resume` returns `open_requests`.

## Screenshots

`docs/watch/` holds real captures, not mockups: `.github/workflows/screenshots.yml` boots a watchOS
simulator, installs the app, points it at `orbitUITests/watch_stub.py` on loopback and photographs it.

| | |
|---|---|
| ![First run](watch/01-setup.png) | First run: nothing configured yet. |
| ![Chat list](watch/02-chats.png) | The session list, with the last turn's age. |
| ![Conversation](watch/03-chat.png) | A conversation; the input line doubles as dictation. |
| ![Approval](watch/04-approval.png) | The card: the command, its risk, allow once or deny. |

## Running it

There is no App Store build. On a Mac with Xcode 27:

```bash
xcodebuild -project orbit.xcodeproj -scheme orbitWatch \
  -destination 'generic/platform=watchOS Simulator' build CODE_SIGNING_ALLOWED=NO
```

For the watch itself, open the project, pick the `orbitWatch` scheme and your paired Apple Watch as
the destination, and Run. The iPhone does not need to be in the loop: the watch app is a standalone
watchOS app (`SDKROOT = watchos`, `TARGETED_DEVICE_FAMILY = 4`).

## Pairing, and the one manual step

`PhoneWatchLink` (in the iOS target) pushes `address`, `username`, `password` and the Cloudflare Access
pair to the watch whenever the phone connects, and answers the watch when it asks. The payload only
travels over the paired-device link; both ends keep the secret in the Keychain.

WatchConnectivity only knows about a watch app that is **inside** the iPhone app bundle, and this
project does not embed it yet. So today, on first launch, type the address and credentials on the
watch (or let the sync work if you embed the app first). To embed it in Xcode: select the `orbit`
target → General → "Frameworks, Libraries, and Embedded Content" is not where it lives; instead drag
`orbitWatch.app` from the Products group into a new *Copy Files* phase named **Embed Watch Content**
with destination **Products Directory** and subpath `$(CONTENTS_FOLDER_PATH)/Watch`. Do that in
Xcode's UI: the JSON project format is new, and an embed phase written by hand is not something a
build has verified.

## Layout

| Path | What lives there |
|---|---|
| `Shared/Hermes/` | The client, the gateway conversation, JSON, models — compiled into both targets. |
| `Shared/Chat/` | `LiveChat`: one chat's transcript, streaming state and the approval card's state. |
| `Shared/Storage/` | Cache and Keychain wrapper. |
| `orbitWatch/App/` | `OrbitWatchApp` (`@main`); sets `answersApprovals` and activates WatchConnectivity. |
| `orbitWatch/Features/Sessions/` | The chat list and the watch's navigation routes. |
| `orbitWatch/Features/Chat/` | Transcript, bubbles, input line, stop. |
| `orbitWatch/Features/Approvals/` | The approval card and its haptics. |
| `orbitWatch/Features/Connect/` | Setup when the phone has not sent anything yet. |
| `orbitWatch/Link/` | The watch half of the pairing. |
| `orbit/Features/Watch/` | The phone half of the pairing. |

## Limits worth knowing

- **Foreground only.** Approvals arrive on the socket of the chat that is open. With the app closed,
  the request waits on the host until its deadline; opening the chat replays it via `open_requests`.
  Background delivery needs push, which needs a server change.
- **No Markdown.** A wrist shows words, not layout: replies render as plain text, tool calls as a
  one-line row, and reasoning is not shown at all.
- **No complications or Smart Stack widget yet.** The interesting one would be "agent working /
  waiting on you" as a complication, which needs a WidgetKit extension.
