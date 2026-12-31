defmodule Veiled do
  @moduledoc """
  Official Elixir 1.17 / OTP 27 Bot API v10 & Gateway v10 SDK for [Veiled](https://veiled.lol).

  Built with **zero external dependencies** on OTP 27 stdlib:
  - `:httpc` + `:inets` + `:ssl` for REST v10 (`Veiled.REST`)
  - Native `:erlang.term_to_binary/1` & `:erlang.binary_to_term/2` ETF codec + `:zlib` stream inflater for Gateway v10 (`Veiled.Gateway`)
  - Native `:crypto.verify(:eddsa, :none, ...)` for Ed25519 interaction signature verification (`Veiled.Ed25519`)
  - Zero-code-change `Nostrum` compatibility helper (`Veiled.Compat.Nostrum`)
  """

  @version "0.2.0"
  @default_api_base "https://api.veiled.lol/api/v10"
  @default_gateway_url "wss://gateway.veiled.lol/?v=10&encoding=etf&compress=zlib-stream"
  @default_gateway_json_url "wss://gateway.veiled.lol/?v=10&encoding=json&compress=zlib-stream"
  @default_cdn_base "https://cdn.veiled.lol"

  @doc "Returns the SDK version string."
  @spec version() :: String.t()
  def version, do: @version

  @doc "Returns the default Veiled REST API v10 base URL."
  @spec default_api_base() :: String.t()
  def default_api_base, do: @default_api_base

  @doc "Returns the default Veiled Gateway v10 URL using native ETF + zlib-stream."
  @spec default_gateway_url() :: String.t()
  def default_gateway_url, do: @default_gateway_url

  @doc "Returns the default Veiled Gateway v10 URL using JSON + zlib-stream."
  @spec default_gateway_json_url() :: String.t()
  def default_gateway_json_url, do: @default_gateway_json_url

  @doc "Returns the default Veiled CDN base URL."
  @spec default_cdn_base() :: String.t()
  def default_cdn_base, do: @default_cdn_base

  @doc "Returns the default User-Agent header sent on REST requests."
  @spec user_agent() :: String.t()
  def user_agent, do: "DiscordBot (https://github.com/veiled-official/veiled_ex, #{@version})"

  @doc "Creates a new `Veiled.REST` client."
  @spec client(String.t(), keyword()) :: Veiled.REST.t()
  def client(token, opts \\ []), do: Veiled.REST.new(token, opts)

  @doc "Verifies an incoming HTTP Interaction Ed25519 signature."
  @spec verify_interaction(String.t(), String.t(), String.t(), binary()) :: boolean()
  def verify_interaction(public_key_hex, signature_hex, timestamp, raw_body) do
    Veiled.Ed25519.verify_interaction(public_key_hex, signature_hex, timestamp, raw_body)
  end

  defmodule Intents do
    @moduledoc "Gateway v10 intent bitmask constants."
    import Bitwise

    @guilds 1 <<< 0
    @guild_members 1 <<< 1
    @guild_moderation 1 <<< 2
    @guild_expressions 1 <<< 3
    @guild_integrations 1 <<< 4
    @guild_webhooks 1 <<< 5
    @guild_invites 1 <<< 6
    @guild_voice_states 1 <<< 7
    @guild_presences 1 <<< 8
    @guild_messages 1 <<< 9
    @guild_message_reactions 1 <<< 10
    @guild_message_typing 1 <<< 11
    @direct_messages 1 <<< 12
    @direct_message_reactions 1 <<< 13
    @direct_message_typing 1 <<< 14
    @message_content 1 <<< 15
    @guild_scheduled_events 1 <<< 16
    @auto_moderation_configuration 1 <<< 20
    @auto_moderation_execution 1 <<< 21
    @guild_message_polls 1 <<< 24
    @direct_message_polls 1 <<< 25

    def guilds, do: @guilds
    def guild_members, do: @guild_members
    def guild_moderation, do: @guild_moderation
    def guild_expressions, do: @guild_expressions
    def guild_integrations, do: @guild_integrations
    def guild_webhooks, do: @guild_webhooks
    def guild_invites, do: @guild_invites
    def guild_voice_states, do: @guild_voice_states
    def guild_presences, do: @guild_presences
    def guild_messages, do: @guild_messages
    def guild_message_reactions, do: @guild_message_reactions
    def guild_message_typing, do: @guild_message_typing
    def direct_messages, do: @direct_messages
    def direct_message_reactions, do: @direct_message_reactions
    def direct_message_typing, do: @direct_message_typing
    def message_content, do: @message_content
    def guild_scheduled_events, do: @guild_scheduled_events
    def auto_moderation_configuration, do: @auto_moderation_configuration
    def auto_moderation_execution, do: @auto_moderation_execution
    def guild_message_polls, do: @guild_message_polls
    def direct_message_polls, do: @direct_message_polls

    @doc "Combines a list of intent integers with bitwise OR."
    @spec combine([non_neg_integer()]) :: non_neg_integer()
    def combine(list) when is_list(list) do
      Enum.reduce(list, 0, &Bitwise.bor/2)
    end
  end
end
