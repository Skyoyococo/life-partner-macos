# Life Partner 5.0 privacy notes

[简体中文](PRIVACY.md) · Local macOS builds of 5.0.0 · December 2026

Life Partner requires no account. The app includes no ads, third-party analytics, remote crash reporting or developer-operated sync service. Logging, local search and on-device recognition work offline. See below for the optional network, other apps and system downloads.

**Trying the preview** — The separate Life Partner preview uses a temporary ledger, its own state and a private clipboard history. Practice and test entries disappear when it quits. It does not load the production ledger, register global shortcuts or publish WidgetKit summaries. Practice uses built-in sample content. Tools you explicitly run outside practice can still affect your system clipboard, access files, request permissions or create exports. Use sample data for review.

The About panel’s 隐私说明 button opens the bundled Chinese copy of this document.

**Mac system status** — Only the quick panel and its status page sample system totals while visible. CPU and memory pressure trends stay in memory for up to 60 seconds. The detail page adds thread and process counts, memory and swap usage. This module does not enumerate processes, read app names, save readings to disk or send them anywhere. Switching away or closing the panel stops sampling and clears the readings.

## Where the regular app keeps data

Existing installations retain the support folder `~/Library/Application Support/WKbuddy/` and preferences domain `local.wkbuddy.mac`. There is **no additional app-level encryption** for those data. Consider who can access shared accounts, screen shares and device backups.

| Item | Retention and controls |
| --- | --- |
| Daily entries, expenses and cigarette packs | `records.sqlite3` is updated as you log. Days follow the local calendar. Midnight starts a new total. Previous entries remain editable and deletable in statistics. CSV exports include amounts and notes. |
| Vocabulary | On supported systems, successful selection, manual and screenshot translations **automatically save full source and translated text**, even without a star. Delete entries in the vocabulary book. OCR alone and monitoring do not add entries. Stored in `Wordbook.json`. |
| Saved material | Personal memory uses `Memory-v1.sqlite3`. Temporary search queries enabled tools on demand. Delete saved copies separately. Workspace snapshots, saved pins, interruptions, pay settings, activity summaries and imported pets may use `desk-v1.json`, `DeskPins/`, `breakpoints-v1.json`, `earnings-v1.json`, `Activity.json` and `Pets/`. |
| Settings and widgets | Module choices, shortcuts, paths, layout and notes may persist. The regular app updates `Today.json` and `Toolbox.json` with counts, spending totals, tool names and shortcuts. Hiding a card leaves the underlying data intact. Widget content may be visible on the desktop or cached by macOS. |
| Session data | Clipboard history is off by default. When enabled it holds up to 40 plain-text entries of up to 32 KiB each in memory. Filtering confidential markers and short numeric strings cannot exclude every secret. Pause, remove individual items or clear the list. The paste queue, recent captions, task status and downloads list also end on quit. Saved copies, transferred files and the system clipboard have independent lifetimes. |
| AI quota | Optional daily summaries cover up to 30 days in `quota-days-v1.json`. Disable or clear them under daily history. Accounts within a service share the same history. |

### Optional data in 5.0

- **Carry-over** starts with an empty selection. Packing writes only checked text, images, file references or task drafts to `Carry-v1/` in plain text. Images include flattened marks. The local archive is limited to 16 MiB and expires in 1, 4, 12 or 24 hours. Retrieval requires another selection. Clear the copy manually after use or let it expire. If the app is closed or the module is disabled, cleanup waits until the next check. Keep sensitive data out of the case.
- **Marked requests and tutorials** discard in-memory drafts on close. You control exported files and clipboard copies. **Saved fixes** share the local memory database. Problems, solutions, tags and optional screenshots are written on explicit save. Delete the entry to remove its picture.
- **Context reminders** store the chosen app, document or folder path, disk identifier, message and repeat setting locally. **Time price tags** save deferred purchases and due times. Wishes and confirmed expenses are separate records. **Qing's wardrobe** stores progress, milestone dates and appearance preferences.
- **Setup sharing** writes selected switches, layouts, click actions and eligible hotkeys to a JSON file you choose. Application identifiers in wheel rules and tile names can reveal habits. Imports show changes before applying and exclude personal routines, credentials, device pairings and permissions. Re-enabled modules can resume prior local behavior.
- **Grouped waits** reuse existing task events. **Media coordination** and **episode limits** inspect selected players, media identifiers, progress, output devices or a selected browser region during the session. Resuming music requires confirmation. **Player buttons** send temporary identifiers, predefined labels and availability to a paired phone with a separate grant. The app checks the foreground app, window and control before each press. Disconnecting removes the buttons.

## Permissions you may encounter

| System capability | Purpose and user controls |
| --- | --- |
| Screen recording | Region captures, manually recorded steps, browser end markers, monitoring, live pins, captions and region sharing read screen content. Text and code recognition run locally. Pause or stop continuous tasks, and review redactions before copying or sharing a screen image. |
| Accessibility, input and automation | Selected text, window placement, selected document paths, media playback and button control, paste, side buttons and the desk guard may use these controls. A selection fallback may briefly use Copy and try to restore the clipboard. Other clipboard tools can see it and concurrent writes can interrupt restoration. Use the macOS lock screen to protect a session. |
| Camera, microphone and speech recognition | Gestures and optional phone-screen scanning use the camera. Scanning stops the preview on capture or timeout. Dictation for logs and screenshot notes uses the microphone while held. The app processes them locally without storing the original audio or video. Text input remains available without dictation. |
| Files and folders | Used for dropped files, pet imports, open-file checks, download monitoring and exports. Open-file checks can show process names and paths. Download monitoring must be started by the user. Manage downloaded, transferred and exported copies separately. |
| Local network | Phone pairing listens on a selected address. Pet visits use Bonjour only when you invite or look for a guest. Grant or withdraw individual capabilities and disconnect when finished. |

Disable tools under Toolbox → Module Manager. Revoke system permissions in macOS System Settings → Privacy & Security. Labels vary by release. Turning off a module retains its preferences and saved data. Re-enabling it can resume earlier automation choices.

## Network and third parties

- **Pet visits** start only on request. Devices on the LAN may see a temporary room name and network address. Use a trusted local network. Privately share the one-time invitation for the TLS connection and check the room in person. Both users must agree. Invitations last three minutes, sessions up to 30 minutes with one peer. Only fixed interactions are available. Ending the session clears the visit log. Copying the invitation updates the system clipboard. Overwrite it after use. The local rehearsal needs no network.

- **Phone remote** is off by default. Compare the numbers on both devices and approve on the Mac. The page loads over local HTTP. Commands and payloads use separate application-layer encryption and verification. On untrusted networks someone could replace the page. Pair only on a private network you control. Keep the QR code private. Pointer control, logging, transfers, screenshots and live regions each grant access to the paired phone. Disconnecting ends session grants. It cannot recall files already received.
- **Translation and speech** use Apple system facilities. Language packs and voices may require a download. Installed on-device translation uses no developer API. Links and files opened in other apps are subject to their data and network policies.
- **AI quota** has no scheduled network queries by default. A manual query or an explicitly enabled schedule asks the locally signed-in Codex CLI for quota. The client may access its service. Life Partner does not read login credentials, browser cookies or session files directly. The optional Claude Code status line forwards percentages and reset times to the app.
- **Task status** uses opt-in local command hooks. The bundled helper processes client events, forwarding only tool, task identifier and state over a local channel. Connecting or removing client configuration requires confirmation. Existing configuration is backed up before changes. External clients operate under their own rules and approval controls.

## Stop, back up and remove

1. Save any session material you need and stop monitoring and phone sharing. Remove task hooks and the quota status line from their respective integration panels. Review manually added snippets and client configuration backups.
2. Delete individual records, words and saved memories in their tools. For a full data backup, quit first and copy the entire support folder, including database sidecar files. Preferences are stored separately by macOS. CSV covers the daily ledger only.
3. To uninstall, disable login launch, remove widgets and quit. After checking backups, remove unneeded files in the support folder and the app itself. To reset **all** preferences, you may run `defaults delete local.wkbuddy.mac` after quitting. System permissions, caches, exports, external configuration and backups require separate handling.

**When asking a question on GitHub**, use sample data. Keep personal logs, clipboard contents, pairing QR codes, keys, unredacted diagnostics and private screenshots out of public issues.
