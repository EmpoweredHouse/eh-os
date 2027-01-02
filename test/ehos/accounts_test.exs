defmodule Ehos.AccountsTest do
  use Ehos.DataCase, async: true

  alias Ehos.Accounts

  import Ehos.AccountsFixtures
  alias Ehos.Accounts.{Factors, Person, PersonToken, Scope}
  alias Ehos.People

  describe "get_person_by_email/1" do
    test "finds the person at their address" do
      %{id: id} = person = person_fixture()
      assert %Person{id: ^id} = Accounts.get_person_by_email(person.email)
    end

    test "finds nobody at an address no one has" do
      refute Accounts.get_person_by_email("unknown@example.com")
    end
  end

  describe "get_person_by_email_and_password/2" do
    test "finds the person by their address and password" do
      %{id: id} = person = person_fixture() |> set_password()

      assert %Person{id: ^id} =
               Accounts.get_person_by_email_and_password(person.email, valid_person_password())
    end

    test "finds nobody at an address no one has" do
      refute Accounts.get_person_by_email_and_password("unknown@example.com", "hello world!")
    end

    test "finds nobody with a wrong password" do
      person = person_fixture() |> set_password()
      refute Accounts.get_person_by_email_and_password(person.email, "invalid")
    end
  end

  describe "get_person!/1" do
    test "finds the person by their id" do
      %{id: id} = person = person_fixture()
      assert %Person{id: ^id} = Accounts.get_person!(person.id)
    end

    test "raises for an id no one has" do
      assert_raise Ecto.NoResultsError, fn ->
        Accounts.get_person!("11111111-1111-1111-1111-111111111111")
      end
    end
  end

  describe "register_person/1" do
    test "requires email to be set" do
      {:error, changeset} = Accounts.register_person(%{})

      assert %{email: ["can't be blank"]} = errors_on(changeset)
    end

    test "validates email when given" do
      {:error, changeset} = Accounts.register_person(%{email: "not valid"})

      assert %{email: ["must have the @ sign and no spaces"]} = errors_on(changeset)
    end

    test "validates maximum values for email for security" do
      too_long = String.duplicate("db", 100)
      {:error, changeset} = Accounts.register_person(%{email: too_long})
      assert "should be at most 160 character(s)" in errors_on(changeset).email
    end

    test "validates email uniqueness" do
      %{email: email} = person_fixture()
      {:error, changeset} = Accounts.register_person(%{email: email})
      assert "has already been taken" in errors_on(changeset).email

      # Now try with the uppercased email too, to check that email case is ignored.
      {:error, changeset} = Accounts.register_person(%{email: String.upcase(email)})
      assert "has already been taken" in errors_on(changeset).email
    end

    test "registers people without password" do
      email = unique_person_email()
      {:ok, person} = Accounts.register_person(valid_person_attributes(email: email))
      assert person.email == email
      assert is_nil(person.hashed_password)
      assert is_nil(person.confirmed_at)
      assert is_nil(person.password)
    end
  end

  describe "sudo_mode?/2" do
    test "validates the authenticated_at time" do
      now = DateTime.utc_now()

      assert Accounts.sudo_mode?(%Person{authenticated_at: DateTime.utc_now()})
      assert Accounts.sudo_mode?(%Person{authenticated_at: DateTime.add(now, -19, :minute)})
      refute Accounts.sudo_mode?(%Person{authenticated_at: DateTime.add(now, -21, :minute)})

      # minute override
      refute Accounts.sudo_mode?(
               %Person{authenticated_at: DateTime.add(now, -11, :minute)},
               -10
             )

      # not authenticated
      refute Accounts.sudo_mode?(%Person{})
    end

    # #1248: measured on Ehos.Clock, the clock a sign-in's time is taken from.
    test "measures the time since sign-in on EHOS's clock" do
      now = DateTime.add(DateTime.utc_now(), -30, :minute)
      mock_now(now)

      assert Accounts.sudo_mode?(%Person{authenticated_at: DateTime.add(now, -5, :minute)})
    end
  end

  describe "change_person_email/3" do
    test "gives a form for the person" do
      assert %Ecto.Changeset{} = changeset = Accounts.change_person_email(%Person{})
      assert changeset.required == [:email]
    end
  end

  describe "change_person_password/3" do
    test "gives a form for the person" do
      assert %Ecto.Changeset{} = changeset = Accounts.change_person_password(%Person{})
      assert changeset.required == [:password]
    end

    test "allows fields to be set" do
      changeset =
        Accounts.change_person_password(
          %Person{},
          %{
            "password" => "new valid password"
          },
          hash_password: false
        )

      assert changeset.valid?
      assert get_change(changeset, :password) == "new valid password"
      assert is_nil(get_change(changeset, :hashed_password))
    end
  end

  describe "update_person_password/2" do
    setup do
      %{person: person_fixture()}
    end

    test "validates password", %{person: person} do
      {:error, changeset} =
        Accounts.update_person_password(Scope.for_person(person), %{
          password: "not valid",
          password_confirmation: "another"
        })

      assert %{
               password: ["should be at least 12 character(s)"],
               password_confirmation: ["does not match password"]
             } = errors_on(changeset)
    end

    test "validates maximum values for password for security", %{person: person} do
      too_long = String.duplicate("db", 100)

      {:error, changeset} =
        Accounts.update_person_password(Scope.for_person(person), %{password: too_long})

      assert "should be at most 72 character(s)" in errors_on(changeset).password
    end

    test "updates the password", %{person: person} do
      {:ok, {person, expired_tokens}} =
        Accounts.update_person_password(Scope.for_person(person), %{
          password: "new valid password"
        })

      assert expired_tokens == []
      assert is_nil(person.password)
      assert Accounts.get_person_by_email_and_password(person.email, "new valid password")
    end

    test "deletes all tokens for the given person", %{person: person} do
      _ = Ehos.AccountsFixtures.person_session_token(person)

      {:ok, {_, _}} =
        Accounts.update_person_password(Scope.for_person(person), %{
          password: "new valid password"
        })

      refute Repo.get_by(PersonToken, person_id: person.id)
    end
  end

  describe "a session's sign-in" do
    setup do
      %{person: person_fixture()}
    end

    test "generates a token", %{person: person} do
      token = Ehos.AccountsFixtures.person_session_token(person)
      assert person_token = Repo.get_by(PersonToken, token: token)
      assert person_token.context == "session"
      assert person_token.authenticated_at != nil

      # Creating the same token for another person should fail
      assert_raise Ecto.ConstraintError, fn ->
        Repo.insert!(%PersonToken{
          token: person_token.token,
          person_id: person_fixture().id,
          context: "session"
        })
      end
    end

    @tag evidence: "D-257"
    test "records the first factor and no second", %{person: person} do
      token = Ehos.AccountsFixtures.person_session_token(person, :mailbox)

      assert {%{factors: factors}, _inserted_at} = Accounts.get_person_by_session_token(token)
      assert factors == %Factors{first: :mailbox, second: nil, second_at: nil}
      assert Factors.count(factors) == 1
    end

    # #1248: a session's time and its age are both EHOS's clock's.
    test "takes the sign-in's time and the token's from EHOS's clock", %{person: person} do
      now = DateTime.add(DateTime.utc_now(:second), 60)
      mock_now(now)

      token = Ehos.AccountsFixtures.person_session_token(person)
      person_token = Repo.get_by(PersonToken, token: token)
      assert {person_token.authenticated_at, person_token.inserted_at} == {now, now}
    end

    @tag evidence: "D-257"
    test "a reissue keeps the time of the sign-in, its factors and its sign-ins through EHOS",
         %{person: person} do
      signed_in = DateTime.add(DateTime.utc_now(:second), -8, :day)
      mock_now(signed_in)
      token = Ehos.AccountsFixtures.person_session_token(person, :mailbox)
      now = DateTime.add(signed_in, 8, :day)
      mock_now(now)

      assert {:ok, reissued} = Accounts.reissue_person_session_token(token)

      old = Repo.get_by!(PersonToken, token: token)
      new = Repo.get_by!(PersonToken, token: reissued)

      assert {new.authenticated_at, new.inserted_at, new.sign_in_sid, PersonToken.factors(new)} ==
               {signed_in, now, old.sign_in_sid, %Factors{first: :mailbox}}
    end

    @tag evidence: "D-257"
    test "a session that ended is not reissued", %{person: person} do
      signed_in = DateTime.add(DateTime.utc_now(:second), -15, :day)
      mock_now(signed_in)
      token = Ehos.AccountsFixtures.person_session_token(person)
      mock_now(DateTime.add(signed_in, 15, :day))

      assert Accounts.reissue_person_session_token(token) == :error
      assert Accounts.reissue_person_session_token("not a session") == :error
    end

    test "a session whose sign-in a sign-out ended is not reissued, though its token is still there",
         %{person: person} do
      token = Ehos.AccountsFixtures.person_session_token(person)
      # A sign-out ends the sign-in first and deletes its tokens after: a reissue in between.
      :ok = Ehos.SignInSessions.end_sessions([Accounts.session_sign_in_sid(token)])

      assert Accounts.reissue_person_session_token(token) == :error
      assert Repo.aggregate(PersonToken, :count) == 1
    end

    test "a session that names no sign-in is not reissued", %{person: person} do
      token = Ehos.AccountsFixtures.person_session_token(person)
      {1, nil} = Repo.update_all(PersonToken, set: [sign_in_sid: nil])

      assert Accounts.reissue_person_session_token(token) == :error
      assert {%Ehos.Accounts.Person{}, _inserted_at} = Accounts.get_person_by_session_token(token)
    end

    @tag evidence: "D-257"
    test "a session from before EHOS recorded factors counts as one factor", %{person: person} do
      token = Ehos.AccountsFixtures.person_session_token(person)
      {1, nil} = Repo.update_all(PersonToken, set: [first_factor: nil])

      assert {%{factors: factors}, _inserted_at} = Accounts.get_person_by_session_token(token)
      assert factors == Factors.before_recorded()
      assert Factors.count(factors) == 1
    end
  end

  describe "how long a console session lasts" do
    setup do
      %{person: person_fixture()}
    end

    @tag evidence: "D-257"
    test "14 days from the sign-in, whatever its reissues", %{person: person} do
      signed_in = DateTime.add(DateTime.utc_now(:second), -30, :day)
      mock_now(signed_in)
      token = Ehos.AccountsFixtures.person_session_token(person)

      mock_now(DateTime.add(signed_in, 8, :day))
      {:ok, reissued} = Accounts.reissue_person_session_token(token)
      ends_at = DateTime.add(signed_in, 14, :day)
      assert Accounts.session_ends_at(reissued) == ends_at

      mock_now(DateTime.add(ends_at, -1))
      assert {%{id: id}, _inserted_at} = Accounts.get_person_by_session_token(reissued)
      assert id == person.id

      mock_now(ends_at)
      assert Accounts.get_person_by_session_token(reissued) == nil
      assert Accounts.session_ends_at(reissued) == nil
    end

    @tag evidence: "D-257"
    test "as long as a sign-in to an application where the installation lets that last longer",
         %{person: person} do
      thirty_days = 30 * 24 * 60 * 60

      Hammox.stub(Ehos.SignIn.SettingsMock, :workload_limits, fn ->
        %{absolute: thirty_days, idle: 3600}
      end)

      signed_in = DateTime.add(DateTime.utc_now(:second), -40, :day)
      mock_now(signed_in)
      token = Ehos.AccountsFixtures.person_session_token(person)

      mock_now(DateTime.add(signed_in, 8, :day))
      {:ok, at_8} = Accounts.reissue_person_session_token(token)
      mock_now(DateTime.add(signed_in, 15, :day))
      {:ok, at_15} = Accounts.reissue_person_session_token(at_8)
      mock_now(DateTime.add(signed_in, 22, :day))
      {:ok, at_22} = Accounts.reissue_person_session_token(at_15)

      assert Accounts.session_ends_at(at_22) == DateTime.add(signed_in, thirty_days)
      mock_now(DateTime.add(signed_in, thirty_days))
      assert Accounts.get_person_by_session_token(at_22) == nil
    end

    test "a token not reissued ends 14 days after its issue", %{person: person} do
      assert Accounts.console_session_seconds() == 14 * 24 * 60 * 60

      token = Ehos.AccountsFixtures.person_session_token(person)
      issued = Repo.get_by!(PersonToken, token: token).inserted_at
      assert Accounts.session_ends_at(token) == DateTime.add(issued, 14, :day)
    end
  end

  describe "get_person_by_session_token/1" do
    setup do
      person = person_fixture()
      token = Ehos.AccountsFixtures.person_session_token(person)
      %{person: person, token: token}
    end

    test "finds the person a token belongs to", %{person: person, token: token} do
      assert {session_person, token_inserted_at} = Accounts.get_person_by_session_token(token)
      assert session_person.id == person.id
      assert session_person.authenticated_at != nil
      assert token_inserted_at != nil
    end

    test "finds nobody for an invalid token" do
      refute Accounts.get_person_by_session_token("oops")
    end

    test "finds nobody for an expired token", %{token: token} do
      dt = ~N[2020-01-01 00:00:00]
      {1, nil} = Repo.update_all(PersonToken, set: [inserted_at: dt, authenticated_at: dt])
      refute Accounts.get_person_by_session_token(token)
    end
  end

  describe "get_person_by_magic_link_token/1" do
    setup do
      person = person_fixture()
      {encoded_token, _hashed_token} = generate_person_magic_link_token(person)
      %{person: person, token: encoded_token}
    end

    test "finds the person a token belongs to", %{person: person, token: token} do
      assert session_person = Accounts.get_person_by_magic_link_token(token)
      assert session_person.id == person.id
    end

    test "finds nobody for an invalid token" do
      refute Accounts.get_person_by_magic_link_token("oops")
    end

    test "finds nobody for an expired token", %{token: token} do
      {1, nil} = Repo.update_all(PersonToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      refute Accounts.get_person_by_magic_link_token(token)
    end
  end

  describe "login_person_by_magic_link/1" do
    test "confirms person and expires tokens" do
      person = unconfirmed_person_fixture()
      refute person.confirmed_at
      {encoded_token, hashed_token} = generate_person_magic_link_token(person)

      assert {:ok, {person, [%{token: ^hashed_token}]}} =
               Accounts.login_person_by_magic_link(encoded_token)

      assert person.confirmed_at
    end

    test "signs in a confirmed person and deletes the token" do
      person = person_fixture()
      assert person.confirmed_at
      {encoded_token, _hashed_token} = generate_person_magic_link_token(person)
      assert Accounts.login_person_by_magic_link(encoded_token) == {:ok, {person, []}}
      # one time use only
      assert Accounts.login_person_by_magic_link(encoded_token) == {:error, :not_found}
    end

    test "raises when unconfirmed person has password set" do
      person = unconfirmed_person_fixture()
      {1, nil} = Repo.update_all(Person, set: [hashed_password: "hashed"])
      {encoded_token, _hashed_token} = generate_person_magic_link_token(person)

      assert_raise RuntimeError, ~r/magic link log in is not allowed/, fn ->
        Accounts.login_person_by_magic_link(encoded_token)
      end
    end
  end

  describe "end_pending_sign_in_links/1" do
    test "ends the sign-in links of a person who has not joined, and keeps their invitation link" do
      person = unconfirmed_person_fixture()
      {:ok, ^person, invitation} = Accounts.invite_person_by_mail(person.email, nil)
      {first, _hashed} = generate_person_magic_link_token(person)
      {second, _hashed} = generate_person_magic_link_token(person)

      assert Repo.transact(fn -> {:ok, Accounts.end_pending_sign_in_links(person.id)} end) ==
               {:ok, 2}

      assert {Accounts.get_person_by_magic_link_token(first),
              Accounts.get_person_by_magic_link_token(second)} == {nil, nil}

      assert {%Person{id: id}, nil} = Accounts.get_invitation(invitation)
      assert id == person.id
    end

    test "ends nothing of a person who has joined" do
      person = person_fixture()
      {link, _hashed} = generate_person_magic_link_token(person)

      assert Repo.transact(fn -> {:ok, Accounts.end_pending_sign_in_links(person.id)} end) ==
               {:ok, 0}

      assert Accounts.get_person_by_magic_link_token(link).id == person.id
    end

    # #1322: the person's lock means something only inside the caller's transaction.
    test "refuses to run outside a transaction" do
      person = unconfirmed_person_fixture()

      assert_raise MatchError, fn -> Accounts.end_pending_sign_in_links(person.id) end
    end
  end

  describe "delete_person_session_token/1" do
    test "deletes the token" do
      person = person_fixture()
      token = Ehos.AccountsFixtures.person_session_token(person)
      assert Accounts.delete_person_session_token(token) == :ok
      refute Accounts.get_person_by_session_token(token)
    end
  end

  describe "request_login_link/3" do
    setup do
      %{person: unconfirmed_person_fixture()}
    end

    test "mails a person who has joined a link that signs them in" do
      person = person_fixture()
      {:ok, _person} = Accounts.request_login_link(nil, person.email, &tokened/1)

      assert person_token = Repo.get_by(PersonToken, token: :crypto.hash(:sha256, sent_token()))
      assert person_token.person_id == person.id
      assert person_token.sent_to == person.email
      assert person_token.context == "login"
    end

    # D-163: no link signs them in without a password, and this one names no application.
    test "mails someone brought in through an application, who has not joined, an invitation link",
         %{person: person} do
      {:ok, _person} = Accounts.request_login_link(nil, person.email, &tokened/1)

      assert person_token = Repo.get_by(PersonToken, token: :crypto.hash(:sha256, sent_token()))
      assert person_token.person_id == person.id
      assert person_token.context == "invitation"
      assert {person_token.application_id, person_token.environment_id} == {nil, nil}
    end

    test "mails someone invited into the installation, who has not joined, a sign-in link",
         %{person: person} do
      Ehos.AuthorityFixtures.bind_role(person, "ehos.member")
      {:ok, _person} = Accounts.request_login_link(nil, person.email, &tokened/1)

      assert Repo.get_by(PersonToken, token: :crypto.hash(:sha256, sent_token())).context ==
               "login"
    end

    test "mails three links in an hour, and refuses the fourth", %{person: person} do
      for _link <- 1..3 do
        assert Accounts.request_login_link(nil, person.email, &tokened/1) == {:ok, person}
        assert_received {:email, _email}
      end

      assert Accounts.request_login_link(nil, person.email, &tokened/1) ==
               {:error, :too_many_links}

      refute_received {:email, _email}
    end

    # D-163: anyone may ask, so a person's mailbox, and their live links, are bounded.
    test "counts each link by the person, at most three an hour", %{person: person} do
      key = "accounts:link_requests:#{person.id}"
      Ehos.RateLimits.stub_hits(%{key => {:deny, 1_000}})

      assert Accounts.request_login_link(nil, person.email, &tokened/1) ==
               {:error, :too_many_links}

      assert_received {:hit, ^key, 3_600_000, 3, 1}
      refute_received {:email, _email}
      assert Repo.all(from t in PersonToken, where: t.person_id == ^person.id) == []

      assert [%{outcome: :refused, reason: "too_many_links", subject_id: subject_id}] =
               Repo.all(
                 from e in Ehos.Audit.Event,
                   where: e.action == "session.link_request" and e.subject_id == ^person.id
               )

      assert subject_id == person.id
    end

    # D-163: anyone may ask for a link, so it must not take away the one the person was sent.
    test "ends no invitation link the person was sent", %{person: person} do
      {:ok, _person, invitation} = Accounts.invite_person_by_mail(person.email, nil)
      {:ok, _person} = Accounts.request_login_link(nil, person.email, &tokened/1)

      assert Accounts.get_invitation(invitation) == {Repo.get!(Person, person.id), nil}
    end

    # D-36: the sender is configured, not the generated contact@example.com.
    test "comes from the configured sender", %{person: person} do
      {:ok, _person} = Accounts.request_login_link(nil, person.email, &tokened/1)

      assert_received {:email, email}
      assert email.from == {"EHOS", "ehos@localhost"}
      assert email.from == Ehos.Mailer.from()
    end
  end

  # D-46: every link is mailed by a function that records the decision. phx.gen.auth's deliver_*
  # functions mailed without a row; this keeps them from coming back. That no other function mails
  # without one rests on review, and on PersonNotifier not being exported from Ehos.
  @tag evidence: "FM-21"
  test "exports none of the generated functions that mail a link without recording it" do
    exported = for {name, _arity} <- Accounts.__info__(:functions), do: Atom.to_string(name)

    assert Enum.filter(exported, &String.starts_with?(&1, "deliver_")) == []
  end

  describe "a password holding a NUL, which bcrypt reads only up to" do
    test "is refused when it is set, and the refusal recorded" do
      person = person_fixture()

      for password <- ["\0" <> valid_person_password(), valid_person_password() <> "\0tail"] do
        assert {:error, changeset} =
                 Accounts.update_person_password(Scope.for_person(person), %{password: password})

        assert "must not contain a NUL character" in errors_on(changeset).password
      end

      assert Repo.reload!(person).hashed_password == person.hashed_password

      assert [{:refused, "invalid"}, {:refused, "invalid"}] ==
               Repo.all(
                 from e in Ehos.Audit.Event,
                   where: e.action == "person.password_change" and e.subject_id == ^person.id,
                   select: {e.outcome, e.reason}
               )
    end

    # A password set before they were refused: bcrypt hashed "\0" and twelve characters as "".
    test "matches nothing at sign-in, even a password stored as one" do
      person = person_fixture()
      nul_first = "\0" <> valid_person_password()

      Repo.update_all(from(p in Person, where: p.id == ^person.id),
        set: [hashed_password: Bcrypt.hash_pwd_salt(nul_first)]
      )

      refute Accounts.get_person_by_email_and_password(person.email, "\0")
      refute Accounts.get_person_by_email_and_password(person.email, nul_first)
    end
  end

  describe "inspect/2 for the Person module" do
    test "does not include password" do
      refute inspect(%Person{password: "123456"}) =~ "password: \"123456\""
    end
  end

  describe "list_people/1" do
    @describetag evidence: "D-31"

    test "lists everyone for a holder of ehos.people.manage, and refuses anyone else" do
      administrator = person_fixture()
      Ehos.AuthorityFixtures.bind_role(administrator, "ehos.administrator")
      invited = unconfirmed_person_fixture()

      assert {:ok, people} = Accounts.list_people(Scope.for_person(administrator))
      assert Enum.map(people, & &1.id) |> Enum.sort() == Enum.sort([administrator.id, invited.id])

      assert Accounts.list_people(Scope.for_person(invited)) == {:error, :forbidden}
      assert Accounts.list_people(nil) == {:error, :forbidden}
    end

    @tag evidence: "D-80"
    test "lists the invited and joined for a holder of ehos.people.read alone, not the disabled" do
      administrator = person_fixture()
      Ehos.AuthorityFixtures.bind_role(administrator, "ehos.administrator")
      reader = person_fixture()
      Ehos.AuthorityFixtures.bind_role(reader, "ehos.people_reader")
      gone = person_fixture()
      {:ok, _} = Accounts.disable_person(Scope.for_person(administrator), gone)

      assert {:ok, people} = Accounts.list_people(Scope.for_person(reader))
      ids = Enum.map(people, & &1.id)
      assert reader.id in ids
      refute gone.id in ids

      assert {:ok, people} = Accounts.list_people(Scope.for_person(administrator))
      assert gone.id in Enum.map(people, & &1.id)
    end
  end

  describe "rename_person/3" do
    @describetag evidence: "D-80"

    defp renames(person) do
      Repo.all(
        from e in Ehos.Audit.Event,
          where: e.action == "person.rename" and e.subject_id == ^person.id,
          order_by: e.occurred_at,
          select: {e.outcome, e.reason, e.capability}
      )
    end

    test "a person names themselves, trimmed, and a blank name removes it" do
      person = person_fixture()

      assert {:ok, %Person{name: "Ada Lovelace"}} =
               Accounts.rename_person(Scope.for_person(person), person, "  Ada Lovelace ")

      assert {:ok, %Person{name: nil}} =
               Accounts.rename_person(Scope.for_person(person), person, "   ")

      assert renames(person) == [{:allowed, nil, nil}, {:allowed, nil, nil}]
    end

    test "a manager names someone else; anyone else is refused, and both are recorded" do
      manager = person_fixture()
      Ehos.AuthorityFixtures.bind_role(manager, "ehos.administrator")
      reader = person_fixture()
      Ehos.AuthorityFixtures.bind_role(reader, "ehos.people_reader")
      person = person_fixture()

      assert {:ok, %Person{name: "Grace"}} =
               Accounts.rename_person(Scope.for_person(manager), person, "Grace")

      assert Accounts.rename_person(Scope.for_person(reader), person, "Hopper") ==
               {:error, :forbidden}

      assert Accounts.rename_person(nil, person, "Hopper") == {:error, :forbidden}
      assert Repo.reload!(person).name == "Grace"

      assert renames(person) == [
               {:allowed, nil, "ehos.people.manage"},
               {:refused, "forbidden", "ehos.people.manage"},
               {:refused, "forbidden", "ehos.people.manage"}
             ]
    end

    test "a disabled person cannot rename themselves" do
      administrator = person_fixture()
      Ehos.AuthorityFixtures.bind_role(administrator, "ehos.administrator")
      person = person_fixture()
      {:ok, _} = Accounts.disable_person(Scope.for_person(administrator), person)

      assert Accounts.rename_person(Scope.for_person(person), person, "Mallory") ==
               {:error, :disabled}

      assert Repo.reload!(person).name == nil
      assert renames(person) == [{:refused, "disabled", nil}]
    end

    test "a name that is not a label by D-75's rule, or not text, is refused" do
      person = person_fixture()
      scope = Scope.for_person(person)

      for name <- [
            "Ada\u202ELovelace",
            "Ada\nLovelace",
            "Ada\uFE01Lovelace",
            String.duplicate("a", 257),
            %{}
          ] do
        assert {:error, %Ecto.Changeset{} = changeset} =
                 Accounts.rename_person(scope, person, name)

        assert errors_on(changeset).name != []
      end

      assert {:ok, _} = Accounts.rename_person(scope, person, String.duplicate("ä", 256))
    end
  end

  describe "People.invite_person/4 with a name" do
    @describetag evidence: "D-80"

    test "gives the invited person the name, and an invalid one invites nobody" do
      manager = person_fixture()
      Ehos.AuthorityFixtures.bind_role(manager, "ehos.administrator")
      scope = Scope.for_person(manager)
      email = unique_person_email()

      assert {:ok, %Person{name: "Ada"}, _delivery} =
               People.invite_person(scope, email, &tokened/1, name: "Ada")

      other = unique_person_email()

      assert {:error, %Ecto.Changeset{}} =
               People.invite_person(scope, other, &tokened/1, name: "Ada\u0000")

      refute Accounts.get_person_by_email(other)
    end

    test "an invitation again without a name, or with an empty one, keeps the name" do
      manager = person_fixture()
      Ehos.AuthorityFixtures.bind_role(manager, "ehos.administrator")
      scope = Scope.for_person(manager)
      email = unique_person_email()

      {:ok, _, _} = People.invite_person(scope, email, &tokened/1, name: "Ada")
      {:ok, _, _} = People.invite_person(scope, email, &tokened/1, name: "")
      {:ok, _, _} = People.invite_person(scope, email, &tokened/1, name: "   ")
      {:ok, _, _} = People.invite_person(scope, email, &tokened/1)

      assert Accounts.get_person_by_email(email).name == "Ada"
    end
  end

  describe "People.invite_person/4 by mail" do
    @describetag evidence: "D-122"

    test "names the person who invited, and the invited person's address, in both parts" do
      manager = person_fixture()
      {:ok, manager} = Repo.update(Person.name_changeset(manager, %{name: "Anna Nowak"}))
      Ehos.AuthorityFixtures.bind_role(manager, "ehos.administrator")
      email = unique_person_email()

      {:ok, _, :mailed} = People.invite_person(Scope.for_person(manager), email, &tokened/1)

      assert_received {:email, %Swoosh.Email{to: [{"", ^email}]} = sent}

      for part <- [sent.html_body, sent.text_body] do
        assert part =~ "Anna Nowak (#{manager.email}) invited you"
        assert part =~ email
      end
    end
  end

  describe "People.invite_person/4 and the console" do
    @describetag evidence: "D-131"

    test "binds ehos.member to the person invited, once, and records it" do
      manager = person_fixture()
      Ehos.AuthorityFixtures.bind_role(manager, "ehos.administrator")
      scope = Scope.for_person(manager)
      email = unique_person_email()

      {:ok, person, _} = People.invite_person(scope, email, &tokened/1)
      {:ok, _, _} = People.invite_person(scope, email, &tokened/1)

      assert Ehos.Authority.console?(person)

      assert [row] =
               Repo.all(
                 from e in Ehos.Audit.Event,
                   where: e.action == "role_binding.bind" and e.subject_id == ^person.id
               )

      assert row.actor_id == manager.id
      assert %{"role" => "ehos.member", "invitation" => true, "binding_id" => id} = row.details
      assert Repo.get!(Ehos.Authority.RoleBinding, id).principal_id == person.id
    end

    # D-47 as D-131 amends it: an invitation binds ehos.member anyway, so it asks nothing of whoever
    # hands its link over.
    test "ehos.member asks nothing of whoever re-invites without mail" do
      invited = person_fixture()
      {:bound, _} = Ehos.Authority.bind_member(invited)

      assert Ehos.RoleBindings.covers?(person_fixture(), invited)
    end
  end

  describe "People.invite_person/4 again" do
    @describetag evidence: "D-35"

    # #446: inviting again is how a link that someone else may have seen is taken away.
    test "takes the earlier link away: only the newest signs in" do
      manager = person_fixture()
      Ehos.AuthorityFixtures.bind_role(manager, "ehos.administrator")
      scope = Scope.for_person(manager)
      email = unique_person_email()

      {:ok, _, :mailed} = People.invite_person(scope, email, &tokened/1)
      first = Base.url_encode64(sent_token(), padding: false)
      {:ok, _, :mailed} = People.invite_person(scope, email, &tokened/1)
      second = Base.url_encode64(sent_token(), padding: false)

      assert Accounts.get_invitation(first) == nil
      assert {%Person{email: ^email}, nil} = Accounts.get_invitation(second)
    end

    test "without a link, as the API invites, still takes the earlier link away" do
      manager = person_fixture()
      Ehos.AuthorityFixtures.bind_role(manager, "ehos.administrator")
      scope = Scope.for_person(manager)
      email = unique_person_email()

      {:ok, _, :mailed} = People.invite_person(scope, email, &tokened/1)
      first = Base.url_encode64(sent_token(), padding: false)

      mock_mail_disabled()

      # D-163: the mailed link is an invitation link, so it is looked up as one.
      assert {%Person{email: ^email}, nil} = Accounts.get_invitation(first)

      {:ok, _, :none} = People.invite_person(scope, email, &tokened/1, hand_link: false)

      assert Accounts.get_invitation(first) == nil
    end
  end

  describe "invite_person/5 and the inviter's check" do
    @describetag evidence: "D-47"

    # #1249: the check comes from the caller, Ehos.People; asked only for a link handed over, with
    # the inviter and the invitee, inside the decision, and refused as :beyond_inviter, recorded.
    test "asks its check for a link alone, and refuses and records what it refuses" do
      manager = person_fixture()
      Ehos.AuthorityFixtures.bind_role(manager, "ehos.administrator")
      scope = Scope.for_person(manager)
      test = self()

      refusing = fn inviter, invitee ->
        send(test, {:asked, inviter.id, invitee.email, Repo.in_transaction?()})
        false
      end

      {:ok, _, :mailed} =
        Accounts.invite_person(scope, unique_person_email(), &tokened/1, refusing, [])

      refute_received {:asked, _, _, _}

      mock_mail_disabled()
      email = unique_person_email()

      assert Accounts.invite_person(scope, email, &tokened/1, refusing, []) ==
               {:error, :beyond_inviter}

      manager_id = manager.id
      assert_received {:asked, ^manager_id, ^email, true}

      assert [%{reason: "beyond_inviter"}] =
               Repo.all(
                 from e in Ehos.Audit.Event,
                   where: e.action == "person.invite" and e.outcome == :refused
               )

      # The refusal rolls the invitation back, the person it registered included.
      assert Accounts.get_person_by_email(email) == nil
    end
  end

  # An absolute link, as the console's own are: the mail's layout leads a button nowhere else.
  defp tokened(token), do: "https://ehos.test/token/#{token}"

  # The token of the link in the one message mailed.
  defp sent_token do
    assert_received {:email, %Swoosh.Email{text_body: body}}
    refute_received {:email, _another}
    [_, rest] = String.split(body, "https://ehos.test/token/", parts: 2)
    [token | _] = String.split(rest, "\n")
    {:ok, token} = Base.url_decode64(token, padding: false)
    token
  end

  defp mock_now(now), do: Hammox.stub(Ehos.ClockMock, :utc_now, fn -> now end)

  defp mock_mail_disabled, do: Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
end
