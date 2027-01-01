defmodule Veiled.Gateway do
  @moduledoc """
  Raw Gateway v10 client and native ETF / JSON + `:zlib` stream transport for Veiled.

  Supports both:
  - `?v=10&encoding=etf&compress=zlib-stream` (native Erlang `:erlang.term_to_binary/1` & `:erlang.binary_to_term/2`)
  - `?v=10&encoding=json&compress=zlib-stream` (and uncompressed JSON)

  Includes payload builders for `IDENTIFY`, `HEARTBEAT`, `RESUME`, `VOICE_STATE_UPDATE`,
  and `REQUEST_GUILD_MEMBERS`, plus a `GenServer` connection driver built on `Veiled.WebSocket`.
  """

  use GenServer

  alias Veiled.JSON
  alias Veiled.WebSocket

  @zlib_suffix <<0x00, 0x00, 0xFF, 0xFF>>

  @op_dispatch 0
  @op_heartbeat 1
  @op_identify 2
  @op_presence_update 3
  @op_voice_state_update 4
  @op_resume 6
  @op_reconnect 7
  @op_request_guild_members 8
  @op_invalid_session 9
  @op_hello 10
  @op_heartbeat_ack 11

  def op_dispatch, do: @op_dispatch
  def op_heartbeat, do: @op_heartbeat
  def op_identify, do: @op_identify
  def op_presence_update, do: @op_presence_update
  def op_voice_state_update, do: @op_voice_state_update
  def op_resume, do: @op_resume
  def op_reconnect, do: @op_reconnect
  def op_request_guild_members, do: @op_request_guild_members
  def op_invalid_session, do: @op_invalid_session
  def op_hello, do: @op_hello
  def op_heartbeat_ack, do: @op_heartbeat_ack

  @doc """
  Encodes a Gateway payload using native Erlang Term Format (`:etf`) or JSON (`:json`).
  """
  @spec encode_payload(map(), :etf | :json) :: binary()
  def encode_payload(payload, :etf) when is_map(payload) do
    :erlang.term_to_binary(payload)
  end

  def encode_payload(payload, :json) when is_map(payload) do
    JSON.encode!(payload)
  end

  @doc """
  Decodes a Gateway payload from native ETF (`:etf`) or JSON (`:json`).

  For `:etf`, uses `:erlang.binary_to_term/1` and normalizes top-level keys (`"op"`, `"d"`, `"s"`, `"t"`)
  so callers can handle ETF and JSON payloads uniformly.
  """
  @spec decode_payload(binary(), :etf | :json) :: {:ok, map()} | {:error, term()}
  def decode_payload(binary, :etf) when is_binary(binary) do
    term = :erlang.binary_to_term(binary)

    if is_map(term) do
      {:ok, normalize_etf_keys(term)}
    else
      {:error, :invalid_etf_payload}
    end
  rescue
    e -> {:error, e}
  end

  def decode_payload(binary, :json) when is_binary(binary) do
    JSON.decode(binary)
  end

  defp normalize_etf_keys(map) when is_map(map) do
    Map.new(map, fn {k, v} ->
      key = if is_atom(k), do: Atom.to_string(k), else: k
      {key, normalize_etf_value(v)}
    end)
  end

  defp normalize_etf_value(v) when is_map(v), do: normalize_etf_keys(v)
  defp normalize_etf_value(v) when is_list(v), do: Enum.map(v, &normalize_etf_value/1)
  defp normalize_etf_value(v), do: v

  defmodule ZlibStream do
    @moduledoc """
    Persistent `:zlib` stream inflater for Discord/Veiled Gateway `compress=zlib-stream` transport.
    """

    @zlib_suffix <<0x00, 0x00, 0xFF, 0xFF>>

    @type t :: %__MODULE__{
            z: :zlib.zstream(),
            buffer: binary()
          }

    defstruct [:z, buffer: <<>>]

    @doc "Opens and initializes a new persistent `:zlib` inflate stream."
    @spec new() :: t()
    def new do
      z = :zlib.open()
      :ok = :zlib.inflateInit(z)
      %__MODULE__{z: z, buffer: <<>>}
    end

    @doc """
    Feeds a compressed binary chunk into the stream.

    Returns:
    - `{:complete, inflated_binary, updated_stream}` when the `<<0x00, 0x00, 0xFF, 0xFF>>`
      zlib-stream flush suffix is received
    - `{:more, updated_stream}` when additional fragments are required
    """
    @spec push(t(), binary()) :: {:complete, binary(), t()} | {:more, t()}
    def push(%__MODULE__{z: z, buffer: buf} = stream, chunk) when is_binary(chunk) do
      combined = buf <> chunk

      if byte_size(combined) >= 4 and binary_part(combined, byte_size(combined) - 4, 4) == @zlib_suffix do
        inflated =
          z
          |> :zlib.inflate(combined)
          |> IO.iodata_to_binary()

        {:complete, inflated, %{stream | buffer: <<>>}}
      else
        {:more, %{stream | buffer: combined}}
      end
    end

    @doc "Closes the underlying `:zlib` stream."
    @spec close(t()) :: :ok
    def close(%__MODULE__{z: z}) do
      _ = :zlib.inflateEnd(z)
      _ = :zlib.close(z)
      :ok
    rescue
      _ -> :ok
    end
  end

  @doc "Returns the 4-byte `zlib-stream` flush suffix `<<0x00, 0x00, 0xFF, 0xFF>>`."
  @spec zlib_suffix() :: binary()
  def zlib_suffix, do: @zlib_suffix

  @doc "Builds an Opcode 2 `IDENTIFY` payload."
  @spec build_identify(String.t(), non_neg_integer(), keyword()) :: map()
  def build_identify(token, intents, opts \\ []) do
    properties =
      Keyword.get(opts, :properties, %{
        "os" => to_string(elem(:os.type(), 1)),
        "browser" => "veiled_ex",
        "device" => "veiled_ex"
      })

    data =
      %{
        "token" => token,
        "intents" => intents,
        "properties" => properties
      }
      |> maybe_put("shard", Keyword.get(opts, :shard))
      |> maybe_put("large_threshold", Keyword.get(opts, :large_threshold))
      |> maybe_put("presence", Keyword.get(opts, :presence))

    %{"op" => @op_identify, "d" => data}
  end

  @doc "Builds an Opcode 1 `HEARTBEAT` payload."
  @spec build_heartbeat(integer() | nil) :: map()
  def build_heartbeat(seq) do
    %{"op" => @op_heartbeat, "d" => seq}
  end

  @doc "Builds an Opcode 6 `RESUME` payload."
  @spec build_resume(String.t(), String.t(), integer() | nil) :: map()
  def build_resume(token, session_id, seq) do
    %{
      "op" => @op_resume,
      "d" => %{
        "token" => token,
        "session_id" => session_id,
        "seq" => seq
      }
    }
  end

  @doc "Builds an Opcode 4 `VOICE_STATE_UPDATE` payload."
  @spec build_voice_state_update(String.t(), String.t() | nil, boolean(), boolean()) :: map()
  def build_voice_state_update(guild_id, channel_id, self_mute \\ false, self_deaf \\ false) do
    %{
      "op" => @op_voice_state_update,
      "d" => %{
        "guild_id" => to_string(guild_id),
        "channel_id" => if(channel_id, do: to_string(channel_id), else: nil),
        "self_mute" => self_mute,
        "self_deaf" => self_deaf
      }
    }
  end

  @doc "Builds an Opcode 8 `REQUEST_GUILD_MEMBERS` payload."
  @spec build_request_guild_members(String.t(), keyword()) :: map()
  def build_request_guild_members(guild_id, opts \\ []) do
    data =
      %{
        "guild_id" => to_string(guild_id),
        "query" => Keyword.get(opts, :query, ""),
        "limit" => Keyword.get(opts, :limit, 0)
      }
      |> maybe_put("presences", Keyword.get(opts, :presences))
      |> maybe_put("user_ids", Keyword.get(opts, :user_ids))
      |> maybe_put("nonce", Keyword.get(opts, :nonce))

    %{"op" => @op_request_guild_members, "d" => data}
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, val), do: Map.put(map, key, val)

  @doc """
  Starts a `Veiled.Gateway` GenServer connected to the Veiled Gateway v10.

  Options:
  - `:token` (required) - Bot token
  - `:intents` (required) - Gateway intent bitmask
  - `:url` - Gateway URL (default: `Veiled.default_gateway_url()`)
  - `:encoding` - `:etf` (default) or `:json`
  - `:compress` - `:zlib_stream` (default) or `:none`
  - `:on_dispatch` - `fn event_name, data -> ... end` callback
  - `:session_id` - Optional existing session ID for `RESUME`
  - `:seq` - Optional sequence number for `RESUME`
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) when is_list(opts) do
    GenServer.start_link(__MODULE__, opts)
  end

  @doc "Sends an Opcode 4 `VOICE_STATE_UPDATE` over the active Gateway session."
  @spec send_voice_state_update(pid(), String.t(), String.t() | nil, boolean(), boolean()) :: :ok
  def send_voice_state_update(pid, guild_id, channel_id, self_mute \\ false, self_deaf \\ false) do
    GenServer.call(pid, {:send_payload, build_voice_state_update(guild_id, channel_id, self_mute, self_deaf)})
  end

  @doc "Sends an Opcode 6 `RESUME` over the active Gateway session."
  @spec send_resume(pid(), String.t(), integer() | nil) :: :ok
  def send_resume(pid, session_id, seq) do
    GenServer.call(pid, {:resume, session_id, seq})
  end

  @doc "Returns the current Gateway session state summary (`seq`, `session_id`, `heartbeat_acks`)."
  @spec state(pid()) :: map()
  def state(pid), do: GenServer.call(pid, :state)

  @doc "Gracefully closes the Gateway connection."
  @spec close(pid()) :: :ok
  def close(pid), do: GenServer.stop(pid, :normal)

  @spec close_for_resume(pid()) :: :ok
  def close_for_resume(pid), do: GenServer.call(pid, :close_for_resume)

  @impl true
  def init(opts) do
    token = Keyword.fetch!(opts, :token)
    intents = Keyword.get(opts, :intents, 0)
    encoding = Keyword.get(opts, :encoding, :etf)
    compress = Keyword.get(opts, :compress, :zlib_stream)

    default_url =
      case {encoding, compress} do
        {:etf, :zlib_stream} -> Veiled.default_gateway_url()
        {:json, :zlib_stream} -> Veiled.default_gateway_json_url()
        {:etf, :none} -> "wss://gateway.veiled.lol/?v=10&encoding=etf"
        {:json, :none} -> "wss://gateway.veiled.lol/?v=10&encoding=json"
      end

    url = Keyword.get(opts, :url, default_url)

    case WebSocket.connect(url) do
      {:ok, ws} ->
        zlib_stream = if compress == :zlib_stream, do: ZlibStream.new(), else: nil

        state = %{
          token: token,
          intents: intents,
          url: url,
          encoding: encoding,
          compress: compress,
          ws: ws,
          zlib_stream: zlib_stream,
          on_dispatch: Keyword.get(opts, :on_dispatch),
          seq: Keyword.get(opts, :seq),
          session_id: Keyword.get(opts, :session_id),
          resume_gateway_url: nil,
          heartbeat_interval: nil,
          heartbeat_timer: nil,
          heartbeat_acks: 0
        }

        send(self(), :poll_frame)
        {:ok, state}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl true
  def handle_call(:close_for_resume, _from, state) do
    {:stop, :normal, :ok, Map.put(state, :close_code, 4000)}
  end

  def handle_call({:send_payload, payload}, _from, state) do
    res = transmit_payload(state, payload)
    {:reply, res, state}
  end

  def handle_call({:resume, session_id, seq}, _from, state) do
    payload = build_resume(state.token, session_id, seq)
    res = transmit_payload(state, payload)
    {:reply, res, %{state | session_id: session_id, seq: seq}}
  end

  def handle_call(:state, _from, state) do
    summary = %{
      seq: state.seq,
      session_id: state.session_id,
      resume_gateway_url: state.resume_gateway_url,
      heartbeat_interval: state.heartbeat_interval,
      heartbeat_acks: state.heartbeat_acks,
      encoding: state.encoding,
      compress: state.compress
    }

    {:reply, summary, state}
  end

  @impl true
  def handle_info(:poll_frame, state) do
    case WebSocket.recv_frame(state.ws, 100) do
      {:ok, {:close, _}, ws} ->
        {:stop, :normal, %{state | ws: ws}}

      {:ok, {:ping, data}, ws} ->
        _ = WebSocket.send_pong(ws, data)
        send(self(), :poll_frame)
        {:noreply, %{state | ws: ws}}

      {:ok, {:pong, _}, ws} ->
        send(self(), :poll_frame)
        {:noreply, %{state | ws: ws}}

      {:ok, {frame_type, raw}, ws} when frame_type in [:text, :binary] ->
        state = %{state | ws: ws}
        state = handle_incoming_bytes(state, raw)
        send(self(), :poll_frame)
        {:noreply, state}

      {:error, :timeout} ->
        send(self(), :poll_frame)
        {:noreply, state}

      {:error, :closed} ->
        {:stop, :normal, state}

      {:error, reason} ->
        {:stop, reason, state}
    end
  end

  def handle_info(:send_heartbeat, state) do
    _ = transmit_payload(state, build_heartbeat(state.seq))

    timer =
      if is_integer(state.heartbeat_interval) and state.heartbeat_interval > 0 do
        Process.send_after(self(), :send_heartbeat, state.heartbeat_interval)
      end

    {:noreply, %{state | heartbeat_timer: timer}}
  end

  @impl true
  def terminate(_reason, state) do
    if state.heartbeat_timer, do: Process.cancel_timer(state.heartbeat_timer)
    if state.zlib_stream, do: ZlibStream.close(state.zlib_stream)
    if state.ws, do: WebSocket.close(state.ws, Map.get(state, :close_code, 1000))
    :ok
  end

  defp handle_incoming_bytes(%{compress: :zlib_stream, zlib_stream: zs} = state, raw) do
    case ZlibStream.push(zs, raw) do
      {:complete, inflated, new_zs} ->
        handle_decoded_payload(%{state | zlib_stream: new_zs}, inflated)

      {:more, new_zs} ->
        %{state | zlib_stream: new_zs}
    end
  end

  defp handle_incoming_bytes(state, raw) do
    handle_decoded_payload(state, raw)
  end

  defp handle_decoded_payload(state, bytes) do
    case decode_payload(bytes, state.encoding) do
      {:ok, payload} -> handle_gateway_op(state, payload)
      {:error, _} -> state
    end
  end

  defp handle_gateway_op(state, %{"op" => @op_hello, "d" => %{"heartbeat_interval" => interval}}) do
    if state.heartbeat_timer, do: Process.cancel_timer(state.heartbeat_timer)
    timer = Process.send_after(self(), :send_heartbeat, interval)

    if state.session_id do
      _ = transmit_payload(state, build_resume(state.token, state.session_id, state.seq))
    else
      _ = transmit_payload(state, build_identify(state.token, state.intents))
    end

    %{state | heartbeat_interval: interval, heartbeat_timer: timer}
  end

  defp handle_gateway_op(state, %{"op" => @op_heartbeat}) do
    _ = transmit_payload(state, build_heartbeat(state.seq))
    state
  end

  defp handle_gateway_op(state, %{"op" => @op_heartbeat_ack}) do
    %{state | heartbeat_acks: state.heartbeat_acks + 1}
  end

  defp handle_gateway_op(state, %{"op" => @op_dispatch} = payload) do
    seq = Map.get(payload, "s", state.seq)
    event = Map.get(payload, "t")
    data = Map.get(payload, "d")

    state =
      if event == "READY" and is_map(data) do
        %{
          state
          | seq: seq,
            session_id: data["session_id"] || state.session_id,
            resume_gateway_url: data["resume_gateway_url"] || state.resume_gateway_url
        }
      else
        %{state | seq: seq}
      end

    if is_function(state.on_dispatch, 2) do
      state.on_dispatch.(event, data)
    end

    state
  end

  defp handle_gateway_op(state, _other), do: state

  defp transmit_payload(%{ws: ws, encoding: :etf}, payload) do
    WebSocket.send_binary(ws, encode_payload(payload, :etf))
  end

  defp transmit_payload(%{ws: ws, encoding: :json}, payload) do
    WebSocket.send_text(ws, encode_payload(payload, :json))
  end
end
