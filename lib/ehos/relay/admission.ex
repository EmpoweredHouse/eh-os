defmodule Ehos.Relay.Admission do
  @moduledoc """
  Whether the instances the data relay lists admit a data session's role from this pod yet
  (D-194). CloudNativePG writes a new relay pod's address into each instance's `pg_hba` a moment
  after the pod starts; until then every sign-in through the pod is refused, so the pod takes no
  connection before each reachable instance admits it.

  A behaviour, so the relay's probe can be tested without an instance (`Ehos.Relay.AdmissionMock`);
  the implementation is chosen at compile time with `config :ehos, Ehos.Relay.Admission, impl: …`
  (D-160).
  """

  alias Ehos.Relay.Settings

  @doc """
  The hosts of `settings` that refuse a data session's role from this pod by their `pg_hba`. A
  host that does not answer, or answers otherwise, is not counted: the relay cannot tell, and
  refusing every connection for it would hold the other instances' sessions too.
  """
  @callback refusing(settings :: Settings.t()) :: [String.t()]

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Relay.AdmissionImpl do
  @moduledoc """
  `Ehos.Relay.Admission` with PostgreSQL's protocol: for each instance, TLS as the instance's
  `hostssl` lines need, then a startup message as a session's role that no session has
  (`ehos_s_` and 20 zeros). An instance that asks for a password admits the pod; one that answers
  `invalid_authorization_specification` (28000) refuses it. Nothing is signed in and no password
  is sent: the connection closes at the instance's first answer.
  """

  @behaviour Ehos.Relay.Admission

  # Each step of one instance's answer, and the whole of it, within the probe's 10 s.
  @step_ms 2_000
  @answer_ms 8_000
  # PostgreSQL's request for TLS, before a startup message.
  @ssl_request <<8::32, 80_877_103::32>>
  @protocol_3 196_608
  @role "ehos_s_" <> String.duplicate("0", 20)

  @impl true
  def refusing(settings) do
    # All at once, and within the kubelet's 10 s for the whole probe: an instance that has not
    # answered by then is not counted, as one that does not answer at all.
    settings.instances
    |> Task.async_stream(&{&1, answer(&1, settings.instance_port)},
      max_concurrency: max(length(settings.instances), 1),
      timeout: @answer_ms,
      on_timeout: :kill_task,
      ordered: true
    )
    |> Enum.flat_map(fn
      {:ok, {host, :refused}} -> [host]
      _admitted_or_unknown -> []
    end)
  end

  defp answer(host, port) do
    with {:ok, tcp} <- :gen_tcp.connect(String.to_charlist(host), port, tcp_options(), @step_ms),
         {:ok, tls} <- tls(tcp, host) do
      first_answer(tls)
    else
      _no_answer -> :unknown
    end
  end

  defp tcp_options, do: [:binary, active: false, nodelay: true]

  defp tls(tcp, host) do
    with :ok <- :gen_tcp.send(tcp, @ssl_request),
         {:ok, "S"} <- :gen_tcp.recv(tcp, 1, @step_ms),
         {:ok, tls} <- :ssl.connect(tcp, ssl_options(host), @step_ms) do
      {:ok, tls}
    else
      _refused ->
        :gen_tcp.close(tcp)
        :error
    end
  end

  # Nothing secret crosses this connection, and the instance's certificate is the client's to
  # check: the relay holds no CA (D-194). Without a warning on each try.
  defp ssl_options(host),
    do: [
      verify: :verify_none,
      server_name_indication: String.to_charlist(host),
      log_level: :error
    ]

  defp first_answer(tls) do
    result =
      with :ok <- :ssl.send(tls, startup()),
           {:ok, <<type>>} <- :ssl.recv(tls, 1, @step_ms) do
        kind(type, tls)
      else
        _closed -> :unknown
      end

    _closed = :ssl.close(tls)
    result
  end

  defp kind(?R, _tls), do: :admitted

  defp kind(?E, tls) do
    # An error message is short; a length out of bounds is no answer.
    with {:ok, <<length::32>>} when length in 5..8_192 <- :ssl.recv(tls, 4, @step_ms),
         {:ok, body} <- :ssl.recv(tls, length - 4, @step_ms) do
      if String.contains?(body, <<"C28000", 0>>), do: :refused, else: :unknown
    else
      _closed -> :unknown
    end
  end

  defp kind(_type, _tls), do: :unknown

  defp startup do
    body =
      <<@protocol_3::32, "user", 0, @role::binary, 0, "database", 0, "apps", 0,
        "application_name", 0, "ehos-relay", 0, 0>>

    <<byte_size(body) + 4::32, body::binary>>
  end
end
