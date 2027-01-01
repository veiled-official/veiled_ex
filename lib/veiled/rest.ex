defmodule Veiled.REST.Error do
  @moduledoc "Error returned when a Veiled REST API v10 request fails."

  defexception [:status, :code, :message, :body]

  @type t :: %__MODULE__{
          status: non_neg_integer() | nil,
          code: integer() | nil,
          message: String.t(),
          body: term()
        }

  @impl true
  def message(%__MODULE__{status: status, code: code, message: msg}) do
    base = "Veiled REST error (status=#{inspect(status)}"
    base = if code, do: base <> ", code=#{code}", else: base
    base <> "): #{msg}"
  end
end

defmodule Veiled.REST do
  @moduledoc """
  Zero-dependency Elixir/OTP REST API v10 client for Veiled built on `:httpc`, `:inets`, and `:ssl`.

  Features:
  - Automatic `429 Too Many Requests` backoff using `Retry-After` header or JSON `retry_after`
  - URL-encoded `X-Audit-Log-Reason` header support via `reason: "..."` option
  - Full Bot API v10 endpoint coverage
  """

  alias Veiled.JSON
  alias Veiled.REST.Error

  @type t :: %__MODULE__{
          token: String.t(),
          base_url: String.t(),
          auth_prefix: String.t(),
          user_agent: String.t(),
          max_retries: non_neg_integer(),
          timeout_ms: pos_integer(),
          sleep_fn: (non_neg_integer() -> any())
        }

  defstruct token: "",
            base_url: "https://api.veiled.lol/api/v10",
            auth_prefix: "Bot",
            user_agent: "DiscordBot (https://github.com/veiled-official/veiled_ex, 0.2.0)",
            max_retries: 5,
            timeout_ms: 15_000,
            sleep_fn: &Process.sleep/1

  @doc """
  Creates a new `Veiled.REST` client.

  Options:
  - `:base_url` - API base URL (default: `Veiled.default_api_base()`)
  - `:auth_prefix` - Authorization prefix (default: `"Bot"`)
  - `:user_agent` - User-Agent header (default: `Veiled.user_agent()`)
  - `:max_retries` - Max retries on HTTP 429 (default: `5`)
  - `:timeout_ms` - HTTP request timeout in ms (default: `15_000`)
  - `:sleep_fn` - Sleep function used for 429 backoff (default: `&Process.sleep/1`)
  """
  @spec new(String.t(), keyword()) :: t()
  def new(token, opts \\ []) when is_binary(token) do
    %__MODULE__{
      token: token,
      base_url: String.trim_trailing(Keyword.get(opts, :base_url, Veiled.default_api_base()), "/"),
      auth_prefix: Keyword.get(opts, :auth_prefix, "Bot"),
      user_agent: Keyword.get(opts, :user_agent, Veiled.user_agent()),
      max_retries: Keyword.get(opts, :max_retries, 5),
      timeout_ms: Keyword.get(opts, :timeout_ms, 15_000),
      sleep_fn: Keyword.get(opts, :sleep_fn, &Process.sleep/1)
    }
  end

  @doc """
  Performs a REST v10 request with automatic `429 Retry-After` backoff and optional
  URL-encoded `X-Audit-Log-Reason`.

  Options:
  - `:reason` - Audit log reason string (automatically URL-encoded in `X-Audit-Log-Reason`)
  - `:query` - Keyword list or map of query parameters
  - `:headers` - Extra `{name, value}` string headers
  - `:auth` - Set `false` to omit the `Authorization` header (e.g. webhook execution)
  """
  @spec request(t(), :get | :post | :put | :patch | :delete, String.t(), term(), keyword()) ::
          {:ok, term()} | {:error, Error.t() | term()}
  def request(%__MODULE__{} = client, method, path, body \\ nil, opts \\ []) do
    ensure_httpc_started()
    url = build_url(client.base_url, path, Keyword.get(opts, :query))
    headers = build_headers(client, opts)
    files = Keyword.get(opts, :files, [])
    do_request(client, method, url, headers, body, files, 0)
  end

  def get_current_user(client), do: request(client, :get, "/users/@me")

  def modify_current_user(client, params, opts \\ []) when is_map(params) do
    request(client, :patch, "/users/@me", params, opts)
  end

  def get_user(client, user_id), do: request(client, :get, "/users/#{user_id}")

  def get_current_user_guilds(client, opts \\ []) do
    request(client, :get, "/users/@me/guilds", nil, opts)
  end

  def leave_guild(client, guild_id) do
    request(client, :delete, "/users/@me/guilds/#{guild_id}")
  end

  def create_dm(client, recipient_id) do
    request(client, :post, "/users/@me/channels", %{"recipient_id" => to_string(recipient_id)})
  end

  def get_guild(client, guild_id, opts \\ []) do
    request(client, :get, "/guilds/#{guild_id}", nil, opts)
  end

  def create_guild(client, params) when is_map(params) do
    request(client, :post, "/guilds", params)
  end

  def modify_guild(client, guild_id, params, opts \\ []) when is_map(params) do
    request(client, :patch, "/guilds/#{guild_id}", params, opts)
  end

  def delete_guild(client, guild_id) do
    request(client, :delete, "/guilds/#{guild_id}")
  end

  def get_guild_channels(client, guild_id) do
    request(client, :get, "/guilds/#{guild_id}/channels")
  end

  def create_guild_channel(client, guild_id, params, opts \\ []) when is_map(params) do
    request(client, :post, "/guilds/#{guild_id}/channels", params, opts)
  end

  def get_guild_roles(client, guild_id) do
    request(client, :get, "/guilds/#{guild_id}/roles")
  end

  def create_guild_role(client, guild_id, params, opts \\ []) when is_map(params) do
    request(client, :post, "/guilds/#{guild_id}/roles", params, opts)
  end

  def modify_guild_role(client, guild_id, role_id, params, opts \\ []) when is_map(params) do
    request(client, :patch, "/guilds/#{guild_id}/roles/#{role_id}", params, opts)
  end

  def delete_guild_role(client, guild_id, role_id, opts \\ []) do
    request(client, :delete, "/guilds/#{guild_id}/roles/#{role_id}", nil, opts)
  end

  def get_channel(client, channel_id) do
    request(client, :get, "/channels/#{channel_id}")
  end

  def modify_channel(client, channel_id, params, opts \\ []) when is_map(params) do
    request(client, :patch, "/channels/#{channel_id}", params, opts)
  end

  def delete_channel(client, channel_id, opts \\ []) do
    request(client, :delete, "/channels/#{channel_id}", nil, opts)
  end

  def trigger_typing(client, channel_id) do
    request(client, :post, "/channels/#{channel_id}/typing")
  end

  def create_channel_invite(client, channel_id, params \\ %{}, opts \\ []) when is_map(params) do
    request(client, :post, "/channels/#{channel_id}/invites", params, opts)
  end

  def get_channel_messages(client, channel_id, opts \\ []) do
    request(client, :get, "/channels/#{channel_id}/messages", nil, opts)
  end

  def get_channel_message(client, channel_id, message_id) do
    request(client, :get, "/channels/#{channel_id}/messages/#{message_id}")
  end

  def create_message(client, channel_id, params, opts \\ []) when is_map(params) do
    request(client, :post, "/channels/#{channel_id}/messages", params, opts)
  end

  @doc """
  Creates a message with a multipart/form-data file attachment (`payload_json` + `files[0]`).

  `file` may be a map `%{filename: "hello.txt", content: "...", content_type: "text/plain"}`
  (with atom or string keys; `:data` is accepted as an alias for `:content` and `:content_type`
  defaults to `"application/octet-stream"`), or a `{filename, content}` / `{filename, content, content_type}` tuple.
  """
  def create_message_with_file(client, channel_id, params, file, opts \\ [])
      when is_map(params) do
    request(
      client,
      :post,
      "/channels/#{channel_id}/messages",
      params,
      Keyword.put(opts, :files, [file])
    )
  end

  @doc """
  Encodes a `multipart/form-data` request body containing optional `payload_json` and `files[n]` parts.
  """
  @spec build_multipart(String.t(), term(), list()) :: binary()
  def build_multipart(boundary, payload, files) when is_binary(boundary) and is_list(files) do
    json_part =
      if payload != nil do
        [
          "--",
          boundary,
          "\r\n",
          "Content-Disposition: form-data; name=\"payload_json\"\r\n",
          "Content-Type: application/json\r\n\r\n",
          JSON.encode!(payload),
          "\r\n"
        ]
      else
        []
      end

    file_parts =
      files
      |> Enum.with_index()
      |> Enum.map(fn {file, idx} ->
        {filename, content, content_type} = normalize_file_part(file, idx)
        safe_filename = filename |> String.replace(["\"", "\r", "\n"], "")

        [
          "--",
          boundary,
          "\r\n",
          "Content-Disposition: form-data; name=\"files[#{idx}]\"; filename=\"#{safe_filename}\"\r\n",
          "Content-Type: #{content_type}\r\n\r\n",
          content,
          "\r\n"
        ]
      end)

    IO.iodata_to_binary([json_part, file_parts, "--", boundary, "--\r\n"])
  end

  def edit_message(client, channel_id, message_id, params, opts \\ []) when is_map(params) do
    request(client, :patch, "/channels/#{channel_id}/messages/#{message_id}", params, opts)
  end

  def delete_message(client, channel_id, message_id, opts \\ []) do
    request(client, :delete, "/channels/#{channel_id}/messages/#{message_id}", nil, opts)
  end

  def bulk_delete_messages(client, channel_id, message_ids, opts \\ [])
      when is_list(message_ids) do
    request(
      client,
      :post,
      "/channels/#{channel_id}/messages/bulk-delete",
      %{"messages" => message_ids},
      opts
    )
  end

  def create_reaction(client, channel_id, message_id, emoji) do
    encoded = URI.encode(emoji, &URI.char_unreserved?/1)
    request(client, :put, "/channels/#{channel_id}/messages/#{message_id}/reactions/#{encoded}/@me")
  end

  def delete_own_reaction(client, channel_id, message_id, emoji) do
    encoded = URI.encode(emoji, &URI.char_unreserved?/1)

    request(
      client,
      :delete,
      "/channels/#{channel_id}/messages/#{message_id}/reactions/#{encoded}/@me"
    )
  end

  def pin_message(client, channel_id, message_id, opts \\ []) do
    request(client, :put, "/channels/#{channel_id}/pins/#{message_id}", nil, opts)
  end

  def unpin_message(client, channel_id, message_id, opts \\ []) do
    request(client, :delete, "/channels/#{channel_id}/pins/#{message_id}", nil, opts)
  end

  def create_poll_message(client, channel_id, poll_params, opts \\ []) when is_map(poll_params) do
    payload =
      if Map.has_key?(poll_params, "poll") or Map.has_key?(poll_params, :poll) do
        poll_params
      else
        %{"poll" => poll_params}
      end

    request(client, :post, "/channels/#{channel_id}/messages", payload, opts)
  end

  def get_answer_voters(client, channel_id, message_id, answer_id, opts \\ []) do
    request(
      client,
      :get,
      "/channels/#{channel_id}/polls/#{message_id}/answers/#{answer_id}",
      nil,
      opts
    )
  end

  def end_poll(client, channel_id, message_id) do
    request(client, :post, "/channels/#{channel_id}/polls/#{message_id}/expire")
  end

  def get_global_application_commands(client, app_id, opts \\ []) do
    request(client, :get, "/applications/#{app_id}/commands", nil, opts)
  end

  def create_global_application_command(client, app_id, params) when is_map(params) do
    request(client, :post, "/applications/#{app_id}/commands", params)
  end

  def edit_global_application_command(client, app_id, command_id, params) when is_map(params) do
    request(client, :patch, "/applications/#{app_id}/commands/#{command_id}", params)
  end

  def delete_global_application_command(client, app_id, command_id) do
    request(client, :delete, "/applications/#{app_id}/commands/#{command_id}")
  end

  def bulk_overwrite_global_application_commands(client, app_id, commands)
      when is_list(commands) do
    request(client, :put, "/applications/#{app_id}/commands", commands)
  end

  def get_guild_application_commands(client, app_id, guild_id, opts \\ []) do
    request(client, :get, "/applications/#{app_id}/guilds/#{guild_id}/commands", nil, opts)
  end

  def create_guild_application_command(client, app_id, guild_id, params) when is_map(params) do
    request(client, :post, "/applications/#{app_id}/guilds/#{guild_id}/commands", params)
  end

  def bulk_overwrite_guild_application_commands(client, app_id, guild_id, commands)
      when is_list(commands) do
    request(client, :put, "/applications/#{app_id}/guilds/#{guild_id}/commands", commands)
  end

  def get_guild_application_command_permissions(client, app_id, guild_id) do
    request(client, :get, "/applications/#{app_id}/guilds/#{guild_id}/commands/permissions")
  end

  def get_application_command_permissions(client, app_id, guild_id, command_id) do
    request(
      client,
      :get,
      "/applications/#{app_id}/guilds/#{guild_id}/commands/#{command_id}/permissions"
    )
  end

  def edit_application_command_permissions(
        client,
        app_id,
        guild_id,
        command_id,
        permissions,
        opts \\ []
      )
      when is_list(permissions) do
    request(
      client,
      :put,
      "/applications/#{app_id}/guilds/#{guild_id}/commands/#{command_id}/permissions",
      %{"permissions" => permissions},
      opts
    )
  end

  def create_interaction_response(client, interaction_id, interaction_token, params)
      when is_map(params) do
    request(
      client,
      :post,
      "/interactions/#{interaction_id}/#{interaction_token}/callback",
      params,
      auth: false
    )
  end

  def get_guild_member(client, guild_id, user_id) do
    request(client, :get, "/guilds/#{guild_id}/members/#{user_id}")
  end

  def list_guild_members(client, guild_id, opts \\ []) do
    request(client, :get, "/guilds/#{guild_id}/members", nil, opts)
  end

  @doc "Adds a user to a guild using an OAuth2 `guilds.join` access token."
  def add_guild_member(client, guild_id, user_id, params, opts \\ []) when is_map(params) do
    request(client, :put, "/guilds/#{guild_id}/members/#{user_id}", params, opts)
  end

  @doc "Modifies a guild member (supports `nick`, `roles`, `mute`, `deaf`, `flags`, `communication_disabled_until`, etc.)."
  def modify_guild_member(client, guild_id, user_id, params, opts \\ []) when is_map(params) do
    request(client, :patch, "/guilds/#{guild_id}/members/#{user_id}", params, opts)
  end

  def add_guild_member_role(client, guild_id, user_id, role_id, opts \\ []) do
    request(client, :put, "/guilds/#{guild_id}/members/#{user_id}/roles/#{role_id}", nil, opts)
  end

  def remove_guild_member_role(client, guild_id, user_id, role_id, opts \\ []) do
    request(client, :delete, "/guilds/#{guild_id}/members/#{user_id}/roles/#{role_id}", nil, opts)
  end

  def remove_guild_member(client, guild_id, user_id, opts \\ []) do
    request(client, :delete, "/guilds/#{guild_id}/members/#{user_id}", nil, opts)
  end

  def create_guild_ban(client, guild_id, user_id, params \\ %{}, opts \\ [])
      when is_map(params) do
    request(client, :put, "/guilds/#{guild_id}/bans/#{user_id}", params, opts)
  end

  def remove_guild_ban(client, guild_id, user_id, opts \\ []) do
    request(client, :delete, "/guilds/#{guild_id}/bans/#{user_id}", nil, opts)
  end

  def bulk_guild_ban(client, guild_id, params, opts \\ []) when is_map(params) do
    request(client, :post, "/guilds/#{guild_id}/bulk-ban", params, opts)
  end

  def get_guild_prune_count(client, guild_id, opts \\ []) do
    request(client, :get, "/guilds/#{guild_id}/prune", nil, opts)
  end

  def begin_guild_prune(client, guild_id, params, opts \\ []) when is_map(params) do
    request(client, :post, "/guilds/#{guild_id}/prune", params, opts)
  end

  def list_default_soundboard_sounds(client) do
    request(client, :get, "/soundboard-default-sounds")
  end

  def list_guild_soundboard_sounds(client, guild_id) do
    request(client, :get, "/guilds/#{guild_id}/soundboard-sounds")
  end

  def get_guild_soundboard_sound(client, guild_id, sound_id) do
    request(client, :get, "/guilds/#{guild_id}/soundboard-sounds/#{sound_id}")
  end

  def create_guild_soundboard_sound(client, guild_id, params, opts \\ []) when is_map(params) do
    request(client, :post, "/guilds/#{guild_id}/soundboard-sounds", params, opts)
  end

  def modify_guild_soundboard_sound(client, guild_id, sound_id, params, opts \\ [])
      when is_map(params) do
    request(client, :patch, "/guilds/#{guild_id}/soundboard-sounds/#{sound_id}", params, opts)
  end

  def delete_guild_soundboard_sound(client, guild_id, sound_id, opts \\ []) do
    request(client, :delete, "/guilds/#{guild_id}/soundboard-sounds/#{sound_id}", nil, opts)
  end

  def send_soundboard_sound(client, channel_id, params) when is_map(params) do
    request(client, :post, "/channels/#{channel_id}/send-soundboard-sound", params)
  end

  def list_auto_moderation_rules(client, guild_id) do
    request(client, :get, "/guilds/#{guild_id}/auto-moderation/rules")
  end

  def get_auto_moderation_rule(client, guild_id, rule_id) do
    request(client, :get, "/guilds/#{guild_id}/auto-moderation/rules/#{rule_id}")
  end

  def create_auto_moderation_rule(client, guild_id, params, opts \\ []) when is_map(params) do
    request(client, :post, "/guilds/#{guild_id}/auto-moderation/rules", params, opts)
  end

  def modify_auto_moderation_rule(client, guild_id, rule_id, params, opts \\ [])
      when is_map(params) do
    request(client, :patch, "/guilds/#{guild_id}/auto-moderation/rules/#{rule_id}", params, opts)
  end

  def delete_auto_moderation_rule(client, guild_id, rule_id, opts \\ []) do
    request(client, :delete, "/guilds/#{guild_id}/auto-moderation/rules/#{rule_id}", nil, opts)
  end

  def get_guild_audit_log(client, guild_id, opts \\ []) do
    request(client, :get, "/guilds/#{guild_id}/audit-logs", nil, opts)
  end

  def create_stage_instance(client, params, opts \\ []) when is_map(params) do
    request(client, :post, "/stage-instances", params, opts)
  end

  def get_stage_instance(client, channel_id) do
    request(client, :get, "/stage-instances/#{channel_id}")
  end

  def modify_stage_instance(client, channel_id, params, opts \\ []) when is_map(params) do
    request(client, :patch, "/stage-instances/#{channel_id}", params, opts)
  end

  def delete_stage_instance(client, channel_id, opts \\ []) do
    request(client, :delete, "/stage-instances/#{channel_id}", nil, opts)
  end

  def create_webhook(client, channel_id, params, opts \\ []) when is_map(params) do
    request(client, :post, "/channels/#{channel_id}/webhooks", params, opts)
  end

  def get_channel_webhooks(client, channel_id) do
    request(client, :get, "/channels/#{channel_id}/webhooks")
  end

  def get_guild_webhooks(client, guild_id) do
    request(client, :get, "/guilds/#{guild_id}/webhooks")
  end

  def get_webhook(client, webhook_id) do
    request(client, :get, "/webhooks/#{webhook_id}")
  end

  def modify_webhook(client, webhook_id, params, opts \\ []) when is_map(params) do
    request(client, :patch, "/webhooks/#{webhook_id}", params, opts)
  end

  def delete_webhook(client, webhook_id, opts \\ []) do
    request(client, :delete, "/webhooks/#{webhook_id}", nil, opts)
  end

  def execute_webhook(client, webhook_id, webhook_token, params, opts \\ [])
      when is_map(params) do
    request(
      client,
      :post,
      "/webhooks/#{webhook_id}/#{webhook_token}",
      params,
      Keyword.put_new(opts, :auth, false)
    )
  end

  def get_application_role_connection_metadata_records(client, app_id) do
    request(client, :get, "/applications/#{app_id}/role-connections/metadata")
  end

  def update_application_role_connection_metadata_records(client, app_id, records)
      when is_list(records) do
    request(client, :put, "/applications/#{app_id}/role-connections/metadata", records)
  end

  def list_entitlements(client, app_id, opts \\ []) do
    request(client, :get, "/applications/#{app_id}/entitlements", nil, opts)
  end

  def create_test_entitlement(client, app_id, params) when is_map(params) do
    request(client, :post, "/applications/#{app_id}/entitlements", params)
  end

  def delete_test_entitlement(client, app_id, entitlement_id) do
    request(client, :delete, "/applications/#{app_id}/entitlements/#{entitlement_id}")
  end

  def consume_entitlement(client, app_id, entitlement_id) do
    request(client, :post, "/applications/#{app_id}/entitlements/#{entitlement_id}/consume")
  end

  def get_gateway_bot(client) do
    request(client, :get, "/gateway/bot")
  end

  defp ensure_httpc_started do
    _ = Application.ensure_all_started(:inets)
    _ = Application.ensure_all_started(:ssl)
    :ok
  end

  defp build_url(base_url, path, nil), do: base_url <> path
  defp build_url(base_url, path, []), do: base_url <> path
  defp build_url(base_url, path, query) when query == %{}, do: base_url <> path

  defp build_url(base_url, path, query) do
    qs = URI.encode_query(query)
    sep = if String.contains?(path, "?"), do: "&", else: "?"
    base_url <> path <> sep <> qs
  end

  defp build_headers(client, opts) do
    base = [
      {~c"user-agent", String.to_charlist(client.user_agent)},
      {~c"accept", ~c"application/json"}
    ]

    base =
      if Keyword.get(opts, :auth, true) and client.token != "" do
        auth_val = "#{client.auth_prefix} #{client.token}"
        [{~c"authorization", String.to_charlist(auth_val)} | base]
      else
        base
      end

    base =
      case Keyword.get(opts, :reason) do
        reason when is_binary(reason) and reason != "" ->
          encoded = URI.encode(reason, &URI.char_unreserved?/1)
          [{~c"x-audit-log-reason", String.to_charlist(encoded)} | base]

        _ ->
          base
      end

    extra =
      opts
      |> Keyword.get(:headers, [])
      |> Enum.map(fn {k, v} -> {String.to_charlist(to_string(k)), String.to_charlist(to_string(v))} end)

    base ++ extra
  end

  defp do_request(client, method, url, headers, body, files, attempt) do
    url_charlist = String.to_charlist(url)

    http_req =
      cond do
        is_list(files) and files != [] ->
          boundary = "----VeiledExBoundary" <> Base.encode16(:crypto.strong_rand_bytes(12), case: :lower)
          mp_body = build_multipart(boundary, body, files)
          content_type = String.to_charlist("multipart/form-data; boundary=#{boundary}")
          {url_charlist, headers, content_type, mp_body}

        method in [:get, :delete] and is_nil(body) ->
          {url_charlist, headers}

        is_nil(body) ->
          {url_charlist, headers, ~c"application/json", ""}

        true ->
          {url_charlist, headers, ~c"application/json", JSON.encode!(body)}
      end

    http_opts = [
      timeout: client.timeout_ms,
      connect_timeout: client.timeout_ms
    ]

    case :httpc.request(method, http_req, http_opts, body_format: :binary) do
      {:ok, {{_http_ver, 429, _reason}, resp_headers, resp_body}}
      when attempt < client.max_retries ->
        delay_ms = compute_retry_after_ms(resp_headers, resp_body, attempt)
        client.sleep_fn.(delay_ms)
        do_request(client, method, url, headers, body, files, attempt + 1)

      {:ok, {{_http_ver, 204, _reason}, _resp_headers, _resp_body}} ->
        {:ok, nil}

      {:ok, {{_http_ver, status, _reason}, _resp_headers, resp_body}}
      when status >= 200 and status < 300 ->
        decode_success_body(resp_body)

      {:ok, {{_http_ver, status, reason}, _resp_headers, resp_body}} ->
        {:error, build_api_error(status, to_string(reason), resp_body)}

      {:error, reason} ->
        {:error, %Error{status: nil, code: nil, message: "HTTP transport error: #{inspect(reason)}", body: reason}}
    end
  end

  defp decode_success_body(<<>>), do: {:ok, nil}

  defp decode_success_body(body) when is_binary(body) do
    case JSON.decode(body) do
      {:ok, decoded} -> {:ok, decoded}
      {:error, _} -> {:ok, body}
    end
  end

  defp build_api_error(status, reason, body) do
    case JSON.decode(body) do
      {:ok, %{"message" => msg} = decoded} ->
        %Error{status: status, code: decoded["code"], message: msg, body: decoded}

      {:ok, decoded} ->
        %Error{status: status, code: nil, message: reason, body: decoded}

      {:error, _} ->
        %Error{status: status, code: nil, message: "#{reason}: #{body}", body: body}
    end
  end

  defp compute_retry_after_ms(resp_headers, resp_body, attempt) do
    header_sec =
      Enum.find_value(resp_headers, fn {k, v} ->
        if String.downcase(to_string(k)) == "retry-after" do
          parse_seconds(to_string(v))
        end
      end)

    sec =
      cond do
        is_number(header_sec) ->
          header_sec

        true ->
          case JSON.decode(resp_body) do
            {:ok, %{"retry_after" => ra}} when is_number(ra) -> ra
            _ -> (attempt + 1) * 0.25
          end
      end

    max(1, trunc(Float.ceil(sec * 1000.0)))
  end

  defp parse_seconds(str) do
    case Float.parse(String.trim(str)) do
      {val, _} when val >= 0 -> val
      _ -> nil
    end
  end

  defp normalize_file_part({filename, content}, _idx)
       when is_binary(filename) and is_binary(content) do
    {filename, content, "application/octet-stream"}
  end

  defp normalize_file_part({filename, content, content_type}, _idx)
       when is_binary(filename) and is_binary(content) and is_binary(content_type) do
    {filename, content, content_type}
  end

  defp normalize_file_part(file, idx) when is_map(file) do
    filename = Map.get(file, :filename) || Map.get(file, "filename") || "file_#{idx}.bin"
    content = Map.get(file, :content) || Map.get(file, "content") || Map.get(file, :data) || Map.get(file, "data") || <<>>
    content_type = Map.get(file, :content_type) || Map.get(file, "content_type") || "application/octet-stream"
    {to_string(filename), IO.iodata_to_binary(content), to_string(content_type)}
  end
end
