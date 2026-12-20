## MODIFIED Requirements

### Requirement: A session exports to a single file without root

With the `claude-session` bundle and the `claude` bundle enabled, `sbx claude-session export <session-id> [<file>]` SHALL write one archive holding that session's transcript and its sidecar data, readable by the host user. The default file SHALL be `<session-id>.claude-session.tar.gz` in the current directory. It SHALL need no root and no knowledge of volume paths.

#### Scenario: Export by id

- **WHEN** the user runs `sbx claude-session export <id>` in a project that has that session
- **THEN** it is written to `<id>.claude-session.tar.gz` in the workspace, owned by the host user, and the path is printed

#### Scenario: Unknown session

- **WHEN** the user exports an id that has no transcript in this workspace's project directory
- **THEN** it exits non-zero naming the id, and writes no file

### Requirement: Round trip is verified at start

The `claude-session` bundle's start-time checks SHALL fail unless the `claude` bundle is also installed, and SHALL export a synthetic session from a scratch config directory, import it into a second one, and fail unless the transcript arrives byte-identical and a diverged import is refused. The checks SHALL NOT touch the real `~/.claude`.

#### Scenario: Helper broken in the image

- **WHEN** `claude-session` is missing from `PATH` or its round trip fails
- **THEN** `verify.sh` reports a FAIL for the bundle and prints `NOT VERIFIED`

#### Scenario: Enabled without Claude Code

- **WHEN** a project sets `tools = opencode claude-session`
- **THEN** `verify.sh` reports a FAIL naming the missing `claude` bundle
