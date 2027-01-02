defmodule Ehos.Accounts.PersonNotifierTest do
  use Ehos.DataCase, async: true

  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures

  alias Ehos.Accounts.{Person, PersonNotifier, PersonToken}

  @moduletag evidence: "D-36"

  @url "http://ehos.test/people/log-in/SFMyNTY.abc-def_123"

  describe "the messages (D-122)" do
    @describetag evidence: "D-122"

    setup do
      mock_description("office")

      %{person: %Person{email: unique_person_email(), confirmed_at: DateTime.utc_now()}}
    end

    # Both parts of a message, each holding the link and the installation's name.
    defp parts(email) do
      assert email.html_body =~ ~s(href="#{@url}")
      assert email.text_body =~ "\n#{@url}\n"

      for part <- [email.subject, email.html_body, email.text_body],
          do: assert(part =~ "office")

      # The words read the same without the HTML, which alone has a button.
      refute email.text_body =~ "button"

      [email.html_body, email.text_body]
    end

    test "an invitation names the installation and who invited, in both parts", %{person: person} do
      inviter = %Person{email: "anna@example.com", name: "Anna Nowak"}

      assert {:ok, email} =
               PersonNotifier.deliver_invitation(%{person | confirmed_at: nil}, @url, inviter)

      assert email.subject == "Your invitation to office"
      assert email.to == [{"", person.email}]

      for part <- parts(email) do
        assert part =~ "Anna Nowak (anna@example.com) invited you to office."
        assert part =~ "within #{PersonToken.invitation_validity_in_days()} days"
        assert part =~ "You set a password there"
        assert part =~ "Do not forward it"
        assert part =~ "#{Ehos.Credentials.issuer()}/people/log-in"
      end
    end

    # D-163: brought in through an application, the person reads its name.
    test "an invitation through an application names the application", %{person: person} do
      inviter = %Person{email: "anna@example.com", name: "Anna Nowak"}

      assert {:ok, email} =
               PersonNotifier.deliver_invitation(
                 %{person | confirmed_at: nil},
                 @url,
                 inviter,
                 "ledger"
               )

      assert email.subject == "Your invitation to ledger"

      for part <- [email.html_body, email.text_body] do
        assert part =~ ~s(#{@url})
        assert part =~ "Anna Nowak (anna@example.com) invited you to ledger."
        refute part =~ "an installation of EHOS"
      end
    end

    test "a person who never signed in and asks for a link gets the invitation, naming nobody",
         %{person: person} do
      assert {:ok, email} =
               PersonNotifier.deliver_login_instructions(%{person | confirmed_at: nil}, @url)

      assert email.subject == "Your invitation to office"

      for part <- parts(email) do
        assert part =~ "You are invited to office"
        refute part =~ "invited you"
      end
    end

    test "a sign-in link says it works once, within 15 minutes, for this person only",
         %{person: person} do
      assert {:ok, email} = PersonNotifier.deliver_login_instructions(person, @url)
      assert email.subject == "Your sign-in link for office"

      for part <- parts(email) do
        assert part =~
                 "This link works once, within #{PersonToken.magic_link_validity_in_minutes()} minutes"

        assert part =~ "Do not forward it"
      end
    end

    test "an address change is sent to the new address, with the link's own lifetime",
         %{person: person} do
      assert {:ok, email} = PersonNotifier.deliver_update_email_instructions(person, @url)
      assert email.subject == "Confirm your new address for office"
      assert email.to == [{"", person.email}]

      for part <- parts(email) do
        assert part =~
                 "This link works once, within #{PersonToken.change_email_validity_in_days()} days"

        # It may reach a stranger when the address was mistyped: it does not say they asked.
        assert part =~ "Someone who signs in to office asked"
        refute part =~ "You asked"
      end
    end

    @tag evidence: "D-257"
    test "an address change is sent to the old address too, naming the new one and what to do",
         %{person: person} do
      assert {:ok, email} =
               PersonNotifier.deliver_email_change_to_old_address(person, "new@example.com", @url)

      assert email.subject == "Someone asked to change your address for office"
      assert email.to == [{"", person.email}]

      for part <- parts(email) do
        assert part =~ "asked to change the address to new@example.com"
        assert part =~ "Nothing changes until you confirm both"
        assert part =~ "do not open the link, and change your password"
      end
    end

    # The domain builds the page's address from the console's, so nothing checks it against
    # the routes when EHOS compiles.
    test "the sign-in page an invitation names is a page of the console" do
      assert %{route: "/people/log-in", plug: EhosWeb.LogInController} =
               Phoenix.Router.route_info(EhosWeb.Router, "GET", "/people/log-in", "localhost")
    end

    # The layout leads a button only to an absolute http, https or mailto link, and raises on
    # another, so the console's own link is held to it here.
    test "the console's sign-in link is one the mail's layout leads to", %{person: person} do
      url = EhosWeb.Endpoint.url() <> "/people/log-in/SFMyNTY.abc-def_123"

      assert {:ok, email} = PersonNotifier.deliver_login_instructions(person, url)
      assert email.text_body =~ "\n#{url}\n"
    end

    test "an inviter's name with markup in it is shown as text", %{person: person} do
      inviter = %Person{email: "anna@example.com", name: "<b>Anna</b>"}

      assert {:ok, email} =
               PersonNotifier.deliver_invitation(%{person | confirmed_at: nil}, @url, inviter)

      refute email.html_body =~ "<b>Anna</b>"
      assert email.html_body =~ "&lt;b&gt;Anna&lt;/b&gt; (anna@example.com) invited you"
      assert email.text_body =~ "<b>Anna</b> (anna@example.com) invited you"
    end

    test "an installation given no name is named by its console's host", %{person: person} do
      mock_description(nil)
      host = URI.parse(Ehos.Credentials.issuer()).host

      assert {:ok, email} = PersonNotifier.deliver_login_instructions(person, @url)
      assert email.subject == "Your sign-in link for #{host}"
    end

    # D-151: one link, to the promotion's review; the names are escaped, and a requester who is no
    # longer there is nobody's.
    @tag evidence: "D-151"
    test "a promotion waiting names the application, the environment and who asked, in both parts",
         %{person: person} do
      application = %Ehos.Applications.Application{name: "ledger"}
      environment = %Ehos.Environments.Environment{name: "production"}
      requester = %Person{email: "anna@example.com", name: "<b>Anna</b>"}

      assert {:ok, email} =
               PersonNotifier.deliver_promotion_waiting(
                 person,
                 {application, environment, requester},
                 @url
               )

      assert email.subject == "ledger waits for your approval in office"
      assert email.to == [{"", person.email}]

      for part <- parts(email) do
        assert part =~ "to promote a candidate of ledger to production"
      end

      assert email.html_body =~ "&lt;b&gt;Anna&lt;/b&gt; (anna@example.com) asked"
      assert email.text_body =~ "<b>Anna</b> (anna@example.com) asked"

      assert {:ok, email} =
               PersonNotifier.deliver_promotion_waiting(
                 person,
                 {application, environment, nil},
                 @url
               )

      assert email.text_body =~ "Someone asked to promote"
    end
  end

  # D-257: most who get a notice made the change themselves and must do nothing. A button would
  # read as what EHOS asks of them, so the way to a new password, for someone who did not make
  # the change, is a link written out under its sentence (#2897).
  describe "the notices of a second factor" do
    @describetag evidence: "D-257"

    setup do
      mock_description("office")
      %{person: %Person{email: unique_person_email(), confirmed_at: DateTime.utc_now()}}
    end

    test "a change the owner made says first that they do nothing, and shows no button", c do
      reset = "#{Ehos.Console.description().console}/people/reset-password"

      for change <- [:added, :removed, :recovery_codes] do
        assert {:ok, email} = PersonNotifier.deliver_second_factor_changed(c.person, change)

        assert buttons(email) == 0
        assert email.html_body =~ reset

        [first, not_you] = String.split(email.text_body, "If it was not you", parts: 2)
        assert first =~ "If it was you, do nothing."
        assert not_you =~ reset
      end
    end

    test "an added phone that the owner did not add is one they remove", c do
      assert {:ok, email} = PersonNotifier.deliver_second_factor_changed(c.person, :added)

      [_first, not_you] = String.split(email.text_body, "If it was not you", parts: 2)
      assert not_you =~ "remove the authenticator app that you do not know"
      # Whoever added a first phone holds its recovery codes too: the owner may not sign in again.
      [before_remove, _] = String.split(not_you, "remove the authenticator app", parts: 2)
      assert before_remove =~ "tell a person who manages people"
    end

    test "a count started again for the owner shows no button", c do
      assert {:ok, email} = PersonNotifier.deliver_second_factor_changed(c.person, :count_again)

      assert buttons(email) == 0
      assert email.text_body =~ "#{Ehos.Console.description().console}/people/reset-password"
    end

    test "too many wrong codes say first what to do if it was the owner, and show no button", c do
      assert {:ok, email} = PersonNotifier.deliver_second_factor_limit(c.person, :password)

      assert buttons(email) == 0
      assert email.html_body =~ "If it was you, wait."
      refute email.html_body =~ "If it was not you, set a new password now."
      [first, _not_you] = String.split(email.text_body, "If it was not you", parts: 2)
      assert first =~ "If it was you, wait."
    end

    # Removed by someone else, the factors leave a password alone: everyone who gets this sets one.
    test "factors someone else removed keep the button that sets a new password", c do
      for change <- [:removed_by_manager, :removed_on_server] do
        assert {:ok, email} = PersonNotifier.deliver_second_factor_changed(c.person, change)
        assert buttons(email) == 1
      end
    end

    defp buttons(email),
      do:
        email.html_body |> LazyHTML.from_document() |> LazyHTML.query("a.button") |> Enum.count()
  end

  # #2965: as a second factor's notice, it says first that the person who set the password does
  # nothing, and leads someone who did not to a new password with a link, not a button.
  describe "the notice of a new password" do
    setup do
      mock_description("office")
      %{person: %Person{email: unique_person_email(), confirmed_at: DateTime.utc_now()}}
    end

    test "names the installation, says what to do if it was not the person, and shows no button",
         c do
      reset = "#{Ehos.Console.description().console}/people/reset-password"

      assert {:ok, email} = PersonNotifier.deliver_password_changed(c.person)

      assert email.subject == "A new password on office"
      assert buttons(email) == 0
      assert email.text_body =~ c.person.email

      [first, not_you] = String.split(email.text_body, "If it was not you", parts: 2)
      assert first =~ "If it was you, do nothing."
      assert not_you =~ reset
    end
  end

  describe "a relay that refuses" do
    setup do
      mock_deliver_refused()
      :ok
    end

    test "a message the relay refuses is logged by the kind of refusal, not with the recipient" do
      person = %Person{email: unique_person_email()}

      log =
        capture_log(fn ->
          assert {:error, _reason} =
                   PersonNotifier.deliver_login_instructions(person, "http://ehos.test/x")
        end)

      assert log =~ "could not send"
      assert log =~ "no_more_hosts"
      refute log =~ person.email
    end
  end

  # A relay that refuses every message, naming its recipient, as Swoosh's SMTP adapter answers.
  defp mock_deliver_refused,
    do:
      Hammox.stub(Ehos.Mailer.DeliveryMock, :deliver, fn %{to: [{_name, address}]} ->
        {:error,
         {:no_more_hosts,
          {:permanent_failure, "smtp.example.com",
           "550 5.1.1 <#{address}>: Recipient address rejected"}}}
      end)

  # The installer named the installation `name`, or said nothing.
  defp mock_description(name),
    do:
      Hammox.stub(Ehos.Console.SettingsMock, :description, fn ->
        %{name: name, provider: nil, region: nil, size: nil}
      end)
end
