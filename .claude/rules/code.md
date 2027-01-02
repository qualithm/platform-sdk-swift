# Swift Code Guidelines

`swift format` (config in `.swift-format`) enforces formatting, import order, documentation on
public declarations and the ban on force unwraps and `try!`. Fix what it flags; this file covers
what it can't.

## Layout

- A SwiftPM package: library code in `Sources/<Module>/`, tests in `Tests/<Module>Tests/`, runnable
  examples as executable targets under `examples/`. One type per file, named after it.
- Swift 6 language mode with strict concurrency. Public types are `Sendable` where they can be;
  never silence a concurrency diagnostic with `@unchecked Sendable` or `nonisolated(unsafe)` without
  a comment saying why it's safe.
- The package builds on Linux as well as Apple platforms: CI tests it there. Import Foundation, not
  Apple-only frameworks; guard any platform code with `#if canImport(...)` and keep it out of the
  logic the tests exercise.

## API

- Follow the Swift API Design Guidelines: clarity at the point of use, argument labels that read as
  a phrase, no abbreviations. Options go in a struct with defaulted `init` parameters.
- Errors are an `enum` conforming to `Error` per module (`{Component}Error`), thrown with typed
  `throws(...)` from public API so callers can switch exhaustively. No `fatalError` or
  `precondition` on input a caller controls.
- Every public declaration has a `///` comment: one summary line, then `- Parameters:`, `- Returns:`
  and `- Throws:` as they apply. No architecture overviews or feature lists in comments.
- Prefer value types and `let`. Reach for a class only for identity or shared mutable state, and
  make it `final`.

## Tests

- Swift Testing or XCTest, whichever the repo already uses, with test names that state the
  behaviour. Assert a thrown error's case (`#expect(throws:)` or `XCTAssertThrowsError`).
- A behaviour change carries tests that cover its new lines (`dx coverage patch` checks them after
  the coverage step). Update the README and docs text the change makes wrong.

## Dependencies

Pin each dependency with `exact:` or `from:` in `Package.swift` and commit `Package.resolved`, so CI
and the daily audit see the versions you built with. Drop dependencies nothing uses.

## Generated files

Where `scripts/generate` exists, `Generated/` is the client it writes from `openapi.json`: rerun the
script after a spec change, never edit the output by hand, and leave it outside the lint, coverage
and error rules here.

dx writes `AGENTS.md`, `CLAUDE.md`, `.claude/`, `.github/actions/refresh-pr/`,
`.github/actions/report-scan-failure/`, `.github/images/`, and the workflows `audit.yaml`,
`ci.yaml`, `pr-citations.yaml`, `refresh-pr.yaml`, `release.yaml`, `sync-branches.yaml` and
`tag-on-release.yaml`: change the template in `qualithm/dx` and sync, never the copy here.
`Sources/QualithmPlatform/Generated/` is written by this repo's own generator: change its input and
run it again.

Required checks: `CI Required`, `PR Title`, `Decision Citations`.
