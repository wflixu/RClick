# Changelog

All notable changes to RClick are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed
- Default Open With apps now include Terminal only; Visual Studio Code remains available from the preset list
- The Run Arguments and Environment Variables editors were removed from app settings, along with the README promise, because the sandboxed launcher never applied them
- Copy Path now copies every selected item, one path per line, and writes file URLs so Finder can paste the files themselves. Copy File Name copies every selected item's name the same way
- Keep Finder workspace icon caches warm with background preloading and main-thread image resizing
- Use lightweight heartbeat replies and reconnect from the last peer activity
- Direct Delete now always asks for confirmation before permanently removing files. Hold Option while choosing it to skip the prompt

### Added
- ZIP actions: **Compress to ZIP** for a single folder, and **Extract Here** / **Extract to Folder…** for a single ZIP file. Extraction follows Finder's single-top-level-folder behavior, and existing names receive a numeric suffix instead of being overwritten
- Settings backup: export the full configuration as JSON, import it on the same or another Mac, and export the app's logs
- Copy File Name action, which puts the selected item's name (without its path) on the clipboard
- Built-in app presets, per-app toolbar/context-menu visibility, and none/simple/original icon styles
- Automatic/on/off containing-folder behavior for terminal and other apps, with compatible persistence and IPC
- Offline Copy Path and a clickable hint that quietly relaunches the host
- Settings open on manual launch/reopen while hint-triggered and detected login launches stay quiet

### Fixed
- IPC messages are decoded only from the signed JSON data; changing the plaintext `payload` field no longer changes the decoded data. Signing keys are generated per install in the shared App Group container, and messages signed with the pre-2.4 fixed key are only recognized to prompt a Finder-extension reload
- File actions no longer percent-decode raw Finder paths, so names containing `%xx` are handled literally
- ZIP operations no longer deadlock when `ditto` writes large stderr output, ignore hidden metadata when deciding the extracted folder layout, and retry output naming when another operation claims the name
- Updates no longer report success when the install failed. Installation errors are surfaced, the staged bundle's version is checked before it replaces the old app, and a failed relaunch keeps the current app running instead of quitting
- Updating from outside /Applications installs the new version and moves the old copy to the Trash, and an older RClick instance now quits itself as soon as a newer one starts. Two copies used to stay on disk and handle every Finder click twice
- External disks and mounted disk images no longer wear RClick's app icon in the Finder sidebar. RClick declares the `externaldrive` symbol, so those entries keep a drive icon instead
- Reset All Settings now restores apps, actions, file types, common folders and preferences instead of only writing a log line
- New-file auto-rename no longer depends on fixed delays: it waits for Finder to become active, so it stops missing the rename step on slow folders
- Auto-rename now explains the missing Accessibility permission once (granted to the RClick app, not the Finder extension) instead of failing silently
- Direct Delete skipped the confirmation even when the menu item was not marked "skip confirmation". It now skips only when Option was held while the menu was built, matching the title the user saw
- Update Finder extension and Accessibility settings links and version-specific guidance
- Refresh permission status on window focus and while the page is visible

### Removed
- The `custom_menu.json` layout and the Settings → General → Custom Menu controls. The menu is now always built from the apps, actions, new-file types and common folders configured in Settings

## [2.3.1] - 2026-10-14

### Fixed
- RClick no longer shows up in the Dock. The app declared no `LSUIElement` and left the Dock by switching its activation policy from inside `applicationDidFinishLaunching`, so any launch that failed before reaching that call — a startup failure, or a bad first launch after installation — stayed a foreground app with a Dock icon until the Dock was restarted. It is declared as an agent now, so it never appears there at all

## [2.3.0] - 2026-09-16

### Changed
- Builds clean against the macOS 27 SDK with Xcode 27, with no compiler warnings

### Fixed
- RClick quit instantly and silently whenever it could not open its configuration database. It now reports the cause and exits cleanly instead of trapping. The case seen in the wild is a build that is not properly code-signed, which cannot reach the shared App Group container

## [2.2.1] - 2026-09-13

### Added
- Custom menu layout: arrange top-level and nested items in `custom_menu.json`
- French localization
- Simplified Chinese, Japanese and Spanish names for the built-in new-file types (Word 文档 / Excel 表格 / PowerPoint 演示文稿)
- About: live star count and a link to the issue tracker

### Changed
- Settings: the custom menu is applied only when you press "Apply", so editing the file no longer changes the Finder menu mid-keystroke
- Settings: the About tab is rebuilt around the update status, with the description folded into the identity block
- Settings: launch-at-login now leads the General toggles
- Menu layout switches moved into the shared app group, alongside the other preferences

### Fixed
- Adding or deleting an app could leave the Finder menu unchanged until the next heartbeat
- A failed save was silent; it now surfaces in the settings window
- Checking for updates reported "Failed to Check for Updates" even when the app was simply up to date
- A network failure during an update check was reported as "already up to date"
- The Japanese "Open With" submenu fell back to English
- AirDrop was untranslated in Simplified Chinese
- A one-time migration preserves existing menu layout settings after their move to the app group

### Removed
- 20 localization keys that nothing referenced
- The extension's string catalog no longer carries 131 unused copies of the app's strings

## [2.1.0] - 2026-07-12

### Changed
- Replace Full Disk Access (FDA) with Security-Scoped Bookmark permission model
- File operations (delete, create, hide, unhide, AirDrop) now prompt for per-folder authorization
- Settings: "Full Disk Access" row replaced with "Folder Permissions" management

### Removed
- Full Disk Access detection, guide alert, and settings UI
- `PermissionChecker.hasFullDiskAccess()` and related FDA methods
- Language picker in Settings (language is now fully auto-detected)
- Custom language detection logic (`AppLanguage` enum, `currentLanguage`, `localizedBundle`)

## [2.0.4] - 2026-07-05

### Fixed
- Add sandbox entitlement for FinderSyncExt to fix menu rendering in protected directories
- Set proper icons for collapsed parent menus in FinderSync
- Isolate DMG and ZIP staging into separate subdirectories to prevent artifact corruption
- Prevent nested `.app` in release ZIP caused by stale DMG temp copy

### Changed
- Bump `actions/checkout` from v4 to v5 in CI workflows

## [2.0.3] - 2026-07-04

### Fixed
- Preserve `.app` bundle structure in release ZIP archive
- Use `cp` + `ditto` + `keepParent` for correct `.app` ZIP packaging
- Avoid nested `.app` in release ZIP and DMG artifacts
- Remove stale "Create Blank File" menu item; add missing localization entries

### Added
- CI: GitHub Actions workflows for PR build verification and tag-triggered release

### Changed
- Select latest available Xcode version on CI runner
- Lower `objectVersion` for Xcode 26.0.1 CI compatibility

## [2.0.1] - 2026-06-28

### Added
- Trilingual localization with String Catalogs (zh-Hans, en, ja)
- Editable blank file creation from templates
- Draggable settings menu ordering for customizing menu appearance
- Quick-access folders master toggle (default off)
- CI: Add GitHub Actions workflows for PR build and tag release

### Fixed
- FinderSync menu click unresponsiveness after localization refactor
- Sandbox permission issues for FinderSync Extension
- VS Code detection with percent-encoded path double-encoding
- Toolbar icons disappearing after settings refactor
- Heartbeat monitoring logic for extension health checks
- Menu item default values and collapse toggle not applying correctly
- Chinese menu title truncation in Finder context menu
- Common folders icon not matching system directory appearance
- Dark mode icon adaptation for SF Symbols using `paletteColors`
- File type icon three-level fallback strategy
- `onChange(of:)` deprecation warning on macOS 14+

### Changed
- Swift 5 → Swift 6.2 migration with full concurrency checking
- Settings UI refactored to unified `Form` layout
- macOS 15.6 + Xcode 16.4 compatibility as minimum requirement
- Menu icon loading now uses memory cache for instant display
- New file icons prioritize system app icons when available
- FDA (Full Disk Access) permission guidance and detection

### Performance
- Menu icon loading now uses memory cache for instant display on subsequent right-clicks

## [1.7.2] - 2025-09-27

### Changed
- Code signing and entitlements configuration for FinderSync Extension
- Improved extension loading reliability

## [1.7.0] - 2025-09-27

### Added
- Initial stable release with core Finder context menu features
- Open with External App support
- Copy Path functionality
- Delete Directly (bypass Trash)
- Hide / Unhide file toggle
- AirDrop sharing
- Create New Files from templates
- Quick Access Folders
- Dark Mode support

---

[2.0.4]: https://github.com/wflixu/RClick/releases/tag/v2.0.4
[2.0.3]: https://github.com/wflixu/RClick/releases/tag/v2.0.3
[2.0.1]: https://github.com/wflixu/RClick/releases/tag/v2.0.1
[1.7.2]: https://github.com/wflixu/RClick/releases/tag/v1.7.2
[1.7.0]: https://github.com/wflixu/RClick/releases/tag/v1.7.0
