defmodule EhosWeb.SecondFactorRequirementTest do
  # D-257 (#2952): while a second factor is required of everyone, a person with none gets only the
  # page that adds one: every other console page sends them there, and a sign-in goes there. Before
  # the day, a sign-in reminds them there and lets them go on. An open console page of a session
  # without a second factor closes at the day, and a terminal's sign-in from before it is refused at
  # its next renewal.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.SecondFactorFixtures
  import Hammox

  alias Ehos.Accounts
  alias Ehos.Accounts.{Factors, Person, Scope}
  alias Ehos.Repo

  @moduletag evidence: "D-257"

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    person = person_fixture() |> set_password()
    {:bound, _binding} = Ehos.Authority.bind_member(person)
    %{administrator: administrator, person: person}
  end

  describe "from the day" do
    setup c do
      :ok = Accounts.put_second_factor_requirement!(today(), c.administrator)
      :ok
    end

    test "a sign-in with a password and no factor goes to the page that adds one", c do
      conn = log_in(build_conn(), c.person)

      assert redirected_to(conn) == ~p"/account/second-factor"
      assert get_session(conn, :after_second_factor) == ~p"/"
    end

    test "every other console page sends the session to the page that adds a factor", c do
      conn = log_in(build_conn(), c.person)

      for path <- [~p"/account/roles", ~p"/account/profile", ~p"/applications"] do
        assert conn |> recycle() |> get(path) |> redirected_to() == ~p"/account/second-factor",
               path
      end

      assert {:error, {:redirect, %{to: "/account/second-factor"}}} =
               live(recycle(conn), ~p"/account/roles")
    end

    test "the page that adds a factor opens bare, and says the requirement", c do
      conn = log_in(build_conn(), c.person)
      {:ok, view, _html} = live(recycle(conn), ~p"/account/second-factor")

      assert has_element?(view, "#second-factor-required", "since")
      assert has_element?(view, "#mailbox-needed")
      assert has_element?(view, "#log-out")
      refute has_element?(view, "#second-factor-later")
    end

    test "once the person adds a factor there, the session opens the console", c do
      conn = log_in(build_conn(), c.person)
      keep = get_session(conn, :person_token)
      person = Accounts.get_person_to_add_second_factor(keep)
      token = second_factor_link(person, keep)
      secret = Accounts.SecondFactor.new_app_secret()

      assert {:ok, _added} =
               Accounts.add_own_phone(
                 Scope.for_person(person),
                 {secret, "Phone", app_code(secret)},
                 {:link, token},
                 keep
               )

      assert conn |> recycle() |> get(~p"/account/roles") |> html_response(200)
    end

    # #2943: under the requirement, the mailed link is the way back in. It works in the session
    # that asked for it, and in no other session.
    test "the mailed link adds the first phone in the session that asked for it, and in no other",
         c do
      conn = log_in(build_conn(), c.person)
      {:ok, view, _html} = live(recycle(conn), ~p"/account/second-factor")
      path = mailed_link_path(view)

      {:ok, elsewhere, _html} = live(log_in(build_conn(), c.person) |> recycle(), path)
      assert has_element?(elsewhere, "#mailbox-needed #link-another-session")

      {:ok, view, _html} = live(recycle(conn), path)
      refute has_element?(view, "#mailbox-needed")
      view |> element("#start-phone") |> render_click()
      secret = phone_secret(view)

      view
      |> form("#phone_form", phone: %{name: "Phone", code: app_code(secret)})
      |> render_submit()

      assert conn |> recycle() |> get(~p"/account/roles") |> html_response(200)
    end

    test "after a new sign-in in the browser, the link asked for before is refused and a new one works",
         c do
      conn = log_in(build_conn(), c.person)
      {:ok, view, _html} = live(recycle(conn), ~p"/account/second-factor")
      before = mailed_link_path(view)

      conn = conn |> recycle() |> log_in(c.person)
      {:ok, view, _html} = live(recycle(conn), before)
      assert has_element?(view, "#mailbox-needed #link-another-session")

      {:ok, view, _html} = live(recycle(conn), mailed_link_path(view))
      refute has_element?(view, "#mailbox-needed")
      assert has_element?(view, "#start-phone")
    end

    test "a session that gave a second factor opens the console", c do
      _factor = second_factor_fixture(c.person)
      token = session_token_with(c.person, {:password, :totp})

      conn = build_conn() |> init_test_session(%{}) |> put_session(:person_token, token)

      assert conn |> get(~p"/account/roles") |> html_response(200)
    end

    test "a terminal's sign-in without a second factor is refused at its renewal", c do
      %{token: refresh_token} = terminal_sign_in_fixture(c.person)

      assert refresh(refresh_token) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" =>
                 "a second factor is required; add one in the console, then sign in again"
             }
    end

    test "a terminal's sign-in with a second factor is renewed", c do
      _factor = second_factor_fixture(c.person)
      factors = %Factors{first: :password, second: :totp, second_at: DateTime.utc_now()}
      %{token: refresh_token} = terminal_sign_in_fixture(c.person, factors: factors)

      assert %{"access_token" => _} = refresh(refresh_token) |> json_response(200)
    end
  end

  describe "a page open when the requirement changes" do
    test "closes at once when the day set while it is open is today", c do
      conn = log_in(build_conn(), c.person)
      {:ok, view, _html} = live(recycle(conn), ~p"/account/roles")

      :ok = Accounts.put_second_factor_requirement!(today(), c.administrator)
      send(view.pid, {Ehos.RequiredSecondFactor, :changed})

      assert_redirect(view, ~p"/account/second-factor")
    end

    # EHOS's nodes form no cluster, so a change made on another replica is not told to this page:
    # a page of a session with one factor reads its end again within 5 minutes, and keeps one
    # check however often the requirement changes.
    test "of a session with one factor reads its end within 5 minutes, with one check pending",
         c do
      conn = log_in(build_conn(), c.person)
      {:ok, view, _html} = live(recycle(conn), ~p"/account/roles")
      first = pending_check(view)

      assert Process.read_timer(first) <= 5 * 60 * 1000

      send(view.pid, {Ehos.RequiredSecondFactor, :changed})
      second = pending_check(view)

      assert second != first
      assert Process.read_timer(first) == false
      assert Process.read_timer(second) <= 5 * 60 * 1000
    end

    test "the page that adds a factor goes to the log-in page once its session is signed out",
         c do
      :ok = Accounts.put_second_factor_requirement!(today(), c.administrator)
      conn = log_in(build_conn(), c.person)
      token = get_session(conn, :person_token)
      {:ok, view, _html} = live(recycle(conn), ~p"/account/second-factor")

      :ok = Accounts.delete_person_session_token(token)
      send(view.pid, {EhosWeb.PersonAuth, :session_end, token})

      assert_redirect(view, ~p"/people/log-in")
    end
  end

  describe "a remembered sign-in from the day" do
    test "opens the page that adds a factor from its cookie alone", c do
      :ok = Accounts.put_second_factor_requirement!(today(), c.administrator)

      signed_in =
        post(build_conn(), ~p"/people/log-in", %{
          "person" => %{
            "email" => c.person.email,
            "password" => valid_person_password(),
            "remember_me" => "true"
          }
        })

      %{value: cookie} = signed_in.resp_cookies["_ehos_web_person_remember_me"]
      conn = put_req_cookie(build_conn(), "_ehos_web_person_remember_me", cookie)

      assert {:ok, view, _html} = live(conn, ~p"/account/second-factor")
      assert has_element?(view, "#second-factor-required", "since")
    end
  end

  describe "before the day" do
    setup c do
      :ok = Accounts.put_second_factor_requirement!(Date.add(today(), 7), c.administrator)
      :ok
    end

    test "a sign-in with no factor shows the page that adds one, and the person can go on", c do
      conn = log_in(build_conn(), c.person)
      assert redirected_to(conn) == ~p"/account/second-factor"

      {:ok, view, _html} = live(recycle(conn), ~p"/account/second-factor")

      assert has_element?(view, "#second-factor-required", "Add one now, or before that day")
      assert has_element?(view, ~s(#second-factor-later[href="/"]))
      assert conn |> recycle() |> get(~p"/account/roles") |> html_response(200)
    end

    test "a terminal's sign-in without a second factor is still renewed", c do
      %{token: refresh_token} = terminal_sign_in_fixture(c.person)

      assert %{"access_token" => _} = refresh(refresh_token) |> json_response(200)
    end

    test "an open console page of a session without a second factor closes at the day", c do
      conn = log_in(build_conn(), c.person)
      token = get_session(conn, :person_token)
      {:ok, view, _html} = live(recycle(conn), ~p"/account/roles")

      now = DateTime.add(DateTime.utc_now(), 8 * 86_400)
      stub(Ehos.ClockMock, :utc_now, fn -> now end)
      send(view.pid, {EhosWeb.PersonAuth, :session_end, token})

      assert_redirect(view, ~p"/account/second-factor")
    end
  end

  # #2961: after the last Enterprise license that named the feature ended, a person whose account
  # was made after that end is not covered.
  describe "from the day, for a person who joined after the license ended" do
    # The day before the end, which came before the person's account was made: neither depends on
    # how long the setup took, nor on the hour of the run.
    setup c do
      :ok = Accounts.put_second_factor_requirement!(Date.add(today(), -1), c.administrator)
      now = DateTime.utc_now()
      :ok = Accounts.put_second_factor_cover!(DateTime.add(now, -60), now)
      joined = DateTime.truncate(now, :second)

      {1, _rows} =
        Repo.update_all(from(p in Person, where: p.id == ^c.person.id),
          set: [inserted_at: joined]
        )

      :ok
    end

    test "a sign-in with no factor goes where it was going", c do
      conn = log_in(build_conn(), c.person)

      assert redirected_to(conn) == ~p"/"
      assert conn |> recycle() |> get(~p"/account/roles") |> html_response(200)
    end

    test "a terminal's sign-in without a second factor is renewed", c do
      %{token: refresh_token} = terminal_sign_in_fixture(c.person)

      assert %{"access_token" => _} = refresh(refresh_token) |> json_response(200)
    end
  end

  test "with no requirement, a sign-in with no factor goes where it was going", c do
    conn = log_in(build_conn(), c.person)

    assert redirected_to(conn) == ~p"/"
    assert get_session(conn, :after_second_factor) == nil
  end

  # #2943: a sign-in again over a session that opens the console keeps its sign-in, and so the
  # link it asked for, as after the 10 minutes of a recent sign-in.
  test "with no requirement, the link works after a sign-in again in the browser that asked", c do
    conn = log_in(build_conn(), c.person)
    {:ok, view, _html} = live(recycle(conn), ~p"/account/second-factor")
    path = mailed_link_path(view)

    conn = conn |> recycle() |> log_in(c.person)
    {:ok, view, _html} = live(recycle(conn), path)

    refute has_element?(view, "#mailbox-needed")
    assert has_element?(view, "#start-phone")
  end

  ## Helpers

  # The check of its session's end that the page `view` has pending: its process keeps the timer.
  defp pending_check(view) do
    _rendered = render(view)
    {:dictionary, dictionary} = Process.info(view.pid, :dictionary)
    {_key, check} = List.keyfind(dictionary, {EhosWeb.PersonAuth, :session_check}, 0)
    check
  end

  defp today, do: Date.utc_today()

  defp log_in(conn, person) do
    post(conn, ~p"/people/log-in", %{
      "person" => %{"email" => person.email, "password" => valid_person_password()}
    })
  end

  # The page mails the link, and the test reads its path from the mail.
  defp mailed_link_path(view) do
    view |> element("#mail-link") |> render_click()
    assert_received {:email, %Swoosh.Email{text_body: body}}

    [path] =
      Regex.run(~r{#{Regex.escape(EhosWeb.Endpoint.url())}(/account/second-factor/\S+)}, body,
        capture: :all_but_first
      )

    path
  end

  defp phone_secret(view) do
    view
    |> element("#phone-key")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.replace(" ", "")
    |> Base.decode32!(padding: false)
  end

  defp refresh(refresh_token) do
    build_conn()
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(
      "/oauth/token",
      URI.encode_query(%{
        "grant_type" => "refresh_token",
        "client_id" => "ehosctl",
        "refresh_token" => refresh_token
      })
    )
  end
end
