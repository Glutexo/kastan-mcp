# Kaštan MCP Documentation

[← Project overview](../README.md)

- [MCP server](mcp-server.md) — transports, client configuration, tool arguments, and response behavior.
- [Container image](containers.md) — image tags and local or remote configuration.
- [WorkOS OAuth](workos-oauth.md) — invite-only AuthKit configuration and token validation.
- [Cloud Run](cloud-run.md) — deployment with OAuth, verification, and scaling.

## Testing and releases

Run `make test` on macOS or `swift test --force-resolved-versions` on a supported Swift platform.
Run `make test-container-images` to build and smoke-test the Linux image locally with Docker.

Update the executable version, then wait for the CI workflow to pass for the exact commit on `main`.
Tag that commit as `vMAJOR.MINOR.PATCH` and push the tag. The container workflow checks CI and the
executable version, smoke-tests the image, and publishes the versioned AMD64 and ARM64 images to GHCR.
Publish the tag as the latest stable GitHub Release to [deploy it to Cloud Run](cloud-run.md#automatic-release-deployments).
Check **Deploy MCP to Cloud Run** in Actions for the revision and the result of the traffic switch.

For the existing `kastan-mcp` package in GitHub Container Registry, give this repository write access
in the package's **Manage Actions access** settings. The workflow publishes with its built-in `GITHUB_TOKEN`.

The library dependency is resolved from a release of [Kaštan](https://github.com/Glutexo/kastan).
Review and commit the updated `Package.resolved` whenever you change the resolved dependencies.
