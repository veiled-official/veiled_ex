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
  @spec rewrite_url(String.t(), keyword()) :: String.t()
  def rewrite_url(url, opts \\ []) when is_binary(url) and is_list(opts) do
    uri = URI.parse(url)
    api_target = URI.parse(Keyword.get(opts, :api_base, @api_base))
    gw_target = URI.parse(Keyword.get(opts, :gateway_url, @gateway_url))
    cdn_target = URI.parse(Keyword.get(opts, :cdn_base, @cdn_base))

    cond do
      uri.host in ["discord.com", "discordapp.com", "ptb.discord.com", "canary.discord.com"] ->
        rewrite_api_uri(uri, api_target)

      is_binary(uri.host) and
          (uri.host in ["gateway.discord.gg", "gateway.discordapp.com"] or
             String.ends_with?(uri.host, ".discord.gg")) ->
        %{uri | scheme: gw_target.scheme || uri.scheme || "wss", host: gw_target.host, port: gw_target.port}
        |> ensure_gateway_query(gw_target)
        |> URI.to_string()

      uri.host in ["cdn.discordapp.com", "media.discordapp.net"] ->
        %{uri | scheme: cdn_target.scheme || uri.scheme || "https", host: cdn_target.host, port: cdn_target.port}
        |> URI.to_string()

      true ->
        url
    end
  end

  @doc """
  Returns a keyword list of Veiled endpoint configuration suitable for Nostrum / Mix config.
  """
  @spec config(keyword()) :: keyword()
  def config(opts \\ []) do
    encoding = Keyword.get(opts, :encoding, :etf)
    api_base = Keyword.get(opts, :api_base, @api_base)
    gw_url = Keyword.get(opts, :gateway_url, gateway_url(encoding))
    cdn_base = Keyword.get(opts, :cdn_base, @cdn_base)

    [
      api_base: api_base,
      gateway_url: gw_url,
      cdn_base: cdn_base,
      domain: URI.parse(api_base).host || "api.veiled.lol",
      gateway_domain: URI.parse(gw_url).host || "gateway.veiled.lol",
      cdn_domain: URI.parse(cdn_base).host || "cdn.veiled.lol"
    ]
  end

  defp rewrite_api_uri(uri, target) do
    base_path = String.trim_trailing(target.path || "/api/v10", "/")

    tail =
      case uri.path do
        nil -> ""
        "" -> ""
        p -> Regex.replace(~r{^/api(?:/v\d+)?}, p, "")
      end

    %{
      uri
      | scheme: target.scheme || uri.scheme || "https",
        host: target.host || "api.veiled.lol",
        port: target.port,
        path: base_path <> tail
    }
    |> URI.to_string()
  end

  defp ensure_gateway_query(uri, target) do
    if is_nil(uri.query) or uri.query == "" do
      %{uri | path: uri.path || "/", query: target.query || "v=10&encoding=etf&compress=zlib-stream"}
    else
      uri
    end
  end
end
