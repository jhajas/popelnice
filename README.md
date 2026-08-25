# 🗑️ Pražská Popelnice

**Pražská Popelnice** ("Prague Trash Bin") is a native iOS app that shows the real-time
fill level and upcoming collection schedule of public waste containers near a
location you choose in Prague, Czech Republic — using the public WFS (Web Feature
Service) data feeds published by [webgis.mepnet.cz](https://webgis.mepnet.cz).

<p align="center">
  <img src="popelnice/appstore.png" alt="Pražská Popelnice app icon" width="120" />
</p>

## ✨ Features

- 📍 **Pick any location on a map** and the app finds the waste containers nearest
  to it.
- 📊 **Fill-level overview** — a bar chart shows the current fill percentage for
  every container type (paper, glass, mixed waste, etc.) at the selected spot,
  with a warning indicator for containers that are critically full (> 75 %).
- 📈 **Historical trend chart** — tap a container to see how its fill level has
  changed over its last recorded readings.
- 🗓️ **Collection schedule** — see the next planned collection date, any further
  upcoming dates, and the previous collection date for each container, along with
  its address, stand name, collection cycle, and container type/volume.
- 🌍 **Location picker** with current-location support (via CoreLocation), pan/zoom
  controls, and persistence of your last-selected location.
- 🇨🇿 Fully localized in **Czech**, matching the source data and target audience.

## 📱 Requirements

- iOS 18.2+
- Xcode 16.2+
- Swift 5

## 🏗️ Architecture

The app follows a lightweight **MVVM** architecture with no third-party
dependencies:

- **Model** (`Model.swift`) — `Codable` structs mapping the WFS JSON responses:
  - `TrashBinResponse` / `Feature` / `TrashBinProperties` — fill-level data
    (`odse-bar-i` layer).
  - `WasteCollectionResponse` / `WasteCollectionFeature` / `WasteCollectionProperties`
    — collection schedule data (`odse-i` layer).
- **ViewModel** (`TrashBinViewModel.swift`) —
  - `TrashBinViewModel`: an `ObservableObject` that owns all app state (loaded bins,
    schedules, selection, loading/error state) and is shared across views via
    `@EnvironmentObject`.
  - `TrashBinAPIService`: a small `URLSession`-based networking client that builds
    WFS `GetFeature` request URLs and decodes the JSON responses, with clear,
    typed `APIError` cases (invalid URL, no data, network error, decoding error,
    non-JSON/HTTP server error).
  - `LocationStorage`: a `UserDefaults` wrapper (dependency-injectable) that
    persists the user's chosen location between launches.
- **Views** (`ContentView.swift`, `SettingsView.swift`) — declarative SwiftUI
  views: a bar-chart overview, a per-container detail/trend chart, and a
  map-based location picker.

All requests use **plain WGS84 GPS coordinates** (`EPSG:4326`) — no coordinate
system conversion is needed or performed.

Since the project uses Xcode 16's **file system synchronized groups**, any
`.swift` file added under `popelnice/` is automatically included in the app
target (no manual `project.pbxproj` editing required).

## 📂 Project Structure

```
popelnice/
├── popelnice/                     # App target sources
│   ├── PopelniceApp.swift         # App entry point
│   ├── ContentView.swift          # Main navigation, bar chart & detail views
│   ├── SettingsView.swift         # Map-based location picker
│   ├── Model.swift                # Codable models + Color(hex:) helper
│   ├── TrashBinViewModel.swift    # View model, networking, persistence
│   ├── Info.plist
│   └── Assets.xcassets/
├── popelniceTests/                # XCTest unit tests
│   ├── PopelniceTests.swift
│   ├── SettingsTests.swift
│   └── WasteCollectionTests.swift
├── popelnice.xcodeproj/
└── .github/
    └── copilot-instructions.md    # Coding conventions for AI-assisted contributions
```

## 🌐 Data Sources

The app queries two public WFS layers served by `webgis.mepnet.cz`, filtering by
distance from the selected location with a `DWITHIN` CQL filter:

| Layer        | Purpose                                   | Endpoint base                                            |
|--------------|--------------------------------------------|-----------------------------------------------------------|
| `odse-bar-i` | Container fill levels & history            | `.../mapserver/common/paod/gservice`                       |
| `odse-i`     | Collection schedule (next/previous dates)   | `.../mapserver/common/paod-loc/gservice`                    |

Both are queried with `outputFormat=json`, `version=1.1.0`, and
`srsName=EPSG:4326`.

## 🚀 Getting Started

1. Clone the repository:
   ```bash
   git clone git@github.com:jhajas/popelnice.git
   cd popelnice
   ```
2. Open the project in Xcode:
   ```bash
   open popelnice.xcodeproj
   ```
3. Select the `popelnice` scheme and run on an iOS 18.2+ simulator or device.

No API keys, secrets, or additional configuration are required — the app talks
directly to the public `webgis.mepnet.cz` endpoints.

## 🧪 Testing

Unit tests live in `popelniceTests/` and use `XCTest`, with mocked
`URLSession`/`UserDefaults` so no real network access is required:

```bash
xcodebuild test \
  -project popelnice.xcodeproj \
  -scheme popelnice \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

Coverage includes:
- `Codable` decoding of realistic WFS JSON payloads (including edge cases like
  empty date fields).
- Computed properties: fill-level "critical" threshold, time-series parsing,
  next/previous collection date resolution, hex color parsing.
- URL construction for both WFS layers.
- Networking error handling (network errors, invalid URLs, non-2xx responses,
  and non-JSON/HTML error bodies).
- View model behavior: location persistence, selection, and matching a
  container to its collection schedule.

## 🤝 Contributing

Contributions are welcome! Please see
[`.github/copilot-instructions.md`](.github/copilot-instructions.md) for the
coding conventions and architectural guidelines followed in this codebase
(useful both for human contributors and AI coding assistants).

## 📄 License

No license has been specified yet. All rights reserved by the author unless
stated otherwise.
