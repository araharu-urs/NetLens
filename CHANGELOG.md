# Changelog

## 1.0.0

First public release.

### Capture
- Intercepts `URLSession` data, download and upload tasks (including SwiftUI `AsyncImage`) through `URLProtocol`, for `URLSession.shared` and custom `.default` / `.ephemeral` sessions.
- Forwarded requests keep the app session's configuration: timeouts, cache, cookie storage and TLS settings.
- Records every redirect hop, forwards authentication challenges to the app and keeps the last 150 requests in memory.
- Enabled at runtime with `NetLensConfiguration.isEnabled`, not tied to `DEBUG`. `capturesUploadTasks` turns upload capture off for apps that rely on upload progress.

### Inspector
- Dark look taken from the NetLens artwork, the same in every host app.
- Draggable floating button with a request counter, an activity pulse and an indicator for active rules.
- Request list with a request summary, All / Errors / Mocked filters, search (including GraphQL operation names), status pills, duplicate-request flags and GraphQL titles.
- Detail screen with response, request and headers tabs, JSON highlighting with search, copy and a Codable shortcut, image preview, masked sensitive headers, cURL copy, and Mock / Breakpoint actions at the bottom.

### Mocking and breakpoints
- Mock rules (exact, contains or wildcard URL, optional method and required query items) with status, headers, body and latency, saved on disk. More specific rules win within the same kind.
- Breakpoints on the request, the response or both, with an editor, a queue for several paused requests and a configurable timeout. Breakpoints only pause while the floating button is shown.

### Export
- HAR 1.2 export of the visible requests, redacted by default.
- Postman Collection (v2.1) export with one request per endpoint, grouped by host, with sensitive headers as Postman variables.
- Mock rule export and import as `.netlens-mocks.json`.
- `Codable` struct generator from JSON responses.
