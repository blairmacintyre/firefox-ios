# WebXR Browser Privacy Policy

**Draft, December 18, 2026.** Not yet in effect.

WebXR Browser is a web browser for iPhone and iPad that lets websites use augmented reality (AR). It is built from the open-source code of Firefox for iOS. It is not made by or affiliated with Mozilla.

## The short version

- **We don't collect information about you.** WebXR Browser has no accounts, no analytics or telemetry, no advertising, and no crash reporting of our own. We don't see the websites you visit or what you do on them.
- **Websites can collect information about you.** Every website you visit can see your IP address, set cookies, and collect anything you type or do on its pages, as in any browser. Their own privacy policies govern what they do with it.
- **AR websites can get information from your camera and surroundings, but only if you allow it.** A website gets AR data only after you agree in a permission prompt, and only the kinds of data you agreed to.

## What stays on your device

The following is stored only on your device. It is not sent to us or to anyone else:

- Browsing history, bookmarks, your reading list, and open and recently closed tabs
- Saved passwords, payment cards and addresses. Passwords are encrypted, with the key kept in the iOS Keychain.
- Downloaded files
- Cookies and other website data, stored by Apple's WebKit for each website
- Your settings, including your search engine choice and WebXR settings
- AR permissions you have given websites (see "Augmented reality" below)
- Sites you have imported into the local web server (see "Local web server" below)

You can delete this information in Settings → Data Management, Settings → Passwords, and Settings → WebXR, or by deleting the app.

## Augmented reality

When a website asks to start an AR session, WebXR Browser shows a prompt that names the website and the kinds of data it is asking for. You choose what to allow.

| Choice | What the website can receive |
| --- | --- |
| **Basic AR** | How your device is moving and pointing, and where you tap the screen. The camera view is shown to you but is not given to the website. |
| **World sensing** | Basic AR, plus information about your surroundings: detected surfaces such as floors, tables and walls; where points on the screen meet real surfaces; anchored positions; estimated room lighting; a depth map of how far away things are (on devices with LiDAR); and, for face tracking, the position, shape and expressions of faces seen by the front camera. |
| **Camera access** | World sensing, plus the camera images themselves. |
| **Room maps** (an extra switch, with world sensing) | A saved map of the room that the website can store and load later, so content can stay in the same place. A room map is a detailed record of the space you are in, and the website can keep it or send it elsewhere. |

The app processes camera and sensor data on your device using Apple's ARKit. It passes data only to the website you allowed, and only during the AR session. **WebXR Browser itself does not record, store or send camera images, face data, depth data or room maps.** What a website does with data you give it is governed by that website's privacy policy, so only allow AR on websites you trust.

**Remembered permissions.** If you leave "Remember for This Site" on, your choice for that website is saved on your device and you won't be asked again. You can remove saved choices at any time in Settings → WebXR → Site Permissions. Choices made in private tabs are never saved.

## What leaves your device, and when

WebXR Browser sends information over the internet only to do what you ask:

- **Websites you visit.** Loading a page sends a request to that website and to any other services the page uses, such as advertising, analytics and content networks. They receive your IP address, your browser's user agent, cookies they set earlier, and whatever you enter on their pages. WebXR Browser blocks many known trackers by default (Settings → Tracking Protection), but it can't block everything.
- **Search.** What you search for is sent to the search engine you choose. If **search suggestions** are on, which is the default, the text you type in the address bar is sent to that search engine as you type so it can suggest searches. You can turn suggestions off in Settings → Search.
- **Website icons and previews.** To show icons and preview images for sites, the app fetches them from those websites.
- **Mozilla's servers.** WebXR Browser is based on Mozilla Firefox for iOS, and some of the code it inherits may contact Mozilla's servers to download resources it needs at runtime, such as icons for the built-in search engines. These requests carry no information about you or your browsing beyond what any internet request reveals, such as your IP address and the browser's user agent, but Mozilla may log them under its own policies.
- **Downloads and imports.** Files you download, and .zip files you import into the local web server from a web address, are fetched from the address you give.
- **Developer settings.** If you enter an address in Settings → WebXR → JS Layer, the app fetches the WebXR script from that address when pages load.

WebXR Browser does not use Mozilla accounts or Sync, and does not send usage data, crash reports, or experiment and advertising requests to Mozilla or anyone else.

## Local web server

If you turn on Settings → WebXR → Local Web Server, the app serves the sites you have imported at a `localhost` address. The server can be reached only from apps on your own device, not from other devices on your network. Imported sites are stored on your device until you delete them.

## Apple

The app is distributed through Apple's App Store and TestFlight. Apple may collect information under its own privacy policy. If you have chosen to share analytics with app developers in iOS Settings, Apple may give us anonymous crash reports and usage statistics. We use these only to fix problems.

## Children

WebXR Browser is a general-purpose web browser and does not knowingly collect information from anyone, including children.

## Changes to this policy

If this policy changes, the new version will be published at the same address with a new date. If the app ever starts collecting information about you, we will say so here before it does, and ask for your permission in the app where the law requires it.

## Contact

Questions about this policy: [contact email to be added].

---

WebXR Browser is based on Firefox for iOS, which is available under the Mozilla Public License 2.0. Firefox and Mozilla are trademarks of the Mozilla Foundation. WebXR Browser is not endorsed by Mozilla.
