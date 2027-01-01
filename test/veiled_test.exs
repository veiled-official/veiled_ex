defmodule VeiledTest do
  use ExUnit.Case, async: false

  alias Veiled.Compat.Nostrum
  alias Veiled.Ed25519
  alias Veiled.Gateway
  alias Veiled.Gateway.ZlibStream
  alias Veiled.JSON
  alias Veiled.REST
  alias Veiled.WebSocket

  describe "Gateway native ETF & JSON codecs" do
    test "native ETF round-trip preserves nested maps, integers, booleans, and nil" do
      payload = %{
        op: Gateway.op_dispatch(),
        s: 42,
        t: "MESSAGE_CREATE",
        d: %{
          id: "1234567890",
          channel_id: "9876543210",
          content: "Hello native ETF!",
          tts: false,
          pinned: true,
          webhook_id: nil,
          attachments: [%{id: "1", size: 2048}]
        }
      }

      encoded = Gateway.encode_payload(payload, :etf)
      assert <<131, _::binary>> = encoded

      assert {:ok, decoded} = Gateway.decode_payload(encoded, :etf)
      assert decoded["op"] == 0
      assert decoded["s"] == 42
      assert decoded["t"] == "MESSAGE_CREATE"
      assert decoded["d"]["content"] == "Hello native ETF!"
      assert decoded["d"]["tts"] == false
      assert decoded["d"]["pinned"] == true
      assert decoded["d"]["webhook_id"] == nil
      assert [%{"id" => "1", "size" => 2048}] = decoded["d"]["attachments"]
    end

    test "JSON codec round-trip works for Gateway v10 payloads" do
      identify = Gateway.build_identify("bot-token", Veiled.Intents.combine([Veiled.Intents.guilds(), Veiled.Intents.guild_messages()]))
      encoded = Gateway.encode_payload(identify, :json)
      assert {:ok, decoded} = Gateway.decode_payload(encoded, :json)
      assert decoded["op"] == Gateway.op_identify()
      assert decoded["d"]["token"] == "bot-token"
      assert decoded["d"]["intents"] == 513
    end

    test "Gateway payload builders produce valid v10 envelopes" do
      hb = Gateway.build_heartbeat(99)
      assert hb == %{"op" => 1, "d" => 99}

      resume = Gateway.build_resume("tok", "sess-1", 100)
      assert resume == %{"op" => 6, "d" => %{"token" => "tok", "session_id" => "sess-1", "seq" => 100}}

      vsu = Gateway.build_voice_state_update("111", "222", true, false)
      assert vsu == %{
               "op" => 4,
               "d" => %{
                 "guild_id" => "111",
                 "channel_id" => "222",
                 "self_mute" => true,
                 "self_deaf" => false
               }
             }
    end
  end

  describe "Gateway :zlib stream inflater" do
    test "inflates fragmented and multi-message zlib-stream ETF payloads" do
      deflator = :zlib.open()
      :ok = :zlib.deflateInit(deflator)

      inflator = ZlibStream.new()

      msg1 = Gateway.encode_payload(%{"op" => 10, "d" => %{"heartbeat_interval" => 41_250}}, :etf)
      comp1 = IO.iodata_to_binary(:zlib.deflate(deflator, msg1, :sync))
      assert binary_part(comp1, byte_size(comp1) - 4, 4) == Gateway.zlib_suffix()

      split_at = div(byte_size(comp1), 2)
      <<part1::binary-size(split_at), part2::binary>> = comp1

      assert {:more, inflator} = ZlibStream.push(inflator, part1)
      assert {:complete, inflated1, inflator} = ZlibStream.push(inflator, part2)
      assert {:ok, %{"op" => 10, "d" => %{"heartbeat_interval" => 41_250}}} = Gateway.decode_payload(inflated1, :etf)

      msg2 = Gateway.encode_payload(%{"op" => 0, "s" => 1, "t" => "READY", "d" => %{"session_id" => "s_abc"}}, :etf)
      comp2 = IO.iodata_to_binary(:zlib.deflate(deflator, msg2, :sync))

      assert {:complete, inflated2, inflator} = ZlibStream.push(inflator, comp2)
      assert {:ok, %{"op" => 0, "t" => "READY", "d" => %{"session_id" => "s_abc"}}} = Gateway.decode_payload(inflated2, :etf)

      ZlibStream.close(inflator)
      :zlib.close(deflator)
    end
  end

  describe "Ed25519 interaction signature verification" do
    test "signs and verifies valid interaction payloads and rejects tampered inputs" do
      {pub_hex, priv_hex} = Ed25519.generate_keypair()
      timestamp = "1735689600"
      body = JSON.encode!(%{"type" => 1, "id" => "interaction_1"})

      assert {:ok, sig_hex} = Ed25519.sign_interaction(priv_hex, timestamp, body)
      assert byte_size(sig_hex) == 128

      assert Ed25519.verify_interaction(pub_hex, sig_hex, timestamp, body)
      assert Veiled.verify_interaction(pub_hex, sig_hex, timestamp, body)

      headers = [
        {"X-Signature-Ed25519", sig_hex},
        {"X-Signature-Timestamp", timestamp}
      ]

      assert Ed25519.verify_interaction_headers(pub_hex, headers, body)
      assert Ed25519.verify_interaction_headers(pub_hex, Map.new(headers), body)

      refute Ed25519.verify_interaction(pub_hex, sig_hex, timestamp, body <> " ")
      refute Ed25519.verify_interaction(pub_hex, sig_hex, "1735689601", body)
      refute Ed25519.verify_interaction("not-hex", sig_hex, timestamp, body)
      refute Ed25519.verify_interaction(pub_hex, "00", timestamp, body)
    end
  end

  describe "Nostrum compatibility helper" do
    test "provides Veiled API, ETF Gateway, and CDN defaults" do
      assert Nostrum.api_base() == "https://api.veiled.lol/api/v10"
      assert Nostrum.gateway_url() == "wss://gateway.veiled.lol/?v=10&encoding=etf&compress=zlib-stream"
      assert Nostrum.gateway_url(:json) == "wss://gateway.veiled.lol/?v=10&encoding=json&compress=zlib-stream"
      assert Nostrum.cdn_base() == "https://cdn.veiled.lol"
    end

    test "rewrites Discord REST, Gateway, and CDN URLs to Veiled" do
      assert Nostrum.rewrite_url("https://discord.com/api/v10/users/@me") ==
               "https://api.veiled.lol/api/v10/users/@me"

      assert Nostrum.rewrite_url("https://discordapp.com/api/channels/123/messages") ==
               "https://api.veiled.lol/api/v10/channels/123/messages"

      assert Nostrum.rewrite_url("wss://gateway.discord.gg/?v=10&encoding=etf&compress=zlib-stream") ==
               "wss://gateway.veiled.lol/?v=10&encoding=etf&compress=zlib-stream"

      assert Nostrum.rewrite_url("wss://gateway.discord.gg") ==
               "wss://gateway.veiled.lol/?v=10&encoding=etf&compress=zlib-stream"

      assert Nostrum.rewrite_url("https://cdn.discordapp.com/avatars/123/abc.png") ==
               "https://cdn.veiled.lol/avatars/123/abc.png"

      assert Nostrum.rewrite_url("https://media.discordapp.net/attachments/1/2/img.webp") ==
               "https://cdn.veiled.lol/attachments/1/2/img.webp"

      assert Nostrum.rewrite_url("https://example.com/hook") == "https://example.com/hook"

      custom_opts = [
        api_base: "http://127.0.0.1:4915/api/v10",
        gateway_url: "ws://127.0.0.1:4915/?v=10&encoding=json",
        cdn_base: "http://127.0.0.1:4915"
      ]

      assert Nostrum.rewrite_url("https://discord.com/api/v9/users/@me", custom_opts) ==
               "http://127.0.0.1:4915/api/v10/users/@me"

      assert Nostrum.rewrite_url("wss://gateway-us-east1-b.discord.gg/?v=10&encoding=json", custom_opts) ==
               "ws://127.0.0.1:4915/?v=10&encoding=json"

      cfg = Nostrum.config(custom_opts)
      assert cfg[:domain] == "127.0.0.1"
      assert cfg[:gateway_domain] == "127.0.0.1"
    end
  end

  describe "REST v10 client against embedded OTP :gen_tcp loopback server" do
    test "covers REST v10 endpoints, URL-encoded X-Audit-Log-Reason, and 429 Retry-After backoff" do
      {:ok, agent} = Agent.start_link(fn -> %{attempts: 0, requests: []} end)
      {port, server_pid} = start_http_loopback_server(agent)

      on_exit(fn ->
        if Process.alive?(server_pid), do: Process.exit(server_pid, :kill)
      end)

      sleep_log = start_supervised!({Agent, fn -> [] end})

      client =
        REST.new("test-bot-token",
          base_url: "http://127.0.0.1:#{port}/api/v10",
          sleep_fn: fn ms -> Agent.update(sleep_log, &[ms | &1]) end
        )

      assert {:ok, %{"id" => "1001", "username" => "veiled-ex-bot"}} = REST.get_current_user(client)

      assert {:ok, %{"id" => "msg_1", "content" => "Hello Veiled!"}} =
               REST.create_message(
                 client,
                 "555",
                 %{"content" => "Hello Veiled!"},
                 reason: "greeting / audit test"
               )

      sleeps = Agent.get(sleep_log, & &1)
      assert [50] = sleeps

      assert {:ok, %{"id" => "poll_msg"}} =
               REST.create_poll_message(client, "555", %{
                 "question" => %{"text" => "Best BEAM language?"},
                 "answers" => [%{"answer_id" => 1, "poll_media" => %{"text" => "Elixir"}}]
               })

      assert {:ok, %{"users" => [%{"id" => "u1"}]}} = REST.get_answer_voters(client, "555", "poll_msg", 1)
      assert {:ok, %{"id" => "poll_msg"}} = REST.end_poll(client, "555", "poll_msg")

      assert {:ok, %{"sound_id" => "snd_1", "volume" => 0.75}} =
               REST.create_guild_soundboard_sound(client, "g1", %{
                 "name" => "airhorn",
                 "sound" => "data:audio/ogg;base64,T2dnUw==",
                 "volume" => 0.75
               })

      assert {:ok, nil} = REST.send_soundboard_sound(client, "555", %{"sound_id" => "snd_1"})

      assert {:ok, %{"user" => %{"id" => "u2"}}} =
               REST.add_guild_member(client, "g1", "u2", %{"access_token" => "oauth_tok"})

      assert {:ok, %{"flags" => 4}} =
               REST.modify_guild_member(client, "g1", "u2", %{"flags" => 4}, reason: "verify member")

      assert {:ok, %{"banned_users" => ["u3"]}} =
               REST.bulk_guild_ban(client, "g1", %{"user_ids" => ["u3"]}, reason: "raid cleanup")

      assert {:ok, %{"pruned" => 3}} = REST.get_guild_prune_count(client, "g1", query: [days: 7])

      assert {:ok, %{"id" => "rule_1"}} =
               REST.create_auto_moderation_rule(client, "g1", %{"name" => "No Spam", "event_type" => 1, "trigger_type" => 1})

      assert {:ok, %{"id" => "stage_1"}} =
               REST.create_stage_instance(client, %{"channel_id" => "c_stage", "topic" => "Town Hall"})

      assert {:ok, %{"id" => "wh_1", "token" => "wh_tok"}} =
               REST.create_webhook(client, "555", %{"name" => "Deploy Hook"})

      assert {:ok, %{"id" => "wh_msg"}} =
               REST.execute_webhook(client, "wh_1", "wh_tok", %{"content" => "Deployed!"}, query: [wait: true])

      assert {:ok, [%{"key" => "verified"}]} =
               REST.update_application_role_connection_metadata_records(client, "app1", [
                 %{"type" => 7, "key" => "verified", "name" => "Verified", "description" => "Verified user"}
               ])

      assert {:ok, %{"id" => "ent_1"}} =
               REST.create_test_entitlement(client, "app1", %{"sku_id" => "sku1", "owner_id" => "u1", "owner_type" => 2})

      assert {:ok, nil} = REST.delete_test_entitlement(client, "app1", "ent_1")

      assert {:ok, %{"audit_log_entries" => []}} = REST.get_guild_audit_log(client, "g1", query: [limit: 10])

      assert {:ok, %{"permissions" => [%{"id" => "r1", "type" => 1, "permission" => true}]}} =
               REST.edit_application_command_permissions(client, "app1", "g1", "cmd1", [
                 %{"id" => "r1", "type" => 1, "permission" => true}
               ])

      recorded = Agent.get(agent, &Enum.reverse(&1.requests))

      msg_req = Enum.find(recorded, fn r -> r.method == "POST" and r.path == "/api/v10/channels/555/messages" end)
      assert msg_req.headers["authorization"] == "Bot test-bot-token"
      assert msg_req.headers["x-audit-log-reason"] == "greeting%20%2F%20audit%20test"

      wh_exec_req = Enum.find(recorded, fn r -> String.starts_with?(r.path, "/api/v10/webhooks/wh_1/wh_tok") end)
      assert wh_exec_req.headers["authorization"] == nil
    end

    test "supports multipart/form-data file uploads and normalizes HTTP 400/50035 errors" do
      {:ok, agent} = Agent.start_link(fn -> %{attempts: 0, requests: []} end)
      {port, server_pid} = start_http_loopback_server(agent)

      on_exit(fn ->
        if Process.alive?(server_pid), do: Process.exit(server_pid, :kill)
      end)

      client =
        REST.new("test-bot-token",
          base_url: "http://127.0.0.1:#{port}/api/v10"
        )

      assert {:ok, %{"id" => "msg_file_1", "attachments" => [%{"filename" => "hello.txt"}]}} =
               REST.create_message_with_file(
                 client,
                 "555",
                 %{"content" => "see attached"},
                 %{
                   filename: "hello.txt",
                   content_type: "text/plain",
                   content: "hello veiled elixir multipart"
                 }
               )

      recorded = Agent.get(agent, &Enum.reverse(&1.requests))
      upload_req = Enum.find(recorded, fn r -> r.method == "POST" and r.path == "/api/v10/channels/555/messages" end)
      assert upload_req != nil

      ct = upload_req.headers["content-type"]
      assert String.starts_with?(ct, "multipart/form-data; boundary=")
      [_, boundary] = String.split(ct, "boundary=", parts: 2)

      assert String.contains?(upload_req.body, "--#{boundary}\r\n")
      assert String.contains?(upload_req.body, "Content-Disposition: form-data; name=\"payload_json\"")
      assert String.contains?(upload_req.body, "\"content\":\"see attached\"")
      assert String.contains?(upload_req.body, "Content-Disposition: form-data; name=\"files[0]\"; filename=\"hello.txt\"")
      assert String.contains?(upload_req.body, "Content-Type: text/plain")
      assert String.contains?(upload_req.body, "hello veiled elixir multipart")
      assert String.contains?(upload_req.body, "--#{boundary}--\r\n")

      assert {:error, %REST.Error{} = err} =
               REST.get_channel(client, "99999999999999999999999999999")

      assert err.status == 400
      assert err.code == 50035
      assert String.contains?(err.message, "snowflake")
      assert err.body["code"] == 50035
      assert String.contains?(Exception.message(err), "status=400")
      assert String.contains?(Exception.message(err), "code=50035")
    end
  end

  describe "Gateway v10 GenServer against embedded OTP :gen_tcp WebSocket loopback" do
    test "completes HELLO -> IDENTIFY -> READY -> VOICE_STATE_UPDATE using ETF + zlib-stream" do
      test_pid = self()
      {port, ws_server_pid} = start_ws_etf_loopback_server(test_pid)

      on_exit(fn ->
        if Process.alive?(ws_server_pid), do: Process.exit(ws_server_pid, :kill)
      end)

      {:ok, gw} =
        Gateway.start_link(
          token: "gw-test-token",
          intents: Veiled.Intents.guilds(),
          url: "ws://127.0.0.1:#{port}/?v=10&encoding=etf&compress=zlib-stream",
          encoding: :etf,
          compress: :zlib_stream,
          on_dispatch: fn event, data ->
            send(test_pid, {:dispatched, event, data})
          end
        )

      assert_receive {:server_received, %{"op" => 2, "d" => %{"token" => "gw-test-token"}}}, 2_000
      assert_receive {:dispatched, "READY", %{"session_id" => "sess_etf_1"}}, 2_000

      assert :ok = Gateway.send_voice_state_update(gw, "g_voice", "c_voice", true, false)

      assert_receive {:server_received,
                      %{
                        "op" => 4,
                        "d" => %{
                          "guild_id" => "g_voice",
                          "channel_id" => "c_voice",
                          "self_mute" => true,
                          "self_deaf" => false
                        }
                      }},
                     2_000

      summary = Gateway.state(gw)
      assert summary.session_id == "sess_etf_1"
      assert summary.seq == 1
      assert summary.encoding == :etf
      assert summary.compress == :zlib_stream

      :ok = Gateway.close(gw)
    end
  end

  defp start_http_loopback_server(agent) do
    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, packet: :raw, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listen)

    pid =
      spawn_link(fn ->
        http_accept_loop(listen, agent)
      end)

    {port, pid}
  end

  defp http_accept_loop(listen, agent) do
    case :gen_tcp.accept(listen) do
      {:ok, sock} ->
        spawn(fn -> handle_http_conn(sock, agent) end)
        http_accept_loop(listen, agent)

      {:error, _} ->
        :ok
    end
  end

  defp handle_http_conn(sock, agent) do
    case read_http_request(sock, <<>>) do
      {:ok, method, path, headers, body} ->
        Agent.update(agent, fn st ->
          %{st | requests: [%{method: method, path: path, headers: headers, body: body} | st.requests]}
        end)

        {status, resp_headers, resp_body} = route_mock_rest(method, path, headers, body, agent)

        header_lines =
          Enum.map_join(resp_headers, "", fn {k, v} -> "#{k}: #{v}\r\n" end)

        response =
          "HTTP/1.1 #{status}\r\n" <>
            "Content-Length: #{byte_size(resp_body)}\r\n" <>
            "Connection: close\r\n" <>
            header_lines <>
            "\r\n" <>
            resp_body

        _ = :gen_tcp.send(sock, response)
        :gen_tcp.close(sock)

      :error ->
        :gen_tcp.close(sock)
    end
  end

  defp read_http_request(sock, acc) do
    case :binary.split(acc, "\r\n\r\n") do
      [header_part, rest] ->
        [req_line | header_lines] = String.split(header_part, "\r\n")
        [method, path | _] = String.split(req_line, " ")

        headers =
          Enum.reduce(header_lines, %{}, fn line, map ->
            case String.split(line, ":", parts: 2) do
              [k, v] -> Map.put(map, String.downcase(String.trim(k)), String.trim(v))
              _ -> map
            end
          end)

        content_len =
          case Map.get(headers, "content-length") do
            nil -> 0
            s -> String.to_integer(s)
          end

        body = read_exact_bytes(sock, rest, content_len)
        {:ok, method, path, headers, body}

      [_] ->
        case :gen_tcp.recv(sock, 0, 2_000) do
          {:ok, chunk} -> read_http_request(sock, acc <> chunk)
          _ -> :error
        end
    end
  end

  defp read_exact_bytes(_sock, buf, len) when byte_size(buf) >= len do
    binary_part(buf, 0, len)
  end

  defp read_exact_bytes(sock, buf, len) do
    case :gen_tcp.recv(sock, 0, 2_000) do
      {:ok, chunk} -> read_exact_bytes(sock, buf <> chunk, len)
      _ -> buf
    end
  end

  defp route_mock_rest("GET", "/api/v10/channels/99999999999999999999999999999", _headers, _body, _agent) do
    json_resp("400 Bad Request", %{
      "code" => 50035,
      "message" => "Invalid Form Body: snowflake exceeds uint64 range"
    })
  end

  defp route_mock_rest("GET", "/api/v10/users/@me", _headers, _body, _agent) do
    json_resp("200 OK", %{"id" => "1001", "username" => "veiled-ex-bot"})
  end

  defp route_mock_rest("POST", "/api/v10/channels/555/messages", headers, body, agent) do
    content_type = Map.get(headers, "content-type", "")

    if String.starts_with?(String.downcase(content_type), "multipart/form-data") do
      json_resp("200 OK", %{
        "id" => "msg_file_1",
        "channel_id" => "555",
        "attachments" => [%{"filename" => "hello.txt"}]
      })
    else
      decoded = JSON.decode!(body)

      if Map.has_key?(decoded, "poll") do
        json_resp("200 OK", %{"id" => "poll_msg", "poll" => decoded["poll"]})
      else
        attempt =
          Agent.get_and_update(agent, fn st ->
            {st.attempts, %{st | attempts: st.attempts + 1}}
          end)

        if attempt == 0 do
          {
            "429 Too Many Requests",
            [{"Content-Type", "application/json"}, {"Retry-After", "0.05"}],
            JSON.encode!(%{"message" => "You are being rate limited.", "retry_after" => 0.05})
          }
        else
          json_resp("200 OK", %{"id" => "msg_1", "content" => decoded["content"]})
        end
      end
    end
  end

  defp route_mock_rest("GET", "/api/v10/channels/555/polls/poll_msg/answers/1", _headers, _body, _agent) do
    json_resp("200 OK", %{"users" => [%{"id" => "u1"}]})
  end

  defp route_mock_rest("POST", "/api/v10/channels/555/polls/poll_msg/expire", _headers, _body, _agent) do
    json_resp("200 OK", %{"id" => "poll_msg"})
  end

  defp route_mock_rest("POST", "/api/v10/guilds/g1/soundboard-sounds", _headers, body, _agent) do
    decoded = JSON.decode!(body)
    json_resp("200 OK", %{"sound_id" => "snd_1", "name" => decoded["name"], "volume" => decoded["volume"]})
  end

  defp route_mock_rest("POST", "/api/v10/channels/555/send-soundboard-sound", _headers, _body, _agent) do
    {"204 No Content", [], ""}
  end

  defp route_mock_rest("PUT", "/api/v10/guilds/g1/members/u2", _headers, _body, _agent) do
    json_resp("201 Created", %{"user" => %{"id" => "u2"}})
  end

  defp route_mock_rest("PATCH", "/api/v10/guilds/g1/members/u2", _headers, body, _agent) do
    decoded = JSON.decode!(body)
    json_resp("200 OK", %{"flags" => decoded["flags"]})
  end

  defp route_mock_rest("POST", "/api/v10/guilds/g1/bulk-ban", _headers, body, _agent) do
    decoded = JSON.decode!(body)
    json_resp("200 OK", %{"banned_users" => decoded["user_ids"], "failed_users" => []})
  end

  defp route_mock_rest("GET", "/api/v10/guilds/g1/prune?days=7", _headers, _body, _agent) do
    json_resp("200 OK", %{"pruned" => 3})
  end

  defp route_mock_rest("POST", "/api/v10/guilds/g1/auto-moderation/rules", _headers, _body, _agent) do
    json_resp("200 OK", %{"id" => "rule_1"})
  end

  defp route_mock_rest("POST", "/api/v10/stage-instances", _headers, _body, _agent) do
    json_resp("200 OK", %{"id" => "stage_1"})
  end

  defp route_mock_rest("POST", "/api/v10/channels/555/webhooks", _headers, _body, _agent) do
    json_resp("200 OK", %{"id" => "wh_1", "token" => "wh_tok"})
  end

  defp route_mock_rest("POST", "/api/v10/webhooks/wh_1/wh_tok?wait=true", _headers, _body, _agent) do
    json_resp("200 OK", %{"id" => "wh_msg"})
  end

  defp route_mock_rest("PUT", "/api/v10/applications/app1/role-connections/metadata", _headers, body, _agent) do
    {"200 OK", [{"Content-Type", "application/json"}], body}
  end

  defp route_mock_rest("POST", "/api/v10/applications/app1/entitlements", _headers, _body, _agent) do
    json_resp("200 OK", %{"id" => "ent_1"})
  end

  defp route_mock_rest("DELETE", "/api/v10/applications/app1/entitlements/ent_1", _headers, _body, _agent) do
    {"204 No Content", [], ""}
  end

  defp route_mock_rest("GET", "/api/v10/guilds/g1/audit-logs?limit=10", _headers, _body, _agent) do
    json_resp("200 OK", %{"audit_log_entries" => []})
  end

  defp route_mock_rest("PUT", "/api/v10/applications/app1/guilds/g1/commands/cmd1/permissions", _headers, body, _agent) do
    {"200 OK", [{"Content-Type", "application/json"}], body}
  end

  defp route_mock_rest(method, path, _headers, _body, _agent) do
    json_resp("404 Not Found", %{"message" => "Unmocked route: #{method} #{path}"})
  end

  defp json_resp(status, payload) do
    {status, [{"Content-Type", "application/json"}], JSON.encode!(payload)}
  end

  defp start_ws_etf_loopback_server(test_pid) do
    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, packet: :raw, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listen)

    pid =
      spawn_link(fn ->
        {:ok, sock} = :gen_tcp.accept(listen)
        {:ok, _method, _path, headers, _} = read_http_request(sock, <<>>)

        ws_key = Map.fetch!(headers, "sec-websocket-key")
        accept = :crypto.hash(:sha, ws_key <> "258EAFA5-E914-47DA-95CA-C5AB0DC85B11") |> Base.encode64()

        upgrade =
          "HTTP/1.1 101 Switching Protocols\r\n" <>
            "Upgrade: websocket\r\n" <>
            "Connection: Upgrade\r\n" <>
            "Sec-WebSocket-Accept: #{accept}\r\n\r\n"

        :ok = :gen_tcp.send(sock, upgrade)

        deflator = :zlib.open()
        :ok = :zlib.deflateInit(deflator)

        send_ws_etf_zlib(sock, deflator, %{"op" => 10, "d" => %{"heartbeat_interval" => 60_000}})

        {:ok, {:binary, id_bin}, buf} = recv_server_frame(sock, <<>>)
        {:ok, id_payload} = Gateway.decode_payload(id_bin, :etf)
        send(test_pid, {:server_received, id_payload})

        send_ws_etf_zlib(sock, deflator, %{
          "op" => 0,
          "s" => 1,
          "t" => "READY",
          "d" => %{"session_id" => "sess_etf_1", "resume_gateway_url" => "wss://gateway.veiled.lol"}
        })

        {:ok, {:binary, vsu_bin}, _buf} = recv_server_frame(sock, buf)
        {:ok, vsu_payload} = Gateway.decode_payload(vsu_bin, :etf)
        send(test_pid, {:server_received, vsu_payload})

        receive do
          :stop -> :ok
        after
          5_000 -> :ok
        end

        :zlib.close(deflator)
        :gen_tcp.close(sock)
        :gen_tcp.close(listen)
      end)

    {port, pid}
  end

  defp send_ws_etf_zlib(sock, deflator, payload) do
    etf = Gateway.encode_payload(payload, :etf)
    compressed = IO.iodata_to_binary(:zlib.deflate(deflator, etf, :sync))
    frame = encode_server_binary_frame(compressed)
    :ok = :gen_tcp.send(sock, frame)
  end

  defp encode_server_binary_frame(payload) do
    len = byte_size(payload)

    len_bytes =
      cond do
        len < 126 -> <<0::1, len::7>>
        len < 65_536 -> <<0::1, 126::7, len::16>>
        true -> <<0::1, 127::7, len::64>>
      end

    <<1::1, 0::3, 0x2::4, len_bytes::binary, payload::binary>>
  end

  defp recv_server_frame(sock, buf) do
    case WebSocket.decode_frame(buf) do
      {:ok, frame, rest} ->
        {:ok, frame, rest}

      :more ->
        {:ok, chunk} = :gen_tcp.recv(sock, 0, 2_000)
        recv_server_frame(sock, buf <> chunk)
    end
  end
end
