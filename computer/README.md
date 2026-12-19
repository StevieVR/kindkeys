# ReThink for Computers

Checks a child's iPhone for bullying, worrying messages and pictures from the parent's computer, the way Bark's
computer app does. An iPhone doesn't let other apps read messages, so the computer makes an encrypted backup of it
(over Wi-Fi, like Finder's Wi-Fi sync) and reads the backup itself. Everything is read on the computer; only alerts go
to ReThink.

## How it works

1. The parent opens Computer Setup on their child's page in the app's window (ReThink's dashboard, where the iPhone
   checks are a page of their own). The page makes a link code, the app claims it, and the page approves it: the
   computer becomes a linked device of platform `computer`.
2. The iPhone is connected by cable once: it asks "Trust This Computer?" and for its passcode. The computer turns on
   encrypted backups with a long random password that only it has, and turns on Wi-Fi connections.
3. Every 4 hours, when the iPhone is on the same Wi-Fi, the computer updates the backup, checks in with ReThink, reads
   new messages in Messages (iMessage and SMS) and WhatsApp, sent and received, and checks them with the phones' own
   message check (`core/src/classifier.rs`, `core/src/topics.rs`, the same model and lists). Pictures in messages
   (JPEG and PNG) are checked with the phones' open photo model when the family has Photo Checks on.

ReThink only marks the computer as "Checked" when it has reached the iPhone, and tells the parent if it goes 4 days
without.

## Layout

- `core/`: everything that can be tested without a window. `backup.rs` reads encrypted backups; `messages.rs` reads
  Messages and WhatsApp; `iphone.rs` and `wifi.rs` talk to the iPhone with [idevice](https://github.com/jkcoxson/idevice)
  (MIT); `api.rs` talks to ReThink; `store.rs` keeps settings and seals secrets with a key in the system keychain;
  `check.rs` puts a check together.
- `app/`: the Tauri window (the dashboard, whose iPhone Checks page may use the app's commands for them and nothing
  else) and tray or menu-bar icon. `app/resources/photo_check.onnx` is made by
  `.github/workflows/photo-model.yml` (`-f models=computer`).

## Building

Built and tested on GitHub (`.github/workflows/computer.yml`) for Windows, macOS and Linux, each for Intel/AMD and
Arm. The builds aren't signed yet, so Windows SmartScreen and macOS Gatekeeper warn before opening them.

On the computer it runs on, reaching an iPhone by cable needs Apple's device service: built into macOS; Apple Devices
(Microsoft Store) or iTunes on Windows; `usbmuxd` on Linux. Over Wi-Fi it finds the iPhone itself.

Every library used is under MIT, Apache 2.0 or BSD terms (SQLite is public domain), so the app can stay closed. HEIC
pictures aren't checked: decoding them needs a library under the LGPL.
