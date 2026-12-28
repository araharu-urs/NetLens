<p align="center">
  <img src="docs/images/banner.jpg" alt="NetLens" width="100%">
</p>

<h1 align="center">NetLens</h1>

<p align="center">
  <b>See, mock and pause your iOS app's network traffic, right on the device.</b><br>
  No proxy. No certificates. One line of code.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-17%2B-0F1621?logo=apple&logoColor=white" alt="iOS 17+">
  <img src="https://img.shields.io/badge/Swift-6-FF6B57?logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/SPM-compatible-3FB8F0" alt="Swift Package Manager">
  <img src="https://img.shields.io/badge/dependencies-0-34C771" alt="Zero dependencies">
  <img src="https://img.shields.io/badge/license-Apache%202.0-93A1B4" alt="Apache 2.0">
</p>

<p align="center">
  <img src="docs/images/bubble.png" width="200" alt="Floating button">&nbsp;
  <img src="docs/images/list.png" width="200" alt="Request list">&nbsp;
  <img src="docs/images/detail.png" width="200" alt="Request detail">&nbsp;
  <img src="docs/images/breakpoint.png" width="200" alt="Breakpoint">
</p>

---

## Why NetLens?

QA testers, designers and developers often need to know **what the app just sent and what the server answered**, or to try a screen against a response the backend can't easily produce yet. NetLens puts that on the phone itself, behind a floating button.

| | What you get |
| :---: | --- |
| 🔍 | **Inspect** every `URLSession` request: method, status, time, size, headers and body, with JSON colors, search and copy. |
| 🎭 | **Mock** any endpoint with your own status, headers and body. Rules are saved and survive relaunches. |
| ⏸️ | **Pause** a request or a response with a breakpoint, edit it, then let it continue. |
| 📤 | **Export** as cURL, HAR or a **Postman Collection**, generate `Codable` structs from JSON, and share mock rules with your team. |

Built with Swift 6 and SwiftUI. Zero third-party dependencies.

## Quick start

### 1. Add the package

In Xcode choose **File › Add Package Dependencies…** and paste the repository URL, or add it to `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/araharu-urs/NetLens.git", from: "1.0.0")
]
```

### 2. Start it

Call `start()` as early as possible, before the app makes its first request.

<table>
<tr><th>SwiftUI</th><th>UIKit</th></tr>
<tr>
<td>

```swift
import NetLens
import SwiftUI

@main
struct MyApp: App {
    init() {
        NetLens.start()
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
```

</td>
<td>

```swift
import NetLens
import UIKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        NetLens.start()
        return true
    }
}
```

</td>
</tr>
</table>

### 3. Tap the button

That's it. A floating button appears over your app with a request counter. Tap it to open the inspector and drag it anywhere on the screen.

> [!IMPORTANT]
> NetLens is turned on at **runtime** with `isEnabled`, not with `#if DEBUG`, so it also works in Ad Hoc and TestFlight builds. **Your app decides when it is enabled and must keep it off in App Store builds**, for example with a build setting, a launch argument or an internal feature flag:
>
> ```swift
> NetLens.start(configuration: .init(isEnabled: AppEnvironment.isInternalBuild))
> ```

## A quick tour

### The request list

<table>
<tr>
<td width="260"><img src="docs/images/list.png" width="240" alt="Request list"></td>
<td>

Everything your app sends shows up here, newest first.

- The summary under the title counts **requests, mocks and pending** calls.
- **Search** by URL or GraphQL operation name.
- **Filter** by *All*, *Errors* (status ≥ 400 or a failed connection) or *Mocked*.
- A green or red dot and a status pill tell you at a glance how each call went.
- 🎭 marks a mocked response; ⚠️ marks a **duplicate**, the same request sent twice within 500 ms.
- GraphQL requests show their `operationName` instead of the path.

</td>
</tr>
</table>

### The request detail

<table>
<tr>
<td width="260"><img src="docs/images/detail.png" width="240" alt="Response tab"></td>
<td width="260"><img src="docs/images/headers.png" width="240" alt="Headers tab"></td>
<td>

Tap a request to see it in full, with three tabs:

| Tab | Shows |
| --- | --- |
| **Response** | The body, with JSON colors and image previews. |
| **Request** | Query parameters and the body you sent. |
| **Headers** | Request and response headers. Secrets stay masked until you tap 👁. |

Above the body: 🔍 search, 📋 copy and **{ } Codable**.

At the bottom: **Mock This Request** and **Add Breakpoint**.

The **⋯** menu copies the URL or a cURL command.

</td>
</tr>
</table>

### Mock a response

<table>
<tr>
<td width="260"><img src="docs/images/rule-editor.png" width="240" alt="Rule editor"></td>
<td width="260"><img src="docs/images/rules.png" width="240" alt="Rules"></td>
<td>

Want to see how a screen handles an empty list, an error or different data?

1. Open the request and tap **Mock This Request**.
2. The editor is already filled with the real URL, method, status, headers and body.
3. Change what you need (for example the body or the status code) and tap **Save**.
4. Trigger the request again in your app. It now gets your response, marked with 🎭.

Turn a rule off with its switch in **Rules** (the 🎭 button in the list) to go back to the real server.

</td>
</tr>
</table>

### Pause with a breakpoint

<table>
<tr>
<td width="260"><img src="docs/images/breakpoint.png" width="240" alt="Breakpoint"></td>
<td>

A breakpoint stops a request **before it is sent**, its response **before the app gets it**, or both.

1. Open a request and tap **Add Breakpoint**, then **Save**.
2. Trigger it again. NetLens pauses it and shows the editor.
3. Edit the status, headers or body and tap **Continue**.

A countdown shows how long you have. When it reaches zero, the request continues unchanged. If several requests are paused, **Continue All** releases them all at once.

</td>
</tr>
</table>

### Generate `Codable` models

<table>
<tr>
<td width="260"><img src="docs/images/codable.png" width="240" alt="Codable generator"></td>
<td>

Tap **{ } Codable** above any JSON response to get ready-to-use Swift structs, with nested types for nested objects. Rename the root type, then copy or share the code.

</td>
</tr>
</table>

## Configuration

Every option has a sensible default, so `NetLens.start()` is enough to begin. Pass a configuration to change any of them:

```swift
NetLens.start(configuration: .init(
    isEnabled: true,
    maxRecords: 300,
    sensitiveHeaders: NetLensConfiguration.defaultSensitiveHeaders.union(["X-Session-Token"])
))
```

| Option | Default | What it does |
| --- | --- | --- |
| `isEnabled` | `true` | When `false`, `start()` does nothing. |
| `showsFloatingButton` | `true` | Shows the floating button on `start()`. |
| `maxRecords` | `150` | Requests kept in memory. The oldest is dropped first. |
| `maxPayloadBytes` | `1_048_576` (1 MB) | Bodies larger than this are recorded by size only. |
| `sensitiveHeaders` | `Authorization`, `Cookie`, `Set-Cookie`, `Proxy-Authorization`, `X-API-Key` | Masked in the inspector and in exports. |
| `breakpointTimeout` | `60` s | A paused request continues unchanged after this time. |
| `mockLatency` | `0.15` s | Delay before a mock answers, unless the rule sets its own. |
| `capturesUploadTasks` | `true` | Captures upload tasks. While they are captured the app gets no upload progress (`didSendBodyData`); turn this off if a progress bar depends on it. |

### Control it from code

| Call | Does |
| --- | --- |
| `NetLens.start(configuration:)` | Starts capturing and shows the button. |
| `NetLens.isRunning` | `true` after a successful `start()`. |
| `NetLens.show()` | Shows the floating button. |
| `NetLens.hide()` | Hides the button. Capture keeps running. |
| `NetLens.stop()` | Stops capturing and removes the button. |

## How rules match

<details>
<summary><b>Matching, priority and storage</b></summary>

<br>

| Match | Example pattern | Matches |
| --- | --- | --- |
| **Exact** | `api.example.com/users` | Only that host and path. |
| **Contains** | `/users` | Any URL whose host + path contains it. |
| **Wildcard** | `api.example.com/users/*/posts` | `*` matches one path segment. |

- Rules compare **host + path**. Scheme and fragment are ignored, and so is the query string unless the rule sets **required query items** (`page=2`, or `page=*` for any value). Extra query parameters in the request are allowed.
- The **method** is optional. Leave it on *Any* to match all methods.
- When several rules match: **mocks win over breakpoints**, then the rule with **more required query items**, then the **most recently updated**.
- Rules are saved to `Application Support/NetLens/rules.json`.
- Breakpoints only pause while the floating button is shown. With `showsFloatingButton: false` or after `NetLens.hide()`, matching requests continue unchanged.

</details>

## Share and export

<table>
<tr>
<td width="260"><img src="docs/images/export-menu.png" width="240" alt="Export menu"></td>
<td>

Tap the share button at the top of the request list to export the requests it currently shows. Filters and search apply, so you can export just the errors or a single API.

Each format comes in two versions: a safe one with secrets hidden, and a **with Secrets** one that asks for confirmation first.

</td>
</tr>
</table>

| Export | Where | Notes |
| --- | --- | --- |
| **cURL** | Request **⋯** menu | One request, ready to paste in a terminal. |
| **HAR 1.2** | Share button in the list | The requests currently visible (filters and search apply). Opens in Chrome DevTools, Charles, Proxyman… |
| **Postman Collection** | Share button in the list | One request per endpoint, even if the app called it many times. See below. |
| **Codable** | **{ } Codable** above a JSON body | Swift structs for the response. |
| **Mock rules** | **Rules › ⋯ › Export Rules** | A `.netlens-mocks.json` file to import on another device. Imported rules are added; a rule with the same ID is replaced. |

### Postman Collection

Screens often call the same services every time they appear. The Postman export keeps **one request per endpoint**, so a screen that called 8 services three times gives you a collection of 8, not 24.

| Rule | Example |
| --- | --- |
| Same method, host, path and query **names** are one endpoint | `GET /api/character?page=1` and `?page=2` → one request |
| Different query names are different endpoints | `?page=1` and `?name=rick` → two requests |
| GraphQL operations are kept apart | `GetCharacter` and `GetEpisodes` on `/graphql` → two requests |
| The **most recent** call is kept | Its headers, body and response (saved as an example) |

Requests are grouped in **one folder per host**, and each host's address is a collection variable (`{{baseUrl}}`), so you can point the whole collection at another environment by changing one value. Sensitive headers are exported as empty variables such as `{{Authorization}}`: fill in your own token in Postman.

> [!NOTE]
> Sensitive headers are masked in cURL and HAR exports (and turned into variables in Postman) unless you explicitly choose the **with Secrets** option. Bodies are never redacted, and exported mock rules contain their bodies and headers as they are.

## What gets captured

| | Captured |
| --- | :---: |
| `URLSession.shared` and custom `.default` / `.ephemeral` sessions | ✅ |
| Data, download and upload tasks | ✅ |
| Images loaded by SwiftUI's `AsyncImage` | ✅ |
| Redirects (every hop) and authentication challenges | ✅ |
| Background sessions | ❌ |
| WebSockets and stream tasks | ❌ |

<details>
<summary><b>Known limitations</b></summary>

<br>

- Captured upload tasks report no upload progress to the app (see `capturesUploadTasks`).
- Requests are forwarded with a copy of the app session's configuration (timeouts, cache, cookie storage, TLS settings). Finding that session relies on an undocumented `URLSessionTask` property; if a future iOS removes it, NetLens falls back to the `.default` configuration. The 8 most recently used app sessions are mirrored at a time.

</details>

## Requirements

| | Minimum |
| --- | --- |
| iOS | 17.0 |
| Swift | 6.3 toolchain (`swift-tools-version: 6.3`) |
| Xcode | 26 |
| Dependencies | None |

## License

NetLens is available under the Apache License 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
