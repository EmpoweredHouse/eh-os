defmodule EhosWeb.StorableTextTest do
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Audit.Event
  alias Ehos.Repo
  alias EhosWeb.StorableText

  @moduletag evidence: "FM-21"
  # A refusal over the websocket logs a warning; the one test about it captures its own.
  @moduletag :capture_log

  # D-49: without the check, each of these reaches PostgreSQL, whose error ends the request, or the
  # page, before any refusal is recorded.

  defp administrator(conn) do
    person = person_fixture()
    bind_role(person, "ehos.administrator")
    log_in_person(conn, person)
  end

  defp rows, do: Repo.aggregate(Event, :count)

  # Answered 400, and by the check itself: a 400 alone would not show it, since phoenix_ecto answers
  # 400 to PostgreSQL's own refusal of a NUL too, raised in the middle of the decision. The request
  # is sent twice, once for each, which is harmless: refused, it reaches nothing.
  defp refused_over_http(request) do
    assert_error_sent 400, request
    assert_raise Plug.BadRequestError, StorableText.refused(), request
  end

  # The error a refused mount or patch leaves in the flash of the page it sends the browser to.
  defp flash(redirect, conn) do
    {:ok, conn} = follow_redirect(redirect, conn)
    Phoenix.Flash.get(conn.assigns.flash, :error)
  end

  # Every route, with each parameter of its path given a plain value.
  defp routes do
    for route <- Phoenix.Router.routes(EhosWeb.Router) do
      path =
        route.path
        |> String.split("/")
        |> Enum.map_join("/", &if(String.starts_with?(&1, ":"), do: "x", else: &1))

      {route, path}
    end
  end

  describe "Ehos.Text" do
    test "a string is storable when it is UTF-8 without a NUL" do
      assert Ehos.Text.storable?("month-closer ✓")
      refute Ehos.Text.storable?("a\0b")
      refute Ehos.Text.storable?(<<0xFF>>)
      refute Ehos.Text.storable?(%{"x" => "1"})
    end

    test "holds for strings of UTF-8 without a NUL, at any depth, and for what is not text" do
      assert Ehos.Text.all_storable?(%{"person" => %{"email" => "zoë@example.com", "n" => ["1"]}})
      assert Ehos.Text.all_storable?(%Plug.Upload{filename: "ledger.json", path: "/tmp/upload"})
      assert Ehos.Text.all_storable?(:not_mounted_at_router)
    end

    test "fails for a NUL, or bytes that are not UTF-8, in a key as in a value, at any depth" do
      for bad <- ["a\0b", <<?a, 0xFF, ?b>>],
          shape <- [
            & &1,
            &[&1],
            &%{&1 => "x"},
            &%{"x" => %{"y" => ["z", &1]}},
            &%Plug.Upload{filename: &1, path: "/tmp/upload"}
          ] do
        refute Ehos.Text.all_storable?(shape.(bad)), inspect(shape.(bad))
      end
    end
  end

  describe "a request over HTTP" do
    test "is answered 400 on every route when a parameter holds a NUL, before the route runs" do
      assert routes() != []

      for {route, path} <- routes() do
        request = fn ->
          dispatch(build_conn(), EhosWeb.Endpoint, route.verb, path <> "?text=a%00b")
        end

        # #168: sign-in's token, revocation and userinfo endpoints answer it in OAuth's JSON.
        if path in ["/oauth/token", "/oauth/revoke", "/oauth/userinfo"],
          do: assert(%{"error" => "invalid_request"} = json_response(request.(), 400)),
          else: refused_over_http(request)
      end
    end

    test "is answered 400 when a path segment holds a NUL or bytes that are not UTF-8",
         %{conn: conn} do
      conn = administrator(conn)
      before = rows()

      # Without the check, both reach the lookup of the application by its name.
      for segment <- ["a%00b", "a%FFb"] do
        refused_over_http(fn -> get(conn, "/applications/#{segment}") end)
      end

      assert rows() == before
    end

    test "is answered 400 when a posted address holds a NUL, and nothing is recorded",
         %{conn: conn} do
      person = person_fixture() |> set_password()
      before = rows()

      refused_over_http(fn ->
        post(conn, ~p"/people/log-in", %{
          "person" => %{"email" => person.email <> "\0", "password" => valid_person_password()}
        })
      end)

      assert rows() == before
    end

    test "is answered 400 when a key holds a NUL, as when a value does", %{conn: conn} do
      refused_over_http(fn ->
        post(conn, ~p"/people/log-in", %{"person" => %{"email\0" => "someone@example.com"}})
      end)
    end
  end

  describe "a LiveView" do
    test "mounts the check first in every live_session, as every live route is in one" do
      live_sessions =
        for %{metadata: %{phoenix_live_view: {_view, _action, _opts, live_session}}} = route <-
              Phoenix.Router.routes(EhosWeb.Router),
            do: {route.path, live_session}

      assert live_sessions != []

      for {path, live_session} <- live_sessions do
        assert match?(%{extra: %{on_mount: [%{id: {StorableText, :default}} | _]}}, live_session),
               "#{path} does not mount EhosWeb.StorableText first"
      end
    end

    test "is never a LiveComponent, whose events the check would not see" do
      {:ok, modules} = :application.get_key(:ehos, :modules)

      components =
        for module <- modules,
            Code.ensure_loaded?(module),
            function_exported?(module, :__live__, 0),
            module.__live__()[:kind] == :component,
            do: module

      assert components == []
    end

    test "mounted over the websocket with a NUL, or bytes that are not UTF-8, in its path is sent " <>
           "home before the application is looked up",
         %{conn: conn} do
      conn = administrator(conn)
      refused = StorableText.refused()

      # A live navigation joins the page over the websocket alone: the endpoint's plug never sees it.
      for segment <- ["a%00b", "a%FFb"] do
        {:ok, view, _html} = live(conn, ~p"/applications")
        before = rows()

        assert {:error, {:redirect, %{to: "/"}}} =
                 refused_redirect = live_redirect(view, to: "/applications/#{segment}")

        assert flash(refused_redirect, conn) == refused
        assert rows() == before
      end
    end

    test "refuses a patch whose parameters hold a NUL, and sends the page home", %{conn: conn} do
      conn = administrator(conn)
      {:ok, view, _html} = live(conn, ~p"/installation/audit")

      assert {:error, {:redirect, %{to: "/"}}} =
               refused_redirect = render_patch(view, "/installation/audit?text=a%00b")

      assert flash(refused_redirect, conn) == StorableText.refused()
    end

    test "does not handle an event that holds a NUL, says why, and records nothing",
         %{conn: conn} do
      conn = administrator(conn)

      # Each of these, handled, reaches PostgreSQL with the NUL: in a query's parameter, or in the
      # refusal's own row.
      events = [
        {~p"/people", "invite", %{"invitation" => %{"email" => "a\0b@example.com"}}},
        {~p"/account/roles", "create_agent", %{"agent" => %{"name" => "a\0b"}}},
        {~p"/bindings", "bind",
         %{"binding" => %{"principal_id" => "x", "roles" => ["a\0b"], "scope" => "platform"}}},
        {~p"/bindings", "unbind", %{"id" => "a\0b"}},
        {~p"/account/profile", "update_email", %{"person" => %{"email" => "a\0b@example.com"}}}
      ]

      for {path, event, params} <- events do
        {:ok, view, _html} = live(conn, path)
        before = rows()

        render_hook(view, event, params)

        assert has_element?(view, "#flash-error", StorableText.refused()), "#{path} #{event}"
        assert rows() == before, "#{path} #{event}"
      end
    end

    test "leaves a warning naming the page and who sent the event, and nothing it held",
         %{conn: conn} do
      person = person_fixture()
      bind_role(person, "ehos.administrator")
      {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/people")

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          render_hook(view, "invite", %{"invitation" => %{"email" => "secret\0@example.com"}})
        end)

      assert log =~ "Refused an event on EhosWeb.PeopleLive from person #{person.id}"
      refute log =~ "secret"
    end

    test "does not handle a sign-in link asked for with a NUL in the address", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/people/log-in")
      before = rows()

      render_hook(view, "submit_magic", %{"person" => %{"email" => "a\0b@example.com"}})

      assert has_element?(view, "#flash-error", StorableText.refused())
      assert rows() == before
    end
  end
end
