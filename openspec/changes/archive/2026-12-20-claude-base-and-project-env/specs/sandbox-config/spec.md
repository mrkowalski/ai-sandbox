## MODIFIED Requirements

### Requirement: Only reach-widening settings are configurable

Config SHALL carry only settings that widen what the sandbox can reach: `tools`, `allow`, `deny`, `host-network`, and `mount`, plus `version`, which selects which release of an enabled tool is installed, and `env`, which sets container environment; neither grants reach by itself. Restrictions SHALL NOT be configurable. These include the firewall's default deny, the read-only rootfs, the read-only `.git` and `.sbx`, absent credentials, and the host-only guard.

#### Scenario: Config tries to lift a restriction

- **WHEN** a config file contains a key such as `git-readonly = off`
- **THEN** the launch aborts with an unknown-key error naming the file and line

### Requirement: A project config is approved before it takes effect

The launcher SHALL show what the project config changes relative to the defaults: tools, tool versions, hosts and IPv4 ranges, host-network, mounts, and environment variables. It SHALL require interactive confirmation the first time it applies a project config and whenever that config's content changes. Without a terminal it SHALL refuse rather than apply an unapproved config.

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

#### Scenario: Config sets an environment variable

- **WHEN** a new `.sbx/config` has `env = ANTHROPIC_MODEL=claude-opus-5-5`
- **THEN** the approval prompt lists that name and value, and starts nothing until the user confirms

## ADDED Requirements

### Requirement: Config sets container environment

An `env = KEY=VALUE` line, in the defaults or a project config, SHALL set that variable for every process in the container, including `sbx <cmd>` and ACP commands. A project line for a key the defaults also set SHALL replace it. The same key given twice in one file, or a key an enabled tool's `tool.conf` also sets, SHALL abort the launch naming the file and line. The container SHALL be recreated when the effective environment changes.

#### Scenario: Per-project model

- **WHEN** `.sbx/config` has `env = ANTHROPIC_MODEL=claude-opus-5-5` and `env = CLAUDE_CODE_EFFORT_LEVEL=medium`
- **THEN** `sbx claude` and `sbx-acp.sh claude` both start Claude Code with that environment, and a second project without the lines gets neither

#### Scenario: Project overrides a defaults value

- **WHEN** the defaults have `env = FOO=1` and the project has `env = FOO=2`
- **THEN** processes in that project's container see `FOO=2`

#### Scenario: Key owned by a tool

- **WHEN** `.sbx/config` has `env = CLAUDE_CONFIG_DIR=/tmp/x` and `claude` is enabled
- **THEN** the launch aborts naming the line and the tool that sets the key

### Requirement: Environment values are validated as data

An `env` key SHALL match `[A-Z_][A-Z0-9_]*`. A value SHALL NOT contain `$`, a backtick, a newline, or a double quote. Nothing in a value SHALL be executed or expanded on the host.

#### Scenario: Shell in a value

- **WHEN** a line reads `env = FOO=$(id)`
- **THEN** the launch aborts with an invalid-value error and nothing is executed

### Requirement: Environment keys that govern the sandbox are blocked

The launcher SHALL reject any `env` key in the blocked list: variables that locate the home directory, temp and tool state, load code or libraries into bash, node or the dynamic loader, change TLS trust, steer git or Docker, or carry a credential. A key ending in `_KEY`, `_TOKEN`, `_SECRET`, `_PASSWORD` or `_CREDENTIALS` is blocked, since config is committed and the sandbox holds no credentials.

#### Scenario: Key that relocates state

- **WHEN** `.sbx/config` has `env = HOME=/tmp/h` or `env = XDG_CONFIG_HOME=/tmp/c`
- **THEN** the launch aborts naming the line and the blocked category

#### Scenario: Key that injects code

- **WHEN** `.sbx/config` has `env = NODE_OPTIONS=--require /workspace/x.js`
- **THEN** the launch aborts naming the line and the blocked category

#### Scenario: Credential in config

- **WHEN** `.sbx/config` has `env = ANTHROPIC_API_KEY=sk-example`
- **THEN** the launch aborts naming the line and saying credentials do not belong in config

#### Scenario: Ordinary key

- **WHEN** `.sbx/config` has `env = NODE_ENV=production`
- **THEN** the launch accepts it
