defmodule Ehos.Accounts.OwnSecondFactorsTest do
  # D-257: a person's changes to their own second factors: a recent sign-in, with the factor if
  # they have one; the mailbox before the first; the other sessions ended; and each recorded.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.SecondFactorFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{MailboxCode, PersonToken, Scope, SecondFactor}
  alias Ehos.Audit.Event

  @moduletag evidence: "D-257"

  setup do
    person = person_fixture() |> set_password()
    %{person: person, secret: SecondFactor.new_app_secret()}
  end

  describe "add_own_phone/4, the first phone" do
    test "with a session signed in with a link alone, is refused: the link may have been handed over",
         c do
      {scope, keep} = signed_in(c.person, {:mailbox, nil})

      assert Accounts.add_own_phone(scope, phone(c, "Phone"), nil, keep) ==
               {:error, :mailbox_required}

      assert Accounts.list_own_second_factors(scope) == []
    end

    test "with a password alone, is refused and adds nothing", c do
      {scope, keep} = signed_in(c.person, {:password, nil})

      assert Accounts.add_own_phone(scope, phone(c, "Phone"), nil, keep) ==
               {:error, :mailbox_required}

      assert Accounts.list_own_second_factors(scope) == []

      assert events(c.person, "person.second_factor_add") == [
               {:refused, "mailbox_required", %{}}
             ]
    end

    test "with the link EHOS mails, in the session that asked for it, once", c do
      {scope, keep} = signed_in(c.person, {:password, nil})

      assert Accounts.request_second_factor_link(scope, keep, &"https://console.example/sf/#{&1}") ==
               :ok

      assert_received {:email, %Swoosh.Email{subject: "Add a second factor" <> _} = mail}

      [token] =
        Regex.run(~r{https://console\.example/sf/([\w-]+)}, mail.text_body,
          capture: :all_but_first
        )

      assert Accounts.second_factor_link(scope, keep, token) == :ok

      assert {:ok, %{recovery_codes: codes, ended: []}} =
               Accounts.add_own_phone(scope, phone(c, "Work phone"), {:link, token}, keep)

      assert length(codes) == 10
      assert Accounts.second_factor_link(scope, keep, token) == {:error, :invalid_link}

      assert [{"Work phone", :totp}] =
               scope |> Accounts.list_own_second_factors() |> Enum.map(&{&1.name, &1.kind})

      assert events(c.person, "person.second_factor_add") == [
               {:allowed, nil, %{"second_factor" => "totp"}}
             ]

      assert_received {:email, %Swoosh.Email{subject: "A phone was added on " <> _}}

      # The session in use counts the code it just gave, so the page goes on without a sign-in.
      assert Accounts.own_second_factors_changeable?(scope_of(keep))
    end

    test "with a wrong code, leaves the link unused", c do
      {scope, keep} = signed_in(c.person, {:password, nil})
      token = second_factor_link(c.person, keep)
      wrong = {c.secret, "Phone", wrong_app_code(c.secret)}

      assert Accounts.add_own_phone(scope, wrong, {:link, token}, keep) ==
               {:error, :invalid_code}

      assert Accounts.second_factor_link(scope, keep, token) == :ok
    end

    # #2943: someone else signed in as the person, who is forwarded the link, adds nothing with it.
    test "with the link asked for in another session of the person, is refused and leaves the link to that session",
         c do
      {scope, asked_in} = signed_in(c.person, {:password, nil})
      token = second_factor_link(c.person, asked_in)
      other = session_token_with(c.person, {:password, nil})

      assert Accounts.second_factor_link(scope, other, token) == {:error, :another_session}

      assert Accounts.add_own_phone(scope, phone(c, "Phone"), {:link, token}, other) ==
               {:error, :mailbox_required}

      assert Accounts.list_own_second_factors(scope) == []
      assert Accounts.second_factor_link(scope, asked_in, token) == :ok

      assert {:ok, %{recovery_codes: [_ | _]}} =
               Accounts.add_own_phone(scope, phone(c, "Phone"), {:link, token}, asked_in)
    end

    # A reissue, and a sign-in again by the person over their own session, keep its sign-in.
    test "with the link, in the session that asked for it after a reissue and a sign-in again over it",
         c do
      sign_in = PersonToken.new_sign_in_sid()
      asked_in = session_token_with(c.person, {:password, nil}, sign_in)
      token = second_factor_link(c.person, asked_in)
      {:ok, reissued} = Accounts.reissue_person_session_token(asked_in)
      again = session_token_with(c.person, {:password, nil}, sign_in)
      scope = scope_of(again)

      assert Accounts.second_factor_link(scope, reissued, token) == :ok

      assert {:ok, %{recovery_codes: [_ | _]}} =
               Accounts.add_own_phone(scope, phone(c, "Phone"), {:link, token}, again)
    end

    test "with the link asked for before a new sign-in, is refused there; a new link works", c do
      {_scope, before} = signed_in(c.person, {:password, nil})
      token = second_factor_link(c.person, before)
      {scope, keep} = signed_in(c.person, {:password, nil})

      assert Accounts.second_factor_link(scope, keep, token) == {:error, :another_session}

      assert Accounts.request_second_factor_link(scope, keep, &"https://console.example/sf/#{&1}") ==
               :ok

      assert_received {:email, %Swoosh.Email{text_body: body}}
      [new] = Regex.run(~r{https://console\.example/sf/([\w-]+)}, body, capture: :all_but_first)

      assert Accounts.second_factor_link(scope, keep, new) == :ok
    end

    test "with a link from before links named their session, is refused", c do
      {scope, keep} = signed_in(c.person, {:password, nil})
      {token, row} = PersonToken.build_email_token(c.person, "second_factor")
      Repo.insert!(row)

      assert Accounts.second_factor_link(scope, keep, token) == {:error, :invalid_link}

      assert Accounts.add_own_phone(scope, phone(c, "Phone"), {:link, token}, keep) ==
               {:error, :mailbox_required}
    end

    # #2943: someone who signed in with a forwarded mail, and is forwarded this link too, adds no
    # factor. A mailed link signs in with :mailbox, as a reset and an invitation do.
    test "a session signed in with a mailed link asks for no link", c do
      {scope, keep} = signed_in(c.person, {:mailbox, nil})

      refute Accounts.second_factor_link_askable?(scope, keep)

      assert Accounts.request_second_factor_link(scope, keep, & &1) ==
               {:error, :password_sign_in_required}

      refute_received {:email, _mail}
    end

    test "a link is refused in its session once the person signed in again there with a mailed link",
         c do
      sign_in = PersonToken.new_sign_in_sid()
      asked_in = session_token_with(c.person, {:password, nil}, sign_in)
      token = second_factor_link(c.person, asked_in)
      again = session_token_with(c.person, {:mailbox, nil}, sign_in)
      scope = scope_of(again)

      assert Accounts.second_factor_link(scope, again, token) ==
               {:error, :password_sign_in_required}

      assert Accounts.add_own_phone(scope, phone(c, "Phone"), {:link, token}, again) ==
               {:error, :mailbox_required}

      assert Accounts.second_factor_link(scope, asked_in, token) == :ok
    end

    test "a link is asked for only from a session of the person", c do
      {scope, _keep} = signed_in(c.person, {:password, nil})
      stranger = session_token_with(person_fixture(), {:password, nil})

      assert Accounts.request_second_factor_link(scope, stranger, & &1) ==
               {:error, :sign_in_again}

      assert Accounts.request_second_factor_link(scope, nil, & &1) == {:error, :sign_in_again}
      refute_received {:email, _mail}
    end

    test "with a wrong code, leaves a people manager's code unused", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {scope, keep} = signed_in(c.person, {:password, nil})

      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(manager_scope(), c.person, :second_factor)

      wrong = {c.secret, "Phone", wrong_app_code(c.secret)}

      assert Accounts.add_own_phone(scope, wrong, {:code, code}, keep) == {:error, :invalid_code}

      assert {:ok, %{recovery_codes: [_ | _]}} =
               Accounts.add_own_phone(scope, phone(c, "Phone"), {:code, code}, keep)
    end

    test "with a link of another person, is refused", c do
      {scope, keep} = signed_in(c.person, {:password, nil})
      other = person_fixture()
      token = second_factor_link(other, session_token_with(other, {:password, nil}))

      assert Accounts.add_own_phone(scope, phone(c, "Phone"), {:link, token}, keep) ==
               {:error, :mailbox_required}
    end

    test "with a people manager's code, where EHOS sends no mail", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {scope, keep} = signed_in(c.person, {:password, nil})
      assert Accounts.request_second_factor_link(scope, keep, & &1) == {:error, :mail_required}

      assert {:ok, {code, _expires_at}} =
               Accounts.give_mailbox_code(manager_scope(), c.person, :second_factor)

      assert {:ok, %{recovery_codes: [_ | _]}} =
               Accounts.add_own_phone(scope, phone(c, "Phone"), {:code, code}, keep)

      assert Accounts.give_mailbox_code(manager_scope(), c.person, :second_factor) ==
               {:error, :has_second_factor}
    end
  end

  # #2913: the page checks a people manager's code at the step for the mailbox, and adding the
  # first factor uses it.
  describe "check_second_factor_code/2" do
    setup do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      :ok
    end

    test "accepts the person's code and leaves it for the first factor", c do
      {scope, keep} = signed_in(c.person, {:password, nil})

      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(manager_scope(), c.person, :second_factor)

      assert Accounts.check_second_factor_code(scope, code) == :ok
      assert Accounts.check_second_factor_code(scope, code) == :ok

      assert {:ok, %{recovery_codes: [_ | _]}} =
               Accounts.add_own_phone(scope, phone(c, "Phone"), {:code, code}, keep)

      # The session in use counts the factor just added, and needs no code any more.
      assert Accounts.check_second_factor_code(scope_of(keep), code) ==
               {:error, :has_second_factor}
    end

    test "refuses a wrong code, and another person's", c do
      {scope, _keep} = signed_in(c.person, {:password, nil})

      {:ok, {others, _expires_at}} =
        Accounts.give_mailbox_code(manager_scope(), person_fixture(), :second_factor)

      assert Accounts.check_second_factor_code(scope, "WRONGCODE1") == {:error, :invalid_code}
      assert Accounts.check_second_factor_code(scope, others) == {:error, :invalid_code}
      assert Accounts.check_second_factor_code(scope, nil) == {:error, :invalid_code}

      assert events(c.person, "person.second_factor_add") ==
               List.duplicate({:refused, "invalid_code", %{}}, 3)
    end

    test "refuses, and records, a code another person gave to an administrator of the platform",
         c do
      manager = person_fixture()

      {code, row} =
        MailboxCode.build(c.person, :second_factor, manager.id, DateTime.utc_now(:second))

      Repo.insert!(row)
      bind_role(c.person, "ehos.administrator")
      {scope, _keep} = signed_in(c.person, {:password, nil})

      assert Accounts.check_second_factor_code(scope, code) == {:error, :platform_administrator}

      assert events(c.person, "person.second_factor_add") ==
               [{:refused, "platform_administrator", %{}}]
    end

    test "refuses past the limit, before it checks the code", c do
      key = "accounts:mailbox_code_attempts:#{c.person.id}"
      Ehos.RateLimits.stub_hits(%{key => {:deny, 90_000}})
      {scope, _keep} = signed_in(c.person, {:password, nil})

      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(manager_scope(), c.person, :second_factor)

      assert Accounts.check_second_factor_code(scope, code) ==
               {:error, {:too_many_attempts, 90_000}}
    end

    test "refuses without a recent sign-in", c do
      {scope, _keep} = signed_in(c.person, {:password, nil})
      stale = put_in(scope.person.authenticated_at, DateTime.add(DateTime.utc_now(), -1, :hour))

      assert Accounts.check_second_factor_code(stale, "WRONGCODE1") == {:error, :sign_in_again}
    end
  end

  describe "a person who has a phone" do
    setup c do
      %{secret: first} = second_factor_fixture(c.person)
      %{first: first}
    end

    test "adds another without the mailbox, and ends the other sessions only", c do
      other = session_token_with(c.person, {:password, :totp})
      {scope, keep} = signed_in(c.person, {:password, :totp})

      assert {:ok, %{recovery_codes: nil, ended: [ended]}} =
               Accounts.add_own_phone(scope, phone(c, "Second"), nil, keep)

      assert ended.token == other
      assert Accounts.get_person_by_session_token(other) == nil
      assert {%{id: id}, _at} = Accounts.get_person_by_session_token(keep)
      assert id == c.person.id
    end

    test "changes nothing from a session that ended meanwhile", c do
      {scope, keep} = signed_in(c.person, {:password, :totp})
      Repo.delete_all(from t in PersonToken, where: t.token == ^keep)

      assert Accounts.add_own_phone(scope, phone(c, "Second"), nil, keep) ==
               {:error, :sign_in_again}

      assert Accounts.new_own_recovery_codes(scope, keep) == {:error, :sign_in_again}
    end

    test "changes nothing with a session signed in without the code", c do
      {scope, keep} = signed_in(c.person, {:password, nil})

      refute Accounts.own_second_factors_changeable?(scope)

      assert Accounts.add_own_phone(scope, phone(c, "Second"), nil, keep) ==
               {:error, :sign_in_again}

      assert Accounts.new_own_recovery_codes(scope, keep) == {:error, :sign_in_again}
    end

    test "changes nothing without a recent sign-in", c do
      {_scope, keep} = signed_in(c.person, {:password, :totp})
      override_token_authenticated_at(keep, DateTime.add(DateTime.utc_now(), -11, :minute))
      scope = scope_of(keep)

      [factor] = Accounts.list_own_second_factors(scope)
      assert Accounts.remove_own_second_factor(scope, factor.id, keep) == {:error, :sign_in_again}
    end

    test "names it again, and only their own", c do
      {scope, _keep} = signed_in(c.person, {:password, :totp})
      [factor] = Accounts.list_own_second_factors(scope)

      assert {:ok, %{name: "Old phone"}} =
               Accounts.rename_own_second_factor(scope, factor.id, "  Old phone ")

      assert {:error, %Ecto.Changeset{}} = Accounts.rename_own_second_factor(scope, factor.id, "")

      %{secret: _} = second_factor_fixture(stranger = person_fixture())
      [theirs] = Accounts.list_own_second_factors(Scope.for_person(stranger))

      assert Accounts.rename_own_second_factor(scope, theirs.id, "Mine") == {:error, :not_found}
      assert Accounts.rename_own_second_factor(scope, "not an id", "Mine") == {:error, :not_found}
    end

    test "removes the last, and its recovery codes end with it", c do
      %{recovery_codes: [code | _]} = %{recovery_codes: new_codes(c.person)}
      {scope, keep} = signed_in(c.person, {:password, :totp})
      [factor] = Accounts.list_own_second_factors(scope)
      other = session_token_with(c.person, {:password, :totp})
      before = Accounts.get_person!(c.person.id).terminals_signed_out_at

      assert {:ok, %{last: true, ended: [ended]}} =
               Accounts.remove_own_second_factor(scope, factor.id, keep)

      assert ended.token == other
      assert Accounts.get_person!(c.person.id).terminals_signed_out_at != before
      assert_received {:email, %Swoosh.Email{subject: "A phone was removed on " <> _}}

      refute Accounts.second_factor?(c.person)

      assert SecondFactor.check_recovery_code(c.person, :password, code) ==
               {:error, :invalid_code}

      assert events(c.person, "person.second_factor_remove") == [
               {:allowed, nil, %{"second_factor" => "totp"}}
             ]
    end

    test "makes new recovery codes, and the old ones end", c do
      [old | _] = new_codes(c.person)
      {scope, keep} = signed_in(c.person, {:password, :totp})

      assert {:ok, %{recovery_codes: codes, ended: []}} =
               Accounts.new_own_recovery_codes(scope, keep)

      assert length(codes) == 10
      assert SecondFactor.check_recovery_code(c.person, :password, old) == {:error, :invalid_code}

      assert {:ok, %{left: 9}} =
               SecondFactor.check_recovery_code(c.person, :password, hd(codes))
    end

    test "asks for no link", c do
      {scope, keep} = signed_in(c.person, {:password, :totp})

      assert Accounts.request_second_factor_link(scope, keep, & &1) ==
               {:error, :has_second_factor}
    end
  end

  describe "add_own_passkey/4" do
    test "the first, with a password alone, is refused and adds nothing", c do
      {scope, keep} = signed_in(c.person, {:password, nil})

      assert Accounts.add_own_passkey(scope, new_passkey(scope, "Laptop"), nil, keep) ==
               {:error, :mailbox_required}

      assert Accounts.list_own_second_factors(scope) == []
    end

    test "the first, with a people manager's code, shows recovery codes and counts for the session",
         c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
      {scope, keep} = signed_in(c.person, {:password, nil})

      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(manager_scope(), c.person, :second_factor)

      assert {:ok, %{recovery_codes: codes, ended: []}} =
               Accounts.add_own_passkey(scope, new_passkey(scope, "Laptop"), {:code, code}, keep)

      assert length(codes) == 10

      assert scope |> Accounts.list_own_second_factors() |> Enum.map(&{&1.name, &1.kind}) == [
               {"Laptop", :passkey}
             ]

      assert Accounts.passkey?(c.person)
      assert Accounts.own_second_factors_changeable?(scope_of(keep))
      assert keep |> session_row() |> PersonToken.factors() |> Map.get(:second) == :passkey

      assert events(c.person, "person.second_factor_add") == [
               {:allowed, nil, %{"second_factor" => "passkey"}}
             ]

      assert [%{change: :passkey_added}] = SecondFactor.take_notices(c.person)
    end

    test "beside a phone, needs no mailbox, ends the other sessions and mails the person", c do
      second_factor_fixture(c.person)
      other = session_token_with(c.person, {:password, :totp})
      {scope, keep} = signed_in(c.person, {:password, :totp})

      assert {:ok, %{recovery_codes: nil, ended: [ended]}} =
               Accounts.add_own_passkey(scope, new_passkey(scope, "Key"), nil, keep)

      assert ended.token == other
      assert_received {:email, %Swoosh.Email{subject: "A passkey was added on " <> _}}
    end

    test "refuses an answer that is not to its challenge, and adds nothing", c do
      second_factor_fixture(c.person)
      {scope, keep} = signed_in(c.person, {:password, :totp})
      {_challenge, name, registration} = new_passkey(scope, "Key")
      {other, _name, _registration} = new_passkey(scope, "Other")

      assert Accounts.add_own_passkey(scope, {other, name, registration}, nil, keep) ==
               {:error, :invalid_passkey}

      assert [%{kind: :totp}] = Accounts.list_own_second_factors(scope)
    end

    test "refuses a passkey the person holds already", c do
      second_factor_fixture(c.person)
      {scope, keep} = signed_in(c.person, {:password, :totp})
      authenticator = passkey_fixture(c.person)
      rp = EhosWeb.Passkeys.relying_party()
      {challenge, options} = Accounts.new_passkey(scope, rp)
      {_authenticator, again} = Ehos.SoftAuthenticator.register(authenticator, options, rp.origin)

      assert Accounts.add_own_passkey(scope, {challenge, "Key", again}, nil, keep) ==
               {:error, :known_passkey}
    end

    # The refusal does not tell the person that another account holds the passkey.
    test "refuses another person's passkey as one that is not valid", c do
      second_factor_fixture(c.person)
      {scope, keep} = signed_in(c.person, {:password, :totp})
      authenticator = passkey_fixture(person_fixture())
      rp = EhosWeb.Passkeys.relying_party()
      {challenge, options} = Accounts.new_passkey(scope, rp)
      {_authenticator, again} = Ehos.SoftAuthenticator.register(authenticator, options, rp.origin)

      assert Accounts.add_own_passkey(scope, {challenge, "Key", again}, nil, keep) ==
               {:error, :invalid_passkey}

      # A name that is not valid is refused first, whoever holds the passkey.
      {challenge, options} = Accounts.new_passkey(scope, rp)
      {_authenticator, again} = Ehos.SoftAuthenticator.register(authenticator, options, rp.origin)

      assert {:error, %Ecto.Changeset{} = changeset} =
               Accounts.add_own_passkey(scope, {challenge, "", again}, nil, keep)

      assert errors_on(changeset) == %{name: ["can't be blank"]}

      assert [%{kind: :totp}] = Accounts.list_own_second_factors(scope)
    end

    test "is removed as a phone is, and the mail and the record name a passkey", c do
      second_factor_fixture(c.person)
      passkey_fixture(c.person)
      {scope, keep} = signed_in(c.person, {:password, :passkey})
      [_phone, passkey] = Accounts.list_own_second_factors(scope)

      assert {:ok, %{last: false, kind: :passkey}} =
               Accounts.remove_own_second_factor(scope, passkey.id, keep)

      refute Accounts.passkey?(c.person)
      assert_received {:email, %Swoosh.Email{subject: "A passkey was removed on " <> _}}

      assert events(c.person, "person.second_factor_remove") == [
               {:allowed, nil, %{"second_factor" => "passkey"}}
             ]
    end
  end

  test "a link is mailed at most 3 times an hour", c do
    key = "accounts:second_factor_links:#{c.person.id}"
    Ehos.RateLimits.stub_hits(%{key => {:deny, 60_000}})
    {scope, keep} = signed_in(c.person, {:password, nil})

    assert Accounts.request_second_factor_link(scope, keep, & &1) == {:error, :too_many_links}
    refute_received {:email, _mail}
  end

  defp phone(c, name), do: {c.secret, name, app_code(c.secret)}

  # What the settings page passes for a new passkey that a software authenticator made.
  defp new_passkey(scope, name) do
    rp = EhosWeb.Passkeys.relying_party()
    {challenge, options} = Accounts.new_passkey(scope, rp)

    {_authenticator, registration} =
      Ehos.SoftAuthenticator.register(Ehos.SoftAuthenticator.new(), options, rp.origin)

    {challenge, name, registration}
  end

  defp session_row(token), do: Repo.get_by!(PersonToken, token: token, context: "session")

  defp signed_in(person, factors) do
    token = session_token_with(person, factors)
    {scope_of(token), token}
  end

  defp scope_of(token) do
    {person, _at} = Accounts.get_person_by_session_token(token)
    Scope.for_person(person)
  end

  defp new_codes(person) do
    {:ok, codes} = SecondFactor.new_recovery_codes(person)
    codes
  end

  defp manager_scope do
    manager = person_fixture()
    bind_role(manager, "ehos.administrator")
    Scope.for_person(manager)
  end

  defp events(person, action) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.subject_id == ^person.id,
        order_by: [asc: e.occurred_at, asc: e.id],
        select: {e.outcome, e.reason, e.details}
    )
  end
end
