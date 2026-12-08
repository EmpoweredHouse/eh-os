defmodule EhosWeb.SignIn.AuthorizeTest do
  # D-64, D-66: the authorization endpoint. Clients come from Ehos.SignIn.ClientsMock, stubbed in
  # this test's process, which the endpoint runs in.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Attesto.AuthorizationCode
  alias Attesto.Secret
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Repo
  alias Ehos.SignIn.{Client, Clients, ClientsMock, CodeStore}
  alias Ehos.SignInSessions.Code

  @moduletag evidence: "D-64"

  doctest EhosWeb.SignInController, only: [returning_client: 1]

  # RFC 7636 §4.1: 43 to 128 unreserved characters.
  @verifier String.duplicate("v", 43)

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{name: "production-#{System.unique_integer([:positive])}"})
    own_version = submit_manifest!(administrator)
    other_name = "ledger#{System.unique_integer([:positive])}"

    other_version =
      submit_manifest!(administrator, rename_manifest(manifest_fixture(), other_name))

    {:ok, _} = put_in_force(admin, own_version, production)
    {:ok, _} = put_in_force(admin, other_version, production)
    own_name = Repo.get!(Application, own_version.application_id).name

    own = "#{own_name}/#{production.name}"
    other = "#{other_name}/#{production.name}"
    own_address = "https://#{own_name}.#{production.name}.ehos.test"
    other_address = "https://#{other_name}.#{production.name}.ehos.test"

    client = %Client{
      client_id: own,
      redirect_uri: own_address <> "/auth/ehos/callback",
      post_logout_redirect_uri: own_address <> "/",
      jwks: %{"keys" => []},
      own: own,
      resources: %{own_address => own, other_address => other}
    }

    mock_fetch(%{own => client})

    grace = person_fixture()

    bind_role(
      grace,
      "office.accountant",
      {:application, own_version.application_id, production.id}
    )

    %{
      client: client,
      grace: grace,
      own: own,
      other: other,
      other_address: other_address,
      other_application: other_version.application_id,
      own_application: own_version.application_id,
      production: production
    }
  end

  ## Helpers

  defp request(context, extra \\ %{}) do
    challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

    Map.merge(
      %{
        "response_type" => "code",
        "client_id" => context.client.client_id,
        "redirect_uri" => context.client.redirect_uri,
        "scope" => "openid",
        "state" => "the-state",
        "nonce" => "the-nonce",
        "code_challenge" => challenge,
        "code_challenge_method" => "S256"
      },
      extra
    )
  end

  defp authorize(conn, context, extra \\ %{}),
    do: get(conn, "/oauth/authorize?" <> URI.encode_query(request(context, extra)))

  defp signed_in(context, opts \\ []), do: log_in_person(build_conn(), context.grace, opts)

  # Where the response sent the browser, and with what.
  defp returned(conn) do
    location = redirected_to(conn, 302)
    uri = URI.parse(location)
    {"#{uri.scheme}://#{uri.host}#{uri.path}", URI.decode_query(uri.query || "")}
  end

  # Where a sign-in at EHOS returns: the page that makes the request again, and that request.
  defp continue_page(conn, signed_in) do
    return_to = get_session(conn, :person_return_to)
    assert "/oauth/authorize/continue?" <> _query = return_to

    page = get(signed_in, return_to)
    document = page |> html_response(200) |> LazyHTML.from_document()

    [content] =
      document |> LazyHTML.query(~s(meta[http-equiv="refresh"])) |> LazyHTML.attribute("content")

    "0;url=" <> authorize = content

    {authorize, document}
  end

  defp has_element?(document, selector), do: document |> LazyHTML.query(selector) |> Enum.any?()

  defp events(action, outcome) do
    Repo.all(from e in Event, where: e.action == ^action and e.outcome == ^outcome)
  end

  ## A person who may sign in

  describe "a person signed in with a role in the client's application" do
    test "is sent back with a code, the state and the issuer", context do
      {address, query} = context |> signed_in() |> authorize(context) |> returned()

      assert address == context.client.redirect_uri
      assert %{"code" => code, "state" => "the-state", "iss" => iss} = query
      assert iss == Credentials.issuer()
      assert map_size(query) == 3

      # Only the code's hash is kept.
      assert Repo.get(Code, Secret.hash(code))
      refute Repo.exists?(from c in Code, where: c.code_hash == ^code)
    end

    # D-155: while a mapping moves the workload, a sign-in may return to either host, and to no
    # other.
    @tag evidence: "D-155"
    test "is sent back to the other host the client accepts while a mapping moves it", context do
      mapped = "https://ledger.client.example/auth/ehos/callback"
      client = %{context.client | other_redirect_uris: [mapped]}
      mock_fetch(%{context.own => client})
      context = %{context | client: client}

      {address, query} =
        context |> signed_in() |> authorize(context, %{"redirect_uri" => mapped}) |> returned()

      assert address == mapped
      assert %{"code" => _code, "state" => "the-state"} = query

      conn =
        context
        |> signed_in()
        |> authorize(context, %{"redirect_uri" => "https://elsewhere.example/auth/ehos/callback"})

      refute conn.status == 302
    end

    @tag evidence: "FM-21"
    test "is recorded as signed in, naming the client and the granted set", context do
      # D-88: the other application is in it, though the request does not name it.
      context |> signed_in() |> authorize(context)

      assert [event] = events("sign_in.authorize", :allowed)
      assert event.subject_id == context.grace.id
      assert event.details["client_id"] == context.client.client_id
      assert event.details["granted"] == [context.own, context.other]
    end

    test "keeps the time they signed in at EHOS in the code, not the time it was issued",
         context do
      hour_ago = DateTime.add(DateTime.utc_now(:second), -3600)

      {_address, %{"code" => code}} =
        context |> signed_in(token_authenticated_at: hour_ago) |> authorize(context) |> returned()

      {:ok, grant} = take(code, context)
      assert grant.claims["auth_time"] == DateTime.to_unix(hour_ago)
      assert grant.claims["nonce"] == "the-nonce"
    end
  end

  defp take(code, context) do
    AuthorizationCode.redeem(CodeStore, code, %{
      redirect_uri: context.client.redirect_uri,
      client_id: context.client.client_id,
      code_verifier: @verifier
    })
  end

  describe "the granted set" do
    test "a person with a role only in another application the request names signs in", context do
      other = person_fixture()

      bind_role(
        other,
        "#{String.split(context.other, "/") |> hd()}.accountant",
        {:application, context.other_application, context.production.id}
      )

      {_address, query} =
        build_conn()
        |> log_in_person(other)
        |> authorize(context, %{"resource" => context.other_address})
        |> returned()

      assert %{"code" => _code} = query
    end

    @tag evidence: "D-88"
    test "a request naming no resource has every application the client may get in it", context do
      {_address, %{"code" => code}} = context |> signed_in() |> authorize(context) |> returned()

      assert {:ok, grant} = take(code, context)
      assert grant.claims["granted"] == [context.own, context.other]
    end

    @tag evidence: "FM-16"
    test "a person with a role only in another application the client may get is refused " <>
           "unless the request names it",
         context do
      other = person_fixture()

      bind_role(
        other,
        "#{String.split(context.other, "/") |> hd()}.accountant",
        {:application, context.other_application, context.production.id}
      )

      conn = build_conn() |> log_in_person(other) |> authorize(context)
      assert html_response(conn, 403)
      assert [_refused] = events("sign_in.authorize", :refused)
    end

    test "every resource a request repeats is in the granted set", context do
      own_address =
        Enum.find_value(context.client.resources, fn {a, aud} -> aud == context.own && a end)

      query =
        context
        |> request()
        |> URI.encode_query()
        # Plug would keep only the last, the client's own address, which is granted anyway.
        |> Kernel.<>("&resource=" <> URI.encode_www_form(context.other_address))
        |> Kernel.<>("&resource=" <> URI.encode_www_form(own_address))

      conn = get(signed_in(context), "/oauth/authorize?" <> query)
      assert {_address, %{"code" => code}} = returned(conn)
      assert {:ok, grant} = take(code, context)
      assert grant.claims["granted"] == [context.own, context.other]
      assert grant.resource == [context.other_address, own_address]
    end

    @tag evidence: "FM-21"
    test "a resource the client may not get credentials for is invalid_target, and recorded",
         context do
      {_address, query} =
        context
        |> signed_in()
        |> authorize(context, %{"resource" => "https://elsewhere.ehos.test"})
        |> returned()

      assert %{"error" => "invalid_target", "state" => "the-state", "iss" => _} = query
      assert [event] = events("sign_in.authorize", :refused)
      assert event.reason =~ "invalid_target"
      assert event.details["resource"] == ["https://elsewhere.ehos.test"]
      # In the client's own application's record.
      assert {event.application_id, event.environment_id} ==
               {context.own_application, context.production.id}
    end

    @tag evidence: "D-145"
    test "a resource refused before anyone signs in is recorded within the bound for the client",
         context do
      Ehos.RateLimits.stub_hits(%{
        "sign_in.authorize_refused_in_decision:client:#{context.client.client_id}:target" =>
          {:deny, 1_000}
      })

      {_address, query} =
        build_conn()
        |> authorize(context, %{"resource" => "https://elsewhere.ehos.test"})
        |> returned()

      assert query["error"] == "invalid_target"
      assert events("sign_in.authorize", :refused) == []
    end

    @tag evidence: "D-46"
    test "a refusal keeps a bounded part of the resources a request names", context do
      resources =
        for n <- 1..20, do: "resource=" <> URI.encode_www_form("https://elsewhere.ehos.test/#{n}")

      query = Enum.join([URI.encode_query(request(context)) | resources], "&")

      build_conn() |> get("/oauth/authorize?" <> query) |> returned()

      assert [event] = events("sign_in.authorize", :refused)
      assert length(event.details["resource"]) == 8
      assert event.details["resource_count"] == 20
    end
  end

  describe "a decision" do
    # Each audience the request names is resolved by its names at most once, and only as far as
    # the decision needs it (#121); one only D-88 adds to the granted set is not resolved at all.
    test "resolves the client's own application once, for the record and the decision", context do
      conn = signed_in(context)

      assert lookups_by_name(fn ->
               assert {_address, %{"code" => _code}} =
                        conn
                        |> authorize(context, %{"resource" => context.other_address})
                        |> returned()
             end) == 2
    end

    test "resolves another application the request names only when it is reached", context do
      other = person_fixture()

      bind_role(
        other,
        "#{String.split(context.other, "/") |> hd()}.accountant",
        {:application, context.other_application, context.production.id}
      )

      conn = log_in_person(build_conn(), other)

      assert lookups_by_name(fn ->
               assert {_address, %{"code" => _code}} =
                        conn
                        |> authorize(context, %{"resource" => context.other_address})
                        |> returned()
             end) == 4
    end

    test "resolves a client's own audience that names nothing once", context do
      other = person_fixture()

      bind_role(
        other,
        "#{String.split(context.other, "/") |> hd()}.accountant",
        {:application, context.other_application, context.production.id}
      )

      gone = "gone#{System.unique_integer([:positive])}/#{context.production.name}"
      client = %{context.client | client_id: gone, own: gone}
      mock_fetch(%{gone => client})
      context = %{context | client: client}
      conn = log_in_person(build_conn(), other)

      # The own audience's application is not found, so its environment is not looked up.
      assert lookups_by_name(fn ->
               assert {_address, %{"code" => _code}} =
                        conn
                        |> authorize(context, %{"resource" => context.other_address})
                        |> returned()
             end) == 3
    end
  end

  # How many times this process looks an application or an environment up by its name while `run`
  # runs.
  defp lookups_by_name(run) do
    test = self()
    ref = make_ref()
    handler = {__MODULE__, ref}

    :ok =
      :telemetry.attach(
        handler,
        [:ehos, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == test and metadata.source in ["applications", "environments"] and
               metadata.query =~ ~s("name" = ),
             do: send(test, {ref, :lookup})
        end,
        nil
      )

    try do
      run.()
    after
      :telemetry.detach(handler)
    end

    count(ref, 0)
  end

  defp count(ref, counted) do
    receive do
      {^ref, :lookup} -> count(ref, counted + 1)
    after
      0 -> counted
    end
  end

  ## A person who may not sign in

  describe "a person with no role in the client's own application or any the request names" do
    # #830: whoever is refused came to use the application, not the console.
    test "is told in the application's terms, on a bare page with a way back", context do
      person = person_fixture()
      bind_role(person, "ehos.administrator")
      conn = build_conn() |> log_in_person(person) |> authorize(context)

      page = conn |> html_response(403) |> LazyHTML.from_document()
      [name, environment] = String.split(context.own, "/")

      assert page |> LazyHTML.query("#sign-in-refused") |> LazyHTML.text() =~
               "You have no access to #{name} in #{environment}"

      assert page |> LazyHTML.query("#sidebar") |> Enum.empty?()
      assert page |> LazyHTML.query("#log-in") |> Enum.empty?()
      assert page |> LazyHTML.query("#sign-in-refused-granter") |> Enum.empty?()

      assert page |> LazyHTML.query("#back-to-application") |> LazyHTML.attribute("href") ==
               [context.client.post_logout_redirect_uri]

      assert [href] =
               page |> LazyHTML.query("#sign-in-as-someone-else") |> LazyHTML.attribute("href")

      assert %{"continue" => "sign-in", "request" => again} =
               URI.decode_query(URI.parse(href).query)

      assert URI.decode_query(again)["client_id"] == context.client.client_id
      assert page |> LazyHTML.query("a#lockup") |> Enum.empty?()
    end

    # #830, D-112: someone whose role an application's person gave and took back is told whom to ask.
    test "names who last gave them a role there, unless that person is disabled", context do
      person = person_fixture()
      first = person_fixture()
      last = person_fixture()

      for {granter, at} <- [
            {first, ~U[2026-10-01 10:00:00.000000Z]},
            {last, ~U[2026-10-02 10:00:00.000000Z]}
          ] do
        Repo.insert!(%Event{
          occurred_at: at,
          actor_id: granter.id,
          via: :api,
          action: "role_binding.grant",
          outcome: :allowed,
          application_id: context.own_application,
          environment_id: context.production.id,
          subject_id: person.id
        })
      end

      refused = fn ->
        build_conn()
        |> log_in_person(person)
        |> authorize(context)
        |> html_response(403)
        |> LazyHTML.from_document()
        |> LazyHTML.query("#sign-in-refused-granter")
        |> LazyHTML.text()
      end

      assert refused.() =~ "#{last.email} gave you access"

      # Neither a grant refused, nor one in another environment, names anyone.
      other_environment =
        environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})

      for {outcome, environment_id} <- [
            {:refused, context.production.id},
            {:allowed, other_environment.id}
          ] do
        Repo.insert!(%Event{
          occurred_at: ~U[2026-10-03 10:00:00.000000Z],
          actor_id: person_fixture().id,
          via: :api,
          action: "role_binding.grant",
          outcome: outcome,
          reason: if(outcome == :refused, do: "beyond_rule"),
          application_id: context.own_application,
          environment_id: environment_id,
          subject_id: person.id
        })
      end

      assert refused.() =~ "#{last.email} gave you access"

      # A granter with a name is named by it, and by their address.
      last |> Person.name_changeset(%{"name" => "Lena Last"}) |> Repo.update!()
      assert refused.() =~ "Lena Last (#{last.email}) gave you access"

      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      {:ok, _} = Ehos.Accounts.disable_person(Scope.for_person(administrator), last)

      assert refused.() =~ "#{first.email} gave you access"
    end

    @tag evidence: "FM-16"
    test "is refused on EHOS's page, and nothing is sent back", context do
      conn = build_conn() |> log_in_person(person_fixture()) |> authorize(context)

      assert html_response(conn, 403)
      assert get_resp_header(conn, "location") == []
      assert conn.resp_body =~ ~s(data-refusal="no_role")
      # It does not say which applications the client is wired to.
      refute conn.resp_body =~ context.own
    end

    @tag evidence: "FM-21"
    test "is recorded as refused, naming the client", context do
      linus = person_fixture()
      build_conn() |> log_in_person(linus) |> authorize(context)

      assert [event] = events("sign_in.authorize", :refused)
      assert event.subject_id == linus.id
      assert event.reason =~ "no_role"
      assert event.details["client_id"] == context.client.client_id
      assert events("sign_in.authorize", :allowed) == []

      assert {event.application_id, event.environment_id} ==
               {context.own_application, context.production.id}

      refute Repo.exists?(Code)
    end

    @tag evidence: "FM-16"
    test "asked with prompt=none, is sent back access_denied, and recorded", context do
      {address, query} =
        build_conn()
        |> log_in_person(person_fixture())
        |> authorize(context, %{"prompt" => "none"})
        |> returned()

      assert address == context.client.redirect_uri
      assert %{"error" => "access_denied", "state" => "the-state", "iss" => _} = query
      assert [_event] = events("sign_in.authorize", :refused)
    end
  end

  ## Signing in at EHOS

  describe "signing in at EHOS" do
    test "nobody signed in is sent to sign in, and returns to the same request", context do
      conn = authorize(build_conn(), context)
      assert redirected_to(conn) == ~p"/people/log-in"

      {authorize, page} = continue_page(conn, signed_in(context))
      assert has_element?(page, "#sign-in-continue-link")
      assert "/oauth/authorize?" <> query = authorize
      assert URI.decode_query(query) == request(context)

      assert {address, %{"code" => _code}} = signed_in(context) |> get(authorize) |> returned()
      assert address == context.client.redirect_uri
    end

    test "prompt=none with nobody signed in is login_required, sent back", context do
      {_address, query} =
        context |> then(&authorize(build_conn(), &1, %{"prompt" => "none"})) |> returned()

      assert %{"error" => "login_required", "state" => "the-state", "iss" => _} = query
    end

    test "prompt=login signs the person in again, and the code names the later sign-in",
         context do
      hour_ago = DateTime.add(DateTime.utc_now(:second), -3600)

      conn =
        context
        |> signed_in(token_authenticated_at: hour_ago)
        |> authorize(context, %{"prompt" => "login"})

      assert redirected_to(conn) == ~p"/people/log-in"
      # #173: the login page is told the application asked, not that the sign-in is too old.
      assert %{"why" => "required", "client_id" => client_id} = get_session(conn, :sign_in)
      assert client_id == context.client.client_id

      # Signing in at EHOS makes a session of its own, from now.
      again = signed_in(context)
      {authorize, _page} = continue_page(conn, again)

      refute authorize
             |> URI.parse()
             |> Map.get(:query)
             |> URI.decode_query()
             |> Map.has_key?("prompt")

      {_address, %{"code" => code}} = again |> get(authorize) |> returned()
      {:ok, grant} = take(code, context)
      assert grant.claims["auth_time"] > DateTime.to_unix(hour_ago)
    end

    test "a request naming several resources keeps them all through signing in", context do
      own_address =
        Enum.find_value(context.client.resources, fn {a, aud} -> aud == context.own && a end)

      query =
        URI.encode_query(request(context)) <>
          "&resource=" <>
          URI.encode_www_form(context.other_address) <>
          "&resource=" <> URI.encode_www_form(own_address)

      conn = get(build_conn(), "/oauth/authorize?" <> query)
      {authorize, _page} = continue_page(conn, signed_in(context))

      assert {_address, %{"code" => code}} = signed_in(context) |> get(authorize) |> returned()
      assert {:ok, grant} = take(code, context)
      assert grant.resource == [context.other_address, own_address]
    end

    test "a request returned to after signing in asks neither prompt=login nor max_age",
         context do
      conn =
        authorize(build_conn(), context, %{"prompt" => "login login consent", "max_age" => "0"})

      {authorize, _page} = continue_page(conn, signed_in(context))
      query = authorize |> URI.parse() |> Map.get(:query) |> URI.decode_query()

      assert query["prompt"] == "consent"
      refute Map.has_key?(query, "max_age")
      assert {_address, %{"code" => _code}} = signed_in(context) |> get(authorize) |> returned()
    end

    test "a sign-in past the absolute limit of twelve hours signs the person in again", context do
      past = DateTime.add(DateTime.utc_now(:second), -12 * 3600)

      conn = context |> signed_in(token_authenticated_at: past) |> authorize(context)
      assert redirected_to(conn) == ~p"/people/log-in"

      # #173: the page says why, names the application, and is not the console's.
      page = conn |> recycle() |> get(~p"/people/log-in") |> html_response(200)
      document = LazyHTML.from_document(page)
      [workload, environment] = String.split(context.own, "/")

      assert document |> LazyHTML.query("#sign-in-again") |> LazyHTML.text() =~
               "#{workload} in #{environment}"

      refute has_element?(document, "#sidebar")
      assert %{"why" => "again"} = get_session(conn, :sign_in)

      {_address, query} =
        context
        |> signed_in(token_authenticated_at: past)
        |> authorize(context, %{"prompt" => "none"})
        |> returned()

      assert query == %{
               "error" => "login_required",
               "error_description" => "sign in again",
               "iss" => "https://ehos.test",
               "state" => "the-state"
             }
    end

    test "a sign-in older than max_age signs the person in again", context do
      minute_ago = DateTime.add(DateTime.utc_now(:second), -60)

      conn =
        context
        |> signed_in(token_authenticated_at: minute_ago)
        |> authorize(context, %{"max_age" => "30"})

      assert redirected_to(conn) == ~p"/people/log-in"

      conn =
        context
        |> signed_in(token_authenticated_at: minute_ago)
        |> authorize(context, %{"max_age" => "3600"})

      assert {_address, %{"code" => _code}} = returned(conn)
    end
  end

  ## Requests EHOS does not redirect

  describe "a request EHOS does not redirect" do
    test "a client that is not a deployed workload × environment is refused on EHOS's page",
         context do
      conn =
        context |> signed_in() |> authorize(context, %{"client_id" => "elsewhere/production"})

      assert html_response(conn, 400) =~ ~s(data-refusal="unknown_client")
      assert get_resp_header(conn, "location") == []
    end

    test "a request longer than EHOS keeps while the person signs in is refused on its page",
         context do
      conn = authorize(build_conn(), context, %{"state" => String.duplicate("s", 2_048)})

      assert html_response(conn, 400) =~ ~s(data-refusal="too_large")
      assert get_session(conn, :person_return_to) == nil
    end

    test "a request that would outgrow the session cookie once kept is refused on EHOS's page",
         context do
      # Sent raw, each "/" is one byte; kept, it is "%2F", three.
      params = request(context, %{"state" => String.duplicate("/", 700)})
      query = params |> URI.encode_query() |> String.replace("%2F", "/")

      conn = get(build_conn(), "/oauth/authorize?" <> query)

      assert html_response(conn, 400) =~ ~s(data-refusal="too_large")
      assert get_session(conn, :person_return_to) == nil
    end

    test "a parameter named with brackets is refused on EHOS's page", context do
      query = URI.encode_query(request(context)) <> "&prompt%5B%5D=none"
      conn = get(signed_in(context), "/oauth/authorize?" <> query)

      assert html_response(conn, 400) =~ ~s(data-refusal="repeated_parameter")
    end

    test "a request naming a parameter twice is refused on EHOS's page", context do
      query = URI.encode_query(request(context)) <> "&client_id=elsewhere%2Fproduction"
      conn = get(signed_in(context), "/oauth/authorize?" <> query)

      assert html_response(conn, 400) =~ ~s(data-refusal="repeated_parameter")
      assert get_resp_header(conn, "location") == []
    end

    # #168: Plug, and the token endpoint's form, skip an empty pair; it names nothing.
    test "an empty pair is not a parameter sent twice", context do
      query = context |> request() |> URI.encode_query() |> String.replace("&", "&&")

      {address, %{"code" => _}} =
        context |> signed_in() |> get("/oauth/authorize?&&" <> query <> "&&") |> returned()

      assert address == context.client.redirect_uri
    end

    test "a request naming no client is refused on EHOS's page", context do
      conn =
        get(
          signed_in(context),
          "/oauth/authorize?" <> URI.encode_query(Map.delete(request(context), "client_id"))
        )

      assert html_response(conn, 400) =~ ~s(data-refusal="unknown_client")
    end

    # D-66's Confirmation: only the conformance build may let a client omit PKCE.
    test "a release asks PKCE of every client: its configuration names no exception" do
      for env <- [:prod, :dev, :test] do
        config = Config.Reader.read!("config/config.exs", env: env, target: :host)
        assert get_in(config, [:ehos, Ehos.SignIn, :conformance]) == nil, inspect(env)
        assert get_in(config, [:ehos, Ehos.SignIn, :pkce_optional]) == nil, inspect(env)
      end

      conformance = Config.Reader.read!("config/config.exs", env: :conformance, target: :host)
      assert get_in(conformance, [:ehos, Ehos.SignIn, :conformance]) == true
    end

    test "a release derives its clients from deployments: its configuration names no other source" do
      for env <- [:prod, :dev] do
        config = Config.Reader.read!("config/config.exs", env: env, target: :host)
        assert get_in(config, [:ehos, Ehos.SignIn.Clients, :impl]) == Ehos.SignIn.ClientsImpl
      end

      # Read with compile_env!, so config/runtime.exs cannot change it: a value that differs at
      # boot stops the release.
      assert Clients.current() == ClientsMock
    end

    for {name, uri} <- [
          {"another address", "https://elsewhere.ehos.test/auth/ehos/callback"},
          {"the address with a query added", :with_query},
          {"no address", :none}
        ] do
      test "a redirect URI that is #{name} is refused on EHOS's page", context do
        extra =
          case unquote(uri) do
            :with_query -> %{"redirect_uri" => context.client.redirect_uri <> "?next=/"}
            :none -> %{"redirect_uri" => ""}
            uri -> %{"redirect_uri" => uri}
          end

        conn = context |> signed_in() |> authorize(context, extra)

        assert html_response(conn, 400) =~ ~s(data-refusal="invalid_redirect_uri")
        assert get_resp_header(conn, "location") == []
      end
    end
  end

  ## Requests EHOS refuses, sent back

  describe "a request EHOS refuses, sent back with an error" do
    for {name, extra, error} <- [
          {"without PKCE", %{"code_challenge" => nil, "code_challenge_method" => nil},
           "invalid_request"},
          {"with PKCE's plain method", %{"code_challenge_method" => "plain"}, "invalid_request"},
          {"without a nonce", %{"nonce" => nil}, "invalid_request"},
          {"without a state", %{"state" => nil}, "invalid_request"},
          {"without openid", %{"scope" => "email profile"}, "invalid_scope"},
          {"for the implicit flow", %{"response_type" => "id_token"},
           "unsupported_response_type"},
          {"with a request object", %{"request" => "eyJhbGciOiJub25lIn0.e30."},
           "request_not_supported"},
          {"with a request_uri", %{"request_uri" => "https://elsewhere.ehos.test/r"},
           "request_uri_not_supported"},
          # Refused by name whatever else it lacks: its nonce and PKCE may be inside the object.
          {"with a request object and no nonce or PKCE",
           %{
             "request" => "eyJhbGciOiJub25lIn0.e30.",
             "nonce" => nil,
             "code_challenge" => nil,
             "code_challenge_method" => nil
           }, "request_not_supported"},
          {"with a request_uri and no nonce",
           %{"request_uri" => "https://elsewhere.ehos.test/r", "nonce" => nil},
           "request_uri_not_supported"},
          {"with a JWT response mode", %{"response_mode" => "jwt"}, "invalid_request"},
          {"with prompt=none and another prompt", %{"prompt" => "none login"}, "invalid_request"}
        ] do
      test "a request #{name} is #{error}", context do
        extra =
          unquote(Macro.escape(extra)) |> Enum.reject(fn {_k, v} -> is_nil(v) end) |> Map.new()

        dropped =
          unquote(Macro.escape(extra))
          |> Enum.filter(fn {_k, v} -> is_nil(v) end)
          |> Enum.map(&elem(&1, 0))

        params = context |> request(extra) |> Map.drop(dropped)

        conn = get(signed_in(context), "/oauth/authorize?" <> URI.encode_query(params))
        {address, query} = returned(conn)

        assert address == context.client.redirect_uri
        assert query["error"] == unquote(error)
        assert query["iss"] == Credentials.issuer()
        refute Map.has_key?(query, "code")
        assert events("sign_in.authorize", :allowed) == []
      end
    end

    test "a nonce holding NUL is refused before it reaches sign-in", context do
      params = request(context, %{"nonce" => "a" <> <<0>> <> "b"})

      assert_error_sent 400, fn ->
        get(signed_in(context), "/oauth/authorize?" <> URI.encode_query(params))
      end

      refute Repo.exists?(Code)
    end

    test "every error_description holds only RFC 6749's characters", context do
      for extra <- [
            %{"scope" => "openid profile"},
            %{"code_challenge_method" => "plain"},
            %{"response_type" => "token"}
          ] do
        {_address, query} = context |> signed_in() |> authorize(context, extra) |> returned()
        description = query["error_description"] || ""
        assert description =~ ~r/\A[\x20-\x21\x23-\x5B\x5D-\x7E]*\z/
      end
    end
  end

  ## Nothing else reachable

  describe "the protocol's other endpoints" do
    for path <-
          ~w(/oauth/register /oauth/par /oauth/introspect /oauth/device_authorization
                   /oauth/bc-authorize /.well-known/openid-credential-issuer /.well-known/oauth-authorization-server) do
      test "#{path} answers nothing" do
        assert post(build_conn(), unquote(path)).status == 404
      end
    end

    test "the authorization endpoint does not answer a POST" do
      assert post(build_conn(), "/oauth/authorize").status == 404
    end
  end

  # The clients of sign-in are exactly `clients`, by client_id.
  defp mock_fetch(clients), do: stub(ClientsMock, :fetch, &Map.fetch(clients, &1))
end
