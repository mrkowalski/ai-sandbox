## MODIFIED Requirements

### Requirement: Only reach-widening settings are configurable

Config SHALL carry only settings that widen what the sandbox can reach: `tools`, `allow`, `deny`, `host-network`, and `mount`, plus `version`, which selects which release of an enabled tool is installed and grants nothing. Restrictions SHALL NOT be configurable. These include the firewall's default deny, the read-only rootfs, the read-only `.git` and `.sbx`, absent credentials, and the host-only guard.

#### Scenario: Config tries to lift a restriction

- **WHEN** a config file contains a key such as `git-readonly = off`
- **THEN** the launch aborts with an unknown-key error naming the file and line

### Requirement: A project config is approved before it takes effect

The launcher SHALL show what the project config changes relative to the defaults: tools, tool versions, hosts and IPv4 ranges, host-network, and mounts. It SHALL require interactive confirmation the first time it applies a project config and whenever that config's content changes. Without a terminal it SHALL refuse rather than apply an unapproved config.

#### Scenario: Cloned repository ships a config

- **WHEN** a freshly cloned project contains `.sbx/config` that allows extra hosts or mounts a folder
- **THEN** `sbx` lists them and starts nothing until the user confirms

#### Scenario: The config changed between launches

- **WHEN** `.sbx/config` changed since it was last approved, whoever changed it
- **THEN** the next launch asks for approval again before applying it

#### Scenario: Unapproved config with no terminal

- **WHEN** a non-interactive caller (such as the ACP script) launches a project whose config is unapproved
- **THEN** the launch fails with a message telling the user to run `sbx --up` interactively once

#### Scenario: Config pins a tool version

- **WHEN** a new `.sbx/config` has `version = claude 2.1.0`
- **THEN** the approval prompt lists `claude 2.1.0` against the defaults' `latest`

## ADDED Requirements

### Requirement: Tool versions are selected per tool

A `version = <tool> <version>` line SHALL select the release the image installs for that tool; a tool with no such line SHALL get `latest`. The project's line for a tool SHALL replace the defaults' line for it, and a defaults line for a tool the project does not enable SHALL be ignored.

#### Scenario: No version given

- **WHEN** a project enables `claude` and has no `version` line
- **THEN** the image installs Claude Code's `latest` release

#### Scenario: Defaults pin a tool the project does not use

- **WHEN** `sbx-defaults.conf` has `version = claude 2.1.0` and a project enables only `opencode`
- **THEN** the launch proceeds, and the pin applies to every project that enables `claude` without its own `version` line

### Requirement: Invalid version lines abort the launch

A project line for a tool it does not enable, a line naming a bundle that does not accept versions, a tool given twice in one file, or a version outside `[A-Za-z0-9][A-Za-z0-9._+-]*` SHALL abort the launch naming the file and line.

#### Scenario: Pin for a tool that is not enabled

- **WHEN** `.sbx/config` has `tools = opencode` and `version = claude 2.1.0`
- **THEN** the launch aborts naming the line and saying `claude` is not enabled

#### Scenario: Pin for a bundle without versions

- **WHEN** `.sbx/config` enables `go` and has `version = go 1.26.0`
- **THEN** the launch aborts naming the line and listing the bundles that accept a version

#### Scenario: Shell in a version

- **WHEN** a line reads `version = claude $(id)`
- **THEN** the launch aborts with an invalid-version error, and nothing in the value is executed
