# Kaštan MCP Container Image

[← Documentation](README.md)

`ghcr.io/glutexo/kastan-mcp` runs on AMD64 and ARM64 Linux. Use `latest` for the newest stable release,
a full version such as `0.10.0` for a fixed release, or a minor-version tag such as `0.10` for compatible patch
updates. The rolling `main` tag tracks the default branch and `sha-<commit>` identifies its exact source revision.

The container runs as the unprivileged numeric user `65532` and includes the CA certificates and libraries
required to reach IDOS over HTTPS.

## MCP Image

### Stdio Mode

An MCP client must keep the container's standard input open and must not allocate a pseudo-terminal. Clients
that use a JSON server map commonly accept this configuration:

```json
{
  "mcpServers": {
    "kastan": {
      "command": "docker",
      "args": [
        "run",
        "--rm",
        "--interactive",
        "ghcr.io/glutexo/kastan-mcp:latest"
      ]
    }
  }
}
```

The Docker daemon must be running when the client starts the server. Stdio mode needs no credentials, environment
variables, port publication, or persistent volume.

### Streamable HTTP Mode

The same image can listen on port 8080 for remote clients. HTTP transport and an authorization mode must be
selected explicitly, so existing stdio configurations remain unchanged. Static authorization is convenient for
a localhost smoke test:

```sh
export KASTAN_MCP_BEARER_TOKEN="$(openssl rand -hex 32)"
docker run --rm \
  --publish 127.0.0.1:8080:8080 \
  --env KASTAN_MCP_BEARER_TOKEN \
  ghcr.io/glutexo/kastan-mcp:0.10.0 \
  --transport http \
  --host 0.0.0.0
```

For a public HTTPS endpoint, supply the WorkOS issuer and the exact externally reachable resource URL instead of
a shared secret:

```sh
docker run --rm \
  --publish 127.0.0.1:8080:8080 \
  --env KASTAN_MCP_AUTH_MODE=oauth \
  --env KASTAN_MCP_OAUTH_ISSUER=https://your-subdomain.authkit.app \
  --env KASTAN_MCP_OAUTH_RESOURCE=https://mcp.example.com/mcp \
  --env KASTAN_MCP_OAUTH_REQUIRED_SCOPES=openid \
  ghcr.io/glutexo/kastan-mcp:0.10.0 \
  --transport http \
  --host 0.0.0.0
```

The local MCP URL is `http://127.0.0.1:8080/mcp`; `http://127.0.0.1:8080/health` is a public liveness check. An
OAuth resource URL must nevertheless be its real HTTPS deployment URL because it is compared exactly with the
access token audience. The [complete MCP guide](mcp-server.md#remote-streamable-http) documents transport behavior
and all security settings, the [WorkOS guide](workos-oauth.md) covers AuthKit, and the
[Cloud Run guide](cloud-run.md) provides a hosted deployment. Prefer a complete release tag for a repeatable
deployment, or `latest` when automatic adoption of the newest stable release is intentional.

## Local builds

Build and smoke-test the image from the repository root:

```sh
make test-container-images
```

The default local name is `kastan-mcp:local`. Set `MCP_IMAGE`, `CONTAINER_VERSION`, or
`CONTAINER_REVISION` to override its name and build metadata. Docker can also build the image directly with
`docker build --tag kastan-mcp:local .`.
