defmodule EhosWeb.SignIn.ListedAssistantTest do
  # D-214: an AI assistant's client the installation lists, by the URL of its Client ID Metadata
  # Document: the document's check on every fetch, the redirect, a URL not listed, and removing it.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import EhosWeb.PlainPage
  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AssistantClientsFixtures
  import Ehos.AuthorityFixtures
  import Hammox
  import Phoenix.LiveViewTest, only: [live: 2, element: 2, has_element?: 2, render: 1]

  alias Attesto.Secret
  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Repo
  alias Ehos.SignIn
  alias Ehos.SignIn.{AssistantClients, AssistantExchange, ClientDocumentMock, SettingsMock}
  alias Ehos.SignInSessions.RefreshToken

  @moduletag evidence: "D-214"

  @verifier String.duplicate("m", 43)
  # D-215: an ephemeral environment of this name, which the sign-ins consent for. This module's
  # tests run one at a time, and no other module names it.
  @environment "listed-assistant"
  @mcp "https://mcp.ehos.test/listed-assistant"
  @both "ehos.mcp.read ehos.mcp.write"
  @web "https://assistant.example/oauth/callback"
  @loopback "http://127.0.0.1/callback"

  setup do
    stub(SettingsMock, :mcp_inspector?, fn -> false end)
    stub(SettingsMock, :assistant_client_hosts, fn -> ["assistant.example"] end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    environment = environment_fixture(%{name: @environment})
    version = submit_manifest!(administrator)
    {:ok, _} = put_in_force(admin, version, environment)

    grace = person_fixture()
    bind_role(grace, "office.accountant", {:application, version.application_id, environment.id})

    %{grace: grace, admin: admin}
  end

  describe "a listed client" do
    test "signs a person in through a redirect its document lists, and gets an assistant token naming its URL",
         %{grace: grace} do
      client = listed_client_fixture()
      mock_document(client.url, [@web])

      body = signed_in(grace, client.url, @web)

      {:ok, claims} = Joken.peek_claims(body["access_token"])
      assert claims["client_id"] == client.url
      assert claims["aud"] == @mcp
      assert claims["scope"] == @both
      assert is_binary(body["refresh_token"])

      assert [%Event{outcome: :allowed, details: details}] =
               Repo.all(from e in Event, where: e.action == "sign_in.authorize")

      assert %{"client_id" => url, "scope" => @both, "loopback" => false} = details
      assert url == client.url
    end

    test "the consent page says an AI assistant asks, and a program on this computer for one marked so",
         %{grace: grace} do
      web = listed_client_fixture()
      mock_document(web.url, [@web])
      page = grace |> signed_in_for(web.url, @web) |> authorize(web.url, @web)
      assert html_response(page, 200) =~ "An AI assistant asks to sign in as you"

      computer = listed_client_fixture(on_computer: true)
      mock_document(computer.url, [@loopback])
      redirect = "http://127.0.0.1:5555/callback"
      page = grace |> signed_in_for(computer.url, redirect) |> authorize(computer.url, redirect)
      assert html_response(page, 200) =~ "A program on this computer asks to sign in as you"
    end

    test "is asked for the person's password, and the log-in page names it", %{grace: grace} do
      client = listed_client_fixture()
      mock_document(client.url, [@web])

      sent = build_conn() |> log_in_person(grace) |> authorize(client.url, @web)
      assert redirected_to(sent) == ~p"/people/log-in"

      lv = sent |> recycle() |> open_page(~p"/people/log-in")

      assert page_text(lv, "#assistant-sign-in-client") =~ client.url

      assert on_page?(
               lv,
               ~s(#log-out[href="/people/log-out?continue=sign-in"][data-method="delete"])
             )
    end

    test "a redirect its document does not list is refused on EHOS's page", %{grace: grace} do
      client = listed_client_fixture()
      mock_document(client.url, [@web])

      for redirect <- [@web <> "/", "https://assistant.example/OAuth/callback"] do
        conn = grace |> signed_in_for(client.url, redirect) |> authorize(client.url, redirect)
        assert html_response(conn, 400), redirect
      end
    end
  end

  describe "a program on the person's computer" do
    test "is admitted on any port when everything but the port equals a loopback redirect its document lists",
         %{grace: grace} do
      client = listed_client_fixture(on_computer: true)
      mock_document(client.url, [@loopback])

      for redirect <- ["http://127.0.0.1:5555/callback", "http://127.0.0.1:61000/callback"] do
        assert %{"access_token" => _token} = signed_in(grace, client.url, redirect)
      end

      assert [_, _] =
               Repo.all(
                 from e in Event,
                   where: e.action == "sign_in.authorize" and e.outcome == :allowed,
                   select: e.details["loopback"]
               )
               |> Enum.filter(& &1)
    end

    test "is refused for another path, another loopback address, and https where http is listed",
         %{grace: grace} do
      client = listed_client_fixture(on_computer: true)
      mock_document(client.url, [@loopback])

      for redirect <- [
            "http://127.0.0.1:5555/other",
            "http://[::1]:5555/callback",
            "https://127.0.0.1:5555/callback"
          ] do
        conn = grace |> signed_in_for(client.url, redirect) |> authorize(client.url, redirect)
        assert html_response(conn, 400) =~ "redirect", redirect
      end
    end

    test "a loopback redirect is refused for a URL not marked as a program on the person's computer",
         %{grace: grace} do
      client = listed_client_fixture()
      mock_document(client.url, [@loopback])
      redirect = "http://127.0.0.1:5555/callback"

      conn = grace |> signed_in_for(client.url, redirect) |> authorize(client.url, redirect)
      assert html_response(conn, 400) =~ "EHOS does not know the application"
    end
  end

  describe "a refused client document" do
    test "refuses the sign-in on its first fetch", %{grace: grace} do
      for redirect <- [
            "http://localhost/callback",
            "http://127.0.0.2/callback",
            "http://assistant.example/callback",
            "ftp://127.0.0.1/callback",
            "com.example.app:/callback",
            "https://user@assistant.example/callback",
            "https://assistant.example/callback#fragment"
          ] do
        client = listed_client_fixture(on_computer: true)
        mock_document(client.url, [redirect])

        conn = grace |> signed_in_for(client.url, redirect) |> authorize(client.url, redirect)
        assert html_response(conn, 400) =~ "EHOS does not know the application", redirect
      end

      assert length(refusals("client_document")) == 7
    end

    test "keeps only the redirects it allows: a program on the computer that also lists localhost signs in at 127.0.0.1",
         %{grace: grace} do
      # Claude Code's own document lists both.
      client = listed_client_fixture(on_computer: true)
      loopback = "http://127.0.0.1/callback"
      mock_document(client.url, ["http://localhost/callback", loopback])

      localhost = "http://localhost:49152/callback"
      conn = grace |> signed_in_for(client.url, localhost) |> authorize(client.url, localhost)
      assert html_response(conn, 400) =~ ~s(data-refusal="invalid_redirect_uri")

      assert %{"access_token" => _token} =
               signed_in(grace, client.url, "http://127.0.0.1:49152/callback")
    end

    test "whose client_id is not its URL, or that names a key it does not give, refuses the sign-in",
         %{grace: grace} do
      for document <- [
            &Map.put(&1, "client_id", "https://assistant.example/another"),
            # D-219: private_key_jwt needs keys at a jwks_uri; AssistantKeyTest has the rest.
            &Map.put(&1, "token_endpoint_auth_method", "private_key_jwt"),
            &Map.put(&1, "token_endpoint_auth_method", "tls_client_auth"),
            # The draft accepts no redirect URI where the grants need none; EHOS answered 500.
            &(&1 |> Map.delete("redirect_uris") |> Map.put("grant_types", ["client_credentials"]))
          ] do
        client = listed_client_fixture()
        mock_document(client.url, document.(document(client.url, [@web])))

        conn = grace |> signed_in_for(client.url, @web) |> authorize(client.url, @web)
        assert html_response(conn, 400) =~ "EHOS does not know the application"
      end

      assert length(refusals("client_document")) == 4
    end

    test "after it changed, refuses new sign-ins and refreshes once this node fetches it again",
         %{grace: grace} do
      client = listed_client_fixture(on_computer: true)
      mock_document(client.url, [@loopback], :timer.minutes(1))
      redirect = "http://127.0.0.1:5555/callback"
      %{"refresh_token" => refresh_token} = signed_in(grace, client.url, redirect)

      # Within the minute it may be kept, the node asks nothing.
      assert %{"refresh_token" => refresh_token} =
               refresh(client.url, refresh_token) |> json_response(200)

      # The node's own time, by which it keeps a document, two minutes on.
      later = Ehos.ClockImpl.monotonic_ms() + :timer.minutes(2)
      stub(Ehos.ClockMock, :monotonic_ms, fn -> later end)
      mock_document(client.url, ["http://localhost/callback"])

      assert %{"error" => "invalid_client"} =
               refresh(client.url, refresh_token) |> json_response(401)

      conn = grace |> signed_in_for(client.url, redirect) |> authorize(client.url, redirect)
      assert html_response(conn, 400) =~ "EHOS does not know the application"
    end

    test "a document that cannot be fetched refuses the sign-in", %{grace: grace} do
      client = listed_client_fixture()
      stub(ClientDocumentMock, :fetch, fn _url, _opts -> {:error, :unreachable} end)

      conn = grace |> signed_in_for(client.url, @web) |> authorize(client.url, @web)
      assert html_response(conn, 400) =~ "EHOS does not know the application"
    end
  end

  describe "a URL not listed" do
    test "is refused without a fetch, and recorded under one key whatever the URL, cut short" do
      Ehos.RateLimits.stub_hits()
      expect(ClientDocumentMock, :fetch, 0, fn _url, _opts -> {:error, :unreachable} end)
      url = "https://assistant.example/" <> String.duplicate("a", 300)

      conn = build_conn() |> authorize(url, @web)
      assert html_response(conn, 400) =~ "EHOS does not know the application"

      assert token(%{"grant_type" => "authorization_code", "client_id" => url, "code" => "c"})
             |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "EHOS does not accept this client now"
             }

      assert [%Event{details: %{"client_id" => recorded}}] = refusals("unlisted_client")
      assert recorded == Ehos.Audit.given(url)
      assert_received {:hit, "sign_in.authorize_refused_in_decision:unlisted_client", _, 60, 1}
    end

    test "is not recorded past D-145's bound" do
      Ehos.RateLimits.stub_hits(%{
        "sign_in.authorize_refused_in_decision:unlisted_client" => {:deny, 1_000}
      })

      conn = build_conn() |> authorize(unique_url(), @web)
      assert html_response(conn, 400) =~ "EHOS does not know the application"
      assert refusals("unlisted_client") == []
    end
  end

  describe "removing a URL" do
    test "ends its refresh tokens, and refuses its next exchange and its view",
         %{grace: grace, admin: admin} do
      client = listed_client_fixture()
      mock_document(client.url, [@web])
      body = signed_in(grace, client.url, @web)
      assert {:ok, _view} = AssistantExchange.view(%{"subject_token" => body["access_token"]})

      assert {:ok, _removed} = AssistantClients.remove(admin, client.id)

      refute Repo.get(RefreshToken, Secret.hash(body["refresh_token"]))

      assert %{"error" => "invalid_client"} =
               refresh(client.url, body["refresh_token"]) |> json_response(401)

      assert AssistantExchange.view(%{"subject_token" => body["access_token"]}) ==
               {:error, :invalid_grant}

      assert AssistantExchange.exchange(%{
               "subject_token" => body["access_token"],
               "resource" => "https://anything.listed-assistant.ehos.test"
             }) == {:error, :invalid_grant}
    end

    test "a code issued before it was removed is not exchanged", %{grace: grace, admin: admin} do
      client = listed_client_fixture()
      mock_document(client.url, [@web])
      code = code(grace, client.url, @web)

      assert {:ok, _removed} = AssistantClients.remove(admin, client.id)

      assert %{"error" => "invalid_client"} =
               exchange(code, client.url, @web) |> json_response(401)

      # Listing the URL again brings no code of before back: the removal cut them off.
      assert {:ok, _listed} = AssistantClients.add(admin, %{"url" => client.url})

      assert %{"error" => "invalid_grant"} =
               exchange(code, client.url, @web) |> json_response(400)
    end

    test "a password changed ends its sign-ins", %{grace: grace} do
      client = listed_client_fixture()
      mock_document(client.url, [@web])
      %{"refresh_token" => refresh_token} = signed_in(grace, client.url, @web)

      {:ok, _} =
        Ehos.Accounts.update_person_password(Scope.for_person(grace), %{
          password: "a new password!"
        })

      assert %{"error" => "invalid_grant"} =
               refresh(client.url, refresh_token) |> json_response(400)
    end
  end

  test "discovery says that a client may be the URL of its document" do
    assert SignIn.discovery()["client_id_metadata_document_supported"] == true
  end

  ## Helpers

  defp authorize(conn, client_id, redirect),
    do: get(conn, "/oauth/authorize?" <> request(client_id, redirect))

  defp request(client_id, redirect) do
    challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

    URI.encode_query(%{
      "response_type" => "code",
      "client_id" => client_id,
      "redirect_uri" => redirect,
      "scope" => @both,
      "state" => "the-state",
      "code_challenge" => challenge,
      "code_challenge_method" => "S256",
      "resource" => @mcp
    })
  end

  # A browser where `person` has just typed their password for this request, as
  # EhosWeb.PersonAuth marks a log-in by password made for a sign-in in progress.
  defp signed_in_for(person, client_id, redirect) do
    build_conn()
    |> log_in_person(person)
    |> put_session(:signed_in_for, %{
      "client_id" => client_id,
      "request" => EhosWeb.PersonAuth.request_digest(request(client_id, redirect)),
      "at" => System.os_time(:second),
      "at_us" => System.os_time(:microsecond)
    })
  end

  # The person's answer on the consent page, write, and the request made again with it.
  defp code(person, client_id, redirect) do
    shown = person |> signed_in_for(client_id, redirect) |> authorize(client_id, redirect)
    %{"mark" => %{"request" => request}} = get_session(shown, :consent_for)

    answered =
      shown
      |> recycle()
      |> post("/oauth/authorize/consent", %{"answer" => "write", "request" => request})

    "/oauth/authorize/continue?" <> query = redirected_to(answered, 303)
    url = answered |> recycle() |> get("/oauth/authorize?" <> query) |> redirected_to(302)
    %{"code" => code} = url |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
    code
  end

  defp signed_in(person, client_id, redirect) do
    person
    |> code(client_id, redirect)
    |> exchange(client_id, redirect)
    |> json_response(200)
  end

  defp token(params) do
    build_conn()
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post("/oauth/token", URI.encode_query(params))
  end

  defp exchange(code, client_id, redirect) do
    token(%{
      "grant_type" => "authorization_code",
      "client_id" => client_id,
      "code" => code,
      "redirect_uri" => redirect,
      "code_verifier" => @verifier
    })
  end

  defp refresh(client_id, refresh_token) do
    token(%{
      "grant_type" => "refresh_token",
      "client_id" => client_id,
      "refresh_token" => refresh_token
    })
  end

  defp refusals(reason) do
    Repo.all(
      from e in Event,
        where: e.action == "sign_in.authorize" and e.outcome == :refused and e.reason == ^reason
    )
  end

  defp document(url, redirect_uris),
    do: %{"client_id" => url, "redirect_uris" => redirect_uris, "client_name" => "An assistant"}

  defp mock_document(url, redirect_uris, kept_ms \\ :timer.hours(1))

  defp mock_document(url, %{} = document, kept_ms),
    do: stub(ClientDocumentMock, :fetch, fn ^url, _opts -> {:ok, document, kept_ms} end)

  defp mock_document(url, redirect_uris, kept_ms),
    do: mock_document(url, document(url, redirect_uris), kept_ms)
end
