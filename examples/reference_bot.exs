alias Veiled.{Ed25519, Gateway, Intents, REST}

token = System.get_env("VEILED_BOT_TOKEN") || raise "Set VEILED_BOT_TOKEN to run the reference bot"
api_base = System.get_env("VEILED_API_BASE") || Veiled.default_api_base()
gateway_url = System.get_env("VEILED_GATEWAY_URL") || Veiled.default_gateway_url()

client = REST.new(token, base_url: api_base)

{:ok, me} = REST.get_current_user(client)
IO.puts("[veiled_ex] Logged in as #{me["username"]} (id=#{me["id"]})")

if app_id = System.get_env("VEILED_APP_ID") || me["id"] do
  case REST.create_global_application_command(client, app_id, %{
         "name" => "ping",
         "description" => "Replies with Pong from veiled_ex!"
       }) do
    {:ok, cmd} -> IO.puts("[veiled_ex] Registered /#{cmd["name"]} (id=#{cmd["id"]})")
    {:error, err} -> IO.puts("[veiled_ex] Command registration skipped: #{Exception.message(err)}")
  end
end

if pub_key = System.get_env("VEILED_PUBLIC_KEY") do
  IO.puts("[veiled_ex] Ed25519 verifier ready for public key #{String.slice(pub_key, 0, 12)}...")
  _ = &Ed25519.verify_interaction/4
end

intents =
  Intents.combine([
    Intents.guilds(),
    Intents.guild_messages(),
    Intents.message_content()
  ])

{:ok, _gw} =
  Gateway.start_link(
    token: token,
    intents: intents,
    url: gateway_url,
    encoding: :etf,
    compress: :zlib_stream,
    on_dispatch: fn event, data ->
      case event do
        "READY" ->
          IO.puts("[veiled_ex] Gateway READY (session=#{data["session_id"]})")

        "MESSAGE_CREATE" ->
          content = data["content"] || ""
          channel_id = data["channel_id"]

          if String.trim(content) == "!ping" and is_binary(channel_id) do
            _ =
              REST.create_message(
                client,
                channel_id,
                %{"content" => "Pong from veiled_ex (OTP #{:erlang.system_info(:otp_release)})!"},
                reason: "ping command response"
              )
          end

        other ->
          IO.puts("[veiled_ex] Dispatch event: #{inspect(other)}")
      end
    end
  )

IO.puts("[veiled_ex] Reference bot connected to #{gateway_url}")
