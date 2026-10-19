defmodule Ehos.Accounts.PersonNotifierTest do
  # Swaps the node's mail adapter and the installation's description, which every other test reads.
  use Ehos.DataCase, async: false

  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures

  alias Ehos.Accounts.{Person, PersonNotifier}

  @moduletag evidence: "D-36"

  @url "http://ehos.test/people/log-in/SFMyNTY.abc-def_123"

  describe "the three messages (D-122)" do
    @describetag evidence: "D-122"

    setup do
      installation = Application.get_env(:ehos, Ehos.Installation, [])
      Application.put_env(:ehos, Ehos.Installation, description: %{name: "taxvision"})
      on_exit(fn -> Application.put_env(:ehos, Ehos.Installation, installation) end)

      %{person: %Person{email: unique_person_email(), confirmed_at: DateTime.utc_now()}}
    end

    # Both parts of a message, each holding the link and the installation's name.
    defp parts(email) do
      assert email.html_body =~ ~s(href="#{@url}")
      assert email.text_body =~ "\n#{@url}\n"

      for part <- [email.subject, email.html_body, email.text_body],
          do: assert(part =~ "taxvision")

      [email.html_body, email.text_body]
    end

    test "an invitation names the installation and who invited, in both parts", %{person: person} do
      inviter = %Person{email: "anna@example.com", name: "Anna Nowak"}

      assert {:ok, email} =
               PersonNotifier.deliver_invitation(%{person | confirmed_at: nil}, @url, inviter)

      assert email.subject == "Your invitation to taxvision"
      assert email.to == [{"", person.email}]

      for part <- parts(email) do
        assert part =~ "Anna Nowak (anna@example.com) invited you to taxvision"
        assert part =~ "within 15 minutes"
        assert part =~ "Do not forward it"
      end
    end

    test "a person who never signed in and asks for a link gets the invitation, naming nobody",
         %{person: person} do
      assert {:ok, email} =
               PersonNotifier.deliver_login_instructions(%{person | confirmed_at: nil}, @url)

      assert email.subject == "Your invitation to taxvision"

      for part <- parts(email) do
        assert part =~ "You are invited to taxvision"
        refute part =~ "invited you"
      end
    end

    test "a sign-in link says it works once, within 15 minutes, for this person only",
         %{person: person} do
      assert {:ok, email} = PersonNotifier.deliver_login_instructions(person, @url)
      assert email.subject == "Your sign-in link for taxvision"

      for part <- parts(email) do
        assert part =~ "This link works once, within 15 minutes"
        assert part =~ "Do not forward it"
      end
    end

    test "an address change is sent to the new address, with the link's own lifetime",
         %{person: person} do
      assert {:ok, email} = PersonNotifier.deliver_update_email_instructions(person, @url)
      assert email.subject == "Confirm your new address for taxvision"
      assert email.to == [{"", person.email}]

      for part <- parts(email) do
        assert part =~ "This link works once, within 7 days"
      end
    end

    test "an installation given no name is named by its console's host", %{person: person} do
      Application.put_env(:ehos, Ehos.Installation, [])
      host = URI.parse(Ehos.Credentials.issuer()).host

      assert {:ok, email} = PersonNotifier.deliver_login_instructions(person, @url)
      assert email.subject == "Your sign-in link for #{host}"
    end
  end

  describe "a relay that refuses" do
    setup do
      mailer = Application.fetch_env!(:ehos, Ehos.Mailer)

      Application.put_env(
        :ehos,
        Ehos.Mailer,
        Keyword.put(mailer, :adapter, Ehos.RefusingMailAdapter)
      )

      on_exit(fn -> Application.put_env(:ehos, Ehos.Mailer, mailer) end)
    end

    test "a message the relay refuses is logged with the reason, not with the recipient" do
      person = %Person{email: unique_person_email()}

      log =
        capture_log(fn ->
          assert {:error, _reason} =
                   PersonNotifier.deliver_login_instructions(person, "http://ehos.test/x")
        end)

      assert log =~ "could not send"
      assert log =~ "550 relay refused"
      refute log =~ person.email
    end
  end
end
