// Check the client against a live API: list the team's devices, create a scope that a retry can't
// duplicate, and page through a list. It deletes the scopes it creates.
//
//   QUALITHM_API_TOKEN=qm_tok_... swift run smoke

import Foundation
import QualithmPlatform

struct SmokeFailure: Error {
  let message: String
}

func expect(_ condition: Bool, _ message: String) throws {
  if !condition { throw SmokeFailure(message: message) }
}

func create(
  _ request: CreateScopeRequest, key: String, teamId: String, on platform: PlatformClient
) async throws -> String {
  try await platform.call {
    try await ScopesAPI.createScope(
      teamId: teamId, createScopeRequest: request, idempotencyKey: key, apiConfiguration: $0)
  }.data.id
}

/// The scopes under `parentId`, one to a page, and how many pages they took.
func pageThrough(
  parentId: String, teamId: String, on platform: PlatformClient
) async throws -> (ids: Set<String>, pages: Int) {
  var ids: Set<String> = []
  var pages = 0
  var next: String?
  repeat {
    let cursor = next
    let page = try await platform.call {
      try await ScopesAPI.listScopes(
        teamId: teamId, parentId: parentId, limit: 1, cursor: cursor, apiConfiguration: $0)
    }
    ids.formUnion(page.data.items.map(\.id))
    next = page.data.nextCursor
    pages += 1
  } while next != nil && pages < 5
  return (ids, pages)
}

func smoke(on platform: PlatformClient) async throws {
  // An API token belongs to one team, so its team list has exactly that team.
  let teams = try await platform.call { try await TeamsAPI.listTeams(apiConfiguration: $0) }
  guard let teamId = teams.data.items.first?.id else {
    throw SmokeFailure(message: "the token has no team")
  }

  let devices = try await platform.call {
    try await DevicesAPI.listDevices(teamId: teamId, limit: 20, apiConfiguration: $0)
  }
  print("listed \(devices.data.items.count) devices")

  var created: [String] = []
  var failure: (any Error)?
  do {
    // The same key and body return the first response, so a retry never creates a second scope.
    let request = CreateScopeRequest(name: "Smoke \(UUID().uuidString.prefix(8))", zone: .sgSinA)
    let key = UUID().uuidString
    let parentId = try await create(request, key: key, teamId: teamId, on: platform)
    created.append(parentId)
    let retried = try await create(request, key: key, teamId: teamId, on: platform)
    if retried != parentId { created.append(retried) }
    try expect(retried == parentId, "a retry with the same key created a second scope")
    print("created one scope from two requests with the same key")

    for name in ["First", "Second"] {
      let child = CreateScopeRequest(name: name, parentId: parentId)
      created.append(
        try await create(child, key: UUID().uuidString, teamId: teamId, on: platform))
    }
    let listed = try await pageThrough(parentId: parentId, teamId: teamId, on: platform)
    try expect(
      listed.pages == 2 && listed.ids == Set(created.dropFirst()),
      "expected 2 pages with 2 scopes, got \(listed.pages) with \(listed.ids.count)")
    print("listed 2 scopes over 2 pages")
  } catch {
    failure = error
  }

  // Newest first: a scope with scopes under it can't be deleted.
  for scopeId in created.reversed() {
    try await platform.call {
      try await ScopesAPI.deleteScope(teamId: teamId, scopeId: scopeId, apiConfiguration: $0)
    }
  }
  if let failure { throw failure }
}

do {
  try await smoke(on: PlatformClient())
  print("ok")
} catch {
  let detail =
    switch error {
    case let error as PlatformError: "\(error.message) (\(error.code.rawValue))"
    case let error as SmokeFailure: error.message
    default: "\(error)"
    }
  FileHandle.standardError.write(Data("smoke: \(detail)\n".utf8))
  exit(1)
}
