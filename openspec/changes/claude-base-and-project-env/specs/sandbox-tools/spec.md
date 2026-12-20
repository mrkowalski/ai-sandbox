## ADDED Requirements

### Requirement: One bundle brings Claude Code

The `claude` bundle SHALL be the only bundle that installs Claude Code and its ACP adapter, bakes its managed settings and guard hook, and checks them. A variant SHALL be the `claude` bundle plus project `env` plus `type = tool` bundles that declare no Claude Code install, settings or hook of their own. No two bundles SHALL carry copies of an enforcement file.

#### Scenario: Variant with a fixed model

- **WHEN** a project enables `claude` and sets `env = ANTHROPIC_MODEL=claude-opus-5-5` and `env = CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`
- **THEN** Claude Code runs with those settings, under the same managed settings and guard hook as every other project

#### Scenario: Claude Code with an Android toolchain

- **WHEN** a project enables `claude android`
- **THEN** the image has Claude Code, the managed settings, and the Android build tools, and `sbx gradle` works offline

#### Scenario: Guard fix reaches every variant

- **WHEN** the guard hook is edited once in the `claude` bundle
- **THEN** every project that enables Claude Code gets the edit on its next image build

### Requirement: Claude Code checks name no model or effort

The `claude` bundle's checks SHALL NOT assert Claude Code's model or effort level. They SHALL fail if `CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY`, `DISABLE_TELEMETRY`, `DO_NOT_TRACK` or `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` is set, in the container env or in a managed, user, or project settings `env`.

#### Scenario: Any model

- **WHEN** a project sets no model, or any model, through `env`
- **THEN** the `claude` bundle's checks pass on the model

#### Scenario: Survey suppressed

- **WHEN** a project sets `env = DO_NOT_TRACK=1`
- **THEN** the `claude` bundle's checks FAIL naming the variable
