# Platform SDK Swift

[![CI](https://github.com/qualithm/platform-sdk-swift/actions/workflows/ci.yaml/badge.svg)](https://github.com/qualithm/platform-sdk-swift/actions/workflows/ci.yaml)
[![codecov](https://codecov.io/gh/qualithm/platform-sdk-swift/graph/badge.svg)](https://codecov.io/gh/qualithm/platform-sdk-swift)
[![Swift Package Index](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fqualithm%2Fplatform-sdk-swift%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/qualithm/platform-sdk-swift)

Swift client for the Qualithm Platform API, generated from its OpenAPI spec. Every operation and
type comes from the spec the API serves, so the client changes when the API does.

<!-- hub:about:start -->

[Qualithm](https://qualithm.com) connects what you build, secures it and keeps it running, from
prototype to production. To build with it, start from the [docs](https://docs.qualithm.com).

<!-- hub:about:end -->

<!-- hub:claims:start -->

<!-- hub:claims:end -->

## Features

- **Every management operation** — one typed `async` call per operation, grouped by resource
  (`DevicesAPI`, `AutomationsAPI`, …), with the spec's names
- **Typed event streams** — the live team and shared dashboard streams as an `AsyncSequence` of
  events
- **One error type** — every failure is a `PlatformError` carrying the API's stable `code`
- **Configured from the environment** — `QUALITHM_API_TOKEN` and `QUALITHM_API_URL`
- **No dependencies** — Foundation's `URLSession` only

## Installation

Add the package to `Package.swift`:

```swift
.package(url: "https://github.com/qualithm/platform-sdk-swift", from: "4.0.0"),
```

Then depend on the `QualithmPlatform` product:

```swift
.target(name: "App", dependencies: [.product(name: "QualithmPlatform", package: "platform-sdk-swift")]),
```

## Quick Start

Create an API token in the Qualithm app, on the team page under **API tokens**, then:

```swift
import QualithmPlatform

let platform = try PlatformClient(token: "<your-api-token>")

// An API token belongs to one team, so its team list has exactly that team.
let teams = try await platform.call { try await TeamsAPI.listTeams(apiConfiguration: $0) }
let teamId = teams.data.items[0].id

let page = try await platform.call {
  try await DevicesAPI.listDevices(teamId: teamId, apiConfiguration: $0)
}

for device in page.data.items {
  print(device.name)
}
```

## Usage

### Configure the client

`PlatformClient` reads `QUALITHM_API_TOKEN` and `QUALITHM_API_URL` when you don't pass `token` or
`baseURL`. The base URL defaults to the production API, `https://api.qualithm.com`.

```swift
let platform = try PlatformClient(baseURL: "https://api.qualithm.com")
```

### Call an operation

Each generated `…API` type is one resource group. Run its calls through `platform.call`, which
passes your configuration as `$0`. Method names match the spec's `operationId`s. Every response is
the API's envelope, so the result is in `data`. Operations on a team's resources take its `teamId`:

```swift
let automations = try await platform.call {
  try await AutomationsAPI.listAutomations(teamId: teamId, limit: 50, apiConfiguration: $0)
}
```

### Page through a list

A list returns `items` and a `nextCursor`. Pass the cursor back to read the next page. A `nil`
cursor means you have every item:

```swift
var automations: [Automation] = []
var cursor: String?
repeat {
  let page = try await platform.call {
    try await AutomationsAPI.listAutomations(
      teamId: teamId, limit: 50, cursor: cursor, apiConfiguration: $0)
  }
  automations += page.data.items
  cursor = page.data.nextCursor
} while cursor != nil
```

### Read the event stream

The team's live events arrive as Server-Sent Events, so read them with `platform.streamEvents`, not
the generated `EventsAPI.streamEvents`. Each event's `kind` is a `TeamEvent` carrying its generated
model, and `id` is the frame's `id:`. Iterating sends the request; cancelling the task, or leaving
the loop, ends the stream:

```swift
for try await event in platform.streamEvents(teamId: teamId) {
  switch event.kind {
  case .deviceState(let change): print("\(change.deviceId) online: \(change.online)")
  case .automationRun(let run): print("\(run.automationId): \(run.status)")
  default: break
  }
}
```

The stream doesn't reconnect. It ends after `sse:close`: open a new one, unless an `sse:error` came
first. A stream that drops before `sse:close`, or goes silent for 45 seconds, throws a
`PlatformError.transport`: reconnect then too. A reader more than 4 MiB of events behind fails the
same way, so handle slow work off the reading loop. A shared dashboard's stream reads the same way,
with its share link's token: `platform.streamSharedDashboardEvents(shareToken:)`.

### Error Handling

`platform.call` throws only `PlatformError`. Branch on `code`, never on `message`. A code this
version doesn't know yet reads as `.unknown`, and a request that got no response is `.transport`:

```swift
do {
  _ = try await platform.call {
    try await DevicesAPI.getDevice(teamId: teamId, deviceId: id, apiConfiguration: $0)
  }
} catch where error.code == .notFound {
  // the device doesn't exist, or isn't in this team
}
```

## API Reference

The operations and types are generated from the platform's OpenAPI spec, committed as
[`openapi.json`](openapi.json). Build the documentation with DocC:

```bash
swift package generate-documentation --target QualithmPlatform
```

## Examples

| Example                                            | Description                                                        |
| -------------------------------------------------- | ------------------------------------------------------------------ |
| [`list-devices`](examples/list-devices/main.swift) | List the devices in the token's team, and report a `PlatformError` |

```bash
QUALITHM_API_TOKEN=<your-api-token> swift run list-devices
```

## Development

### Prerequisites

- Swift 6.4 (Xcode 27 on macOS)
- [Docker](https://www.docker.com/), to regenerate the client

### Regenerating

`Sources/QualithmPlatform/Generated/` comes from `openapi.json` and the generator pinned in
`scripts/generate`. Never edit it by hand: CI regenerates it and fails on any difference. The
platform opens a pull request here with the new spec and the regenerated code whenever its API
changes. To regenerate by hand:

```bash
scripts/generate
```

The hand-written layer is `PlatformClient.swift`, `PlatformError.swift` and the event stream
reader beside them.

### Checks

```bash
git ls-files -z '*.swift' | xargs -0 swift format lint --strict
swift build
swift test
```

## Supported Platforms

macOS 15, iOS 18 and Linux, with Swift 6.4.

## Support

<!-- hub:support:start -->

For help, email [support@qualithm.com](mailto:support@qualithm.com). Report a vulnerability
privately, with
[the report form](https://github.com/qualithm/platform-sdk-swift/security/advisories/new).

<!-- hub:support:end -->

## License

Apache-2.0

<!-- hub:licence:start -->

The licence covers this SDK's code. Using Qualithm itself is covered by the
[Terms of Service](https://qualithm.com/legal/terms) and the
[Privacy Policy](https://qualithm.com/legal/privacy).

<!-- hub:licence:end -->
