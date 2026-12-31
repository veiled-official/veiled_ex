# Changelog

All notable changes to `veiled_ex` are documented in this file.

## [0.2.0] - 2026-12-31

### Added
- Full zero-dependency Elixir 1.17 / OTP 27 REST v10 client (`Veiled.REST`) built on `:httpc`, `:inets`, `:ssl`, and OTP 27 `:json`, covering Users (`@me`), Guilds, Channels, Messages CRUD, Polls, Application Commands & Permissions v2, Members (`guilds.join`, `flags`, timeouts, bulk-ban, prune), Soundboard CRUD + float volume + send, AutoMod CRUD, Audit Logs, Stage Instances, Webhooks CRUD + execute, Role Connections Metadata, and Monetization / Test Entitlements.
- Automatic `429 Retry-After` backoff and URL-encoded `X-Audit-Log-Reason` header support.
- Native Erlang Term Format (ETF) & JSON Gateway v10 client (`Veiled.Gateway`) with persistent `:zlib` stream inflater (`compress=zlib-stream`), built-in RFC 6455 WebSocket transport (`Veiled.WebSocket`), and `HELLO`/`IDENTIFY`/`HEARTBEAT`/`RESUME`/`VOICE_STATE_UPDATE`.
- Native OTP `:crypto.verify(:eddsa, :none, ...)` Ed25519 interaction signature verification (`Veiled.Ed25519`).
- Zero-code-change `Nostrum` compatibility helper (`Veiled.Compat.Nostrum`).
- Runnable open-source reference bot (`examples/reference_bot.exs`).
- ExUnit conformance test suite with embedded OTP `:gen_tcp` HTTP and WebSocket ETF `zlib-stream` loopback servers.
- GitHub Actions CI, GitHub Pages guide deployment, and release workflows.
