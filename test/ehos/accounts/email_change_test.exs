defmodule Ehos.Accounts.EmailChangeTest do
  # D-257: a change of a person's email address is confirmed from both mailboxes, the old one and
  # the new one, or from the new one and a code a people manager gives once the old one is lost.
  use Ehos.DataCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.{MailboxCode, Person, PersonToken, Scope}
  alias Ehos.Audit.Event

  @moduletag evidence: "D-257"

  setup do
    person = person_fixture() |> set_password()
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{person: person, scope: Scope.for_person(person), administrator: administrator}
  end

  describe "request_email_change/3" do
    test "mails a link to the old address and a link to the new one, and changes nothing", c do
      new_email = unique_person_email()

      assert {:ok, %Person{}} =
               Accounts.request_email_change(c.scope, %{"email" => new_email}, &url/1)

      {old_link, new_link} = links(c.person.email, new_email)
      assert old_link != new_link
      assert Repo.get!(Person, c.person.id).email == c.person.email

      assert %{old_email: old, new_email: ^new_email, old_confirmed?: false} =
               Accounts.email_change(c.scope)

      assert old == c.person.email
    end

    test "tells the old mailbox the new address, and what to do if it was not its owner", c do
      new_email = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => new_email}, &url/1)

      assert_received {:email, %Swoosh.Email{to: [{"", old}], text_body: body}}
      assert old == c.person.email
      assert body =~ new_email
      assert body =~ "change your password"
    end

    test "is refused past three requests an hour, and mails nothing", c do
      key = "accounts:email_change_requests:#{c.person.id}"
      Ehos.RateLimits.stub_hits(%{key => {:deny, 1000}})

      assert Accounts.request_email_change(c.scope, %{"email" => unique_person_email()}, &url/1) ==
               {:error, :too_many_links}

      assert_received {:hit, ^key, 3_600_000, 3, 1}
      refute_received {:email, _email}
      assert Accounts.email_change(c.scope) == nil

      assert [%Event{outcome: :refused, reason: "too_many_links"}] =
               events("person.email_change_request")
    end

    test "records a refusal only within the bound, as the person can repeat it", c do
      bound = "person.email_change_request_refused_in_decision:principal:#{c.person.id}"

      Ehos.RateLimits.stub_hits(%{
        "accounts:email_change_requests:#{c.person.id}" => {:deny, 1000},
        bound => {:deny, 0}
      })

      assert Accounts.request_email_change(c.scope, %{"email" => unique_person_email()}, &url/1) ==
               {:error, :too_many_links}

      assert_received {:hit, ^bound, _window, _limit, 1}
      assert events("person.email_change_request") == []
    end

    test "reads the person's address again, not the copy the scope holds", c do
      first = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => first}, &url/1)
      {old_link, new_link} = links(c.person.email, first)
      {:ok, _waiting} = Accounts.confirm_email_change(c.scope, old_link)
      {:ok, {:changed, _person}} = Accounts.confirm_email_change(c.scope, new_link)

      # Another tab still holds the old address in its scope.
      second = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => second}, &url/1)

      # The link for the old mailbox went to the address the person has now.
      {old_link, _new_link} = links(first, second)
      assert %{old_email: ^first, new_email: ^second} = Accounts.email_change(c.scope)
      assert {:ok, {%{new_email: ^second}, :old}} = Accounts.email_change_link(c.scope, old_link)
    end

    test "replaces a change asked for before, whose links then end", c do
      first = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => first}, &url/1)
      {first_old, _first_new} = links(c.person.email, first)

      second = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => second}, &url/1)

      assert Accounts.confirm_email_change(c.scope, first_old) == {:error, :invalid_link}
      assert %{new_email: ^second} = Accounts.email_change(c.scope)
    end

    test "is recorded, keeping nothing of the address asked for nor of the links", c do
      new_email = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => new_email}, &url/1)
      {old_link, new_link} = links(c.person.email, new_email)

      assert [%Event{outcome: :allowed, actor_id: actor, subject_id: subject} = row] =
               events("person.email_change_request")

      assert {actor, subject} == {c.person.id, c.person.id}
      refute inspect(row) =~ new_email
      refute inspect(row) =~ old_link
      refute inspect(row) =~ new_link
    end
  end

  describe "a person signed in with the password who holds only the new mailbox" do
    @tag evidence: "FM-21"
    test "changes nothing, however often the new link is submitted", c do
      thief = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => thief}, &url/1)
      {_old_link, new_link} = links(c.person.email, thief)

      assert {:ok, {:waiting, %{new_confirmed?: true, old_confirmed?: false}}} =
               Accounts.confirm_email_change(c.scope, new_link)

      assert {:ok, {:waiting, %{old_confirmed?: false}}} =
               Accounts.confirm_email_change(c.scope, new_link)

      assert Repo.get!(Person, c.person.id).email == c.person.email
      assert Accounts.get_person_by_email(thief) == nil
      assert events("person.email_change") == []
    end

    test "cannot use the old mailbox's link from the new mailbox's change", c do
      thief = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => thief}, &url/1)
      {_old_link, new_link} = links(c.person.email, thief)

      assert Accounts.confirm_email_change(c.scope, "not-a-link") == {:error, :invalid_link}
      assert {:ok, {:waiting, _change}} = Accounts.confirm_email_change(c.scope, new_link)
      assert Repo.get!(Person, c.person.id).email == c.person.email
    end
  end

  describe "confirm_email_change/2" do
    test "changes the address once both links are submitted, in either order", c do
      new_email = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => new_email}, &url/1)
      {old_link, new_link} = links(c.person.email, new_email)

      assert {:ok, {:waiting, %{old_confirmed?: true}}} =
               Accounts.confirm_email_change(c.scope, old_link)

      assert {:ok, {:changed, %Person{email: ^new_email}}} =
               Accounts.confirm_email_change(c.scope, new_link)

      assert Repo.get!(Person, c.person.id).email == new_email
      assert Accounts.email_change(c.scope) == nil
    end

    test "records each confirmation by its mailbox, and the change, with no address", c do
      new_email = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => new_email}, &url/1)
      {old_link, new_link} = links(c.person.email, new_email)

      {:ok, _waiting} = Accounts.confirm_email_change(c.scope, new_link)
      {:ok, _changed} = Accounts.confirm_email_change(c.scope, old_link)

      assert [%{"by" => "new_mailbox"}, %{"by" => "old_mailbox"}] =
               Enum.map(events("person.email_change_confirm"), & &1.details)

      assert [%Event{outcome: :allowed, subject_id: subject} = row] =
               events("person.email_change")

      assert subject == c.person.id
      refute inspect(events("person.email_change_confirm") ++ [row]) =~ new_email
    end

    test "ends the links mailed to the old address, and works once", c do
      reset = reset_link(c.person)
      new_email = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => new_email}, &url/1)
      {old_link, new_link} = links(c.person.email, new_email)

      {:ok, _waiting} = Accounts.confirm_email_change(c.scope, old_link)
      {:ok, {:changed, _person}} = Accounts.confirm_email_change(c.scope, new_link)

      assert Accounts.get_password_reset(reset) == nil
      assert Accounts.confirm_email_change(c.scope, new_link) == {:error, :invalid_link}
    end

    test "refuses a link of another person, and records the refusal", c do
      other = person_fixture()
      other_email = unique_person_email()

      {:ok, _person} =
        Accounts.request_email_change(Scope.for_person(other), %{"email" => other_email}, &url/1)

      {other_old, _other_new} = links(other.email, other_email)

      assert Accounts.confirm_email_change(c.scope, other_old) == {:error, :invalid_link}

      assert [%Event{outcome: :refused, reason: "invalid_link", subject_id: subject}] =
               events("person.email_change_confirm")

      assert subject == c.person.id
      assert Repo.get!(Person, other.id).email == other.email
    end

    test "refuses a link older than its lifetime", c do
      new_email = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => new_email}, &url/1)
      {old_link, _new_link} = links(c.person.email, new_email)
      days = PersonToken.change_email_validity_in_days()
      later = DateTime.add(DateTime.utc_now(), days * 24 * 60 + 1, :minute)
      Hammox.stub(Ehos.ClockMock, :utc_now, fn -> later end)

      assert Accounts.confirm_email_change(c.scope, old_link) == {:error, :invalid_link}
    end

    test "refuses as invalid an address someone has taken since", c do
      new_email = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => new_email}, &url/1)
      {old_link, new_link} = links(c.person.email, new_email)
      _taken = person_fixture(%{email: new_email})

      {:ok, _waiting} = Accounts.confirm_email_change(c.scope, old_link)

      assert {:error, %Ecto.Changeset{}} = Accounts.confirm_email_change(c.scope, new_link)
      assert Repo.get!(Person, c.person.id).email == c.person.email
    end
  end

  describe "give_mailbox_code/3" do
    setup c do
      {:ok, _person} =
        Accounts.request_email_change(c.scope, %{"email" => unique_person_email()}, &url/1)

      :ok
    end

    test "gives a people manager a code that works once and expires in an hour", c do
      assert {:ok, {code, expires_at}} =
               Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      assert code =~ ~r/^[A-Z2-9]{5}-[A-Z2-9]{5}$/
      assert_in_delta DateTime.diff(expires_at, DateTime.utc_now(), :minute), 60, 1
    end

    test "is recorded with its purpose and never the code", c do
      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      assert [%Event{outcome: :allowed, capability: "ehos.people.manage"} = row] =
               events("person.mailbox_code")

      assert {row.actor_id, row.subject_id, row.details} ==
               {c.administrator.id, c.person.id, %{"purpose" => "email_change"}}

      refute inspect(row) =~ code
      refute inspect(row) =~ String.replace(code, "-", "")
    end

    test "is refused to someone who does not manage people, and recorded", c do
      assert Accounts.give_mailbox_code(
               Scope.for_person(person_fixture()),
               c.person,
               :email_change
             ) ==
               {:error, :forbidden}

      assert [%Event{outcome: :refused, reason: "forbidden"}] = events("person.mailbox_code")
    end

    test "is refused for oneself, so a stolen password of a manager gives no code", c do
      assert Accounts.give_mailbox_code(admin_scope(c), c.administrator, :email_change) ==
               {:error, :self}
    end

    test "for an administrator of the platform is given by another administrator", c do
      other = person_fixture()
      bind_role(other, "ehos.administrator")

      {:ok, _person} =
        Accounts.request_email_change(
          Scope.for_person(other),
          %{"email" => unique_person_email()},
          &url/1
        )

      assert {:ok, {_code, _expires_at}} =
               Accounts.give_mailbox_code(admin_scope(c), other, :email_change)
    end

    test "is refused when no change waits for the old mailbox, as the code would never work", c do
      other = person_fixture()

      assert Accounts.give_mailbox_code(admin_scope(c), other, :email_change) ==
               {:error, :no_change}

      assert [%Event{outcome: :refused, reason: "no_change"}] =
               Enum.filter(events("person.mailbox_code"), &(&1.subject_id == other.id))
    end

    test "is refused for a disabled person", c do
      {:ok, {disabled, _tokens}} = Accounts.disable_person(admin_scope(c), c.person)

      assert Accounts.give_mailbox_code(admin_scope(c), disabled, :email_change) ==
               {:error, :disabled}
    end

    test "for a change of address is refused without mail, which the new address needs", c do
      Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)

      assert Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change) ==
               {:error, :mail_required}
    end
  end

  describe "request_email_change/3, for a disabled person" do
    test "is refused, so a page left open leaves no change behind the disabling", c do
      {:ok, {_disabled, _tokens}} = Accounts.disable_person(admin_scope(c), c.person)

      assert Accounts.request_email_change(c.scope, %{"email" => unique_person_email()}, &url/1) ==
               {:error, :disabled}

      assert Accounts.email_change(c.scope) == nil

      assert [%Event{outcome: :refused, reason: "disabled"}] =
               events("person.email_change_request")
    end
  end

  describe "confirm_email_change/2, refused" do
    test "records a refusal only within the bound, as the person can repeat it", c do
      bound = "person.email_change_confirm_refused_in_decision:principal:#{c.person.id}"
      Ehos.RateLimits.stub_hits(%{bound => {:deny, 0}})

      assert Accounts.confirm_email_change(c.scope, "not-a-link") == {:error, :invalid_link}

      assert_received {:hit, ^bound, _window, _limit, 1}
      assert events("person.email_change_confirm") == []
    end
  end

  describe "confirm_email_change_with_code/3" do
    setup c do
      new_email = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => new_email}, &url/1)
      {old_link, new_link} = links(c.person.email, new_email)
      %{new_email: new_email, old_link: old_link, new_link: new_link}
    end

    test "stands in for the old mailbox: with the new link, the address changes", c do
      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      assert {:ok, {:waiting, %{old_confirmed?: true}}} =
               Accounts.confirm_email_change_with_code(
                 c.scope,
                 change_id(c.scope),
                 String.downcase(code)
               )

      new_email = c.new_email

      assert {:ok, {:changed, %Person{email: ^new_email}}} =
               Accounts.confirm_email_change(c.scope, c.new_link)

      assert [%{"by" => "code"}, %{"by" => "new_mailbox"}] =
               Enum.map(events("person.email_change_confirm"), & &1.details)
    end

    test "works once", c do
      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      {:ok, _waiting} = Accounts.confirm_email_change_with_code(c.scope, change_id(c.scope), code)

      new_email = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => new_email}, &url/1)

      assert Accounts.confirm_email_change_with_code(c.scope, change_id(c.scope), code) ==
               {:error, :invalid_code}
    end

    test "refuses text that cannot be a code without looking it up", c do
      for typed <- [nil, 42, "short", String.duplicate("A", 65), <<0xFF, "AAAAA-AAAA">>] do
        assert Accounts.confirm_email_change_with_code(c.scope, change_id(c.scope), typed) ==
                 {:error, :invalid_code}
      end
    end

    test "is refused after an hour", c do
      {:ok, {code, expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      Hammox.stub(Ehos.ClockMock, :utc_now, fn -> DateTime.add(expires_at, 1, :second) end)

      assert Accounts.confirm_email_change_with_code(c.scope, change_id(c.scope), code) ==
               {:error, :invalid_code}
    end

    test "ends with a newer code for the same person", c do
      {:ok, {first, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      {:ok, {_second, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      assert Accounts.confirm_email_change_with_code(c.scope, change_id(c.scope), first) ==
               {:error, :invalid_code}
    end

    test "is refused to another person, and recorded without the code", c do
      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      other = person_fixture()
      other_scope = Scope.for_person(other)

      {:ok, _person} =
        Accounts.request_email_change(other_scope, %{"email" => unique_person_email()}, &url/1)

      assert Accounts.confirm_email_change_with_code(other_scope, change_id(other_scope), code) ==
               {:error, :invalid_code}

      assert [%Event{outcome: :refused, reason: "invalid_code"} = row] =
               events("person.email_change_confirm")

      refute inspect(row) =~ code
    end

    test "confirms only the change the person saw, not one asked for since", c do
      seen = change_id(c.scope)

      # Someone who knows the password asks for another change, and confirms its new side.
      other_email = unique_person_email()
      {:ok, _person} = Accounts.request_email_change(c.scope, %{"email" => other_email}, &url/1)
      {_old_link, other_link} = links(c.person.email, other_email)
      {:ok, {:waiting, _change}} = Accounts.confirm_email_change(c.scope, other_link)

      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      assert Accounts.confirm_email_change_with_code(c.scope, seen, code) == {:error, :no_change}
      assert Repo.get!(Person, c.person.id).email == c.person.email
      assert %{new_email: ^other_email, old_confirmed?: false} = Accounts.email_change(c.scope)
    end

    test "a change of password ends the change and its code", c do
      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      # The new side was confirmed by someone who knew the old password.
      {:ok, {:waiting, _change}} = Accounts.confirm_email_change(c.scope, c.new_link)
      id = change_id(c.scope)

      {:ok, {person, _expired}} =
        Accounts.update_person_password(c.scope, %{
          password: "a new valid password",
          current_password: valid_person_password()
        })

      scope = Scope.for_person(person)
      assert Accounts.email_change(scope) == nil
      assert Accounts.confirm_email_change(scope, c.old_link) == {:error, :invalid_link}
      assert Accounts.confirm_email_change_with_code(scope, id, code) == {:error, :no_change}

      refute Repo.exists?(
               from m in MailboxCode,
                 where: m.person_id == ^c.person.id and is_nil(m.used_at)
             )
    end

    test "a new request ends a code given for the change before it", c do
      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      {:ok, _person} =
        Accounts.request_email_change(c.scope, %{"email" => unique_person_email()}, &url/1)

      assert Accounts.confirm_email_change_with_code(c.scope, change_id(c.scope), code) ==
               {:error, :invalid_code}
    end

    test "a change of address ends a code that was not used for it", c do
      {:ok, {_code, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      {:ok, {:waiting, _change}} = Accounts.confirm_email_change(c.scope, c.old_link)
      {:ok, {:changed, _person}} = Accounts.confirm_email_change(c.scope, c.new_link)

      refute Repo.exists?(
               from m in MailboxCode,
                 where: m.person_id == ^c.person.id and is_nil(m.used_at)
             )
    end

    test "keeps the code when the old side is confirmed already", c do
      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      {:ok, {:waiting, _change}} = Accounts.confirm_email_change(c.scope, c.old_link)

      assert Accounts.confirm_email_change_with_code(c.scope, change_id(c.scope), code) ==
               {:error, :no_change}

      assert Repo.exists?(
               from m in MailboxCode,
                 where: m.person_id == ^c.person.id and is_nil(m.used_at)
             )
    end

    test "is refused once the person became an administrator of the platform, if another person gave it",
         c do
      # A people manager who is not an administrator of the platform gave it before the binding.
      manager = person_fixture()

      {code, row} =
        MailboxCode.build(c.person, :email_change, manager.id, DateTime.utc_now())

      Repo.insert!(row)
      bind_role(c.person, "ehos.administrator")

      assert Accounts.confirm_email_change_with_code(c.scope, change_id(c.scope), code) ==
               {:error, :platform_administrator}

      assert [%Event{outcome: :refused, reason: "platform_administrator"}] =
               events("person.email_change_confirm")

      assert %{old_confirmed?: false} = Accounts.email_change(c.scope)

      refute Repo.exists?(
               from m in MailboxCode,
                 where: m.person_id == ^c.person.id and not is_nil(m.used_at)
             )
    end

    test "keeps the code when the change it names is not the one that waits", c do
      {:ok, {code, _expires_at}} =
        Accounts.give_mailbox_code(admin_scope(c), c.person, :email_change)

      assert Accounts.confirm_email_change_with_code(c.scope, nil, code) == {:error, :no_change}

      assert {:ok, _waiting} =
               Accounts.confirm_email_change_with_code(c.scope, change_id(c.scope), code)
    end
  end

  defp admin_scope(c), do: Scope.for_person(c.administrator)

  defp change_id(scope) do
    case Accounts.email_change(scope) do
      %{id: id} -> id
      nil -> nil
    end
  end

  defp url(token), do: "https://console.example/account/profile/confirm-email/#{token}"

  # The links the last request mailed: the old address's, then the new one's.
  defp links(old_email, new_email) do
    {link(old_email), link(new_email)}
  end

  defp link(email) do
    assert_received {:email, %Swoosh.Email{to: [{"", ^email}], text_body: body}}
    [_, token] = Regex.run(~r{/confirm-email/(\S+)}, body)
    token
  end

  defp reset_link(person) do
    {:ok, _person} =
      Accounts.request_password_reset(nil, person.email, &"https://x/reset/#{&1}")

    assert_received {:email, %Swoosh.Email{text_body: body}}
    [_, token] = Regex.run(~r{https://x/reset/(\S+)}, body)
    token
  end

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: [e.occurred_at, e.id])
end
