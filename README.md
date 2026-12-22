# onegtwogoe

## AppsFlyer on iOS

Runner uses the native AppsFlyer SDK via Swift Package Manager. To enable it in
a new checkout, create the untracked file `ios/Flutter/AppsFlyer.local.xcconfig`
or provide the same Xcode build setting in CI.

```xcconfig
APPSFLYER_DEV_KEY = YOUR_APPSFLYER_DEV_KEY
```

An empty key skips SDK setup. The configured key ships in the built app.
The SDK starts when the session is ready, with IDFA collection disabled and
no ATT wait. The integration does not send journal entries or photos.

## Startup configuration

The app fetches `https://1gtwogame.cloud/config/test-ios1-o03s` once per
startup. The first navigation waits for that response for up to six seconds.
Both response formats keep the same initial URL, `https://1gtwogame.cloud/`.
Retry and redirects reuse the current settings. Network errors, timeouts
and unsupported responses leave the default settings in place.

* A diary response with `version`, `lab` and `rules` supplies the diary's
  questions, session targets and suggestions. The app keeps them in memory
  and calls `applyDiaryConfig` when the local diary or the home page with
  that function loads. WebView settings stay at their defaults.
* A WebView response has a `fullua` string, a `safearea` boolean and an
  `adata` object. A nonempty printable ASCII User-Agent of at most 1024
  characters is set before loading the first page. Otherwise WebKit
  supplies its default. The `safearea` flag controls all four page insets.
  The system appearance selects `adata.bgsareaw` for light mode or
  `adata.bgsareab` for dark mode. Colors use `#RRGGBB` and fall back to
  `content.safearea_color`, then the built-in background.
  `adata.buttonswl` lists exact HTTPS hosts for the Back button, such as
  `["example.org", "www.example.org"]`. An empty list hides it. The button
  is disabled while there is no previous history entry. These hosts do
  not grant access to push details. The app ignores `loadedjs`.

## Push notifications on iOS

Runner uses Firebase Messaging with `ios/Runner/GoogleService-Info.plist`.
On launch, iOS requests permission to display alerts and the app registers
with APNs. The delegate forwards the APNs device token to Firebase.
`AppDelegate.fcmToken` holds the most recent FCM token in memory and is
`nil` until Firebase supplies one. The app excludes the token from AppsFlyer
events and configuration requests.

Startup and Try again open `https://1gtwogame.cloud/` directly in WKWebView.
The app adds `X-App-Bundle-ID`
to this request. The website controls any subsequent redirects.
On a network failure, Open local diary loads `assets/web/index.html`.

The website and the local diary use separate storage for entries and photos.
The WebView follows HTTPS links. Swipe from the left edge to go back.
The WebView sends push details on the same native completion event that
triggers Flutter's `onLoadStop`. The bundled diary and the three HTTPS origins
`https://1gtwogame.cloud`, `https://1go-app.vin` and `https://1gowv11.com`
can receive the `message` event in the main window. Each network page is
bound to its own exact origin. A redirect response alone has no document to
receive messages. A new document or reload gets its own initial message.
Subdomains, nonstandard ports, embedded frames, HTTP error pages, injected
HTML strings and unrelated sites receive no push details.

The payload contains `isWebView`
(`ios`), `version` (`iOS_` plus the device's iOS or iPadOS version), `project_id` (Firebase
Project ID), `Firebase_projectName` (bundle ID), `mobile_push_token` (empty
until available) and `push_receive` (notification permission as the string
`true` or `false`). Token and permission changes trigger a fresh message.
The standalone browser does not receive this data.

Only the local diary and `https://1gtwogame.cloud` can also read the current
token directly, even if they missed the first message.

```js
const mobile_push_token = await window.wwvv.callHandler('getFCMToken');
```

An empty string means Firebase has not supplied a token yet. Listen for
`message` events to receive the token when it becomes available or changes.
The call rejects in subframes and on other sites.

In Debug builds, filter the Xcode console for `mobile_push_token` to see the
full FCM token. The `before postMessage` entry shows the outgoing JSON just
before the app calls JavaScript. A `postMessage dispatched` entry confirms
the JavaScript call ran. The receiving page needs its own `message` listener
to process the payload. The `getFCMToken returning` entry shows the
reply to a direct request from the page. An empty value means Firebase has
not supplied a token yet. Remove tokens before sharing logs or screenshots.
Release builds omit these console entries.

For a delivery test, sign Runner with a profile that supports Push
Notifications and [configure APNs credentials in Firebase](https://firebase.google.com/docs/cloud-messaging/ios/get-started#upload_your_apns_authentication_key).
Run on an iPhone, allow alerts and inspect `fcmToken` in Xcode at a
breakpoint in `messaging(_:didReceiveRegistrationToken:)`. Use the current
token to send a test notification in Firebase Console.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
