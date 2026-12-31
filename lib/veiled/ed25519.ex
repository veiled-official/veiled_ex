defmodule Veiled.Ed25519 do
  @moduledoc """
  Native OTP `:crypto` Ed25519 interaction signature verification for Veiled HTTP webhooks.

  Uses `:crypto.verify(:eddsa, :none, timestamp <> body, sig, [pubkey, :ed25519])` with zero
  external dependencies.
  """

  @doc """
  Verifies a Veiled/Discord interaction webhook signature.

  `public_key_hex` must be a 64-character hex string (32-byte Ed25519 public key).
  `signature_hex` must be a 128-character hex string (64-byte Ed25519 signature).
  `timestamp` is the `X-Signature-Timestamp` header string.
  `raw_body` is the exact raw HTTP request body binary.
  """
  @spec verify_interaction(String.t(), String.t(), String.t(), binary()) :: boolean()
  def verify_interaction(public_key_hex, signature_hex, timestamp, raw_body)
      when is_binary(public_key_hex) and is_binary(signature_hex) and
             is_binary(timestamp) and is_binary(raw_body) do
    with {:ok, pubkey} when byte_size(pubkey) == 32 <- Base.decode16(public_key_hex, case: :mixed),
         {:ok, sig} when byte_size(sig) == 64 <- Base.decode16(signature_hex, case: :mixed) do
      :crypto.verify(:eddsa, :none, timestamp <> raw_body, sig, [pubkey, :ed25519])
    else
      _ -> false
    end
  end

  def verify_interaction(_, _, _, _), do: false

  @doc """
  Verifies an HTTP interaction request from a list of `{name, value}` headers or a map of headers.

  Looks up `x-signature-ed25519` and `x-signature-timestamp` case-insensitively.
  """
  @spec verify_interaction_headers(String.t(), [{String.t(), String.t()}] | map(), binary()) ::
          boolean()
  def verify_interaction_headers(public_key_hex, headers, raw_body) when is_binary(raw_body) do
    sig = find_header(headers, "x-signature-ed25519")
    ts = find_header(headers, "x-signature-timestamp")

    if is_binary(sig) and is_binary(ts) do
      verify_interaction(public_key_hex, sig, ts, raw_body)
    else
      false
    end
  end

  @doc """
  Generates an Ed25519 keypair `{public_key_hex, private_key_hex}` using OTP `:crypto`.
  """
  @spec generate_keypair() :: {String.t(), String.t()}
  def generate_keypair do
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)
    {Base.encode16(pub, case: :lower), Base.encode16(priv, case: :lower)}
  end

  @doc """
  Signs `timestamp <> raw_body` with a hex-encoded (or raw 32-byte) Ed25519 private key,
  returning `{:ok, signature_hex}`.
  """
  @spec sign_interaction(binary(), String.t(), binary()) :: {:ok, String.t()} | {:error, term()}
  def sign_interaction(private_key, timestamp, raw_body)
      when is_binary(private_key) and is_binary(timestamp) and is_binary(raw_body) do
    with {:ok, priv} <- decode_private_key(private_key) do
      sig = :crypto.sign(:eddsa, :none, timestamp <> raw_body, [priv, :ed25519])
      {:ok, Base.encode16(sig, case: :lower)}
    end
  end

  defp decode_private_key(<<_::binary-size(32)>> = raw), do: {:ok, raw}

  defp decode_private_key(hex) when byte_size(hex) == 64 do
    case Base.decode16(hex, case: :mixed) do
      {:ok, <<_::binary-size(32)>> = raw} -> {:ok, raw}
      _ -> {:error, :invalid_private_key}
    end
  end

  defp decode_private_key(_), do: {:error, :invalid_private_key}

  defp find_header(headers, target) when is_list(headers) do
    Enum.find_value(headers, fn
      {k, v} when is_binary(k) and is_binary(v) ->
        if String.downcase(k) == target, do: v, else: nil

      _ ->
        nil
    end)
  end

  defp find_header(headers, target) when is_map(headers) do
    Enum.find_value(headers, fn
      {k, v} when is_binary(k) and is_binary(v) ->
        if String.downcase(k) == target, do: v, else: nil

      _ ->
        nil
    end)
  end

  defp find_header(_, _), do: nil
end
