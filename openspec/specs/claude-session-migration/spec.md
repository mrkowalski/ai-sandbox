# claude-session-migration Specification

## Purpose

Lets a user move a Claude Code session between sandboxes on different machines, any number of times, and end with one continuous session transcript.

## Requirements

### Requirement: A session exports to a single file without root

With the `claude-session` bundle and a Claude Code bundle (`claude` or `claude-byo`) enabled, `sbx claude-session export <session-id> [<file>]` SHALL write one archive holding that session's transcript and its sidecar data, readable by the host user. The default file SHALL be `<session-id>.claude-session.tar.gz` in the current directory. It SHALL need no root and no knowledge of volume paths.

#### Scenario: Export by id

- **WHEN** the user runs `sbx claude-session export <id>` in a project that has that session
- **THEN** it is written to `<id>.claude-session.tar.gz` in the workspace, owned by the host user, and the path is printed

#### Scenario: Unknown session

- **WHEN** the user exports an id that has no transcript in this workspace's project directory
- **THEN** it exits non-zero naming the id, and writes no file

### Requirement: Export never picks a session itself

`export` SHALL NOT choose a session on the user's behalf. Without a session id it SHALL export nothing and SHALL list every session of this workspace that can be exported, each with its id, last-modified time, and title when the transcript records one, then exit non-zero.

#### Scenario: Export without an id

- **WHEN** the user runs `sbx claude-session export` in a project with three sessions, one of them renamed
- **THEN** no file is written, all three ids are listed with their modification times, the renamed one shows its title and the others show none, and the exit status is non-zero

#### Scenario: Nothing to export

- **WHEN** the user runs `sbx claude-session export` in a project with no sessions
- **THEN** it says this workspace has no sessions and exits non-zero

### Requirement: Import installs the session for this workspace

`sbx claude-session import <file>` SHALL install the archived session under the Claude project directory of the current workspace, keeping its session id, so that `claude --resume <id>` continues it. This SHALL hold when the workspace path differs between machines.

#### Scenario: Different workspace path on the other machine

- **WHEN** a session exported from `/home/a/proj` is imported in a sandbox for `/home/b/proj` and the user confirms the path warning
- **THEN** `sbx claude --resume <id>` in `/home/b/proj` opens it and new turns are appended to the same transcript file

#### Scenario: Malformed archive

- **WHEN** the archive is not a session export (missing transcript, more than one transcript, or entries outside the session's own files)
- **THEN** import exits non-zero and changes nothing in the volume

### Requirement: Import warns when the session ran in a different folder

When any working directory recorded in the incoming transcript differs from the current workspace path, import SHALL print a warning that names each recorded folder and the current one, says that absolute paths in the history will not resolve here, and recommends keeping the project at the same path on every machine. It SHALL then require confirmation at the terminal, even for a new session id, and refuse without a terminal.

#### Scenario: Project at another path

- **WHEN** a session recorded in `/home/a/proj` is imported in `/home/b/proj`
- **THEN** the warning names `/home/a/proj` and `/home/b/proj`, and nothing is installed until the user confirms

#### Scenario: Same path

- **WHEN** every working directory in the transcript is the current workspace path or below it
- **THEN** no path warning is shown

#### Scenario: Path warning without a terminal

- **WHEN** the paths differ and `import` runs with no terminal on stdin
- **THEN** import exits non-zero and changes nothing

### Requirement: Importing over an existing session needs confirmation

When this workspace already holds a session with the imported id and the incoming copy differs from it, import SHALL warn, showing the local and incoming last-modified times and transcript lengths, and SHALL change nothing until the user confirms at the terminal. Without a terminal it SHALL refuse. This applies with and without `--force`.

#### Scenario: Round trip A to B to A

- **WHEN** a session is exported on A, continued on B, exported on B, and imported back on A, and the user confirms
- **THEN** A's transcript is replaced by B's longer one, and A holds one jsonl containing every turn from both machines

#### Scenario: Confirmation declined

- **WHEN** the session already exists and the user answers no, or `import` runs with no terminal on stdin
- **THEN** import exits non-zero and the local session is unchanged

#### Scenario: New session

- **WHEN** the imported id does not exist in this workspace and its recorded folder matches
- **THEN** it is installed without a prompt

### Requirement: Import never discards local history silently

When this workspace already holds the session, import SHALL replace it only if the incoming transcript begins with the entire local transcript. Otherwise it SHALL refuse, naming how many local lines are missing from the incoming one, unless `--force` is given; with `--force` it SHALL first keep a copy of the local session beside it.

#### Scenario: Diverged copies

- **WHEN** the session was continued on A after it was exported to B, and B's export is then imported on A
- **THEN** import refuses and leaves A's transcript unchanged

#### Scenario: Re-importing the same file

- **WHEN** an archive identical to the local session is imported
- **THEN** import succeeds without a prompt and reports nothing changed, unless the path warning applies

### Requirement: Round trip is verified at start

The `claude-session` bundle's start-time checks SHALL fail unless a Claude Code bundle is also installed, and SHALL export a synthetic session from a scratch config directory, import it into a second one, and fail unless the transcript arrives byte-identical and a diverged import is refused. The checks SHALL NOT touch the real `~/.claude`.

#### Scenario: Helper broken in the image

- **WHEN** `claude-session` is missing from `PATH` or its round trip fails
- **THEN** `verify.sh` reports a FAIL for the bundle and prints `NOT VERIFIED`

#### Scenario: Enabled without Claude Code

- **WHEN** a project sets `tools = opencode claude-session`
- **THEN** `verify.sh` reports a FAIL naming the missing `claude` or `claude-byo` bundle
