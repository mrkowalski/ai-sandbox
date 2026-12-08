## MODIFIED Requirements

### Requirement: An image contains only the enabled tools

The image a project runs SHALL contain the binaries of the tools its resolved config enables, at the versions it selects, and no others. Images SHALL be identified by their content, so that projects enabling the same tools at the same versions on the same sandbox revision share one image.

#### Scenario: Tool not enabled

- **WHEN** a project enables only `claude`
- **THEN** the `opencode` binary is not present in its container

#### Scenario: No tools enabled

- **WHEN** neither the defaults nor the project config enable any tool
- **THEN** the container runs with the base tooling only (shell, git, node/npm, uv/python)

#### Scenario: Two projects, same tools

- **WHEN** two projects enable the same tools and the sandbox files have not changed
- **THEN** the second launch reuses the first one's image without building

#### Scenario: Same tools, different versions

- **WHEN** two projects enable `claude`, one pinned to a version and one at `latest`
- **THEN** each gets its own image, and changing the pin builds a new image on the next launch without `--rebuild`

## ADDED Requirements

### Requirement: Bundles opt in to versions

A bundle SHALL accept a version only when its `tool.conf` declares it. Its install scripts SHALL receive the selected version (`latest` when none is given) and SHALL fail the image build when a pinned version cannot be installed or the installed release differs from the pin. `latest` SHALL resolve when the image is built; a cached image keeps the release it was built with until `--rebuild`.

#### Scenario: Pinned version does not exist

- **WHEN** a project pins `claude` to a version the registry does not have
- **THEN** the image build fails naming the tool and version, and nothing starts

#### Scenario: Pinned Claude Code

- **WHEN** a project sets `version = claude 2.1.0`
- **THEN** `sbx claude --version` reports `2.1.0`

### Requirement: Verification checks tool versions

For each installed versioned tool, verification SHALL report the installed release and SHALL fail when the tool was pinned and the installed release differs from the pin.

#### Scenario: Pinned tool verified

- **WHEN** a container starts with `claude` pinned to `2.1.0`
- **THEN** `verify.sh` reports `claude 2.1.0` as matching its pin and prints `VERIFIED`
