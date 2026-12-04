defmodule Ehos.ClusterPages do
  @moduledoc """
  An application's own pages, as a browser uses them, for the cluster tests: a person signs in to
  them through EHOS (D-64) with their password, and submits a form of a LiveView page over its
  WebSocket, as the page's JavaScript does. Requests go through the cluster's ingress
  (`Ehos.ClusterBrowser`), and so does the WebSocket.

  Nothing here prints a link, a cookie, a code, a password or a page: a failure message can reach
  CI's log.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterBrowser
  import Ehos.ClusterCase, only: [cluster: 0, ca_file: 0]
  import ExUnit.Assertions, only: [flunk: 1]

  alias Ehos.Dev.Cluster

  # The protocol of Phoenix's socket that LiveView's JavaScript speaks.
  @vsn "2.0.0"

  # Dialyzer reads `Mint.WebSocket.new/4` with the headers of an upgrade as never answering
  # `{:ok, conn, websocket}`, so it finds no return from the socket on, and the functions after it
  # never called. The same call opens the gateway's socket in test/ehos/gateway_test.exs, which
  # dialyzer does not read.
  @dialyzer {:nowarn_function, submit!: 6, connected!: 3, call: 2, reply: 2, answered!: 3}

  @doc """
  Signs the person with `email` and `password` in to the pages at `host`, as a browser does: the
  application sends the browser to EHOS, EHOS to its log-in page, where the password is typed, and
  back to the application's callback. Returns the jar that holds the application's session.
  """
  @spec signed_in!(String.t(), String.t(), String.t()) :: Ehos.ClusterBrowser.jar()
  def signed_in!(host, email, password) do
    ehos = Cluster.host()
    {jar, to_ehos} = navigate(%{}, "https://#{host}/auth/ehos/sign-in")
    authorize = redirected!(to_ehos, host, ehos, "the application's sign-in")

    {jar, sent} = navigate(jar, authorize)
    log_in = redirected!(sent, ehos, ehos, "EHOS's sign-in")
    {jar, page} = navigate(jar, log_in)
    if page.status != 200, do: flunk("the log-in page answered #{page.status}")

    {jar, logged_in} =
      post_form(jar, ehos, "/people/log-in", [
        {"_csrf_token", csrf!(page, "the log-in page")},
        {"person[email]", email},
        {"person[password]", password}
      ])

    continue = redirected!(logged_in, ehos, ehos, "the log-in")
    {jar, continued} = navigate(jar, continue)
    if continued.status != 200, do: flunk("the continue page answered #{continued.status}")

    {jar, back} = navigate(jar, refresh!(continued, ehos, "the continue page"))
    callback = redirected!(back, ehos, host, "the authorization")

    if URI.parse(callback).path != "/auth/ehos/callback",
      do: flunk("EHOS sent the browser elsewhere than the application's callback")

    {jar, home} = navigate(jar, callback)
    if home.status != 302, do: flunk("the application's callback answered #{home.status}")
    jar
  end

  @doc """
  Opens the LiveView page at `path` on `host` with the jar's session, and submits its form as
  the event `event` with `fields`, URL-encoded as the page's JavaScript sends a form. Passes when
  the page's answer says `said`, as its flash does; fails the test with what the page did
  instead: sent the browser away, showed something else, or crashed.
  """
  @spec submit!(
          Ehos.ClusterBrowser.jar(),
          String.t(),
          String.t(),
          String.t(),
          [{String.t(), String.t()}],
          String.t()
        ) :: :ok
  def submit!(jar, host, path, event, fields, said) do
    {jar, page} = navigate(jar, "https://#{host}#{path}")
    if page.status != 200, do: flunk("#{path} answered #{page.status}")

    csrf = csrf!(page, path)
    %{id: id, session: session, static: static} = live_view!(page, path)
    socket = connected!(jar, host, csrf)

    try do
      join = %{
        "url" => "https://#{host}#{path}",
        "params" => %{"_csrf_token" => csrf, "_mounts" => 0},
        "session" => session,
        "static" => static
      }

      topic = "lv:" <> id

      case call(socket, ["1", "1", topic, "phx_join", join]) do
        {socket, %{"status" => "ok"}} ->
          value = %{"type" => "form", "event" => event, "value" => URI.encode_query(fields)}
          {_socket, reply} = call(socket, ["1", "2", topic, "event", value])
          answered!(reply, path, said)

        {_socket, _refused} ->
          flunk("#{path}'s LiveView did not join")
      end
    after
      Mint.HTTP.close(socket.conn)
    end
  end

  # The reply carries the page's diff, or where it sends the browser. The diff is not printed: it
  # holds the form's tokens.
  defp answered!(%{"status" => "ok", "response" => response}, path, said) do
    cond do
      Map.has_key?(response, "redirect") or Map.has_key?(response, "live_redirect") ->
        flunk("#{path} sent the browser away instead of saying #{inspect(said)}")

      String.contains?(Jason.encode!(response), said) ->
        :ok

      true ->
        flunk("#{path} did not say #{inspect(said)}, so it refused the entry or failed")
    end
  end

  defp answered!(_reply, path, _said), do: flunk("#{path} refused the event")

  # The page's LiveView: its element's id, and the session and static tokens the join hands back.
  defp live_view!(page, path) do
    main =
      page.body
      |> LazyHTML.from_document()
      |> LazyHTML.query("[data-phx-main]")

    case {LazyHTML.attribute(main, "id"), LazyHTML.attribute(main, "data-phx-session"),
          LazyHTML.attribute(main, "data-phx-static")} do
      {[id], [session], [static]} -> %{id: id, session: session, static: static}
      _other -> flunk("#{path} holds no LiveView")
    end
  end

  # The WebSocket of the page's LiveView, through the ingress, with the session's cookie and the
  # page's origin, which Phoenix checks.
  defp connected!(jar, host, csrf) do
    {:ok, conn} =
      Mint.HTTP.connect(:https, "127.0.0.1", cluster().https_port,
        hostname: host,
        protocols: [:http1],
        transport_opts: [cacertfile: ca_file(), server_name_indication: String.to_charlist(host)]
      )

    cookies = jar |> Map.get(host, %{}) |> Enum.map_join("; ", fn {k, v} -> "#{k}=#{v}" end)
    query = URI.encode_query(%{"_csrf_token" => csrf, "vsn" => @vsn})

    {:ok, conn, ref} =
      Mint.WebSocket.upgrade(:wss, conn, "/live/websocket?" <> query, [
        {"cookie", cookies},
        {"origin", "https://#{host}"}
      ])

    {conn, status, headers} = upgrade_answer(conn, ref, nil, [])
    if status != 101, do: flunk("the LiveView's socket answered #{status}")

    {:ok, conn, websocket} = Mint.WebSocket.new(conn, ref, status, headers)
    %{conn: conn, ref: ref, websocket: websocket}
  end

  defp upgrade_answer(conn, ref, status, headers) do
    {conn, responses} = next(conn)

    {status, headers, done} =
      Enum.reduce(responses, {status, headers, false}, fn
        {:status, ^ref, given}, {_status, headers, done} -> {given, headers, done}
        {:headers, ^ref, given}, {status, _headers, done} -> {status, given, done}
        {:done, ^ref}, {status, headers, _done} -> {status, headers, true}
        _other, acc -> acc
      end)

    if done, do: {conn, status, headers}, else: upgrade_answer(conn, ref, status, headers)
  end

  # Sends `message` and waits for the reply to its ref; whatever else the socket sends (a diff, a
  # flash) is passed over.
  defp call(socket, [_join_ref, ref, _topic, _event, _payload] = message) do
    {:ok, websocket, data} =
      Mint.WebSocket.encode(socket.websocket, {:text, Jason.encode!(message)})

    {:ok, conn} = Mint.WebSocket.stream_request_body(socket.conn, socket.ref, data)
    reply(%{socket | conn: conn, websocket: websocket}, ref)
  end

  defp reply(socket, ref) do
    {conn, responses} = next(socket.conn)
    upgrade = socket.ref
    data = for {:data, ^upgrade, data} <- responses, into: <<>>, do: data
    {:ok, websocket, frames} = Mint.WebSocket.decode(socket.websocket, data)
    socket = %{socket | conn: conn, websocket: websocket}

    messages = for {:text, text} <- frames, do: Jason.decode!(text)

    if Enum.any?(messages, &match?([_join_ref, _ref, _topic, "phx_error", _payload], &1)),
      do: flunk("the LiveView crashed")

    replies =
      for message <- messages,
          [_join_ref, ^ref, _topic, "phx_reply", payload] <- [message],
          do: payload

    cond do
      # A redirect's reply comes with the socket's close: the reply says more.
      replies != [] ->
        {socket, hd(replies)}

      Enum.any?(frames, &match?({:close, _code, _reason}, &1)) ->
        flunk("the LiveView's socket closed")

      true ->
        reply(socket, ref)
    end
  end

  defp next(conn) do
    # Only the socket's own messages: anything else in the test's mailbox stays there.
    receive do
      message when is_tuple(message) and elem(message, 0) in [:ssl, :ssl_closed, :ssl_error] ->
        case Mint.WebSocket.stream(conn, message) do
          {:ok, conn, responses} -> {conn, responses}
          {:error, _conn, error, _responses} -> flunk("the LiveView's socket: #{failure(error)}")
          :unknown -> next(conn)
        end
    after
      20_000 -> flunk("the LiveView's socket answered nothing in 20 seconds")
    end
  end

  # Where a redirect from `from` goes, which must be `to`'s; fails the test, naming `what`.
  defp redirected!(response, from, to, what) do
    if response.status not in [302, 303], do: flunk("#{what} answered #{response.status}")
    location = location(response, from)

    if URI.parse(location).host != to,
      do: flunk("#{what} sent the browser to another host than #{to}")

    location
  end
end
