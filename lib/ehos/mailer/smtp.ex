defmodule Ehos.Mailer.SMTP do
  @moduledoc """
  The mailer's SMTP settings, read from the environment by `config/runtime.exs` (D-36).

  | Variable | Meaning |
  | --- | --- |
  | `SMTP_HOST` | The server. Unset: EHOS sends no mail, and says so where it would have |
  | `SMTP_PORT` | Default 587 |
  | `SMTP_TLS` | `starttls` (default), `implicit` (TLS from the first byte, usually port 465), or `disable` |
  | `SMTP_USERNAME`, `SMTP_PASSWORD` | Optional; authentication is used when a username is given |
  | `MAIL_FROM` | The address mail comes from. Required with `SMTP_HOST` |

  TLS is verified against the image's trust store and the server's host name. Mail travels
  unencrypted only when `SMTP_TLS=disable` says so, as the database does under D-30.
  """

  @tls_modes %{"starttls" => :starttls, "implicit" => :implicit, "disable" => :disable}

  @doc """
  Returns `{:ok, mailer_config, from}` when `SMTP_HOST` is set, `:disabled` when it is not, and
  `{:error, reason}` when the settings are incomplete or unknown.

      iex> Ehos.Mailer.SMTP.from_env(%{})
      :disabled

      iex> Ehos.Mailer.SMTP.from_env(%{"SMTP_HOST" => "mail.example.com"})
      {:error, "MAIL_FROM is required when SMTP_HOST is set: the address EHOS sends mail from"}
  """
  @spec from_env(%{optional(String.t()) => String.t()}) ::
          {:ok, keyword(), String.t()} | :disabled | {:error, String.t()}
  def from_env(env) do
    case present(env, "SMTP_HOST") do
      nil -> :disabled
      host -> configure(host, env)
    end
  end

  defp configure(host, env) do
    with {:ok, from} <- required(env, "MAIL_FROM", "the address EHOS sends mail from"),
         {:ok, port} <- port(env),
         {:ok, tls} <- tls(env),
         {:ok, auth} <- authentication(env) do
      config =
        [adapter: Swoosh.Adapters.SMTP, relay: host, port: port, retries: 1, no_mx_lookups: true]
        |> Keyword.merge(encryption(tls, host))
        |> Keyword.merge(auth)

      {:ok, config, from}
    end
  end

  defp encryption(:starttls, host),
    do: [ssl: false, tls: :always, tls_options: verified_tls(host)]

  defp encryption(:implicit, host),
    do: [ssl: true, tls: :never, sockopts: verified_tls(host)]

  defp encryption(:disable, _host), do: [ssl: false, tls: :never]

  # Swoosh's documented options for certificate path validation, with the image's trust store.
  defp verified_tls(host) do
    [
      versions: [:"tlsv1.2", :"tlsv1.3"],
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      server_name_indication: String.to_charlist(host),
      depth: 99,
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]
  end

  defp authentication(env) do
    case {present(env, "SMTP_USERNAME"), present(env, "SMTP_PASSWORD")} do
      {nil, nil} ->
        {:ok, [auth: :never]}

      {nil, _password} ->
        {:error, "SMTP_PASSWORD is set without SMTP_USERNAME: name the user it belongs to"}

      {username, password} ->
        {:ok, [auth: :always, username: username, password: password || ""]}
    end
  end

  defp port(env) do
    case Integer.parse(Map.get(env, "SMTP_PORT", "587")) do
      {port, ""} when port in 1..65_535 -> {:ok, port}
      _ -> {:error, "SMTP_PORT must be a port number, got #{inspect(env["SMTP_PORT"])}"}
    end
  end

  defp tls(env) do
    value = Map.get(env, "SMTP_TLS", "starttls")

    case Map.fetch(@tls_modes, value) do
      {:ok, mode} ->
        {:ok, mode}

      :error ->
        accepted = @tls_modes |> Map.keys() |> Enum.sort() |> Enum.join(", ")
        {:error, "SMTP_TLS must be one of #{accepted}, got #{inspect(value)}"}
    end
  end

  defp required(env, name, meaning) do
    case present(env, name) do
      nil -> {:error, "#{name} is required when SMTP_HOST is set: #{meaning}"}
      value -> {:ok, value}
    end
  end

  defp present(env, name) do
    case Map.get(env, name) do
      value when is_binary(value) and value != "" -> value
      _ -> nil
    end
  end
end
