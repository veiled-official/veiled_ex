defmodule Veiled.JSON do
  @moduledoc """
  Zero-dependency JSON encoder/decoder backed by Erlang/OTP 27's built-in `:json` module.
  """

  @doc "Encodes an Elixir term to a JSON binary."
  @spec encode!(term()) :: binary()
  def encode!(term) do
    term
    |> :json.encode()
    |> IO.iodata_to_binary()
  end

  @doc "Encodes an Elixir term to a JSON binary, returning `{:ok, binary}` or `{:error, reason}`."
  @spec encode(term()) :: {:ok, binary()} | {:error, term()}
  def encode(term) do
    {:ok, encode!(term)}
  rescue
    e -> {:error, e}
  end

  @doc "Decodes a JSON binary to an Elixir term."
  @spec decode!(binary()) :: term()
  def decode!(binary) when is_binary(binary) do
    :json.decode(binary)
  end

  @doc "Decodes a JSON binary to an Elixir term, returning `{:ok, term}` or `{:error, reason}`."
  @spec decode(binary()) :: {:ok, term()} | {:error, term()}
  def decode(binary) when is_binary(binary) do
    {:ok, :json.decode(binary)}
  rescue
    e -> {:error, e}
  catch
    kind, reason -> {:error, {kind, reason}}
  end
end
