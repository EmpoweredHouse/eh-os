defmodule Ehos.HeadlessBrowser do
  @moduledoc """
  A headless Chromium, driven through Playwright (D-130), that loads the console from the local
  cluster as a person's browser does and runs its JavaScript, which `Ehos.ClusterBrowser`, over
  HTTP, does not. A LiveView page draws what it joins only once its socket is connected, and a
  violation of the content security policy happens only where scripts run.

  `start!/0` installs the Playwright `tools/playwright` pins and its Chromium into `_build`
  (`Ehos.Dev.Playwright`), starts the driver under the calling test process, and launches the
  browser. The certificate check is narrowed, not turned off: the test connects to the console
  first, verifies the certificate it serves against the cluster's CA and its name, and Chromium
  accepts that certificate's key alone. Chromium cannot be given the CA itself, since it matches
  the key list only against a chain it built, and it builds none for a CA in no store of its own.

  Every page records each `securitypolicyviolation` its document raises, from a script that runs
  before the page's own (`BrowserContext.add_init_script`), so a violation raised by code the
  page imports later, as the landscape's graph is, is recorded too. A violation inside a Web
  Worker fires on the worker, not on the document, and is not seen: the console starts none.
  `violations!/1` reads them, and `refused_inline!/1` shows the recording works on that page, by
  adding an inline script the policy must refuse.

  Nothing here prints a password: a failure message can reach CI's log.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import ExUnit.Assertions, only: [flunk: 1]

  alias Ehos.ClusterBrowser
  alias Ehos.Dev.Cluster
  alias Ehos.Dev.Playwright
  alias PlaywrightEx.{Browser, BrowserContext, Frame}

  # The first launch unpacks the browser; a page of the console's draws in a few seconds.
  @launch_ms 120_000
  @step_ms 30_000

  @collector """
  window.__ehosViolations = [];
  document.addEventListener("securitypolicyviolation", (event) => {
    window.__ehosViolations.push({
      directive: event.violatedDirective,
      blocked: event.blockedURI,
      source: event.sourceFile,
      line: event.lineNumber
    });
  });
  """

  @typedoc "A page of its own browser context: its cookies, and so its sign-in, are its own."
  @type page :: %{context: String.t(), frame: String.t()}

  @doc """
  Installs Playwright and Chromium if they are not yet, starts the driver under the calling test
  process, and launches the browser, accepting the console's certificate alone. Returns the
  browser's id.
  """
  @spec start!() :: String.t()
  def start! do
    installed =
      case Playwright.install() do
        {:ok, installed} -> installed
        {:error, message} -> flunk("Playwright could not be installed: #{message}")
      end

    ExUnit.Callbacks.start_supervised!(
      {PlaywrightEx.Supervisor,
       timeout: @launch_ms, executable: installed.cli, env: Playwright.env(installed)}
    )

    args = ["--ignore-certificate-errors-spki-list=#{served_key!()}"]

    case PlaywrightEx.launch_browser(:chromium, timeout: @launch_ms, headless: true, args: args) do
      {:ok, browser} -> browser.guid
      {:error, error} -> flunk("Chromium did not start: #{message(error)}")
    end
  end

  @doc """
  A new page, in a browser context of its own, signed in to the console as `person`: through
  EHOS's log-in page and their password, as a person signs in, over HTTP (`Ehos.ClusterBrowser`),
  and the browser is given the session's cookies. The page's own form is a LiveView's, whose
  submission goes to the server and back before the browser posts it, and a headless browser
  filling it raced that round trip now and then.
  """
  @spec sign_in!(String.t(), %{required(String.t()) => String.t()}) :: page()
  def sign_in!(browser, %{"email" => email, "password" => password}) do
    host = Cluster.host()
    {jar, log_in} = ClusterBrowser.navigate(%{}, "https://#{host}/people/log-in")

    {jar, signed_in} =
      ClusterBrowser.post_form(jar, host, "/people/log-in", [
        {"_csrf_token", ClusterBrowser.csrf!(log_in, "EHOS's log-in page")},
        {"person[email]", email},
        {"person[password]", password}
      ])

    if signed_in.status != 302 or
         URI.parse(ClusterBrowser.location(signed_in, host)).path == "/people/log-in",
       do: flunk("EHOS's log-in page did not sign #{email} in: it answered #{signed_in.status}")

    page = page!(browser)

    cookies =
      for {name, value} <- Map.get(jar, host, %{}),
          do: %{name: name, value: value, url: "https://#{host}"}

    ok!(
      BrowserContext.add_cookies(page.context, cookies: cookies, timeout: @step_ms),
      "the cookies"
    )

    page
  end

  @doc "A new page, in a browser context of its own, with nobody signed in."
  @spec page!(String.t()) :: page()
  def page!(browser) do
    context = ok!(Browser.new_context(browser, timeout: @step_ms), "a browser context")

    ok!(
      BrowserContext.add_init_script(context.guid, source: @collector, timeout: @step_ms),
      "the recorder"
    )

    page = ok!(BrowserContext.new_page(context.guid, timeout: @step_ms), "a page")
    %{context: context.guid, frame: page.main_frame.guid}
  end

  @doc "Loads `path` of the console in `page`, and returns the URL it ended on."
  @spec visit!(page(), String.t()) :: String.t()
  def visit!(page, path) do
    ok!(
      Frame.goto(page.frame,
        url: "https://#{Cluster.host()}#{path}",
        wait_until: "load",
        timeout: @step_ms
      ),
      "loading #{path}"
    )

    evaluate!(page, "location.pathname")
  end

  @doc "Waits until `selector` is on the page, naming `what` if it never is."
  @spec await!(page(), String.t(), String.t(), :visible | :any) :: :ok
  def await!(page, selector, what, state \\ :visible) do
    state = if state == :visible, do: "visible", else: "attached"

    case Frame.wait_for_selector(page.frame,
           selector: selector,
           state: state,
           strict: false,
           timeout: @step_ms
         ) do
      {:ok, _found} -> :ok
      {:error, error} -> flunk("The browser failed at #{what}, #{where(page)}: #{message(error)}")
    end
  end

  # Where the page is, and what it says, for a failure: its path, its title and its first
  # heading and flash, never a form's values.
  defp where(page) do
    case Frame.evaluate(page.frame,
           expression: """
           [location.pathname, document.title,
            (document.querySelector("h1") || {}).textContent,
            (document.querySelector("#flash-group, [role=alert]") || {}).textContent]
             .map((t) => (t || "").trim().replace(/\\s+/g, " ").slice(0, 160))
           """,
           timeout: 5_000
         ) do
      {:ok, [path, title, heading, flash]} ->
        "on #{path} (#{inspect(title)}, heading #{inspect(heading)}, flash #{inspect(flash)})"

      _other ->
        "where the page could not say"
    end
  end

  @doc "The value of the JavaScript `expression` in the page."
  @spec evaluate!(page(), String.t()) :: term()
  def evaluate!(page, expression),
    do: ok!(Frame.evaluate(page.frame, expression: expression, timeout: @step_ms), "a script")

  @doc "The text of each element `selector` finds, in the page's order, trimmed."
  @spec texts!(page(), String.t()) :: [String.t()]
  def texts!(page, selector) do
    evaluate!(
      page,
      "Array.from(document.querySelectorAll(#{Jason.encode!(selector)}), (e) => e.textContent.trim())"
    )
  end

  @doc "The attribute `name` of each element `selector` finds, in the page's order."
  @spec attributes!(page(), String.t(), String.t()) :: [String.t() | nil]
  def attributes!(page, selector, name) do
    evaluate!(
      page,
      "Array.from(document.querySelectorAll(#{Jason.encode!(selector)}), (e) => e.getAttribute(#{Jason.encode!(name)}))"
    )
  end

  @doc "Every violation of the content security policy the page's document has raised."
  @spec violations!(page()) :: [map()]
  def violations!(page), do: evaluate!(page, "window.__ehosViolations")

  @doc """
  Adds an inline script to the page, which the console's policy refuses, and returns the
  violations recorded after it, with whether the script ran: the proof that the recorder works on
  that page, so that an empty list from `violations!/1` is not a recorder that never ran.
  """
  @spec refused_inline!(page()) :: {[map()], boolean()}
  def refused_inline!(page) do
    before = length(violations!(page))

    evaluate!(page, """
    (() => {
      const script = document.createElement("script");
      script.textContent = "window.__ehosInlineRan = true";
      document.body.appendChild(script);
    })()
    """)

    # The violation event is dispatched after the script element is refused, in a task of its own;
    # a policy that let the script run says so at once, rather than as a timeout.
    ok!(
      Frame.wait_for_function(page.frame,
        expression:
          "() => window.__ehosViolations.length > #{before} || window.__ehosInlineRan === true",
        is_function: true,
        timeout: @step_ms
      ),
      "the inline script's violation"
    )

    {Enum.drop(violations!(page), before), evaluate!(page, "window.__ehosInlineRan === true")}
  end

  # The key of the certificate the console serves, verified against the cluster's CA and the
  # console's name first, as Chromium would verify it if it knew the CA: base64 of the SHA-256 of
  # its SubjectPublicKeyInfo, as `--ignore-certificate-errors-spki-list` takes it.
  defp served_key! do
    host = String.to_charlist(Cluster.host())
    {:ok, _started} = Application.ensure_all_started(:ssl)

    options = [
      verify: :verify_peer,
      cacertfile: String.to_charlist(Ehos.ClusterCase.ca_file()),
      server_name_indication: host,
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    der =
      case :ssl.connect(host, 443, options, @step_ms) do
        {:ok, socket} ->
          {:ok, der} = :ssl.peercert(socket)
          :ok = :ssl.close(socket)
          der

        {:error, reason} ->
          flunk(
            "The console's certificate does not verify against the cluster's CA: #{inspect(reason)}"
          )
      end

    # The plain form re-encodes the key byte for byte as the certificate holds it.
    {:Certificate, tbs, _algorithm, _signature} = :public_key.pkix_decode_cert(der, :plain)
    key = :public_key.der_encode(:SubjectPublicKeyInfo, elem(tbs, 7))
    :sha256 |> :crypto.hash(key) |> Base.encode64()
  end

  defp ok!({:ok, value}, _what), do: value
  defp ok!({:error, error}, what), do: flunk("The browser failed at #{what}: #{message(error)}")

  defp message(%{error: %{message: message}}), do: message |> String.split("\n") |> hd()
  defp message(error), do: inspect(error, limit: 5)
end
