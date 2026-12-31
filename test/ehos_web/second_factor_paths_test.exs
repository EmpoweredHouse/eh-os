defmodule EhosWeb.SecondFactorPathsTest do
  # D-257: every way in asks a person who has a second factor for it, before any session exists:
  # a password, the page that asks a signed-in person to sign in again, a sign-in link, a reset
  # link, an invitation link, and the sign-in of an application, a terminal and an assistant. Each
  # path is shown twice: refused without the code, and signed in with it.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import EhosWeb.PlainPage
  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AssistantClientsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.SecondFactorFixtures
  import Hammox

  alias Ehos.Accounts
  alias Ehos.Accounts.{Factors, PersonToken, Scope}
  alias Ehos.Accounts.SecondFactor.WrongCodes
  alias Ehos.Audit.Event
  alias Ehos.Repo
  alias Ehos.SignIn.{Client, ClientDocumentMock, ClientsMock, SettingsMock}

  @moduletag evidence: "D-257"

  @verifier String.duplicate("q", 43)
  # D-215: an ephemeral environment of this name, which the assistant's sign-in consents for; no
  # other module names it.
  @environment "second-factor-paths"

  setup do
    person = person_fixture() |> set_password()
    %{secret: secret, recovery_codes: recovery_codes} = second_factor_fixture(person)
    %{person: person, secret: secret, recovery_codes: recovery_codes}
  end

  describe "a password on the log-in page" do
    test "leaves only a mark, and the question starts the session", c do
      asked = post_password(build_conn(), c.person)

      assert redirected_to(asked) == ~p"/people/second-factor"
      refute get_session(asked, :person_token)

      lv = asked |> recycle() |> open_page(~p"/people/second-factor")
      assert on_page?(lv, "#second_factor_form input[name='person[code]']")
      refute on_page?(lv, "#second-factor-new-password")

      signed_in = answer(asked, app_code(c.secret))

      assert redirected_to(signed_in) == ~p"/"
      assert factors(signed_in) == {:password, :totp}
    end

    test "is refused with a wrong code, and starts nothing", c do
      refused =
        c.person |> then(&post_password(build_conn(), &1)) |> answer(wrong_app_code(c.secret))

      assert redirected_to(refused) == ~p"/people/second-factor"
      refute get_session(refused, :person_token)
      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~ "The code is not correct"
    end

    test "is signed in with a recovery code instead of the code", c do
      signed_in = build_conn() |> post_password(c.person) |> answer(hd(c.recovery_codes))

      assert factors(signed_in) == {:password, :recovery_code}
    end

    # D-261: the page names the first person, so it answers for no other sign-in, by code or passkey.
    test "on a page left open while another person signed in, answers for nobody", c do
      other = person_fixture() |> set_password()
      %{secret: secret} = second_factor_fixture(other)
      passkey = passkey_fixture(other)

      # So that the page left open holds the fields of a passkey too.
      _passkey = passkey_fixture(c.person)
      first = post_password(build_conn(), c.person)
      left_open = first |> recycle() |> open_page(~p"/people/second-factor")
      second = first |> recycle() |> post_password(other)
      left_open = %{left_open | conn: second}

      for fields <- [
            %{"person[code]" => app_code(secret)},
            for({name, value} <- passkey_answer(passkey, other), into: %{}) do
              {"person[passkey][#{name}]", value}
            end
          ] do
        refused = submit(left_open, "#second_factor_form", fields)

        assert redirected_to(refused) == ~p"/people/second-factor"
        refute get_session(refused, :person_token)
        assert Phoenix.Flash.get(refused.assigns.flash, :error) =~ "Another sign-in started"
      end

      old = %{"for" => "second_factor", "attempt" => attempt(first)}
      assert second |> passkey_options(old) |> json_response(404) == %{}

      # The page opened again is for the sign-in that waits, whose code nothing used up.
      signed_in =
        second
        |> recycle()
        |> open_page(~p"/people/second-factor")
        |> submit("#second_factor_form", %{"person[code]" => app_code(secret)})

      assert factors(signed_in) == {:password, :totp}
    end

    test "with nobody's mark, the question sends the browser to the log-in page" do
      assert build_conn() |> get(~p"/people/second-factor") |> redirected_to() ==
               ~p"/people/log-in"

      refused = answer(build_conn(), "123456")
      assert redirected_to(refused) == ~p"/people/log-in"
      refute get_session(refused, :person_token)
    end
  end

  describe "the page that asks a signed-in person to sign in again" do
    test "asks for the code too, and keeps the person's session until then", c do
      conn = log_in_person(build_conn(), c.person)
      before = get_session(conn, :person_token)

      asked =
        post(conn, ~p"/people/log-in", %{
          "from" => "reauthenticate",
          "person" => %{"email" => c.person.email, "password" => valid_person_password()}
        })

      assert redirected_to(asked) == ~p"/people/second-factor"
      assert get_session(asked, :person_token) == before

      signed_in = answer(asked, app_code(c.secret))
      assert get_session(signed_in, :person_token) != before
      assert factors(signed_in) == {:password, :totp}
    end
  end

  describe "a sign-in link" do
    test "asks for the code on its page, and is used only once the code is accepted", c do
      {token, _hashed} = generate_person_magic_link_token(c.person)

      lv = open_page(build_conn(), ~p"/people/log-in/#{token}")
      assert on_page?(lv, "#login_form #login_code")

      refused = post(build_conn(), ~p"/people/log-in", %{"person" => %{"token" => token}})
      assert redirected_to(refused) == ~p"/people/log-in/#{token}"
      refute get_session(refused, :person_token)
      assert Accounts.get_person_by_magic_link_token(token)

      signed_in =
        post(build_conn(), ~p"/people/log-in", %{
          "person" => %{"token" => token, "code" => app_code(c.secret)}
        })

      assert factors(signed_in) == {:mailbox, :totp}
      refute Accounts.get_person_by_magic_link_token(token)
    end
  end

  describe "a reset link" do
    test "sets the new password only with the code", c do
      token = reset_token(c.person)
      new = %{"password" => "a new password!", "password_confirmation" => "a new password!"}

      lv = open_page(build_conn(), ~p"/people/log-in/#{token}")
      assert on_page?(lv, "#invitation_form #invitation_code")

      refused = post_link(token, "reset", Map.put(new, "code", wrong_app_code(c.secret)))
      assert redirected_to(refused) == ~p"/people/log-in/#{token}"
      refute get_session(refused, :person_token)
      assert Accounts.get_person_by_email_and_password(c.person.email, valid_person_password())

      signed_in = post_link(token, "reset", Map.put(new, "code", app_code(c.secret)))
      assert factors(signed_in) == {:mailbox, :totp}
      assert Accounts.get_person_by_email_and_password(c.person.email, "a new password!")
    end
  end

  describe "an invitation link" do
    test "with a password, signs in only with the code" do
      c = invited_with_second_factor()
      token = invitation_token(c.person)
      new = %{"password" => "a new password!", "password_confirmation" => "a new password!"}

      refused = post_link(token, "joined", new)
      assert redirected_to(refused) == ~p"/people/log-in/#{token}"
      refute get_session(refused, :person_token)

      signed_in = post_link(token, "joined", Map.put(new, "code", app_code(c.secret)))
      assert factors(signed_in) == {:mailbox, :totp}
    end

    test "without a password, signs in only with the code, and its page hides that choice" do
      c = invited_with_second_factor()
      _ = Ehos.Authority.bind_member(c.person)
      token = invitation_token(c.person)

      lv = open_page(build_conn(), ~p"/people/log-in/#{token}")
      refute on_page?(lv, "#without_password")

      refused = post_link(token, "joined_without_password", %{})
      assert redirected_to(refused) == ~p"/people/log-in/#{token}"
      refute get_session(refused, :person_token)

      signed_in = post_link(token, "joined_without_password", %{"code" => app_code(c.secret)})
      assert factors(signed_in) == {:mailbox, :totp}
    end
  end

  describe "the sign-in of" do
    test "an application returns to it after the code", c do
      client = %Client{
        client_id: "office/production",
        redirect_uri: "https://office.production.ehos.test/auth/ehos/callback",
        post_logout_redirect_uri: "https://office.production.ehos.test/",
        jwks: %{"keys" => []},
        own: "office/production",
        resources: %{}
      }

      stub(ClientsMock, :fetch, &Map.fetch(%{client.client_id => client}, &1))

      sent = authorize(build_conn(), client.client_id, client.redirect_uri, "openid")
      assert redirected_to(sent) == ~p"/people/log-in"
      return_to = get_session(sent, :person_return_to)

      asked = sent |> recycle() |> post_password(c.person)
      assert redirected_to(asked) == ~p"/people/second-factor"

      signed_in = answer(asked, app_code(c.secret))
      assert redirected_to(signed_in) == return_to
      assert factors(signed_in) == {:password, :totp}
    end

    test "a terminal counts the password with its code, typed for its request", c do
      # D-131: someone who uses the console and the terminal was let in.
      _ = Ehos.Authority.bind_member(c.person)
      stub(ClientsMock, :fetch, fn _client_id -> :error end)

      sent = authorize(build_conn(), "ehosctl", "http://127.0.0.1:53682/callback", "openid")
      assert redirected_to(sent) == ~p"/people/log-in"

      asked = sent |> recycle() |> post_password(c.person)
      refute get_session(asked, :signed_in_for)

      signed_in = answer(asked, app_code(c.secret))
      assert %{"client_id" => "ehosctl"} = get_session(signed_in, :signed_in_for)
      assert factors(signed_in) == {:password, :totp}

      returned =
        signed_in
        |> recycle()
        |> authorize("ehosctl", "http://127.0.0.1:53682/callback", "openid")

      assert %{"code" => _code} =
               returned
               |> redirected_to(302)
               |> URI.parse()
               |> Map.fetch!(:query)
               |> URI.decode_query()
    end

    test "an assistant counts the password with its code, typed for its request", c do
      stub(SettingsMock, :mcp_inspector?, fn -> false end)
      stub(SettingsMock, :assistant_client_hosts, fn -> ["assistant.example"] end)
      client = listed_client_fixture()
      redirect = "https://assistant.example/oauth/callback"
      document = %{"client_id" => client.url, "redirect_uris" => [redirect], "client_name" => "A"}
      stub(ClientDocumentMock, :fetch, fn _url, _opts -> {:ok, document, :timer.hours(1)} end)

      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      environment = environment_fixture(%{name: @environment})
      version = submit_manifest!(administrator)
      {:ok, _} = put_in_force(Scope.for_person(administrator), version, environment)

      sent =
        authorize(build_conn(), client.url, redirect, "ehos.mcp.read ehos.mcp.write",
          resource: "https://mcp.ehos.test/#{@environment}"
        )

      assert redirected_to(sent) == ~p"/people/log-in"

      asked = sent |> recycle() |> post_password(c.person)
      refute get_session(asked, :signed_in_for)

      signed_in = answer(asked, app_code(c.secret))
      assert get_session(signed_in, :signed_in_for)["client_id"] == client.url
      assert factors(signed_in) == {:password, :totp}
    end
  end

  describe "the question's refusals" do
    test "after more than 10 wrong codes, asks for a new password with the code", c do
      wrong_codes(c.person, 11)
      asked = post_password(build_conn(), c.person)

      lv = asked |> recycle() |> open_page(~p"/people/second-factor")
      assert on_page?(lv, "#second-factor-new-password")

      code = app_code(c.secret)
      refused = answer(asked, code)
      assert redirected_to(refused) == ~p"/people/second-factor"
      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~ "Set a new password"

      new = %{"password" => "a new password!", "password_confirmation" => "a new password!"}
      signed_in = answer(asked, code, new)
      assert factors(signed_in) == {:password, :totp}
      assert Accounts.get_person_by_email_and_password(c.person.email, "a new password!")
    end

    test "a refused new password comes back beside its field, and the code stays good", c do
      wrong_codes(c.person, 11)
      code = app_code(c.secret)

      page =
        build_conn()
        |> post_password(c.person)
        |> recycle()
        |> open_page(~p"/people/second-factor")

      typed =
        &%{
          "person[code]" => code,
          "person[password]" => &1,
          "person[password_confirmation]" => &1
        }

      refused = page |> submit("#second_factor_form", typed.("short")) |> page(422)
      assert on_page?(refused, "#person_password-errors")

      signed_in = submit(refused, "#second_factor_form", typed.("a new password!"))
      assert factors(signed_in) == {:password, :totp}
    end

    test "after 100 wrong codes in a row, says to use a recovery code", c do
      wrong_codes(c.person, 100)
      new = %{"password" => "a new password!", "password_confirmation" => "a new password!"}
      refused = build_conn() |> post_password(c.person) |> answer(app_code(c.secret), new)

      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~ "Enter a recovery code"
    end

    test "past the limit, says when to try again", c do
      key = "accounts:second_factor:totp:#{c.person.id}:password"
      Ehos.RateLimits.stub_hits(%{key => {:deny, 90_000}})
      refused = build_conn() |> post_password(c.person) |> answer(app_code(c.secret))

      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~ "Try again in 2 minutes"
    end

    test "a sign-in of a client begun after the password does not count it", c do
      stub(ClientsMock, :fetch, fn _client_id -> :error end)
      asked = post_password(build_conn(), c.person)

      begun =
        asked |> recycle() |> authorize("ehosctl", "http://127.0.0.1:53682/callback", "openid")

      assert redirected_to(begun) == ~p"/people/log-in"

      signed_in = answer(begun, app_code(c.secret))
      assert factors(signed_in) == {:password, :totp}
      refute get_session(signed_in, :signed_in_for)
    end
  end

  describe "a passkey" do
    setup c do
      %{passkey: passkey_fixture(c.person)}
    end

    test "alone, on the log-in page, is both factors", c do
      lv = open_page(build_conn(), ~p"/people/log-in")
      assert on_page?(lv, "#login_form_passkey #passkey-sign-in")

      signed_in = post_passkey(build_conn(), passkey_answer(c.passkey, nil))

      assert redirected_to(signed_in) == ~p"/"
      assert factors(signed_in) == {:passkey, :passkey}
    end

    # #2904, #3084: the passkey asks with two buttons, as the password does, whether the session
    # outlives the browser; the button the person clicks writes its answer into the form.
    test "alone, asks with its own two buttons whether the person stays signed in" do
      lv = open_page(build_conn(), ~p"/people/log-in")

      assert on_page?(lv, "#login_form_passkey #passkey-sign-in[data-passkey-remember-me=true]")

      assert on_page?(
               lv,
               "#login_form_passkey #passkey-sign-in-once[data-passkey-remember-me=false]"
             )

      assert on_page?(
               lv,
               "#login_form_passkey input#passkey-sign-in-remember-me[type=hidden]" <>
                 "[name='person[remember_me]'][value=false]"
             )

      # The second button reads as the password's does; a screen reader, which lists the page's
      # buttons apart from their forms, gets its whole action. The name starts with the visible
      # words, so a voice-control user who says them reaches this button (WCAG 2.5.3).
      once = LazyHTML.query(lv.document, "#passkey-sign-in-once")
      assert LazyHTML.text(once) |> String.trim() == "Sign in only this time"
      assert LazyHTML.attribute(once, "aria-label") == ["Sign in only this time with a passkey"]

      refute on_page?(lv, "#login_form_passkey input[type=checkbox]")
    end

    test "alone, keeps the person signed in when they choose so", c do
      remembered =
        post(build_conn(), ~p"/people/log-in", %{
          "_action" => "passkey",
          "person" => %{"passkey" => passkey_answer(c.passkey, nil), "remember_me" => "true"}
        })

      assert get_session(remembered, :person_remember_me)
      assert lasting_cookie?(remembered)

      once =
        post(build_conn(), ~p"/people/log-in", %{
          "_action" => "passkey",
          "person" => %{"passkey" => passkey_answer(c.passkey, nil), "remember_me" => "false"}
        })

      assert get_session(once, :person_token)
      refute get_session(once, :person_remember_me)
      refute lasting_cookie?(once)

      without_choice = post_passkey(build_conn(), passkey_answer(c.passkey, nil))
      assert get_session(without_choice, :person_token)
      refute get_session(without_choice, :person_remember_me)
      refute lasting_cookie?(without_choice)
    end

    test "alone, is refused when EHOS does not know it, and starts nothing" do
      refused = post_passkey(build_conn(), passkey_answer(Ehos.SoftAuthenticator.new(), nil))

      assert redirected_to(refused) == ~p"/people/log-in"
      refute get_session(refused, :person_token)
      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~ "EHOS does not know it"
    end

    test "stands for the code after a password", c do
      asked = post_password(build_conn(), c.person)

      lv = asked |> recycle() |> open_page(~p"/people/second-factor")
      assert on_page?(lv, "#second_factor_form #passkey-second-factor")

      signed_in = answer_with_passkey(asked, passkey_answer(c.passkey, c.person))
      assert factors(signed_in) == {:password, :passkey}
    end

    test "as the only second factor, the question after a password names no phone" do
      person = person_fixture() |> set_password()
      passkey_fixture(person)

      lv =
        build_conn() |> post_password(person) |> recycle() |> open_page(~p"/people/second-factor")

      assert page_text(lv, "main header") =~ "Use your passkey"
      refute lv.html =~ "the app on your phone"
    end

    test "of another person, after a password, is refused", c do
      other = passkey_fixture(person_fixture())
      asked = post_password(build_conn(), c.person)

      refused = answer_with_passkey(asked, passkey_answer(other, nil, :second_factor))

      assert redirected_to(refused) == ~p"/people/second-factor"
      refute get_session(refused, :person_token)
      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~ "did not accept the answer"
    end

    test "stands for the code on the page of a sign-in link", c do
      {token, _hashed} = generate_person_magic_link_token(c.person)

      lv = open_page(build_conn(), ~p"/people/log-in/#{token}")
      assert on_page?(lv, "#login_form #login_code-passkey")

      signed_in =
        post(build_conn(), ~p"/people/log-in", %{
          "person" => %{"token" => token, "passkey" => passkey_answer(c.passkey, c.person)}
        })

      assert factors(signed_in) == {:mailbox, :passkey}
    end

    test "stands for the code on the page of a reset link", c do
      token = reset_token(c.person)
      new = %{"password" => "a new password!", "password_confirmation" => "a new password!"}

      lv = open_page(build_conn(), ~p"/people/log-in/#{token}")
      assert on_page?(lv, "#invitation_form #invitation_code-passkey")

      signed_in =
        post_link(token, "reset", Map.put(new, "passkey", passkey_answer(c.passkey, c.person)))

      assert factors(signed_in) == {:mailbox, :passkey}
    end

    test "alone, signs in a terminal", c do
      _ = Ehos.Authority.bind_member(c.person)
      stub(ClientsMock, :fetch, fn _client_id -> :error end)
      sent = authorize(build_conn(), "ehosctl", "http://127.0.0.1:53682/callback", "openid")

      signed_in = sent |> recycle() |> post_passkey(passkey_answer(c.passkey, nil))

      assert %{"client_id" => "ehosctl"} = get_session(signed_in, :signed_in_for)

      returned =
        signed_in
        |> recycle()
        |> authorize("ehosctl", "http://127.0.0.1:53682/callback", "openid")

      assert %{"code" => _code} =
               returned
               |> redirected_to(302)
               |> URI.parse()
               |> Map.fetch!(:query)
               |> URI.decode_query()
    end

    test "with a sign-in link, does not sign in a terminal", c do
      _ = Ehos.Authority.bind_member(c.person)
      stub(ClientsMock, :fetch, fn _client_id -> :error end)
      sent = authorize(build_conn(), "ehosctl", "http://127.0.0.1:53682/callback", "openid")
      {token, _hashed} = generate_person_magic_link_token(c.person)

      signed_in =
        sent
        |> recycle()
        |> post(~p"/people/log-in", %{
          "person" => %{"token" => token, "passkey" => passkey_answer(c.passkey, c.person)}
        })

      assert factors(signed_in) == {:mailbox, :passkey}
      refute get_session(signed_in, :signed_in_for)

      returned =
        signed_in
        |> recycle()
        |> authorize("ehosctl", "http://127.0.0.1:53682/callback", "openid")

      assert redirected_to(returned) == ~p"/people/log-in"
    end

    # Wrong codes after a password are the sign of a stolen password: the owner's passkey does
    # not wipe it, and the next sign-in with the password still asks for a new one.
    test "alone, leaves the wrong codes after a password, which still ask for a new one", c do
      wrong_codes(c.person, 11)

      assert get_session(
               post_passkey(build_conn(), passkey_answer(c.passkey, nil)),
               :person_token
             )

      asked = post_password(build_conn(), c.person)
      lv = asked |> recycle() |> open_page(~p"/people/second-factor")
      assert on_page?(lv, "#second-factor-new-password")
    end

    test "alone, is accepted once: the same answer posted again starts nothing", c do
      answer = passkey_answer(c.passkey, nil)
      assert get_session(post_passkey(build_conn(), answer), :person_token)

      refused = post_passkey(build_conn(), answer)
      refute get_session(refused, :person_token)

      assert [%Event{reason: "invalid_passkey", details: %{"method" => "passkey"}}] =
               Repo.all(
                 from e in Event,
                   where: e.action == "session.sign_in" and e.outcome == :refused,
                   where: e.subject_id == ^c.person.id
               )
    end

    # The challenge is signed for a page's purpose and kept nowhere: one for the log-in page does
    # not stand for a second factor, and one for a second factor does not sign in alone.
    test "is refused with a challenge given for another purpose, without one, or too old", c do
      asked = post_password(build_conn(), c.person)
      for_sign_in = passkey_answer(c.passkey, c.person, :sign_in)
      refute get_session(answer_with_passkey(asked, for_sign_in), :person_token)

      for_second_factor = passkey_answer(c.passkey, nil, :second_factor)
      refute get_session(post_passkey(build_conn(), for_second_factor), :person_token)

      without = Map.delete(passkey_answer(c.passkey, nil), "token")
      refute get_session(post_passkey(build_conn(), without), :person_token)

      old = passkey_answer(c.passkey, nil)

      expired = %{
        old
        | "token" => resign(old["token"], -Accounts.passkey_challenge_seconds() - 1)
      }

      refute get_session(post_passkey(build_conn(), expired), :person_token)
    end

    test "alone, refuses an answer that is not one, and does not fail", c do
      answer = %{passkey_answer(c.passkey, nil) | "client_data_json" => "e30"}
      refused = post_passkey(build_conn(), answer)

      assert redirected_to(refused) == ~p"/people/log-in"
      refute get_session(refused, :person_token)
    end

    # D-261: the pages open no live connection, so the browser asks over HTTP.
    test "gets the options of a sign-in on each page, for the person it asks", c do
      any = passkey_options(build_conn(), %{"for" => "sign_in"})
      assert %{"options" => options, "token" => _token} = json_response(any, 200)
      assert %{"allowCredentials" => [], "userVerification" => "required"} = options

      id = Base.url_encode64(c.passkey.credential_id, padding: false)
      {link, _hashed} = generate_person_magic_link_token(c.person)
      asked = post_password(build_conn(), c.person)

      for {conn, token} <- [
            {asked, ""},
            {build_conn(), link},
            {build_conn(), reset_token(c.person)}
          ] do
        params = %{"for" => "second_factor", "token" => token, "attempt" => attempt(conn)}
        answer = passkey_options(conn, params)

        assert %{"options" => %{"allowCredentials" => [%{"id" => ^id}]}} =
                 json_response(answer, 200)
      end
    end

    test "gets no options for a link or a browser that names nobody" do
      for params <- [
            %{"for" => "second_factor"},
            %{"for" => "second_factor", "token" => "no-such-link"},
            %{"for" => "second_factor", "token" => %{"a" => "b"}},
            %{}
          ],
          do: assert(build_conn() |> passkey_options(params) |> json_response(404) == %{})
    end
  end

  # A new way in that does not ask fails here: the session's start refuses a proof without the
  # second factor of a person who has one, whichever page made it.
  describe "a way in that does not ask" do
    test "starts no session", c do
      conn =
        build_conn()
        |> Phoenix.ConnTest.init_test_session(%{})
        |> fetch_flash()
        |> assign(:current_scope, nil)
        |> EhosWeb.PersonAuth.log_in_person(Accounts.authenticated(c.person, :password))

      assert redirected_to(conn) == ~p"/people/log-in"
      refute get_session(conn, :person_token)

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~
               "Your account has two-factor authentication (2FA)"
    end
  end

  ## Helpers

  defp post_password(conn, person) do
    post(conn, ~p"/people/log-in", %{
      "person" => %{"email" => person.email, "password" => valid_person_password()}
    })
  end

  defp answer(conn, code, fields \\ %{}) do
    conn
    |> recycle()
    |> post(~p"/people/log-in", %{
      "_action" => "second_factor",
      "person" => Map.merge(fields, %{"code" => code, "attempt" => attempt(conn)})
    })
  end

  defp answer_with_passkey(conn, passkey) do
    conn
    |> recycle()
    |> post(~p"/people/log-in", %{
      "_action" => "second_factor",
      "person" => %{"code" => "", "attempt" => attempt(conn), "passkey" => passkey}
    })
  end

  # A response may delete the cookie, with max age 0; only one with a max age outlives the browser.
  defp lasting_cookie?(conn),
    do: match?(%{max_age: age} when age > 0, conn.resp_cookies["_ehos_web_person_remember_me"])

  # The attempt that the question's page posts, from the session that `conn` was answered with.
  defp attempt(conn), do: conn.private[:plug_session]["second_factor"]["attempt"]

  # `token` signed again as though `seconds` from now, as Phoenix.Token reads the system's clock.
  defp resign(token, seconds) do
    {:ok, data} = Phoenix.Token.verify(EhosWeb.Endpoint, "passkey challenge", token)
    signed_at = System.system_time(:second) + seconds
    Phoenix.Token.sign(EhosWeb.Endpoint, "passkey challenge", data, signed_at: signed_at)
  end

  defp passkey_options(conn, params),
    do: conn |> recycle() |> post(~p"/people/passkey-options", params)

  defp post_passkey(conn, passkey) do
    post(conn, ~p"/people/log-in", %{"_action" => "passkey", "person" => %{"passkey" => passkey}})
  end

  defp wrong_codes(person, count) do
    Repo.insert_all(WrongCodes, [
      %{
        person_id: person.id,
        first_factor: :password,
        count: count,
        updated_at: DateTime.utc_now(:second)
      }
    ])
  end

  defp post_link(token, action, fields) do
    post(build_conn(), ~p"/people/log-in", %{
      "_action" => action,
      "person" => Map.put(fields, "token", token)
    })
  end

  # The first and second factor of the session the response started.
  defp factors(conn) do
    token = get_session(conn, :person_token)
    assert is_binary(token), "no session started"
    %Factors{first: first, second: second} = token |> session_row() |> PersonToken.factors()
    {first, second}
  end

  defp session_row(token) do
    Repo.get_by!(PersonToken, token: token, context: "session")
  end

  defp reset_token(person) do
    {token, row} = PersonToken.build_email_token(person, "reset")
    Repo.insert!(row)
    token
  end

  # Nobody who has not joined can add a factor today; the path still asks, whoever it lets in.
  defp invited_with_second_factor do
    person = unconfirmed_person_fixture()
    Map.put(second_factor_fixture(person), :person, person)
  end

  defp invitation_token(person) do
    {token, row} = PersonToken.build_invitation_token(person, nil)
    Repo.insert!(row)
    token
  end

  defp authorize(conn, client_id, redirect, scope, extra \\ []) do
    challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

    query =
      URI.encode_query(
        %{
          "response_type" => "code",
          "client_id" => client_id,
          "redirect_uri" => redirect,
          "scope" => scope,
          "state" => "the-state",
          "nonce" => "the-nonce",
          "code_challenge" => challenge,
          "code_challenge_method" => "S256"
        }
        |> Map.merge(Map.new(extra, fn {key, value} -> {Atom.to_string(key), value} end))
      )

    get(conn, "/oauth/authorize?" <> query)
  end
end
