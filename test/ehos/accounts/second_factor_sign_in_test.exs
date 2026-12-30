defmodule Ehos.Accounts.SecondFactorSignInTest do
  # D-257: what a sign-in decides about a second factor: the mark a password leaves, the refusals
  # and their records, the mail at the limit, a new password after many wrong codes, and that only
  # the check of a factor makes a proof of one (#2818).
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.SecondFactorFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{Authentication, Factors, PersonToken, Scope}
  alias Ehos.Accounts.SecondFactor
  alias Ehos.Accounts.SecondFactor.{RecoveryCode, WrongCodes}
  alias Ehos.Audit.Event

  @moduletag evidence: "D-257"

  # A time at the start of a 30-second step, so a test knows which step a code is of.
  @now ~U[2026-12-22 12:00:00Z]
  @new_password %{"password" => "a new password!", "password_confirmation" => "a new password!"}
  # A change in the settings gives the current password too (#2965).
  @changed Map.put(@new_password, "current_password", "hello world!")

  setup do
    mock_utc_now(@now)
    person = person_fixture() |> set_password()
    %{secret: secret, recovery_codes: recovery_codes} = second_factor_fixture(person)
    %{person: person, secret: secret, recovery_codes: recovery_codes}
  end

  describe "sign_in_with_second_factor/3" do
    test "gives a proof of both factors for the code of the person's phone", c do
      mark = Accounts.second_factor_mark(c.person)

      assert {:ok, {%Authentication{person: person, factors: factors}, []}} =
               Accounts.sign_in_with_second_factor(mark, app_code(c.secret), nil)

      [phone] = SecondFactor.list_factors(c.person)
      assert person.id == c.person.id

      assert factors == %Factors{
               first: :password,
               second: :totp,
               second_at: @now,
               second_id: phone.id
             }
    end

    test "gives a proof for a recovery code too", c do
      mark = Accounts.second_factor_mark(c.person)

      assert {:ok, {%Authentication{factors: factors}, []}} =
               Accounts.sign_in_with_second_factor(mark, hd(c.recovery_codes), nil)

      {:ok, hash} = RecoveryCode.typed_hash(hd(c.recovery_codes))
      used = Repo.get_by!(RecoveryCode, code_hash: hash)

      assert factors == %Factors{
               first: :password,
               second: :recovery_code,
               second_at: @now,
               second_id: used.id
             }
    end

    test "records a wrong code with the person and the kind of factor, never the code", c do
      mark = Accounts.second_factor_mark(c.person)
      wrong = wrong_app_code(c.secret)

      assert Accounts.sign_in_with_second_factor(mark, wrong, nil) == {:error, :invalid_code}

      assert [event] = refused(c.person)

      assert {event.reason, event.details} ==
               {"invalid_second_factor", %{"method" => "password", "second_factor" => "totp"}}

      refute inspect(Map.from_struct(event)) =~ wrong
    end

    test "records no code given, and counts it as no wrong code", c do
      mark = Accounts.second_factor_mark(c.person)

      assert Accounts.sign_in_with_second_factor(mark, "", nil) ==
               {:error, :second_factor_required}

      assert [%Event{reason: "second_factor_required"}] = refused(c.person)
      assert Repo.all(WrongCodes) |> Enum.filter(&(&1.person_id == c.person.id)) == []
    end

    test "past the limit, mails the person and records it once in the window", c do
      mark = Accounts.second_factor_mark(c.person)
      key = "accounts:second_factor:totp:#{c.person.id}:password"
      Ehos.RateLimits.stub_hits(%{key => {:deny, 60_000}})

      assert Accounts.sign_in_with_second_factor(mark, app_code(c.secret), nil) ==
               {:error, {:too_many_attempts, 60_000}}

      assert_received {:email, %Swoosh.Email{subject: "Too many wrong codes for " <> _} = mail}
      assert mail.to == [{"", c.person.email}]
      refute mail.text_body =~ app_code(c.secret)

      assert Accounts.sign_in_with_second_factor(mark, app_code(c.secret), nil) ==
               {:error, {:too_many_attempts, 60_000}}

      refute_received {:email, _mail}
      assert [%Event{reason: "too_many_attempts"}] = refused(c.person)
    end

    test "after 100 wrong codes in a row, is refused and recorded as stopped", c do
      wrong_codes(c.person, 100)
      mark = Accounts.second_factor_mark(c.person)

      assert Accounts.sign_in_with_second_factor(mark, app_code(c.secret), @new_password) ==
               {:error, :stopped}

      assert [%Event{reason: "second_factor_stopped"}] = refused(c.person)
    end

    test "after more than 10 wrong codes, asks for a new password before it checks the code", c do
      wrong_codes(c.person, 11)
      other = c.person |> Accounts.authenticated(:password) |> session()
      mark = Accounts.second_factor_mark(c.person)

      assert {:ok, %{new_password: true}} = Accounts.second_factor_question(mark)

      assert Accounts.sign_in_with_second_factor(mark, app_code(c.secret), nil) ==
               {:error, :new_password_required}

      # The code was not spent: it signs in with the new password.
      assert {:ok, {%Authentication{person: person}, [_ended | _]}} =
               Accounts.sign_in_with_second_factor(mark, app_code(c.secret), @new_password)

      assert Accounts.get_person_by_email_and_password(person.email, "a new password!")
      refute Accounts.get_person_by_session_token(other)
      assert Repo.all(WrongCodes) |> Enum.filter(&(&1.person_id == c.person.id)) == []

      # #2965: the person is told of the new password, as after every change of it.
      email = person.email
      assert_received {:email, %Swoosh.Email{to: [{"", ^email}], subject: "A new password" <> _}}
    end

    test "with 10 wrong codes or fewer, asks for no new password", c do
      wrong_codes(c.person, 10)
      mark = Accounts.second_factor_mark(c.person)

      assert {:ok, %{new_password: false}} = Accounts.second_factor_question(mark)

      assert {:ok, {%Authentication{factors: %Factors{second: :totp}}, []}} =
               Accounts.sign_in_with_second_factor(mark, app_code(c.secret), nil)
    end
  end

  describe "the mark a password leaves" do
    test "ends after 10 minutes", c do
      mark = Accounts.second_factor_mark(c.person)

      mock_utc_now(DateTime.add(@now, 10 * 60))
      assert {:ok, _question} = Accounts.second_factor_question(mark)

      mock_utc_now(DateTime.add(@now, 10 * 60 + 1))
      assert Accounts.second_factor_question(mark) == {:error, :expired}

      assert Accounts.sign_in_with_second_factor(mark, app_code(c.secret), nil) ==
               {:error, :expired}
    end

    test "ends with a new password, a disabling or a forged one", c do
      mark = Accounts.second_factor_mark(c.person)
      {:ok, {_person, _ended}} = Accounts.update_person_password(scope(c.person), @changed)

      assert Accounts.second_factor_question(mark) == {:error, :expired}

      forged = Map.put(Accounts.second_factor_mark(c.person), "person", Ecto.UUID.generate())
      assert Accounts.second_factor_question(forged) == {:error, :expired}
      assert Accounts.second_factor_question("not a mark") == {:error, :expired}
    end

    test "holds nothing to check a password against", c do
      mark = Accounts.second_factor_mark(c.person)

      refute inspect(mark) =~ c.person.hashed_password
      assert Map.keys(mark) == ["at", "password", "person"]
    end
  end

  describe "a new password" do
    test "starts the count of wrong codes again", c do
      wrong_codes(c.person, 50)
      {:ok, {_person, _ended}} = Accounts.update_person_password(scope(c.person), @changed)

      assert Repo.all(WrongCodes) |> Enum.filter(&(&1.person_id == c.person.id)) == []
    end
  end

  describe "a sign-in link" do
    test "is used only with the code, and a refused code leaves it unused", c do
      {token, _hashed} = generate_person_magic_link_token(c.person)

      assert Accounts.log_in_by_link(token, nil) == {:error, :second_factor_required}
      assert Accounts.log_in_by_link(token, wrong_app_code(c.secret)) == {:error, :invalid_code}
      assert Accounts.login_person_by_magic_link(token) == {:error, :second_factor_required}
      assert Accounts.get_person_by_magic_link_token(token)

      assert {:ok, {%Authentication{factors: %Factors{first: :mailbox, second: :totp}}, []}} =
               Accounts.log_in_by_link(token, app_code(c.secret))

      refute Accounts.get_person_by_magic_link_token(token)

      assert c.person |> refused() |> Enum.map(&{&1.reason, &1.details}) |> Enum.sort() == [
               {"invalid_second_factor", %{"method" => "magic_link", "second_factor" => "totp"}},
               {"second_factor_required", %{"method" => "magic_link"}},
               {"second_factor_required", %{"method" => "magic_link"}}
             ]
    end
  end

  describe "an invitation link without a password" do
    test "is used only with the code" do
      person = unconfirmed_person_fixture()
      %{secret: secret} = second_factor_fixture(person)
      _ = Ehos.Authority.bind_member(person)
      {token, row} = PersonToken.build_invitation_token(person, nil)
      Repo.insert!(row)

      assert Accounts.accept_invitation(token, :no_password, nil) ==
               {:error, :second_factor_required}

      assert {:ok, {%Authentication{factors: factors}, [_invitation], nil}} =
               Accounts.accept_invitation(token, :no_password, app_code(secret))

      [phone] = SecondFactor.list_factors(person)

      assert factors == %Factors{
               first: :mailbox,
               second: :totp,
               second_at: @now,
               second_id: phone.id
             }

      assert Accounts.accept_invitation(token, :no_password, nil) == {:error, :not_found}
    end
  end

  describe "generate_person_session_token/3" do
    test "refuses a proof without the second factor of a person who has one, and records it", c do
      proof = Accounts.authenticated(c.person, :password)

      assert Accounts.generate_person_session_token(proof, nil, "password") ==
               {:error, :second_factor_required}

      assert Repo.all(from t in PersonToken, where: t.person_id == ^c.person.id) == []
      assert [%Event{reason: "second_factor_required"}] = refused(c.person)
    end

    test "records the kind of the second factor with the sign-in", c do
      mark = Accounts.second_factor_mark(c.person)
      {:ok, {proof, []}} = Accounts.sign_in_with_second_factor(mark, app_code(c.secret), nil)

      assert {:ok, _token} = Accounts.generate_person_session_token(proof, nil, "password")

      assert [%Event{details: %{"method" => "password", "second_factor" => "totp"}}] =
               Repo.all(
                 from e in Event,
                   where:
                     e.action == "session.sign_in" and e.outcome == :allowed and
                       e.actor_id == ^c.person.id
               )
    end
  end

  # #2905: a factor removed between its check and the session's start ends the sign-in, since the
  # removal ended only the sessions it saw. The removal takes the person's lock, as the start does.
  describe "generate_person_session_token/3, for a factor removed after it answered" do
    test "starts no session after a code of the phone removed, and records it", c do
      mark = Accounts.second_factor_mark(c.person)
      {:ok, {proof, []}} = Accounts.sign_in_with_second_factor(mark, app_code(c.secret), nil)
      [phone] = SecondFactor.list_factors(c.person)
      {:ok, _removed} = SecondFactor.remove_factor(c.person, phone.id)

      assert Accounts.generate_person_session_token(proof, nil, "password") == {:error, :changed}
      assert Repo.all(from t in PersonToken, where: t.person_id == ^c.person.id) == []
      assert [%Event{reason: "changed"}] = refused(c.person)
    end

    test "starts no session after the passkey removed, used alone", c do
      authenticator = passkey_fixture(c.person)
      {:ok, proof} = Accounts.log_in_by_passkey(rp(), passkey_used(authenticator))
      passkey = Enum.find(SecondFactor.list_factors(c.person), &(&1.kind == :passkey))
      {:ok, _removed} = SecondFactor.remove_factor(c.person, passkey.id)

      assert Accounts.generate_person_session_token(proof, nil, "passkey") == {:error, :changed}
    end

    test "starts no session after the passkey removed, given after a password", c do
      authenticator = passkey_fixture(c.person)
      passkey = Enum.find(SecondFactor.list_factors(c.person), &(&1.kind == :passkey))
      mark = Accounts.second_factor_mark(c.person)
      answer = {:passkey, rp(), passkey_used(authenticator, c.person)}

      assert {:ok, {%Authentication{factors: factors} = proof, []}} =
               Accounts.sign_in_with_second_factor(mark, answer, nil)

      assert factors == %Factors{
               first: :password,
               second: :passkey,
               second_at: @now,
               second_id: passkey.id
             }

      {:ok, _removed} = SecondFactor.remove_factor(c.person, passkey.id)

      assert Accounts.generate_person_session_token(proof, nil, "password") == {:error, :changed}
    end

    test "starts no session after a recovery code, once the last factor is removed", c do
      mark = Accounts.second_factor_mark(c.person)
      {:ok, {proof, []}} = Accounts.sign_in_with_second_factor(mark, hd(c.recovery_codes), nil)
      [phone] = SecondFactor.list_factors(c.person)
      {:ok, %{last: true}} = SecondFactor.remove_factor(c.person, phone.id)

      assert Accounts.generate_person_session_token(proof, nil, "password") == {:error, :changed}
    end

    test "starts the session when another factor was removed", c do
      authenticator = passkey_fixture(c.person)
      {:ok, proof} = Accounts.log_in_by_passkey(rp(), passkey_used(authenticator))
      phone = Enum.find(SecondFactor.list_factors(c.person), &(&1.kind == :totp))
      {:ok, _removed} = SecondFactor.remove_factor(c.person, phone.id)

      assert {:ok, _token} = Accounts.generate_person_session_token(proof, nil, "passkey")
    end
  end

  # #2818: a proof of a sign-in is made by one private function of Ehos.Accounts, which the check
  # of the factors calls. A struct of it built anywhere else in lib/ fails here.
  describe "the proof of a sign-in" do
    test "is built in one place only" do
      built =
        for file <- Path.wildcard("lib/**/*.ex"),
            function <- built_in(file),
            do: {file, function}

      assert built == [{"lib/ehos/accounts.ex", :proof}]
    end
  end

  ## Helpers

  defp rp, do: EhosWeb.Passkeys.relying_party()

  # The answer of `authenticator` to a challenge for `person`, or of the log-in page for `nil`,
  # with the challenge put back.
  defp passkey_used(authenticator, person \\ nil) do
    {bytes, options} = Accounts.passkey_options(person, rp())
    {_authenticator, answer} = Ehos.SoftAuthenticator.assert(authenticator, options, rp().origin)
    Map.put(answer, :challenge, bytes)
  end

  defp refused(person) do
    Repo.all(
      from e in Event,
        where:
          e.action == "session.sign_in" and e.outcome == :refused and
            e.subject_id == ^person.id,
        order_by: [desc: e.occurred_at]
    )
  end

  defp session(%Authentication{} = proof) do
    {token, row} = PersonToken.build_session_token(proof, nil)
    Repo.insert!(row)
    token
  end

  defp scope(person), do: Scope.for_person(Accounts.get_person!(person.id))

  defp wrong_codes(person, count) do
    Repo.insert_all(WrongCodes, [
      %{person_id: person.id, first_factor: :password, count: count, updated_at: @now}
    ])
  end

  # The functions of `file` whose bodies build an `Authentication` struct: a struct in a pattern,
  # on the left of `=`, `<-` or `->`, or in a function's head, only reads one.
  defp built_in(file) do
    {:ok, ast} = file |> File.read!() |> Code.string_to_quoted()

    {_ast, built} =
      Macro.prewalk(ast, [], fn
        {kind, _meta, [head, body]} = node, acc when kind in [:def, :defp] ->
          name = head |> strip_when() |> elem(0)
          if builds?(body), do: {node, [name | acc]}, else: {node, acc}

        node, acc ->
          {node, acc}
      end)

    Enum.reverse(built)
  end

  defp strip_when({:when, _meta, [head | _guards]}), do: strip_when(head)
  defp strip_when({name, _meta, _args}), do: {name}

  defp builds?(ast) do
    {_ast, found} =
      Macro.prewalk(ast, false, fn
        {op, meta, [_pattern, right]}, found when op in [:=, :<-] ->
          {{op, meta, [nil, right]}, found}

        {:->, meta, [_patterns, right]}, found ->
          {{:->, meta, [[], right]}, found}

        {:%, _meta, [{:__aliases__, _alias_meta, aliases}, _fields]} = node, found ->
          {node, found or List.last(aliases) == :Authentication}

        {struct, _meta, [{:__aliases__, _alias_meta, aliases} | _fields]} = node, found
        when struct in [:struct, :struct!] ->
          {node, found or List.last(aliases) == :Authentication}

        node, found ->
          {node, found}
      end)

    found
  end

  defp mock_utc_now(now), do: Hammox.stub(Ehos.ClockMock, :utc_now, fn -> now end)
end
