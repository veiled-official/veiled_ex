defmodule Veiled.WebSocket do
  @moduledoc """
  Minimal zero-dependency RFC 6455 WebSocket client built on Erlang/OTP `:gen_tcp` and `:ssl`.
  """

  import Bitwise

  @ws_magic "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

  @type transport :: :gen_tcp | :ssl
  @type t :: %__MODULE__{
          transport: transport(),
          socket: port() | :ssl.sslsocket(),
          buffer: binary()
        }

  defstruct [:transport, :socket, buffer: <<>>]

  @doc "Connects to a `ws://` or `wss://` URL and performs the RFC 6455 HTTP Upgrade handshake."
  @spec connect(String.t(), keyword()) :: {:ok, t()} | {:error, term()}
  def connect(url, opts \\ []) when is_binary(url) do
    uri = URI.parse(url)
    timeout = Keyword.get(opts, :timeout_ms, 10_000)

    {transport, default_port} =
      case uri.scheme do
        "wss" -> {:ssl, 443}
        "ws" -> {:gen_tcp, 80}
        other -> raise ArgumentError, "Unsupported WebSocket scheme: #{inspect(other)}"
      end

    host = uri.host || "localhost"
    port = uri.port || default_port
    path = (uri.path || "/") <> if(uri.query, do: "?" <> uri.query, else: "")

    host_charlist = String.to_charlist(host)

    socket_opts =
      if transport == :ssl do
        _ = Application.ensure_all_started(:ssl)
        [:binary, active: false, packet: :raw, server_name_indication: host_charlist]
      else
        [:binary, active: false, packet: :raw]
      end

    with {:ok, socket} <- transport.connect(host_charlist, port, socket_opts, timeout),
         {:ok, leftover} <- handshake(transport, socket, host, port, default_port, path, timeout) do
      {:ok, %__MODULE__{transport: transport, socket: socket, buffer: leftover}}
    end
  end

  @doc "Sends a masked client text frame (opcode 0x1)."
  @spec send_text(t(), binary()) :: :ok | {:error, term()}
  def send_text(%__MODULE__{} = ws, payload) when is_binary(payload) do
    send_frame(ws, 0x1, payload)
  end

  @doc "Sends a masked client binary frame (opcode 0x2)."
  @spec send_binary(t(), binary()) :: :ok | {:error, term()}
  def send_binary(%__MODULE__{} = ws, payload) when is_binary(payload) do
    send_frame(ws, 0x2, payload)
  end

  @doc "Sends a masked client pong frame (opcode 0xA)."
  @spec send_pong(t(), binary()) :: :ok | {:error, term()}
  def send_pong(%__MODULE__{} = ws, payload \\ <<>>) do
    send_frame(ws, 0xA, payload)
  end

  @doc "Sends a masked client close frame (opcode 0x8) and closes the socket."
  @spec close(t(), non_neg_integer()) :: :ok
  def close(%__MODULE__{transport: transport, socket: socket} = ws, code \\ 1000) do
    _ = send_frame(ws, 0x8, <<code::16>>)
    _ = transport.close(socket)
    :ok
  end

  @doc "Receives the next WebSocket frame, returning `{:ok, {:text | :binary | :ping | :pong | :close, payload}, updated_ws}`."
  @spec recv_frame(t(), timeout()) ::
          {:ok, {:text | :binary | :ping | :pong | :close, binary()}, t()} | {:error, term()}
  def recv_frame(%__MODULE__{} = ws, timeout \\ :infinity) do
    case decode_frame(ws.buffer) do
      {:ok, frame, rest} ->
        {:ok, frame, %{ws | buffer: rest}}

      :more ->
        case ws.transport.recv(ws.socket, 0, timeout) do
          {:ok, chunk} ->
            recv_frame(%{ws | buffer: ws.buffer <> chunk}, timeout)

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  @doc "Encodes an RFC 6455 masked client frame."
  @spec encode_client_frame(non_neg_integer(), binary()) :: binary()
  def encode_client_frame(opcode, payload) when is_binary(payload) do
    mask = :crypto.strong_rand_bytes(4)
    masked = xor_mask(payload, mask)
    len = byte_size(payload)

    len_bytes =
      cond do
        len < 126 -> <<1::1, len::7>>
        len < 65_536 -> <<1::1, 126::7, len::16>>
        true -> <<1::1, 127::7, len::64>>
      end

    <<1::1, 0::3, opcode::4, len_bytes::binary, mask::binary, masked::binary>>
  end

  @doc "Decodes a single RFC 6455 frame from a binary buffer."
  @spec decode_frame(binary()) ::
          {:ok, {:text | :binary | :ping | :pong | :close, binary()}, binary()} | :more
  def decode_frame(<<_fin::1, _rsv::3, opcode::4, masked::1, len_flag::7, rest::binary>>) do
    with {:ok, payload_len, rest2} <- parse_length(len_flag, rest),
         {:ok, mask_key, rest3} <- parse_mask(masked, rest2),
         <<payload::binary-size(payload_len), tail::binary>> <- rest3 do
      unmasked = if mask_key, do: xor_mask(payload, mask_key), else: payload
      type = opcode_to_type(opcode)
      {:ok, {type, unmasked}, tail}
    else
      _ -> :more
    end
  end

  def decode_frame(_), do: :more

  defp send_frame(%__MODULE__{transport: transport, socket: socket}, opcode, payload) do
    transport.send(socket, encode_client_frame(opcode, payload))
  end

  defp handshake(transport, socket, host, port, default_port, path, timeout) do
    key = :crypto.strong_rand_bytes(16) |> Base.encode64()
    expected_accept = :crypto.hash(:sha, key <> @ws_magic) |> Base.encode64()
    host_header = if port == default_port, do: host, else: "#{host}:#{port}"

    req =
      "GET #{path} HTTP/1.1\r\n" <>
        "Host: #{host_header}\r\n" <>
        "Upgrade: websocket\r\n" <>
        "Connection: Upgrade\r\n" <>
        "Sec-WebSocket-Key: #{key}\r\n" <>
        "Sec-WebSocket-Version: 13\r\n" <>
        "User-Agent: #{Veiled.user_agent()}\r\n\r\n"

    with :ok <- transport.send(socket, req),
         {:ok, header_block, leftover} <- read_http_headers(transport, socket, <<>>, timeout),
         :ok <- validate_handshake(header_block, expected_accept) do
      {:ok, leftover}
    end
  end

  defp read_http_headers(transport, socket, acc, timeout) do
    case :binary.split(acc, "\r\n\r\n") do
      [headers, leftover] ->
        {:ok, headers, leftover}

      [_] ->
        case transport.recv(socket, 0, timeout) do
          {:ok, data} -> read_http_headers(transport, socket, acc <> data, timeout)
          {:error, reason} -> {:error, reason}
        end
    end
  end

  defp validate_handshake(header_block, expected_accept) do
    [status_line | header_lines] = String.split(header_block, "\r\n")

    if String.contains?(status_line, "101") do
      accept =
        Enum.find_value(header_lines, fn line ->
          case String.split(line, ":", parts: 2) do
            [k, v] ->
              if String.downcase(String.trim(k)) == "sec-websocket-accept",
                do: String.trim(v),
                else: nil

            _ ->
              nil
          end
        end)

      if accept == expected_accept do
        :ok
      else
        {:error, {:invalid_websocket_accept, accept}}
      end
    else
      {:error, {:handshake_failed, status_line}}
    end
  end

  defp parse_length(126, <<len::16, rest::binary>>), do: {:ok, len, rest}
  defp parse_length(127, <<len::64, rest::binary>>), do: {:ok, len, rest}
  defp parse_length(n, rest) when n < 126, do: {:ok, n, rest}
  defp parse_length(_, _), do: :more

  defp parse_mask(0, rest), do: {:ok, nil, rest}
  defp parse_mask(1, <<mask::binary-size(4), rest::binary>>), do: {:ok, mask, rest}
  defp parse_mask(_, _), do: :more

  defp opcode_to_type(0x1), do: :text
  defp opcode_to_type(0x2), do: :binary
  defp opcode_to_type(0x8), do: :close
  defp opcode_to_type(0x9), do: :ping
  defp opcode_to_type(0xA), do: :pong
  defp opcode_to_type(_), do: :binary

  defp xor_mask(payload, <<m0, m1, m2, m3>>) do
    xor_mask_bytes(payload, {m0, m1, m2, m3}, 0, [])
  end

  defp xor_mask_bytes(<<>>, _mask, _idx, acc) do
    acc |> Enum.reverse() |> :erlang.list_to_binary()
  end

  defp xor_mask_bytes(<<b, rest::binary>>, mask, idx, acc) do
    m = elem(mask, rem(idx, 4))
    xor_mask_bytes(rest, mask, idx + 1, [bxor(b, m) | acc])
  end
end
