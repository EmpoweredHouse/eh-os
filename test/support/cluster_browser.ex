defmodule Ehos.ClusterBrowser do
  @moduledoc """
  A browser, for the cluster tests that sign a person in through EHOS's pages: requests through the
  cluster's ingress, by host, with a cookie jar of each host's cookies, as names to values, and no
  browser. It follows nothing by itself: each redirect is a navigation the test makes, so it can
  say where each one went.

  Stage 9's closing test (#316) plays a browser the same way; this module has its conventions
  (`at/3`, `navigate/2`, `keep/3`, the CSRF token from the page's meta tag), so that the two can
  share it.

  Nothing here prints a link, a cookie, a code or a page: a failure message can reach CI's log.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterCase, only: [cluster: 0, ca_file: 0]
  import ExUnit.Assertions, only: [flunk: 1]

  @typedoc "Each host's cookies, by name."
  @type jar :: %{String.t() => %{String.t() => String.t()}}

  @doc """
  A request to `host` through the cluster's ingress, at this machine's HTTPS port, with the jar's
  cookies for `host` (`jar:`), never following a redirect or retrying. It is verified against the
  file `cacertfile:`, the cluster's CA by default: an installation with public certificates is
  verified against Pebble's root. Other options are Req's.
  """
  @spec at(String.t(), String.t(), keyword()) :: {:ok, Req.Response.t()} | {:error, Exception.t()}
  def at(host, path, opts) do
    {jar, opts} = Keyword.pop(opts, :jar, %{})
    {cacertfile, opts} = Keyword.pop_lazy(opts, :cacertfile, &ca_file/0)

    cookies =
      jar
      |> Map.get(host, %{})
      |> Enum.map_join("; ", fn {name, value} -> "#{name}=#{value}" end)

    headers = if cookies == "", do: [], else: [{"cookie", cookies}]

    Req.request(
      [
        url: "https://127.0.0.1:#{cluster().https_port}#{path}",
        headers: [{"host", host} | headers] ++ Keyword.get(opts, :headers, []),
        connect_options: [hostname: host, transport_opts: [cacertfile: cacertfile]],
        redirect: false,
        retry: false,
        receive_timeout: 20_000
      ] ++ Keyword.drop(opts, [:headers])
    )
  end

  @doc """
  A navigation to `url`, as a browser makes one: it accepts HTML, and the cookies the answer sets
  are kept. Returns the jar and the answer. `cacertfile:` is `at/3`'s.
  """
  @spec navigate(jar(), String.t(), keyword()) :: {jar(), Req.Response.t()}
  def navigate(jar, url, opts \\ []) do
    %URI{host: host, path: path, query: query} = URI.parse(url)
    path = if query, do: path <> "?" <> query, else: path

    case at(
           host,
           path,
           [jar: jar, headers: [{"accept", "text/html"}, {"sec-fetch-mode", "navigate"}]] ++
             Keyword.take(opts, [:cacertfile])
         ) do
      {:ok, response} -> {keep(jar, host, response), response}
      # Never the whole path: a sign-in link's is a credential.
      {:error, exception} -> flunk("#{host} #{first_segment(url)}: #{failure(exception)}")
    end
  end

  @doc """
  A form posted to `path` at `host`, as a browser submits one: its fields URL-encoded, with the
  jar's cookies. Returns the jar and the answer. `cacertfile:` is `at/3`'s.
  """
  @spec post_form(jar(), String.t(), String.t(), [{String.t(), String.t()}], keyword()) ::
          {jar(), Req.Response.t()}
  def post_form(jar, host, path, fields, opts \\ []) do
    case at(
           host,
           path,
           [
             jar: jar,
             method: :post,
             headers: [{"content-type", "application/x-www-form-urlencoded"}],
             body: URI.encode_query(fields)
           ] ++ Keyword.take(opts, [:cacertfile])
         ) do
      {:ok, response} ->
        {keep(jar, host, response), response}

      {:error, exception} ->
        flunk("#{host} #{first_segment(path)}: #{failure(exception)}")
    end
  end

  @doc """
  The jar with the cookies `response` from `host` sets. A cookie the response deletes
  (`Max-Age=0`, as Plug deletes one) leaves the jar, as a browser drops it; Path and Domain are not
  kept, since every cookie here is the host's own at `/`.
  """
  @spec keep(jar(), String.t(), Req.Response.t()) :: jar()
  def keep(jar, host, response) do
    Enum.reduce(Req.Response.get_header(response, "set-cookie"), jar, fn header, jar ->
      [pair | attributes] = String.split(header, ";")
      [name, value] = String.split(pair, "=", parts: 2)
      name = String.trim(name)
      deleted? = Enum.any?(attributes, &(String.trim(&1) |> String.downcase() == "max-age=0"))
      cookies = Map.get(jar, host, %{})

      cookies =
        if deleted?, do: Map.delete(cookies, name), else: Map.put(cookies, name, value)

      Map.put(jar, host, cookies)
    end)
  end

  @doc """
  Where a redirect from `host` goes, as an absolute URL: a path is resolved against
  `https://<host>`. Fails the test, saying the status only, when there is no one location.
  """
  @spec location(Req.Response.t(), String.t()) :: String.t()
  def location(response, host) do
    case Req.Response.get_header(response, "location") do
      [location] -> "https://#{host}" |> URI.merge(location) |> URI.to_string()
      _none -> flunk("#{host} answered #{response.status} without one location")
    end
  end

  @doc "The CSRF token of a page of Phoenix's, from its meta tag; fails the test, naming `what`."
  @spec csrf!(Req.Response.t(), String.t()) :: String.t()
  def csrf!(page, what) do
    case Regex.run(~r/<meta name="csrf-token" content="([^"]+)"/, page.body,
           capture: :all_but_first
         ) do
      [csrf] when is_binary(csrf) -> csrf
      _none -> flunk("#{what} holds no CSRF token")
    end
  end

  @doc """
  Where a page's `<meta http-equiv="refresh">` sends the browser, as an absolute URL at `host`,
  the attribute's HTML entities read; fails the test, naming `what`, when it has none.
  """
  @spec refresh!(Req.Response.t(), String.t(), String.t()) :: String.t()
  def refresh!(page, host, what) do
    case Regex.run(~r/<meta http-equiv="refresh" content="\d+;\s*url=([^"]+)"/i, page.body,
           capture: :all_but_first
         ) do
      [target] -> "https://#{host}" |> URI.merge(unescape(target)) |> URI.to_string()
      nil -> flunk("#{what} sends the browser nowhere")
    end
  end

  # The entities HEEx writes in an attribute's value; `&amp;` last, so `&amp;lt;` stays `&lt;`.
  defp unescape(text) do
    text
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
    |> String.replace("&amp;", "&")
  end

  @doc "The first segment of `url`'s path, which a failure may show of it."
  @spec first_segment(String.t()) :: String.t()
  def first_segment(url),
    do: "/" <> ((URI.parse(url).path || "/") |> Path.split() |> Enum.at(1, ""))

  @doc """
  What a failure may show of a request's error: a transport error's reason (`timeout`, `socket
  closed`, `connection refused`, a TLS alert), which Mint words from the socket's reason, and only
  the module of any other error, whose message can hold a request's header or a response's bytes.
  An invalid TLS option is worded with its value, so a caller gives `transport_opts` no key or
  password: the callers here give a CA's file alone.
  """
  @spec failure(Exception.t()) :: String.t()
  def failure(%Req.TransportError{} = exception), do: Exception.message(exception)
  def failure(exception), do: inspect(exception.__struct__)
end
