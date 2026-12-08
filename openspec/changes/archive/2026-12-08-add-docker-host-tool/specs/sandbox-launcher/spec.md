## ADDED Requirements

### Requirement: The host Docker socket is passed only when declared

When an enabled bundle declares `host-socket = docker`, `sbx` SHALL bind the Unix socket that the host's current Docker context uses at `/var/run/docker.sock` inside the container, and SHALL add the socket's group to the container user so `node` can use it without `sudo`. No other launch SHALL receive a socket or that group.

#### Scenario: Rootful host Docker

- **WHEN** the host's Docker context endpoint is `unix:///var/run/docker.sock` and a project enables `docker`
- **THEN** inside the container `docker ps` lists the host's containers, run as `node`

#### Scenario: Rootless host Docker

- **WHEN** the host's Docker context endpoint is `unix:///run/user/1000/docker.sock` and a project enables `docker`
- **THEN** that socket is bound at `/var/run/docker.sock` and `docker ps` inside the container lists the rootless daemon's containers

#### Scenario: Socket path changes

- **WHEN** the host's Docker context changes to a different socket between launches
- **THEN** the next `sbx` recreates the container with the new socket

### Requirement: A missing host socket fails the launch

When an enabled bundle declares `host-socket = docker` and the host's Docker endpoint is not a Unix socket that exists, `sbx` SHALL exit non-zero naming the endpoint, and SHALL start and run nothing.

#### Scenario: Remote Docker context

- **WHEN** the host's current Docker context points at `tcp://` or `ssh://` and a project enables `docker`
- **THEN** `sbx` fails saying only a local Unix socket can be passed, and no container is started
