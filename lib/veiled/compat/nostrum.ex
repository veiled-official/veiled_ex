defmodule Veiled.Compat.Nostrum do
  @moduledoc """
  Zero-code-change `Nostrum` compatibility helper for migrating Elixir bots from Discord to Veiled.

  Rewrites Discord REST, Gateway, and CDN URLs to Veiled endpoints and defaults the Gateway URL
  to native Erlang Term Format (`encoding=etf&compress=zlib-stream`) just like Nostrum expects.
  """

  @api_base "https://api.veiled.lol/api/v10"
  @gateway_url "wss://gateway.veiled.lol/?v=10&encoding=etf&compress=zlib-stream"
  @cdn_base "https://cdn.veiled.lol"

  @doc "Returns the Veiled REST API v10 base URL (`https://api.veiled.lol/api/v10`)."
  @spec api_base() :: String.t()
  def api_base, do: @api_base

  @doc """
  Returns the Veiled Gateway v10 URL with native ETF and zlib-stream enabled
  (`wss://gateway.veiled.lol/?v=10&encoding=etf&compress=zlib-stream`).
  """
  @spec gateway_url() :: String.t()
  def gateway_url, do: @gateway_url

  @doc "Returns the Veiled Gateway v10 URL for `:etf` or `:json` encoding."
  @spec gateway_url(:etf | :json) :: String.t()
  def gateway_url(:etf), do: @gateway_url
  def gateway_url(:json), do: "wss://gateway.veiled.lol/?v=10&encoding=json&compress=zlib-stream"

  @doc "Returns the Veiled CDN base URL (`https://cdn.veiled.lol`)."
  @spec cdn_base() :: String.t()
  def cdn_base, do: @cdn_base

  @doc """
  Rewrites Discord REST, Gateway, or CDN URLs to their Veiled equivalents.

  Examples:
      iex> Veiled.Compat.Nostrum.rewrite_url("https://discord.com/api/v10/users/@me")
      "https://api.veiled.lol/api/v10/users/@me"

      iex> Veiled.Compat.Nostrum.rewrite_url("wss://gateway.discord.gg/?v=10&encoding=etf&compress=zlib-stream")
      "wss://gateway.veiled.lol/?v=10&encoding=etf&compress=zlib-stream"

      iex> Veiled.Compat.Nostrum.rewrite_url("https://cdn.discordapp.com/avatars/123/abc.png")
      "https://cdn.veiled.lol/avatars/123/abc.png"
  """
  @spec rewrite_url(String.t()) :: String.t()
  def rewrite_url(url) when is_binary(url) do
    uri = URI.parse(url)

    case uri.host do
      host when host in ["discord.com", "discordapp.com", "ptb.discord.com", "canary.discord.com"] ->
        rewrite_api_uri(uri)

      host when host in ["gateway.discord.gg", "gateway.discordapp.com"] ->
        %{uri | scheme: uri.scheme || "wss", host: "gateway.veiled.lol"}
        |> ensure_gateway_query()
        |> URI.to_string()

      host when host in ["cdn.discordapp.com", "media.discordapp.net"] ->
        %{uri | host: "cdn.veiled.lol"}
        |> URI.to_string()

      _ ->
        url
    end
  end

  @doc """
  Returns a keyword list of Veiled endpoint configuration suitable for Nostrum / Mix config.
  """
  @spec config(keyword()) :: keyword()
  def config(opts \\ []) do
    encoding = Keyword.get(opts, :encoding, :etf)

    [
      api_base: Keyword.get(opts, :api_base, @api_base),
      gateway_url: Keyword.get(opts, :gateway_url, gateway_url(encoding)),
      cdn_base: Keyword.get(opts, :cdn_base, @cdn_base),
      domain: "api.veiled.lol",
      gateway_domain: "gateway.veiled.lol",
      cdn_domain: "cdn.veiled.lol"
    ]
  end

  defp rewrite_api_uri(uri) do
    path =
      case uri.path do
        nil -> "/api/v10"
        "" -> "/api/v10"
        "/api/v" <> _ = p -> p
        "/api" <> rest -> "/api/v10" <> rest
        other -> other
      end

    %{uri | host: "api.veiled.lol", path: path}
    |> URI.to_string()
  end

  defp ensure_gateway_query(uri) do
    if is_nil(uri.query) or uri.query == "" do
      %{uri | path: uri.path || "/", query: "v=10&encoding=etf&compress=zlib-stream"}
    else
      uri
    end
  end
end
