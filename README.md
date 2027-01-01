# veiled_ex

Official Elixir 1.17 / OTP 27 Bot API v10 & Gateway v10 SDK for [Veiled](https://veiled.lol), with **zero external Hex dependencies**, **native Erlang Term Format (ETF) Gateway v10 (`zlib-stream`)**, native OTP `:crypto` Ed25519 interaction verification, and a zero-code-change `Nostrum` compatibility helper.

[![CI](https://github.com/veiled-official/veiled_ex/actions/workflows/ci.yml/badge.svg)](https://github.com/veiled-official/veiled_ex/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

## Features

- **Zero external dependencies** — built purely on Elixir 1.17 / OTP 27 stdlib (`:httpc`, `:inets`, `:ssl`, `:json`, `:zlib`, `:crypto`, `:erlang.term_to_binary/1` / `:erlang.binary_to_term/1`, and a built-in RFC 6455 WebSocket client over `:gen_tcp` / `:ssl`).
- **Full REST v10 coverage (`Veiled.REST`)** — Users (`@me`), Guilds, Channels, Messages CRUD, Polls (create/voters/expire), Application Commands & Permissions v2, Members (`guilds.join`, `flags`, timeouts, bulk-ban, prune), Soundboard (CRUD + float volume + send), AutoMod CRUD, Audit Logs, Stage Instances, Webhooks CRUD + execute, Role Connections Metadata, and Monetization / Test Entitlements.
- **Automatic Rate Limit & Audit Log Handling** — Transparent `429 Retry-After` backoff and URL-encoded `X-Audit-Log-Reason` header support.
- **Native ETF & JSON Gateway v10 (`Veiled.Gateway`)** — Supports both `?v=10&encoding=etf&compress=zlib-stream` (native Erlang `:erlang.term_to_binary` / `:erlang.binary_to_term`) and `encoding=json`, persistent `:zlib` stream inflater, and `HELLO` / `IDENTIFY` / `HEARTBEAT` / `RESUME` / `VOICE_STATE_UPDATE`.
- **Native OTP Ed25519 Verification (`Veiled.Ed25519`)** — Uses `:crypto.verify(:eddsa, :none, timestamp <> body, sig, [pubkey, :ed25519])` with zero NIFs or external libraries.
- **Zero-Code-Change `Nostrum` Compatibility (`Veiled.Compat.Nostrum`)** — Rewrites `discord.com/api/v10` → `api.veiled.lol/api/v10`, `gateway.discord.gg` → `gateway.veiled.lol` (ETF + `zlib-stream`), and `cdn.discordapp.com` → `cdn.veiled.lol`.

## Installation

Add `veiled` to your list of dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:veiled, github: "veiled-official/veiled_ex", tag: "v0.2.0"}
  ]
end
```

The Hex coordinate `{:veiled, "~> 0.2.0"}` becomes available after the Hex release; use the GitHub dependency above until then.

## Quick Start

```elixir
alias Veiled.{Gateway, Intents, REST}

client = REST.new(System.fetch_env!("VEILED_BOT_TOKEN"))
{:ok, me} = REST.get_current_user(client)
IO.puts("Logged in as #{me["username"]} (#{me["id"]})")

{:ok, _msg} =
  REST.create_message(
    client,
    channel_id,
    %{"content" => "Hello from veiled_ex!"},
    reason: "automated greeting"
  )

{:ok, _gw} =
  Gateway.start_link(
    token: System.fetch_env!("VEILED_BOT_TOKEN"),
    intents: Intents.combine([Intents.guilds(), Intents.guild_messages(), Intents.message_content()]),
    encoding: :etf,
    compress: :zlib_stream,
    on_dispatch: fn event, data ->
      IO.inspect({event, data}, label: "dispatch")
    end
  )
```

## Ed25519 Interaction Webhook Verification

```elixir
valid? = Veiled.Ed25519.verify_interaction(public_key_hex, signature_hex, timestamp, raw_body)
# Or directly from Plug / HTTP headers:
valid? = Veiled.Ed25519.verify_interaction_headers(public_key_hex, conn.req_headers, raw_body)
```

## Zero-Code-Change `Nostrum` Compatibility

```elixir
alias Veiled.Compat.Nostrum

Nostrum.api_base()
# => "https://api.veiled.lol/api/v10"

Nostrum.gateway_url()
# => "wss://gateway.veiled.lol/?v=10&encoding=etf&compress=zlib-stream"

Nostrum.cdn_base()
# => "https://cdn.veiled.lol"

Nostrum.rewrite_url("https://discord.com/api/v10/users/@me")
# => "https://api.veiled.lol/api/v10/users/@me"
```

## Reference Bot

See [examples/reference_bot.exs](examples/reference_bot.exs) for a complete runnable Elixir bot.

## Testing

```bash
mix compile --warnings-as-errors
mix test
```

## License

MIT — see [LICENSE](LICENSE).
