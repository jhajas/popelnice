# Copilot Instructions for "Popelnice"

## Project Overview

"Popelnice" ("Pražská Popelnice") is an iOS SwiftUI app that shows the fill level and
collection schedule of public waste containers near a user-selected location in
Prague, Czech Republic, using public WFS (Web Feature Service) endpoints from
`webgis.mepnet.cz`.

- **Platform**: iOS 18+, built with Xcode 16, Swift 5.
- **UI**: SwiftUI (no Storyboards/UIKit except where SwiftUI has no equivalent, e.g. `MKCoordinateRegion`).
- **Architecture**: MVVM — `TrashBinViewModel` (an `ObservableObject`) owns app state and
  is shared via `@EnvironmentObject`. Views are dumb/declarative and read state from the
  view model.
- **Networking**: Plain `URLSession` + `Codable`, wrapped in a small service type
  (`TrashBinAPIService`). No third-party networking libraries.
- **Persistence**: `UserDefaults`, wrapped behind `LocationStorage` for testability.
- **Localization**: UI strings are in Czech. Keep new user-facing strings in Czech and
  consistent with the existing tone (informal, short).
- **Project file**: Uses Xcode 16 "file system synchronized groups" — **any `.swift` file
  placed under `popelnice/` is automatically added to the app target**. You do not need to
  edit `project.pbxproj` when adding new source files.

## Key Files

- `Model.swift` — Codable models for the WFS responses (`TrashBinResponse`/`Feature`/
  `TrashBinProperties` for fill-level data, `WasteCollectionResponse`/`WasteCollectionFeature`/
  `WasteCollectionProperties` for the collection schedule), plus the `Color(hex:)` helper.
- `TrashBinViewModel.swift` — `TrashBinViewModel` (app state), `LocationStorage` (UserDefaults
  wrapper), `TrashBinAPIService` (networking), `APIError`.
- `ContentView.swift` — Main navigation, bar chart overview, and per-bin detail/chart view.
- `SettingsView.swift` — Map-based location picker and `LocationManagerViewModel`
  (CoreLocation wrapper).
- `popelniceTests/` — XCTest unit tests (`PopelniceTests.swift`, `SettingsTests.swift`).

## Coding Conventions & Best Practices

Follow these when writing or editing Swift/SwiftUI code in this repo:

### General Swift
- Prefer `struct`s and value types; only use `class` for reference-semantics needs
  (`ObservableObject` view models, `NSObject` subclasses like `CLLocationManagerDelegate`).
- Use `let` by default; only use `var` when mutation is required.
- Prefer computed properties over duplicating logic across views.
- Use guard-let/if-let early returns instead of deeply nested optionals.
- Avoid force-unwraps (`!`) and force-tries (`try!`) outside of trivial, provably-safe
  cases (e.g. `URLComponents(string: staticLiteral)!`). Prefer `guard let ... else { return }`
  or throwing/`Result`-based error handling for anything involving external input
  (network data, user input).
- Mark types/methods `private`/`fileprivate` unless they need broader visibility.
- Add doc comments (`///`) for public API surface of view models and services,
  especially anything with non-obvious behavior (e.g. date parsing, coordinate/CRS
  handling).

### SwiftUI
- Keep `View.body` small; extract subviews/computed `some View` properties for
  distinct sections (see `DetailChartView.collectionScheduleSection` for the pattern
  used here).
- Use `@EnvironmentObject` for the shared `TrashBinViewModel` instead of passing it
  through many initializers.
- Use `@State`/`@StateObject` for view-local state, `@Published` on the view model for
  shared state.
- Prefer non-deprecated APIs going forward (e.g. new `Map` initializers with
  `MapContentBuilder`, `Marker` instead of `MapPin`) for **new** code; existing
  deprecated usages can be left unless you're already touching that file.

### Networking / Codable
- Model each WFS layer's JSON schema explicitly with `Codable` structs; don't reuse a
  model across layers with different schemas just because some field names match.
- Use explicit `CodingKeys` to map `snake_case` API fields to `camelCase` Swift
  properties.
- Fields that may be empty strings in the source API (e.g. date fields like
  `bud_vyvoz`/`minuly_vyvoz`) should be decoded as `String` and parsed defensively via
  computed properties — do not assume every request returns fully populated data.
- Use a single shared request/decode helper (see `TrashBinAPIService.performRequest`)
  rather than duplicating `URLSession` boilerplate per endpoint.
- Detect and surface non-JSON responses (HTML/XML error/exception pages, non-2xx status
  codes) with a distinct, descriptive `APIError` case instead of letting `JSONDecoder`
  fail with an opaque "data couldn't be read" message.
- When building query URLs, use `URLComponents`/`URLQueryItem`, never hand-rolled string
  concatenation with manual percent-encoding.
- WGS84 (`EPSG:4326`, plain latitude/longitude in degrees) is the standard coordinate
  system for all requests in this project. Do not introduce other coordinate reference
  systems (e.g. EPSG:5514/Krovak) or coordinate-conversion code — all WFS calls should
  use GPS coordinates directly, passed as request parameters (`srsName=EPSG:4326`).

### Dates & Locale
- Use `Locale(identifier: "cs_CZ")` and explicit `dateFormat` strings for parsing/
  formatting API dates and displaying dates in the UI, since the source data and UI
  are Czech-specific.
- Prefer `static let` cached `DateFormatter` instances over creating a new formatter on
  every call/computed-property access.

### Error Handling
- Represent domain errors as a `LocalizedError` enum (see `APIError`) with a helpful
  `errorDescription` per case, so `error.localizedDescription` is safe to show directly
  in the UI.
- Secondary/non-critical data (e.g. the collection schedule layer) should fail
  gracefully without blocking the primary UI flow (see
  `TrashBinViewModel.fetchCollectionSchedule`).

## Testing

- Tests live in `popelniceTests/` and use `XCTest` with `@testable import PopelniceApp`.
- Favor testing pure logic: `Codable` decoding of sample JSON, computed properties
  (date parsing, color parsing, "is critical" thresholds), and URL-building.
- For networking code, inject a mock `URLSession`/`URLProtocol` or subclass
  `TrashBinAPIService`/`LocationStorage` rather than hitting the real network in tests.
- When adding a new model or API endpoint, add corresponding tests for:
  1. Successful decoding of a realistic sample JSON payload.
  2. Edge cases (missing/empty optional fields, malformed dates, empty feature lists).
  3. Any derived/computed properties (e.g. "next date", "is critical", color parsing).
  4. URL construction (correct query parameters, correct coordinate system parameter).
- Keep test helper/mock types (`MockUserDefaults`, `MockTrashBinAPIService`,
  `MockURLProtocol`, `createMockResponse()`, etc.) reusable across test files instead of
  duplicating them.

## What NOT to do

- Don't reintroduce coordinate system conversions (Krovak/EPSG:5514) — all requests use
  plain WGS84 GPS coordinates via `srsName=EPSG:4326`.
- Don't add third-party dependencies (networking, JSON, DI frameworks) unless
  explicitly requested — this is intentionally a small, dependency-free SwiftUI app.
- Don't manually edit `project.pbxproj` to add source files under `popelnice/`; the
  synchronized group picks them up automatically. Only touch `project.pbxproj` for
  build settings, new targets, or non-source resources that need explicit membership.
- Don't put SwiftUI (`import SwiftUI`) into files that are meant to be pure business
  logic unless it's for something intentionally UI-adjacent like `Color(hex:)`.
