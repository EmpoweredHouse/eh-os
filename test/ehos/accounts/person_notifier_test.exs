defmodule Ehos.Accounts.PersonNotifierTest do
  # Swaps the node's mail adapter and the installation's description, which every other test reads.
  use Ehos.DataCase, async: false

  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures

  alias Ehos.Accounts.{Person, PersonNotifier, PersonToken}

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

      # The words read the same without the HTML, which alone has a button.
      refute email.text_body =~ "button"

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
        assert part =~ "within #{PersonToken.magic_link_validity_in_minutes()} minutes"
        assert part =~ "Do not forward it"
        assert part =~ "#{Ehos.Credentials.issuer()}/people/log-in"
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
        assert part =~
                 "This link works once, within #{PersonToken.magic_link_validity_in_minutes()} minutes"

        assert part =~ "Do not forward it"
      end
    end

    test "an address change is sent to the new address, with the link's own lifetime",
         %{person: person} do
      assert {:ok, email} = PersonNotifier.deliver_update_email_instructions(person, @url)
      assert email.subject == "Confirm your new address for taxvision"
      assert email.to == [{"", person.email}]

      for part <- parts(email) do
        assert part =~
                 "This link works once, within #{PersonToken.change_email_validity_in_days()} days"

        # It may reach a stranger when the address was mistyped: it does not say they asked.
        assert part =~ "Someone who signs in to taxvision asked"
        refute part =~ "You asked"
      end
    end

    # The domain builds the page's address from the console's, so nothing checks it against
    # the routes when EHOS compiles.
    test "the sign-in page an invitation names is a page of the console" do
      assert %{route: "/people/log-in", plug: Phoenix.LiveView.Plug} =
               Phoenix.Router.route_info(EhosWeb.Router, "GET", "/people/log-in", "localhost")
    end

    test "an inviter's name with markup in it is shown as text", %{person: person} do
      inviter = %Person{email: "anna@example.com", name: "<b>Anna</b>"}

      assert {:ok, email} =
               PersonNotifier.deliver_invitation(%{person | confirmed_at: nil}, @url, inviter)

      refute email.html_body =~ "<b>Anna</b>"
      assert email.html_body =~ "&lt;b&gt;Anna&lt;/b&gt; (anna@example.com) invited you"
      assert email.text_body =~ "<b>Anna</b> (anna@example.com) invited you"
    end

    test "a message that cannot be rendered is logged and not sent", %{person: person} do
      inviter = %Person{email: "anna@example.com", name: "Anna\u0000"}

      log =
        capture_log(fn ->
          assert {:error, {:render, _reason}} =
                   PersonNotifier.deliver_invitation(%{person | confirmed_at: nil}, @url, inviter)
        end)

      assert log =~ "could not render"
      refute log =~ person.email
      refute_received {:email, _}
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
