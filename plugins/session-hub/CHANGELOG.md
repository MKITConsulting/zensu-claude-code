# Changelog

All notable changes to the Zensu Session Hub companion plugin, `session-hub@zensu`, are
documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this plugin adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.5.0] - 2026-12-22

### Added

- **session-hub**: Record a release beside its confirmed takeover (#728)

## [1.4.0] - 2026-12-19

### Added

- **autopilot**: Settle a durable run whose pull request is merged (#721)
- **session-hub**: Report what a session waits for to the Session Hub (#716)

## [1.3.0] - 2026-12-08

### Added

- **session-hub**: Ship the courier launcher and the interaction contract for the Session Hub channel (#698)

## [1.2.0] - 2026-12-04

### Added

- **session-hub**: Name the Claude account in each usage-feed record (#713)

## [1.1.1] - 2026-11-30

### Changed

- **release**: Tag and publish releases through a release App token (#704)

### Fixed

- Treat user-started and continued forks as forks, ask the route question only for code changes (#670)

## [1.1.0] - 2026-11-27

### Added

- **session-hub**: Add a read-only takeover plan pass with a bounded plan card (#691)

### Changed

- **changelog**: List #657 in the 0.43.0 and session-hub 1.0.2 sections (#693)

## [1.0.2] - 2026-11-25

### Fixed

- **session-trail**: Release the old session before its remaining work (#671)
- **session-trail**: Find Claude Desktop records in data folders of their own (#645)
- **session-trail**: Name saved environments from every store a takeover reads (#657)
- **hooks**: Let a linked session inherit build from desktop stores of their own (#648)
- **autopilot**: Carry a durable run through a session-trail takeover (#651)

## [1.0.1] - 2026-11-15

### Fixed

- **session-trail**: Close the linked-session gaps PR #589 deferred (#620)

## [1.0.0] - 2026-11-10

### Added

- **session-hub**: the companion plugin for the Zensu Session Hub, installed as
  `session-hub@zensu` from the `zensu` marketplace. It carries `/session-hub:session-trail`
  with list, show, takeover, handoff, adopt, release and the lineage ledger; the handover
  receipt for the Session Hub's takeover command, written by one Node hook that reads only
  `hooks.sessionHubReceipt` in `~/.zensu/config.json`; and the `usage-feed.ts` hooks module.
  Its handover contract 2 names the prefix `/session-hub:session-trail takeover `. The
  receipt, lineage and usage directories and their schema versions are the ones the Zensu
  plugin writes. It needs Claude Code 2.1.296 or newer and `node` on the `PATH`, and its
  takeover briefs state the commit rule of the Zensu plugin's opt-in source-write gate for a
  session where both plugins run. Moving a session through it needs a Zensu Session Hub
  release that reads handover contract 2; until then the Session Hub moves sessions through
  the Zensu plugin's `/zensu:session-trail`.
