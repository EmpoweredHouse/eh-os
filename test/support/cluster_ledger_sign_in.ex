defmodule Ehos.ClusterLedgerSignIn do
  @moduledoc """
  A person signed in to the pages of `ledger`, which EHOS deployed, through EHOS (D-64), as a
  browser would, for the cluster tests of Stage 9's closing test:
  test/cluster/browser_sign_in_test.exs and browser_sign_in_expiry_test.exs. `ledger` and
  `journal` are Ehos.ClusterSignIn's, deployed in the environment `signin` through
  test/support/cluster/browser_sign_in.exs; the requests are Ehos.ClusterBrowser's, by host, with
  a cookie jar.

  Nothing here prints a link, a cookie, a code or a credential: a failure message can reach CI's
  log.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterBrowser, only: [at: 3, csrf!: 2, keep: 3, location: 2, navigate: 2]

  import Ehos.ClusterCase,
    only: [
      await: 3,
      await_deployment: 3,
      governance_eval!: 3,
      kubectl: 1,
      request: 2,
      require_pull_credential!: 1
    ]

  import ExUnit.Assertions, only: [flunk: 1]

  alias Ehos.ClusterSignIn
  alias Ehos.Dev.Cluster

  @script "test/support/cluster/browser_sign_in.exs"
  @marker "BROWSER_SIGN_IN"
  @image ClusterSignIn.images()["ledger"]
  @environment ClusterSignIn.environment()
  @env_namespace "ehos-env-#{@environment}"
  @ledger "ledger.#{@environment}.ehos.localhost"
  @journal "journal.#{@environment}.ehos.localhost"

  @doc "ledger's host, at the cluster's ingress."
  @spec ledger() :: String.t()
  def ledger, do: @ledger

  @doc """
  Deploys `ledger` and `journal` in `signin`, again when a module before deployed them, and waits
  until each is active and answers at its host, and EHOS answers. Returns the context: the
  `environment_id`, and `application_ids` by name. Call it from `setup_all`.
  """
  @spec set_up!() :: %{environment_id: term(), application_ids: %{String.t() => term()}}
  def set_up! do
    require_pull_credential!(@image)

    %{"deployments" => deployments, "environment_id" => environment_id} =
      governance_eval!(@script, @marker,
        action: "deploy",
        environment: @environment,
        images: ClusterSignIn.images(),
        manifests: ClusterSignIn.manifests()
      )

    await("the pull credential was not copied into #{@env_namespace}", 60, fn ->
      match?({_output, 0}, kubectl(["-n", @env_namespace, "get", "secret", "ehos-pull"]))
    end)

    for {_name, %{"deployment" => deployment}} <- deployments,
        do: await_deployment(deployment, "active", 600)

    # EHOS itself, which a run just after an install reached before it answered.
    await("EHOS did not answer", 60, fn ->
      match?({:ok, %Req.Response{status: 200}}, request("/", retry: false))
    end)

    # Active is its pods ready; its route and certificate may take a moment more.
    for host <- [@ledger, @journal] do
      await("#{host} did not answer", 60, fn ->
        match?(
          {:ok, %Req.Response{status: 401}},
          at(host, "/api/commands/ledger.record_entry", method: :post, json: %{})
        )
      end)
    end

    %{
      environment_id: environment_id,
      application_ids: Map.new(deployments, fn {name, d} -> {name, d["application_id"]} end)
    }
  end

  @doc """
  A person bound `roles`, with the one-time link an invitation makes (it lives 15 minutes, so it
  is made by the test that uses it), signed in to EHOS's console with it, as a browser: their
  `email`, `id`, `bindings`' ids and cookie `jar`.
  """
  @spec person(map(), [String.t()]) :: map()
  def person(context, roles) do
    email =
      "person-#{System.unique_integer([:positive])}-#{System.os_time(:millisecond)}@sign-in.test"

    %{"person_id" => id, "bindings" => bindings, "sign_in" => link} =
      governance_eval!(@script, @marker,
        action: "person",
        email: email,
        roles: roles,
        environment_id: context.environment_id,
        application_ids: context.application_ids
      )

    %{email: email, id: id, bindings: bindings, jar: console_sign_in!(link)}
  end

  @doc """
  Signs in to ledger's pages as a browser does: ledger sends it to EHOS, which knows the person
  from its console session and sends it back to ledger's callback with a code, which ledger
  exchanges. Returns the jar, or the status EHOS answered when it did not send the browser back.
  """
  @spec sign_in_to_ledger(Ehos.ClusterBrowser.jar()) ::
          {:signed_in, Ehos.ClusterBrowser.jar()} | {:refused, pos_integer()}
  def sign_in_to_ledger(jar) do
    {jar, to_ehos} = navigate(jar, "https://#{@ledger}/auth/ehos/sign-in")
    if to_ehos.status != 302, do: flunk("ledger's sign-in answered #{to_ehos.status}")

    authorize = location(to_ehos, @ledger)

    if URI.parse(authorize).host != Cluster.host(),
      do: flunk("ledger's sign-in sent the browser to another host than EHOS")

    case navigate(jar, authorize) do
      {jar, %Req.Response{status: 302} = back} ->
        callback = location(back, Cluster.host())

        if URI.parse(callback).host != @ledger or
             URI.parse(callback).path != "/auth/ehos/callback",
           do: flunk("EHOS sent the browser elsewhere than ledger's callback")

        {jar, home} = navigate(jar, callback)
        if home.status != 302, do: flunk("ledger's callback answered #{home.status}")
        {:signed_in, jar}

      {_jar, refused} ->
        {:refused, refused.status}
    end
  end

  @doc "`sign_in_to_ledger/1`'s jar; fails the test, with EHOS's status, when it was refused."
  @spec signed_in!(Ehos.ClusterBrowser.jar()) :: Ehos.ClusterBrowser.jar()
  def signed_in!(jar) do
    case sign_in_to_ledger(jar) do
      {:signed_in, jar} -> jar
      {:refused, status} -> flunk("EHOS answered #{status} to the sign-in")
    end
  end

  @doc """
  A command from ledger's page, as the page sends one: JSON, with the page's CSRF token, from the
  session the cookie names. Returns the jar, and the answer's status and decoded body apart from
  it, so that an assertion on the answer never prints a cookie.
  """
  @spec page_command(Ehos.ClusterBrowser.jar(), String.t(), map()) ::
          {Ehos.ClusterBrowser.jar(), {pos_integer(), term()}}
  def page_command(jar, path, body), do: page_request(jar, :post, path, json: body)

  @doc "A request from ledger's page, as `page_command/3` sends one; `opts`, Req's, or none."
  @spec page_request(Ehos.ClusterBrowser.jar(), atom(), String.t(), keyword()) ::
          {Ehos.ClusterBrowser.jar(), {pos_integer(), term()}}
  def page_request(jar, method, path, opts) do
    # ledger's `/` is not behind its session plug, so reading the token renews and ends nothing:
    # the command is the request whose session is decided.
    {jar, page} = navigate(jar, "https://#{@ledger}/")
    if page.status != 200, do: flunk("ledger's page answered #{page.status}")
    csrf = csrf!(page, "ledger's page")

    case at(
           @ledger,
           path,
           [
             jar: jar,
             method: method,
             headers: [{"x-csrf-token", csrf}, {"accept", "application/json"}]
           ] ++ opts
         ) do
      {:ok, response} -> {keep(jar, @ledger, response), {response.status, response.body}}
      {:error, exception} -> flunk("#{path}: #{inspect(reason(exception))}")
    end
  end

  @doc "ledger's `record_entry`, from its page, as the person the jar's session names."
  @spec record_entry(Ehos.ClusterBrowser.jar()) ::
          {Ehos.ClusterBrowser.jar(), {pos_integer(), term()}}
  def record_entry(jar) do
    entry = %{entry_id: "entry-#{System.unique_integer([:positive])}", amount: 100}
    page_command(jar, "/session/api/commands/ledger.record_entry", entry)
  end

  # The link's page, then the form it holds, as a browser submits it: the session's cookie from the
  # page, its CSRF token, and the link's token. Returns the jar holding EHOS's console session.
  defp console_sign_in!("/people/log-in/" <> token = path) do
    host = Cluster.host()
    {jar, page} = navigate(%{}, "https://#{host}#{path}")
    if page.status != 200, do: flunk("the sign-in link's page answered #{page.status}")
    csrf = csrf!(page, "the sign-in page")

    case at(host, "/people/log-in?_action=confirmed",
           jar: jar,
           method: :post,
           headers: [{"content-type", "application/x-www-form-urlencoded"}],
           body: URI.encode_query(%{"_csrf_token" => csrf, "person[token]" => token})
         ) do
      {:ok, %Req.Response{status: 302} = signed_in} -> keep(jar, host, signed_in)
      other -> flunk("signing in to EHOS answered #{inspect(status(other))}, not a redirect")
    end
  end

  # What a failure may show of a response: its status, never its body or headers.
  defp status({:ok, %Req.Response{status: status}}), do: status
  defp status({:error, exception}), do: {:error, exception.__struct__}

  defp reason(%{reason: reason}), do: reason
  defp reason(exception), do: exception.__struct__
end
