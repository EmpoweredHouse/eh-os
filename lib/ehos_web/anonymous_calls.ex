defmodule EhosWeb.AnonymousCalls do
  @moduledoc """
  Counts the requests of callers who have not proved who they are, by address and by group, in
  windows of a minute (D-262). Past a group's limit a request is answered 429, with `Retry-After`,
  and its connection is closed, and the refusal counts toward an alert (`Ehos.Alerts`).

  A page, a key or a schema is counted before EHOS does any work for it, by
  `EhosWeb.Plugs.AnonymousCalls`. A credential is counted once it is refused, by what refuses it,
  with `refused/3`, so a good one is never counted. The groups are apart, so a script with an old
  credential does not keep a person at the same address from the log-in page.

  An address is counted as `EhosWeb.TLSTransport` counts it. Nothing is counted where the
  request's address is not its client's, nor for an address the installation lists
  (`c:EhosWeb.Settings.uncounted_addresses/0`). Nor are two answers that the
  endpoint gives before the router: a connection to `/live` it refuses, and the redirect of an
  address the console had earlier.
  """

  import Plug.Conn

  alias EhosWeb.{AddressRanges, APIRefusal, Duration, PageHTML, Settings, TLSTransport}
  alias EhosWeb.Plugs.OAuthRefusals

  @window_ms 60_000
  @limits %{pages: 600, mail: 30, keys: 600, schemas: 600, refused_credentials: 600}

  @typedoc "What a request is counted with."
  @type group :: :pages | :mail | :keys | :schemas | :refused_credentials

  @typedoc "Whom a refusal is written for: a person's browser, a client of the API, or of OAuth."
  @type shape :: :page | :api | :oauth

  @doc "The most requests a minute from one address in `group`."
  @spec limit(group()) :: pos_integer()
  def limit(group), do: Map.fetch!(@limits, group)

  @doc "Counts `conn` in `group`: the connection as it was, or, past the limit, refused and halted."
  @spec count(Plug.Conn.t(), group(), shape()) :: Plug.Conn.t()
  def count(conn, group, shape) do
    case hit(conn, group) do
      :ok -> conn
      {:error, seconds} -> refuse(conn, shape, seconds)
    end
  end

  @doc """
  Counts a credential that EHOS refuses, or a revocation that ends nothing, and answers it with
  `answer`, or, past the limit, with 429 in its place.
  """
  @spec refused(Plug.Conn.t(), shape(), (Plug.Conn.t() -> Plug.Conn.t())) :: Plug.Conn.t()
  def refused(conn, shape, answer) do
    case count(conn, :refused_credentials, shape) do
      %Plug.Conn{state: :unset} = conn -> answer.(conn)
      limited -> limited
    end
  end

  @doc "Answers OAuth's `slow_down`, 429, with the wait in `Retry-After`."
  @spec slow_down(Plug.Conn.t(), String.t(), pos_integer()) :: Plug.Conn.t()
  def slow_down(conn, description, seconds) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(seconds))
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("pragma", "no-cache")
    |> put_status(:too_many_requests)
    |> Phoenix.Controller.json(%{"error" => "slow_down", "error_description" => description})
  end

  @doc "A wait in milliseconds, as the whole seconds `Retry-After` says, at least 1."
  @spec seconds(non_neg_integer()) :: pos_integer()
  def seconds(retry_after_ms), do: max(div(retry_after_ms + 999, 1000), 1)

  defp hit(conn, group) do
    with address when is_binary(address) <- counted_address(conn),
         {:deny, retry_after_ms} <-
           Ehos.RateLimit.current().hit(
             "anonymous:#{group}:#{address}",
             @window_ms,
             limit(group),
             1
           ) do
      {:error, seconds(retry_after_ms)}
    else
      _uncounted_or_allowed -> :ok
    end
  end

  defp counted_address(conn) do
    settings = Settings.current()

    if settings.client_addresses?() and
         not AddressRanges.member?(settings.uncounted_addresses(), conn.remote_ip),
       do: TLSTransport.client_address(conn.remote_ip)
  end

  defp refuse(conn, shape, seconds) do
    :ok = Ehos.Alerts.refused(TLSTransport.client_address(conn.remote_ip))
    conn |> OAuthRefusals.close() |> answer(shape, seconds) |> halt()
  end

  defp answer(conn, :api, seconds), do: APIRefusal.too_many_calls(conn, seconds)

  defp answer(conn, :oauth, seconds),
    do: slow_down(conn, "too many refused requests from this address", seconds)

  defp answer(conn, :page, seconds) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(seconds))
    |> put_status(:too_many_requests)
    |> Phoenix.Controller.put_view(html: PageHTML)
    |> Phoenix.Controller.put_format(:html)
    |> Phoenix.Controller.render(:too_many_calls,
      page_title: "Too many requests",
      flash: %{},
      wait: Duration.seconds(seconds)
    )
  end
end
