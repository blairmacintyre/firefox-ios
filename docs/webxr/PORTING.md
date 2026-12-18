# WebXR Browser: porting inventory

WebXR Browser is a fork of Firefox for iOS with a native ARKit-backed WebXR implementation. This document lists everything the 2020 **WebXR Viewer** branch changed. It records how each change is carried onto the `webxr2026` branch, which is cut from current upstream `main`.

## Sources

| What | Where |
|---|---|
| Old branch | local `webxr` (tip `e2e299d71`, 2020‑07‑29) |
| Old base | local `main` (`f7c9bf7cc`, 2020‑06‑30). `git diff main webxr` is the clean XR delta. Do **not** diff against the 2019 merge-base: the last old commit (#6943) merged upstream in. |
| Old JS layer | `../webxr-ios-js` (last commit `69e8192`, 2020‑05‑20), built on `blairmacintyre/webxr-polyfill#minimal-for-app` |
| Frozen export | [`legacy-2020/`](legacy-2020/): original files at their original paths, plus patches. Reference only. Nothing there is compiled. |
| New base | upstream `main` @ `release/v162.1` (`0d5a8872b1`, 2026‑12‑16). Merge newer upstream release branches forward over time. |

### `legacy-2020/` layout

- `files/`: verbatim copies at their 2020 paths.
  - The XR core: `Client/Frontend/Browser/XR/**` and `Tab/Tab+WebXR.swift`.
  - App glue.
  - xcconfigs, entitlements and the XRViewer scheme.
  - `Settings.bundle/Root.plist`.
  - `LaunchScreen.xib`.
  - The XR Viewer icon sets, splash images, favicon and share-extension icons.
- `patches/modified-upstream-files.patch`: every edit to a pre-existing upstream file, excluding the project file, `package-lock.json` and test `Info.plist` version bumps.
- `patches/project.pbxproj.patch`: the old project-file diff, for reference only.
- `patches/all-changed-files.txt`: all 285 changed paths with their A/M/D status.

## Decisions (Phase 0)

- **Name:** "WebXR Browser". Every user-visible "Firefox" or "XRViewer" becomes "WebXR Browser". "Based on Firefox for iOS" appears in About/Settings, the App Store description, and the licenses page. MPL‑2.0 notices stay intact.
- **Publisher:** Blair MacIntyre for now; later possibly an LLC or Northeastern University. Signing team `JK436Z482E`.
- **Bundle IDs:** `com.blairmacintyre.webxrbrowser` for release and `com.blairmacintyre.webxrbrowser.dev` for dev. The app group is `group.com.blairmacintyre.webxrbrowser`. All of these live in one xcconfig, so a new publisher is a one-file change.
- **Base:** `firefox-ios`, not SampleBrowser.
- **Minimum iOS:** iOS 18 (decided in Phase 3). It runs on every device iOS 17 does (A12 and later), and XRKit needs its Swift 6 ARKit/Metal annotations and `UIWindowScene.effectiveGeometry`.
- **WebXR scope:** as much of the spec and its modules as ARKit can back. Slow paths are acceptable: raw camera images, depth images and meshes.
- **JS layer location:** the polyfill URL can be overridden in an in-app setting, defaulting to the bundled copy. This lets researchers point the app at their own build.

## Legend

- **Port:** carry the code over largely as-is (modernized, moved into the `XRKit` package).
- **Redo:** same intent, rewritten against the current upstream code at its new location.
- **Drop:** not carried over.

## 1. XR core (new files): Port into `XRKit`

All of these are new in 2020 and self-contained. They move into a local Swift package (`XRKit`) instead of `Client/`.

| 2020 file | Lines | Disposition / notes |
|---|---:|---|
| `XR/ARKController/XRARKController.swift` (+ `+ARSessionDelegate`, `+ARSessionObserver`, `+AppState`, `+Frame`, `+Camera`) | 1,112 | **Port.** Becomes the core of one app-wide `XRSessionManager`, not one per tab. Remove deprecated ARKit API use. Add Swift concurrency / `@MainActor`. |
| `+Anchors.swift` | 517 | **Port.** Re-map to the WebXR Anchors and Plane Detection modules. |
| `+Images.swift` | 450 | **Port.** Re-map to the image-tracking draft (`trackedImages`). |
| `+WorldMap.swift` | 400 | **Port** as a vendor extension. Disabled in private tabs. |
| `XRARKMetalController.swift`, `XRARKControllerProtocol.swift` | 215 | **Port.** The camera-feed view behind the transparent web view. |
| `XRMetal/*` (renderer, geometry, shaders, materials, …) | ~1,700 | **Port.** Debug visualisation (planes, anchors) and the video background. The `XRShaderTypes.h` bridging-header import becomes a package-internal C target or a Swift-only struct. |
| `XRWebController.swift` | 869 | **Redo.** Becomes a `TabContentScript` (upstream's message-handler pattern) plus a versioned bridge protocol. Its web-view-creation responsibilities go away. |
| `XRMessageController.swift` | 607 | **Redo.** Alerts and toasts restyled with upstream ComponentLibrary / Toast. |
| `XRAppState.swift`, `XRAppStateController.swift` | 340 | **Port**, slimmed down. Some state may move into upstream's Redux store if the UI needs it. |
| `XRConstants.swift` | 163 | **Port.** Message names become a versioned protocol enum. Settings keys move to in-app settings. |
| `XRUtilities.swift`, `XRHitTestResult.swift` | 225 | **Port.** |
| `XRRequestXRPermissionsViewController.{swift,storyboard}`, `XRSwitchInputTableViewCell.*`, `XRSegmentedControlTableViewCell.*`, `XRActivityIndicatorButton.swift` | ~360 | **Redo** in code or SwiftUI. Per-origin, per-feature permissions. Nothing is persisted in private tabs. |
| `Resources/webxrShim.js` | 169 | **Redo.** Built through upstream's `npm run build` user-script pipeline. Lazy-loads the full polyfill from the bundle, or from the user-configured URL. |
| `Resources/webxrPolyfill.js` | 1 (minified) | **Drop.** Replaced by the rebuilt `webxr-ios-js` output, bundled at build time. |
| `Tab/Tab+WebXR.swift` | 985 | **Redo.** Split into `XRSessionManager` (session lifecycle), the content script (bridge) and thin Tab/BVC hooks. Remove the `setupWebXRWebView()` custom web view; configure upstream's `TabWebView` instead. |

## 2. Hooks in upstream code: Redo

| 2020 location | What it did | New location (upstream `main`) | Notes |
|---|---|---|---|
| `Tab.swift`: `#if WEBXR` per-tab `arkController` / `webController` / `messageController` / `stateController` | Each tab owned its own ARKit stack | `firefox-ios/Client/TabManagement/Tab.swift` | **Redo.** One app-wide `XRSessionManager` (or one per window scene) attaches to the selected tab. A tab holds at most a weak reference or session ID. |
| `Tab.swift`: web-view creation replaced by `setupWebXRWebView()` | Custom web view with XR message handlers | `Tab.createWebview(with:configuration:)` (`Tab.swift:537`) | **Redo.** Keep upstream's `TabWebView`. Register an `XRContentScript` via `tab.addContentScript(_:name:)` from `BrowserViewController.tab(_:didCreateWebView:)` (`BrowserViewController.swift:4497`), the way the other content scripts are added. |
| `Tab.swift`: shim injection at document start (remote polyfill URL from `UserDefaults`) | Exposed `navigator.xr` | `firefox-ios/Client/Frontend/TabContentsScripts/UserScriptManager.swift` plus the webpack bundles (`npm run build`, `firefox-ios/Client/Frontend/UserContent/UserScripts/MainFrame`) | **Redo.** Add the shim as a main-frame, document-start user script. It lazy-loads the bundled polyfill, or the URL from the **JS layer URL** setting. |
| `Tab.swift`: `webViewContainer.subviews[0].removeFromSuperview()` ×4, `stateController.setWebXR(false)` on load/reload/back/forward | Tore down the camera view on navigation | Navigation entry points in `Tab.swift` and `BrowserViewController+WebViewDelegates.swift:599` | **Redo** as `XRSessionManager.end(for: tab)`, called on navigation commit, tab close and tab switch. No view-hierarchy hacks. |
| `BrowserViewController.swift`: `viewWillTransition` → `arkController.viewWillTransition(to:)` | Rotation | `firefox-ios/Client/Frontend/Browser/BrowserViewController/Views/BrowserViewController.swift:1716` | **Redo.** One-line forward to `XRSessionManager`. |
| *(new)* camera view behind the web view | The camera view was inserted under the web view in `webViewContainer` | `BrowserViewController.contentContainer` (`ContentContainer`, `firefox-ios/Client/Frontend/Components/ContentContainer.swift`) | **Redo.** Insert the Metal view below the tab's web view inside `contentContainer`. The web view is made non-opaque only while a session is active. |
| `BrowserViewController+WebViewDelegates.swift`: `didStartProvisionalNavigation` → `webController.onStartLoad` | Ended or paused the session on navigation | `.../BrowserViewController/Extensions/BrowserViewController+WebViewDelegates.swift:599` | **Redo** (a single call into `XRSessionManager`). |
| *(implicit in 2020)* tab switch | Paused the session | `TabManagerDelegate.tabManager(_:didSelectedTabChange:previousTab:isRestoring:)` | **New hook.** Pause or end XR for `previousTab`. |
| *(2020: app delegate notifications)* background/foreground | ARKit shutdown delay | `SceneDelegate.sceneDidEnterBackground` / `BrowserViewController.sceneDidEnterBackgroundNotification` (`BrowserViewController.swift:947`) | **Redo** per scene. Honour the `secondsInBackground` setting. |
| `TabScrollController.swift`: no toolbar re-show while `state.webXR` | Fullscreen XR | `firefox-ios/Client/Frontend/Browser/TabScrollController/` (`LegacyTabScrollController`, `TabScrollHandler.showToolbars/hideToolbars`) | **Redo.** While XR is active, hide the toolbars and suppress scroll-driven re-show. Check both the legacy and new scroll handlers, and the bottom address bar. |
| `PageActionMenu.swift`: WebXR Debug, Switch Camera, Reset Tracking (reset / remove anchors / save / load world map), Enter Fullscreen (Stop AR commented out) | XR controls in the page menu | `firefox-ios/Client/Frontend/Browser/MainMenu/` (MenuKit, Redux) | **Redo** as a "WebXR" submenu, shown only while a session is active. Add an explicit **Exit XR** button overlaid in the fullscreen session. |
| `AppMenu.swift`: Home button loads `homeURL` from `UserDefaults` | XR home page | Homepage / new-tab settings | **Redo.** Set the default homepage to the WebXR Browser start page (configurable). Don't patch the menu. |
| `AppDelegate.swift`: `registerWebXRDefaultsFromSettingsBundle()`; start local `WebServerXrViewer` in dev builds | Settings defaults and the dev server | `firefox-ios/Client/Application/AppDelegate.swift` | **Redo.** Register defaults in the WebXR settings model. Start the dev server only behind the dev build flag and a setting. |
| `Shared/UserAgent.swift` | UA token | `BrowserKit/Sources/Shared/UserAgent.swift` (`uaBitFx`, line 201) | **Redo.** Watch `FXIOS-13391`: some sites special-case the `FxiOS/` token. |
| User-visible "Firefox" strings | Rebrand | `BrowserKit/Sources/Shared/AppName.swift` (`AppName.shortName = "Firefox"`) plus a sweep of `firefox-ios/Shared/Strings.swift` and the `Info.plist` usage strings (e.g. `NSCameraUsageDescription`) | **Redo.** |
| *(new)* WebXR settings screen | Replaces `Settings.bundle` | `firefox-ios/Client/Frontend/Settings/Main/` (`AppSettingsTableViewController.swift`, add a `WebXR/` section) | **New.** |

## 3. App glue, configuration and branding

| 2020 file | Disposition |
|---|---|
| `Client/Application/AppDelegate+WebXRViewer.swift` | **Redo.** Defaults come from the in-app WebXR settings, not `Settings.bundle`. |
| `Client/Application/Settings.bundle/Root.plist` | **Redo** as an in-app "WebXR" settings screen. Keys: `homeURL`, `polyfillURL` (a **user-configurable JS layer**, defaulting to bundled), `secondsInBackground` (60), `distantAnchorsDistance` (3 m), `alwaysAllowWorldSensing`, `exposeWebXRAPI`, plus debug options. |
| `Client/Application/WebServerXrViewer.swift` | **Redo** as a dev-only option: a local GCDWebServer, or upstream's `WebServer`, serving a `Web/` folder on port 8080 for testing local JS builds. |
| `Client/Configuration/XRViewer{,Dev}.xcconfig` | **Redo** as `WebXRBrowser{,Dev}.xcconfig`. Holds the display name, bundle ID, team and app group, and blanks every Mozilla service key (Adjust, Sentry, Glean, MLPA, Pocket, …). |
| `Client/Entitlements/XRViewer*.entitlements`, `Extensions/Entitlements/XRViewer*.entitlements` | **Redo** with the new app group and keychain group. |
| `XRViewer.xcscheme`, `NotificationService.xcscheme`, `Fennec*.xcscheme` edits | **Redo** as a `WebXRBrowser` scheme. The NotificationService extension is dropped along with push. |
| `Client/Client-Bridging-Header.h` (`XRShaderTypes.h`) | **Redo** inside `XRKit`. |
| `LaunchScreen.xib` (full-bleed splash, black background) | **Redo** with new "WebXR Browser" artwork. |
| AppIcon / AppIcon_Beta / AppIcon_Developer, splash, favicon, tour-Welcome, ShareTo icons | **Redo.** Start from the XR Viewer artwork in `legacy-2020/files/`, re-labelled "WebXR Browser". Remove all Firefox logos, including from `firefox-ios/Client/Assets`, onboarding, the home-page wordmark and the widgets. |
| `Client/Info.plist` (URL scheme `xrviewer`, activity type, UIFileSharing) | **Redo.** URL scheme `webxrbrowser`, activity type `com.blairmacintyre.webxrbrowser.browsing`. Camera and motion usage strings name WebXR. |
| `Strings.swift` + `QuickActions`, `UIAlertControllerExtensions`, `TabTrayControllerV1`, `AppSettingsOptions`, `ReaderModeHandlers`, `UserActivityHandler`, `SiriShortcuts`, `MenuHelper`, `RemoteTabsPanel`, `QRCodeViewController` | **Redo.** Upstream strings now use `AppName.shortName` / `.longName` in most places, so the rebrand is mostly a matter of changing `AppName`. Then sweep for any remaining literal "Firefox" in user-visible English strings. Non-English localizations are not shipped at first. |
| `Shared/UserAgent.swift` (`WebXRViewer/x.y` UA token) | **Redo.** Replace `FxiOS/` with `WebXRBrowser/<version>` and keep the Safari tokens, so sites see a WebKit browser. |
| `Shared/AppConstants.swift` (telemetry off, FxA client ID) | **Redo.** Upstream reworked this. Telemetry and Mozilla services are disabled through build settings and feature flags, not by editing constants. |
| `Push/PushConfiguration.swift` (`xrv` autopush) | **Drop.** Push is not used. |
| `AppDelegate.swift`: Adjust and Leanplum commented out | **Redo** by disabling through the xcconfig and feature flags (Leanplum no longer exists upstream). |
| `UnifiedTelemetry.swift` appName | **Drop.** Glean is disabled entirely. |
| `ClientTests/MockAccount.swift`, `XCUITests/*` string tweaks, ~25 test `Info.plist` version bumps | **Drop.** Tests are adjusted to the new branding as needed. |
| `.gitignore` (`Web/`) | **Port.** |
| `package-lock.json` | **Drop** (incidental). |

## 4. Mozilla services to disable or remove (Phase 2)

Prefer build-flag or feature-flag disabling, and hiding entry points, over deleting code. That keeps upstream merges small. Delete only where linking, entitlements or App Review require it.

| Service | Upstream location | Action |
|---|---|---|
| Firefox Accounts, Sync, send-tab, remote tabs | `RustFxA`, `Account`, `Sync`, settings/menus | Disable and hide UI. Never start the FxA state machine. |
| Rust application-services | `MozillaRustComponents` | **Keep.** Places (history and bookmarks) and logins storage depend on it. Only the FxA and sync parts go unused. |
| Push / autopush | `Push`, NotificationService extension | Remove the extension and APNs entitlement. Disable registration. |
| Glean telemetry, Nimbus experiments, Remote Settings | `Telemetry`, `nimbus.fml.yaml` | Disable upload. Nimbus runs with local defaults only, and no fetch. |
| Adjust, Sentry | `AppDelegate`, xcconfig | Disable (empty keys plus code guard). |
| Pocket / stories, sponsored tiles (Contile/UNIFIED_ADS), Merino / Firefox Suggest | Homepage, search | Disable and hide. |
| VPNKit | `BrowserKit/Sources/VPNKit` | Remove entry points. |
| LLMKit, SummarizeKit, QuickAnswersKit, MLPAKit, AppAttestKit | `BrowserKit/Sources/*` | Remove entry points. LLMKit is only a client for **Mozilla's hosted LiteLLM proxy**, authenticated with Apple App Attest tied to Mozilla's bundle ID. It serves page summaries and quick answers, and has no bring-your-own-key path. |
| WebCompatReporterKit | | Disable. |
| Default-browser prompts, marketing onboarding, What's New, microsurveys | Onboarding | Replace with a short WebXR Browser intro, or skip. |
| CI (Bitrise, Taskcluster) | repo root | Not used. Replaced by GitHub Actions or Xcode Cloud later. |

### What was done (Phase 2)

Everything hangs off one switch, `MozillaServices.enabled` (`firefox-ios/Client/Utils/MozillaServices.swift`, `false`; it lives in the Client module because BrowserKit is linked separately into the test bundle, so tests could not flip the app's copy). Search for it to find every guard.

- **Feature flags:** `FeatureFlagsProvider.mozillaServiceFlags` forces off the Nimbus flags for VPN, the microsurvey, hosted summarizer, Quick Answers, Firefox Suggest, Relay, Report Broken Site, Sent from Firefox, translations, the Mozilla-list ad blocker, ToS/ToU, multi-day onboarding and Fox Dash.
- **Telemetry and experiments:** Glean starts with upload disabled, and `GleanPingUploader` drops every ping. Nimbus runs on bundled defaults only, with no `fetchExperiments`. Nimbus messaging returns no messages, which removes homepage cards, surveys and notification messages.
- **Accounts and push:** `RustFirefoxAccounts.startup` is skipped, but `accountManagerInitialized` is still signalled. APNs registration and the Autopush verification are skipped.
- **Remote content:** Remote Settings periodic sync, the Firefox Suggest ingest, Merino stories and UNIFIED_ADS sponsored tiles are all off.
- **UI:**
  - First-run onboarding is skipped.
  - The Sync segment is gone from the tab tray.
  - Removed from Settings: the default-browser row, the account section, the Support section (telemetry toggles, feedback, SUMO, Show Tour), Notifications, Privacy Policy, Rate and Your Rights.
  - Removed from the main menu: the account row and the default-browser banner.
  - The sponsored-shortcuts toggle is gone.
- **Already inert:** Sentry only starts for Mozilla's bundle IDs; the wallpaper CDN URL and Nimbus URL are unset. Adjust is not in the codebase.
- **Tests:** upstream test classes that cover these paths set `MozillaServices.enabled = true` in `setUp`.

### What was done (Phase 3a: `XRKit`)

`XRKit/` is a local Swift package (iOS 18, Swift 6 language mode) holding the native XR core. It is self-contained and has unit tests (`XRKit/Tests`). The app wires it in separately (Phase 3b).

Phase 4 step 4 removed protocol v1 (see section 5). The v1-only parts below (its messages, frame data, YCbCr camera images, detection images and world maps) are gone from XRKit; they are in the history up to commit `c9de90e8f5`, for when image tracking and world maps come back as v2 extensions.

- **Bridge protocol v1 = the 2020 message set.** `XRBridgeMessage` lists the messages the `webxr-ios-js` polyfills send (`dist/webxr.js` and `dist/webxr-2.0.js` use the same names). Keeping them lets the old polyfill and its examples test the native side end to end before the JS rebuild. Phase 4 adds a new protocol version. The 2020 native code listened for `destroyDetectionImage` while the polyfill sends `destroyImageAnchor`; both are accepted.
- **`XRPageSession`** (the public entry point) replaces `XRWebController` and the logic in `Tab+WebXR.swift`. It takes bridge messages, asks its delegate (the app) for permission, runs ARKit and streams frame data back. It talks to the page through an `XRScriptEvaluator`, not a web view, so it is testable.
- **`XRSessionController`** replaces `ARKController`: the `ARSession`, configuration, anchors, detection images and world maps. It is `@MainActor`; ARKit delegate callbacks arrive on the main queue.
- **`XRCameraRenderer`** replaces `ARKMetalController`, `XRRenderer` and the `XRMetal/` scene graph (~1,700 lines) with one small renderer: the camera image plus optional plane outlines. The shader types are declared in Swift and Metal, so no bridging header is needed.
- **Frame sync (`XRFrameSync`).** The camera image for frame N is shown only after the page posts `onUpdate` for frame N, so virtual content and video match. Only `webxr-2.0.js` posts `onUpdate`; pages that never do (`dist/webxr.js`) get every frame unsynchronized, and a stalled page is skipped after 250 ms. The 2020 code waited for `onUpdate` unconditionally, so it never drew with `dist/webxr.js`.
- **Modernized:**
  - Hit tests use ARKit raycasts (the old `ARFrame.hitTest` is deprecated). The v1 type bits map onto raycast targets; feature points become an estimated plane.
  - Plane extents use `planeExtent`.
  - World maps use `NSData` zlib compression, which is compatible with maps saved by the 2020 app.
  - Callback names sent by the page are checked to be plain JS identifiers before any script is built.
  - JSON encoding rejects NaN and infinity instead of crashing.
  - `initAR` returns a random per-session ID instead of `identifierForVendor`, which was a cross-site tracking identifier.
- **Dropped or deferred:**
  - "Lite mode" (sharing a single plane) is gone; permission levels are minimal, world sensing and camera access.
  - The background world-map snapshot is gone; ARKit relocalizes after interruptions by itself.
  - The tracking-reset and "distant anchors" heuristics are gone; each new page session starts tracking fresh.
  - World maps are off unless the app enables them per tab (off in private tabs).
  - Scene depth and LiDAR meshes are not added yet.

### What was done (Phase 3b: app hooks)

The app-side code is in `firefox-ios/Client/Frontend/WebXR/`, a folder-synced group (new files there join the Client target automatically; tests go in `firefox-ios-tests/Tests/ClientTests/Frontend/WebXR/`).

- **Deployment target:** `IPHONEOS_DEPLOYMENT_TARGET = 18.0` in `WebXRBrowserCommon.xcconfig`. Every target-level override in the project file was removed (local packages are built for the app's target, so extensions declaring 15.0 could no longer import them). If upstream adds overrides back, remove them again.
- **Page stub (`Resources/WebXRStub.js`):** a page-world, main-frame, document-start user script added in `UserScriptManager` (not through webpack, which wraps scripts for the default world). It defines `navigator.xr` (`isSessionSupported` answers from `XRPageSession.isSupported`), and on the first `requestSession` removes itself and posts `xrLoadPolyfill`. Native then evaluates the bundled polyfill in the page world and calls `__webxrBrowserPolyfillLoaded(ok)`, and the stub forwards the request. Nothing is fetched from the network, so page CSP doesn't apply. Event listeners added to the stub are moved to the real `navigator.xr`.
- **JS layer (`Resources/WebXRLayer.js`):** built from the fork by `scripts/webxr/update_webxr_layer.py` (section 5). Until Phase 4 step 4 this was the 2020 polyfill, `WebXRPolyfill.js`. **Settings → WebXR → JS Layer** can name an http(s) URL to load instead (fetched natively, uncached, on each page's first `requestSession`); if it fails to load, the bundled copy is used and the page console says so.
- **`XRContentScript`:** a `TabContentScript` registered with `addContentScriptToPage` in `BrowserViewController.tab(_:didCreateWebView:)`. It accepts messages from the main frame only, creates the tab's `XRPageSession` lazily, and forwards its delegate calls to `XRSessionManager`. `TabWebView` is the `XRScriptEvaluator` (page world).
- **`XRSessionManager`:** one session app-wide. A new request from another page ends the running one first. While a session runs, `XRSessionViewController` is presented full screen over the browser (status bar and home indicator hidden). Its view, `XRSessionOverlayView`, holds the camera view, the tab's web view (moved in, made transparent, bounce off) and a status line for tracking problems. On end it is dismissed and the web view goes back to its container. This replaces the planned toolbar-hiding and `contentContainer` changes: no toolbar or scroll code is touched. The 2020 app hid the toolbars with `scrollController.hideToolbars` instead, and the browser brought them back on rotation (it offered an "Enter Fullscreen" menu item to hide them again); a separate presented controller avoids that. `BrowserViewController` waits for the permission alert to finish dismissing before presenting, and puts its toolbars back when the session ends (`xrSessionDidEnd`).
- **Hooks in upstream code** (one line each): `didStartProvisionalNavigation` ends the tab's session without notifying the page; `didSelectedTabChange` ends the session if another tab of the same window is selected; `UserScriptManager` adds the stub; `Tab.applyTheme` and `TabWebView.applyTheme` call `XRSessionManager.webViewWasRestyled`, because re-theming (for example on return from the background) makes the web view opaque again.
- **Relocalization** after an interruption is left to ARKit (`sessionShouldAttemptRelocalization` returns `true`, as in 2020). With a sparse map (a session only a few seconds old) it may never succeed and the "Relocalizing" message stays; after looking around more it succeeds. Kept as is by decision (2026-12-17). Tab close ends the session through `prepareForDeinit`. Background/foreground and rotation are handled inside `XRSessionManager` and the overlay.
- **Full screen:** while a session runs the web view ignores safe-area insets (`contentInsetAdjustmentBehavior = .never`, and `obscuredContentInsets = .zero` on iOS 26+), so the page's canvas covers the same area as the camera view. Both are restored when the session ends.
- **Video/graphics sync:** the JS layer posts `frameDone` with the drawn frame's timestamp after each frame (the 2020 polyfill's `onUpdate`, patched to carry it, did this before), and `XRFrameSync` only advances the camera image when it matches the frame sent. WebKit puts the page's frame on screen later than the camera view, so each matched camera frame is held for `videoDelayFrames` display refreshes. The default is 1, chosen by testing on an iPhone 17 Pro Max (2026-12-17). It is set in **Settings → WebXR → Video Delay** (0–4, `WebXRVideoDelayFrames`).
- **Exiting and page gestures:** there is no close button. A swipe in from the left edge opens the session menu (WebKit's back swipe is off meanwhile); VoiceOver's escape gesture ends the session. During a session the web view doesn't scroll, pinch-zoom or show link previews, and the JS layer turns off double-tap zoom, text selection and callouts. The session menu is a card in the middle of the screen (`XRSessionMenuView`) with Reset Tracking, Show/Hide Surfaces (ARKit's planes drawn over the camera image) and Exit AR; tapping outside it closes it. A three-finger press was tried first and dropped: it was recognized unreliably on device.
- **Permissions:** a sheet (`XRPermissionViewController`) names the site, lists what the session would share, and offers a button per level up to what the page asked for, plus "Remember for This Site" (on by default). Dismissing the sheet refuses. Grants from normal tabs are saved in `UserDefaults` (`WebXRSitePermissions`) and listed in **Settings → WebXR → Site Permissions**, where they can be removed; grants from private tabs last until the app quits. Refusals are not remembered.
- **Background:** a session left in the background for 60 seconds or more ends when the app returns (the page is told), as `secondsInBackground` did in 2020; a shorter absence resumes it.
- **Not yet:** switching to the front camera returns with the face tracking extension.

## 5. JS layer (`../webxr-ios-js-fork`, branch `webxr2026`)

Phase 4 rebuilds the JS layer as a standalone TypeScript implementation of the current WebXR API, on branch `webxr2026` of the fork checked out at `../webxr-ios-js-fork`; its `docs/DESIGN.md` describes it and bridge protocol v2. `scripts/webxr/update_webxr_layer.py` builds it and copies it to `Resources/WebXRLayer.js`, which the stub loads. Step 4 removed the 2020 polyfill and protocol v1 from the app and XRKit: pages written for the 2020 API (including the old `webxr-ios-js` examples) no longer work, and XRKit only listens on the `webxr` message handler.

- **World maps** (`webxr-ios-world-map`, after Phase 5): `session.getWorldMap()` / `loadWorldMap()` and the anchors module's persistent-anchor API, backed by ARKit world maps that the page stores itself. It needs world sensing plus a separate "Allow Room Maps" switch in the permission sheet; saved permissions record it (`WebXRSitePermissions` entries are now `[requested, granted, requestedMap, grantedMap]`, older two-number entries still read). `XRPageSessionDelegate` returns an `XRSessionGrant` (level plus room maps). Test page: the fork's `examples/world-map.html`.
- **Face tracking** (`webxr-ios-face-tracking`, after Phase 5): runs the session on `ARFaceTrackingConfiguration` (front camera, world tracking where supported); frames carry `faces` (`XRFaceEncoder`), and the page gets `frame.trackedFaces`. Needs world sensing. World-tracking features (hit test, anchors, planes, depth, world maps) are dropped when optional and refused when required with it. Test page: the fork's `examples/face.html`.
- **Local web server** (after Phase 5, replaces the 2020 `XRVIEWERDEV` server in `WebServerXrViewer.swift`): Settings → WebXR → Local Web Server. A separate GCDWebServer (`XRLocalServer`) bound to localhost on a configurable port (default 8080), off by default, started at launch from `AppDelegate` when on. It is not the app's internal server on 6571, so its pages are ordinary web pages. Sites come from .zip files picked in Files or downloaded from a URL; each is extracted (`XRZipArchive`, stored and deflate, Zip64; no new dependency) into `Application Support/WebXRSites/<name>/` (`XRLocalSiteStore`) and served at `http://localhost:<port>/<name>/`. A zip whose files are all inside one folder is unwrapped. Folders redirect to a trailing "/", fall back to a listing without `index.html`, and `.wasm`/`.mjs`/`.glb`/`.gltf`/`.usdz` get the right types. Symbolic links in a zip become small text files; `__MACOSX/` and `.DS_Store` are skipped.
- **Image tracking** (`image-tracking`, Chrome's marker-tracking draft, after 5b): pages pass `trackedImages` in `requestSession`; the layer sends each as PNG, native builds `ARReferenceImage`s named by index (`XRImageTracking`), scores them with `validate` (`getTrackedImageScores()`), and detects the trackable ones in world tracking (up to four tracked at once, with automatic scale estimation). Frames carry `images`; the page gets `frame.getImageTrackingResults()`. Needs world sensing; conflicts with face tracking. Test page: the fork's `examples/image-tracking.html` (shows its own target to display on another screen).
- **Camera access** (step 4): frames of a `camera-access` session carry the camera image as a JPEG, cropped and rotated to the viewport like the video behind the page (`XRCameraJPEGEncoder`, Core Image). It needs the camera-access permission level. On an iPhone 17 Pro Max the fork's `examples/camera.html` lines up with the video at about 60 fps (2026-12-18).

### Original plan notes

The JS layer is rebuilt for the current WebXR Device API and its modules. See the plan (Phase 4) for the API mapping table. Its output is bundled into the app at build time. At runtime the in-app setting **WebXR → JS layer URL** can override it. The setting is empty by default, which means "use the bundled copy". It also has a "reset to bundled" action.

## Merging upstream

- **Build identity** lives in `firefox-ios/Client/Configuration/WebXRBrowser*.xcconfig`. The upstream `Fennec.xcconfig` and `Firefox.xcconfig` only gain one `#include` line each. Only the `Debug` and `Firefox` configurations are supported. If upstream re-adds target-level signing settings to the project file, remove them again from those two configurations.
- **Localization:** the app ships English only. `EXCLUDED_SOURCE_FILE_NAMES` / `INCLUDED_SOURCE_FILE_NAMES` in `WebXRBrowserCommon.xcconfig` keep just `Base`, `en` and `en-US`. The English `.strings` files must stay, because Nimbus resolves its strings by key from them.
- **Strings:** `scripts/webxr/rebrand_strings.py` rewrites "Firefox" to "WebXR Browser" in the English `.strings` values and the `Strings.swift` defaults. It leaves values that name Mozilla services or legal documents alone, and copies `Info.plist` values into the matching `InfoPlist.strings` entries. After a merge, resolve conflicts in those files by taking upstream's version, rerun the script, and check that `scripts/webxr/rebrand_strings.py --check` exits 0.

- **CI:** the upstream `.github/workflows/*` were deleted; `.github/workflows/webxr-browser.yml` runs `scripts/webxr/ci.sh` (XRKit tests and the app's WebXR test set) on GitHub Actions. It runs on GitHub's `xcode-27` runner image (`macos-26` only has Xcode 26), downloads the Metal toolchain for XRKit's shader, and boots a standard iPhone simulator before testing. If a merge brings upstream workflow changes, keep the deletions.
- **User agent:** `UserAgent.uaBitFx` is `WXRiOS/<version>` (upstream: `FxiOS`).
- **Privacy:** `docs/webxr/PRIVACY.md` is the app's privacy policy; the Settings privacy link points at it while Mozilla services are off.
- **Art:** `scripts/webxr/generate_placeholder_art.swift` regenerates the placeholder cube icons and logos in place. The 2020 XR Viewer art in `legacy-2020/` is Mozilla-branded (the "m" logo, the moz://a wordmark, the dinosaur) and must not be reused. Alternate app icons were removed; the App Icon setting hides itself when the bundle declares no alternates.

## Status

| Phase | State |
|---|---|
| 0. Decisions | done (see above) |
| 1. Inventory + export | this document |
| 2. Branch, rebrand, strip services | done |
| 3. XRKit + native hooks | done (3a `XRKit` package, 3b app hooks); `ar_simplest` and `hit_test` verified on an iPhone 17 Pro Max (2026-12-17) |
| 4. JS rebuild | done: step 1 (core session, protocol v2) verified on device with the immersive-web AR session sample and three.js webxr_ar_cones (2026-12-17); step 2 (hit test, anchors) verified on device with three.js webxr_ar_hittest and the immersive-web hit-test and anchors samples (2026-12-17); step 3 (planes, light estimation, depth) verified on device with three.js webxr_ar_plane_detection and webxr_ar_lighting and the fork's examples/depth.html (2026-12-18); step 4 (camera access, 2020 polyfill and protocol v1 removed) verified on device with the fork's examples/camera.html, three.js webxr_ar_camera_access and regression runs of earlier pages (2026-12-18) |
| 5. XR UI and permissions | done: settings screen, permission sheet and session menu (left-edge swipe) verified on device (2026-12-18); the 60 s background timeout is covered by unit tests only |
| 5b. Restored 2020 features | done: world maps and persistent anchors, face tracking, and the local web server verified on device (2026-12-18) |
| 5c. Image tracking | built; not yet tried on device |
| 6. Release setup | in progress: GitHub Actions workflow, privacy policy, `WXRiOS` user agent, Send to Device removed, onboarding illustrations replaced |

### Debugging pages on the device

The app's web views are inspectable. With the phone connected by USB and Web Inspector turned on in the phone's Safari settings, `ios_webkit_debug_proxy --no-frontend` lists the open pages at `http://127.0.0.1:9222/json`, and each page's WebSocket accepts the WebKit inspector protocol (wrapped in `Target.sendMessageToTarget`) for reading the console and evaluating JavaScript. Safari's Develop menu works too.
