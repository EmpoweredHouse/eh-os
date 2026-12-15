defmodule Ehos.Dev.ReferenceUsage.Browser do
  @moduledoc """
  A browser without a browser, for the scenario of `Ehos.Dev.ReferenceUsage`: requests to a host
  of the measurement's cluster through its ingress on 127.0.0.1:443, verified against the cluster's
  CA, with a jar of each host's cookies. It follows no redirect by itself.

  It has the conventions of the cluster tests' browser (`Ehos.ClusterBrowser` in eh-os's test
  support), which this tool cannot call: a production-free project reaches no test support.

  Nothing here prints a link, a cookie, a code, a password or a page: a failure says the host, the
  first segment of the path and the status.
  """

  @typedoc "Each host's cookies, by name."
  @type jar :: %{String.t() => %{String.t() => String.t()}}

  @typedoc "Where the browser sends its requests, and the CA it trusts."
  @type t :: %{ca_file: Path.t(), req_options: keyword()}

  @doc "A browser that trusts the certificate in `ca_file`. `req_options` are Req's, for tests."
  @spec new(Path.t(), keyword()) :: t()
  def new(ca_file, req_options \\ []), do: %{ca_file: ca_file, req_options: req_options}

  @doc """
  A request to `host` at `path`, with the jar's cookies for `host` (`jar:`), never following a
  redirect or retrying. Other options are Req's.
  """
  @spec at(t(), String.t(), String.t(), keyword()) ::
          {:ok, Req.Response.t()} | {:error, Exception.t()}
  def at(browser, host, path, opts) do
    {jar, opts} = Keyword.pop(opts, :jar, %{})

    cookies =
      jar
      |> Map.get(host, %{})
      |> Enum.map_join("; ", fn {name, value} -> "#{name}=#{value}" end)

    headers = if cookies == "", do: [], else: [{"cookie", cookies}]

    Req.request(
      [
        url: "https://127.0.0.1:443#{path}",
        headers: [{"host", host} | headers] ++ Keyword.get(opts, :headers, []),
        connect_options: [hostname: host, transport_opts: [cacertfile: browser.ca_file]],
        redirect: false,
        retry: false,
        receive_timeout: 30_000
      ] ++ Keyword.drop(opts, [:headers]) ++ browser.req_options
    )
  end

  @doc "A navigation to `url`, as a browser makes one; the cookies it sets are kept."
  @spec navigate!(t(), jar(), String.t()) :: {jar(), Req.Response.t()}
  def navigate!(browser, jar, url) do
    %URI{host: host, path: path, query: query} = URI.parse(url)
    path = if query, do: path <> "?" <> query, else: path || "/"

    headers = [{"accept", "text/html"}, {"sec-fetch-mode", "navigate"}]

    case at(browser, host, path, jar: jar, headers: headers) do
      {:ok, response} -> {keep(jar, host, response), response}
      {:error, exception} -> raise "#{host} #{first_segment(path)}: #{failure(exception)}"
    end
  end

  @doc "A form posted to `path` at `host`, its fields URL-encoded, with the jar's cookies."
  @spec post_form!(t(), jar(), String.t(), String.t(), [{String.t(), String.t()}]) ::
          {jar(), Req.Response.t()}
  def post_form!(browser, jar, host, path, fields) do
    case at(browser, host, path,
           jar: jar,
           method: :post,
           headers: [{"content-type", "application/x-www-form-urlencoded"}],
           body: URI.encode_query(fields)
         ) do
      {:ok, response} -> {keep(jar, host, response), response}
      {:error, exception} -> raise "#{host} #{first_segment(path)}: #{failure(exception)}"
    end
  end

  @doc """
  The jar with the cookies `response` from `host` sets; a cookie it deletes (`Max-Age=0`) leaves
  the jar.
  """
  @spec keep(jar(), String.t(), Req.Response.t()) :: jar()
  def keep(jar, host, response) do
    Enum.reduce(Req.Response.get_header(response, "set-cookie"), jar, fn header, jar ->
      [pair | attributes] = String.split(header, ";")
      [name, value] = String.split(pair, "=", parts: 2)
      deleted? = Enum.any?(attributes, &(String.downcase(String.trim(&1)) == "max-age=0"))
      cookies = Map.get(jar, host, %{})
      name = String.trim(name)

      cookies = if deleted?, do: Map.delete(cookies, name), else: Map.put(cookies, name, value)
      Map.put(jar, host, cookies)
    end)
  end

  @doc "Where a redirect from `host` goes, as an absolute URL."
  @spec location!(Req.Response.t(), String.t()) :: String.t()
  def location!(response, host) do
    case Req.Response.get_header(response, "location") do
      [location] -> "https://#{host}" |> URI.merge(location) |> URI.to_string()
      _none -> raise "#{host} answered #{response.status} without one location"
    end
  end

  @doc "The CSRF token of a page of Phoenix's, from its meta tag."
  @spec csrf!(Req.Response.t(), String.t()) :: String.t()
  def csrf!(page, what) do
    case Regex.run(~r/<meta name="csrf-token" content="([^"]+)"/, page.body,
           capture: :all_but_first
         ) do
      [csrf] when is_binary(csrf) -> csrf
      _none -> raise "#{what} holds no CSRF token"
    end
  end

  @doc "Where a page's `<meta http-equiv=\"refresh\">` sends the browser, at `host`."
  @spec refresh!(Req.Response.t(), String.t(), String.t()) :: String.t()
  def refresh!(page, host, what) do
    case Regex.run(~r/<meta http-equiv="refresh" content="\d+;\s*url=([^"]+)"/i, page.body,
           capture: :all_but_first
         ) do
      [target] -> "https://#{host}" |> URI.merge(unescape(target)) |> URI.to_string()
      nil -> raise "#{what} sends the browser nowhere"
    end
  end

  defp unescape(text) do
    text
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
    |> String.replace("&amp;", "&")
  end

  @doc """
  Signs `email` in with `password` on EHOS's log-in page at `url`, and returns the jar that holds
  the session and the answer. `jar` may already hold a request the log-in returns to.
  """
  @spec log_in!(t(), jar(), String.t(), String.t(), String.t()) :: {jar(), Req.Response.t()}
  def log_in!(browser, jar, url, email, password) do
    host = URI.parse(url).host
    {jar, page} = navigate!(browser, jar, url)
    if page.status != 200, do: raise("EHOS's log-in page answered #{page.status}")

    post_form!(browser, jar, host, "/people/log-in", [
      {"_csrf_token", csrf!(page, "EHOS's log-in page")},
      {"person[email]", email},
      {"person[password]", password}
    ])
  end

  @doc "The first segment of a path, which a failure may show of it."
  @spec first_segment(String.t()) :: String.t()
  def first_segment(path),
    do: "/" <> (path |> String.split(["/", "?"], trim: true) |> List.first(""))

  @doc """
  What a failure may show of a request's error: a transport error's reason, and only the module of
  any other error, whose message can hold a header or a body.
  """
  @spec failure(Exception.t()) :: String.t()
  def failure(%Req.TransportError{} = exception), do: Exception.message(exception)
  def failure(exception), do: inspect(exception.__struct__)
end
