# ClipRoll

A native macOS 26+ menu-bar clipboard manager for text and images, built with SwiftUI and AppKit. Search everything you copied (including text inside images), pin clips, preview and zoom images, convert them to PNG/JPEG/WebP and queue several pastes. History stays on your Mac.

<p>
  <img src="docs/history-dark.png" alt="ClipRoll history in dark mode" width="380">
  <img src="docs/images-light.png" alt="ClipRoll image gallery in light mode" width="380">
</p>

## Install

1. Download `ClipRoll.zip` from the [latest release](https://github.com/theophile-wallez/cliproll/releases/latest). It is a universal app (Apple silicon and Intel) for macOS 26 or later.
2. Unzip it and move `ClipRoll.app` to `/Applications` (or `~/Applications`).
3. First launch: the release is ad-hoc signed, not signed with an Apple Developer ID or notarized, so Gatekeeper blocks it. Either remove the download quarantine once:

   ```sh
   xattr -dr com.apple.quarantine /Applications/ClipRoll.app
   ```

   or open it, choose **Done** in the warning, then click **Open Anyway** in **System Settings → Privacy & Security** (Control-click → Open no longer bypasses Gatekeeper since macOS 15).

Each release also ships `ClipRoll.zip.sha256`; check the download with `shasum -a 256 -c ClipRoll.zip.sha256`. Releases don't update themselves: download the new zip and replace the app.

## Privacy

ClipRoll makes no network requests: no uploads, analytics, accounts or sync. Clipboard history and recognized text stay on this Mac. Pins, and history when **Keep history after quit** is on, are saved unencrypted in `~/Library/Application Support/ClipRoll`. Text recognition uses Apple Vision on-device. See [Settings and privacy](#settings-and-privacy) for the details and limits.

## Getting started

Choose **Start clipboard history** on first launch. Allow clipboard access if macOS asks. ClipRoll samples changes about every 0.4 seconds and doesn't import clipboard contents from before startup. Rapid copies between samples may be missed. The menu-bar cards briefly show a checkmark for a successful copy.

Click the cards or press **⌃⌥V**. Drag the popover's top edge away from the menu bar to keep it floating over other windows. Close that window to return to the menu-bar popover. The layout menu next to search switches between Standard, Compact and Expanded Gallery. The last layout is remembered.

- **Find and copy:** Type to search the original text, source app, filename, pixel dimensions or text recognized in an image. Use arrows to navigate. Click a clip, press Return or press **⌘1–⌘9** for one of the first nine filtered results while history is open. Use **⌘V** in the destination. **⌘F** focuses search; **Esc** backs out.
- **Pins:** Hover a row and click its pin, press **⌘P**, or use the context menu. The pin beside the tabs filters any view to pins. Pins are saved locally even with ordinary history saving off, and survive clearing, expiry and restarts. They have a separate limit of 100 clips or 128 MiB; ClipRoll refuses additional pins rather than deleting old ones. Unpin to return a clip to ordinary retention. Right-click to delete one clip, including a pin.
- **Preview:** Hover an image for a floating, non-interactive preview, or click the eye or press **Space** for a full preview (**⌘Y** while typing a search). Drag from history or a fitted preview to export the original PNG. Copy image always copies the full image, not the visible crop.
- **Zoom and pan:** Double-click a detail, pinch or **⌘-scroll** to zoom around the pointer. When zoomed, drag or scroll to pan. Double-click again, click the zoom readout or press **Esc** to fit. The readout is relative to fit. **⌘+** and **⌘−** step in and out, **⌘0** fits, and **⌘1** shows actual pixels for images larger than the viewport. **⌥-arrows** pan; plain arrows still switch clips.
- **Image tools:** In preview, **Extract text** shows editable Apple Vision results. Recognition runs on this Mac, one image at a time; the first run may take longer while Vision initializes. **Convert** copies PNG, JPEG or WebP without saving a file. Set the longest edge in pixels or leave it blank to preserve size, subject to WebP's 16,383-pixel limit. Resizing preserves proportions and never upscales. PNG is lossless; JPEG flattens transparency onto white. Set quality for JPEG and WebP. Use **⌘Return** in these tools to copy. The receiving app must support the chosen clipboard type.
- **Text actions:** Right-click a clip or open **…** in its preview. Recognized content offers opening HTTP(S) links, composing email, copying domains, converting colors, formatting or minifying JSON, and copying code as Markdown. Links and email open only on request. Code is never executed. Derived copies don't replace the original in history.
- **Paste queue:** **⌘-click** clips, use **⌘Return** in history, or activate the checklist and select clips in paste order. Numbers show the order. Switch to the receiving app and press **⌃⌥⇧V** for each clip. This optional command requests macOS Accessibility permission to send a single ⌘V to the active application. If prompted, allow ClipRoll in **System Settings → Privacy & Security → Accessibility**, then retry. ClipRoll cannot confirm that a receiving app accepted the paste. **Copy next** followed by manual **⌘V** works without that permission or if the shortcut is unavailable. Clear the queue with its count button. The queue never survives quit or keeps expired or deleted clips alive.

## Settings and privacy

Click the **gear** in the toolbar or press **⌘,**. History, Ignored Apps and About open inside the current panel, including when detached. Click **×** or press **Esc** to go back to your clips. In Ignored Apps, Esc clears a search first. **⌘F** goes to app search. About shows the version, build and shortcuts.

Use **Save Changes** or **⌘S** on History to apply edited limits. You can switch tabs before saving. An outside click keeps drafts in memory for the next opening, not on disk. Ignored apps and **Launch at Login** change immediately. Launch at Login uses the built-in macOS login item for the installed app, not a helper. If macOS requires approval, allow ClipRoll in **System Settings → General → Login Items**.

- **History** defaults to 250 unpinned clips, 24 hours and 128 MiB of text and encoded image payloads. Oldest clips go first. Recopying resets the timer. Expiry runs even when paused and on reopening. With timed expiry disabled, the count and storage limits still apply. Decoded images, OCR and runtime overhead are separate. The lazy grid decodes visible thumbnails on demand, reuses them for instant preview and releases them on disappearance.
- **Keep history after quit** is on by default for new installations. You can turn it off before starting history or later in Settings. Upgrades preserve earlier choices, including older pins-only sessions. Saved text and images, source metadata and recognized text return on launch within your retention limits. On normal quit ClipRoll finishes any pending copy, checks for a newer one and flushes pending writes. Reopening the menu does not clear history. Disabling saving removes unpinned disk copies while keeping the in-memory session. **Clear History** removes unpinned history from memory and the archive. Neither action clears the system clipboard. ClipRoll can only prune expired files while running or when next started.
- **Local storage (2.4+):** ClipRoll saves clips and pins without app-level encryption in `~/Library/Application Support/ClipRoll/History-v2`. The folder is owner-only (0700), excluded from backup and contains individual checksummed files (0600). Other software running as your user may be able to read them. If the archive cannot be opened, ClipRoll pauses saving and leaves it intact. No clipboard uploads, analytics or sync.
- **Upgrading from encrypted history:** Launching, saving, pinning and updating no longer require the Keychain. To bring over older clips, choose **Settings → History → Import Previous History…**. Only this action may prompt for macOS Keychain authorization. Import merges duplicates, preserves pins and applies the current limits (only pins are imported when history saving is off). Denying access leaves new history working. The original encrypted `History-v1` folder and its Keychain item are left intact; clearing or expiring current clips does not erase this separate archive.
- **Ignored Apps** skips new copies from checked apps. Search by name or bundle ID or choose **Add App…**. Changes apply immediately but don't remove previous clips. Attribution is best effort: macOS does not reliably identify clipboard writers. ClipRoll uses the active app, app-switch notifications and the optional `org.nspasteboard.source` marker. Unmarked background copies may still be captured.
- Concealed, transient and auto-generated copies are ignored, but not all apps mark sensitive data. **Pause** before copying sensitive material. Resuming skips changes made during the pause. Other clipboard managers operate independently.

ClipRoll accepts plain text up to 1 MiB, common bitmaps and single local image files copied from Finder. Images over 64 MiB encoded, 48 MP, or 32,768 pixels on a side are skipped. Ordinary image copies restore full-size PNG content, not Finder files, rich formatting or video. Non-PNG formats use the first frame.

## Build and test

Building needs the macOS 27 SDK: Xcode 27 or its Command Line Tools (Swift 6.4). The app it builds runs on macOS 26 or later. SwiftPM resolves the pinned [libwebp package](https://github.com/SDWebImage/libwebp-Xcode/tree/1.6.0) for in-memory WebP encoding. Its license and patent notices are bundled. The ALT Mistral typeface is used when installed; otherwise the system font is used.

```sh
git clone https://github.com/theophile-wallez/cliproll.git && cd cliproll
bash build.sh test
bash Tools/preview.sh
bash build.sh install
open ~/Applications/ClipRoll.app
```

`bash build.sh` builds for this Mac's architecture. `CLIPROLL_ARCHS="arm64 x86_64" bash build.sh` builds a universal binary, as the release workflow does: pushing a `v*` tag builds, ad-hoc signs and zips the app on GitHub Actions and attaches `ClipRoll.zip` and its SHA-256 to a GitHub Release.

The tests use generated samples, private pasteboards, isolated preferences, temporary folders and injected archive keys. The preview command writes light and dark offscreen native captures to `.build`; they show layout, not live wallpaper refraction or active glass button effects.

`bash build.sh` builds without installing. Installation validates the bundle and local ad-hoc signature, swaps in the new build, preserves the prior bundle under `.build`, checks executable equality and reports login status. Local builds aren't notarized; macOS may ask for clipboard or Accessibility permissions again after an update.

**Live updates (2.1+):** `bash build.sh install` asks the previously running copy to check for unsaved state, finish pending captures and verify its saved records against memory. It waits for that copy to quit before reopening the installed build in the background. A stopped app stays stopped. A pre-2.1 session, memory-only clips, a paused session, an active paste queue, unfinished edits or a storage failure can defer the restart. No process is force-quit. If deferred, save your work and resolve the cause, then rerun the install or reopen manually. Quitting a memory-only session loses its unpinned clips. Enable **Settings → History → Keep history after quit → Save Changes** before quitting to retain them within your limits.
