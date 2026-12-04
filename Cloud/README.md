# StreamRanger Cloud Architecture (Phases 3–5)

This directory is reserved for the **Cloudflare Edge Backend** and **Web Guest Client**:

- **CLI & Config**: Initialized with the Cloudflare CLI (`cf init`, `cloudflare.config.ts`, `observability.enabled = true`, `observability.traces.enabled = true`).
- **Web Guest Client** (Phase 3): Workers + Workers Static Assets serving zero-install browser guest rooms (`https://join.streamranger.app/r/<roomCode>`).
- **Realtime Media & Signaling** (Phase 3): Cloudflare Realtime SFU + TURN for up to 10 on-screen remote guests + `StudioRoomDO` (SQLite-backed Durable Object) for greenroom admission, backstage chat, and live audience poll voting.
- **Cloud Recording & 10-Hour Pre-Recorded Streams** (Phase 4): Cloudflare R2 multipart uploads (up to 10h HD recordings + guest ISO track uploads) and Cloudflare Workflows + Cron Triggers + Containers (headless FFmpeg playout) for server-side scheduled RTMP broadcasts.
- **Team Workspaces & SSO** (Phase 5): Cloudflare D1 schema for Organizations, Workspaces, Roles, encrypted OAuth tokens (YouTube/LinkedIn/Kick), Audit Logs, and SAML 2.0 / OIDC SSO.
