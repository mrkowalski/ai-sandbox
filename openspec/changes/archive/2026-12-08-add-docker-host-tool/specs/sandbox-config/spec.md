## ADDED Requirements

### Requirement: The approval prompt flags an uncontained sandbox

When the resolved project config enables a tool that declares `host-socket`, the approval prompt SHALL say, in addition to the usual changes, that the container will not be contained and that the agent gets the host daemon's privileges.

#### Scenario: Config enables docker

- **WHEN** a new `.sbx/config` has `tools = claude docker`
- **THEN** the approval prompt states that the container will not be contained and that the agent gets root on the host when the host's Docker runs as root, and starts nothing until the user confirms

### Requirement: Every launch of an uncontained sandbox says so

Whenever the resolved config enables a tool that declares `host-socket`, whether through the project config or the defaults, every `sbx` launch SHALL print a warning on stderr naming the tool and saying the container is not contained. The warning SHALL NOT go to stdout.

#### Scenario: Docker enabled in the defaults

- **WHEN** `sbx-defaults.conf` enables `docker` and a project with no `.sbx/config` runs `sbx claude`
- **THEN** no approval prompt is shown, a not-contained warning naming `docker` is printed on stderr, and stdout carries only `claude`'s output
