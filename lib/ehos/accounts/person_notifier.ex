defmodule Ehos.Accounts.PersonNotifier do
  @moduledoc """
  Sends a person the emails EHOS writes them: an invitation, a sign-in link, a link that resets a
  password or confirms a new address, the one that tells an approver a promotion waits for them,
  the one that tells a person a GitHub account is linked to them, and the notices that tell a
  person their password or their second factors changed. Each is rendered in `ehos_design`'s mail
  layout, `EhosDesign.Mail`, as HTML and as plain text (D-122).

  Each link must be absolute, as the console's are: the layout raises `ArgumentError` on any
  other, since it leads a button only to an `http`, `https` or `mailto` link.

  The words of each message are in one function here, as whole sentences that read the same
  under a button and in plain text, so that a translation can take them over.
  """

  require Logger

  alias Ehos.Accounts.{Person, PersonToken, SecondFactor}
  alias Ehos.Mailer
  alias Ehos.Mailer.Delivery
  alias Ehos.Mailer.Message

  # The console's page that sends a new sign-in link; a test holds it to the router.
  @log_in_path "/people/log-in"
  # The License page, where the Enterprise warning sends its reader; the warnings test holds it to
  # the router.
  @license_path "/installation/license"
  # The account's page that adds a second factor, where the mail of the requirement sends its
  # reader (D-257); the requirement's test opens it.
  @second_factor_path "/account/second-factor"
  # EHOS's own logs and the security logs, where the alerts send their readers (D-263); their test
  # holds both to the router.
  @logs_path "/installation/logs"
  @security_logs_path "/installation/logs/security"
  @audit_path "/installation/audit"
  # A mail names at most this many restarts; the log has each.
  @restarts_named 10
  @places_named 10
  @stopped "A person reached the limit of role changes in 24 hours, and EHOS refuses their next changes there."

  defp deliver(recipient, message) do
    email = Message.email(recipient, Mailer.from(), message)

    case Delivery.current().deliver(email) do
      {:ok, _metadata} ->
        {:ok, email}

      # D-36: the pages that send this discard the result, as generated, so a relay that refuses
      # or cannot be reached would otherwise leave no trace. The relay's answer is logged by its kind
      # alone, since its text may name the recipient.
      {:error, reason} = error ->
        Logger.error("could not send #{inspect(message.subject)}: #{kind(reason)}")
        error
    end
  end

  # Swoosh's SMTP adapter answers `{kind, detail}`, the detail holding the relay's reply.
  defp kind({kind, _detail}) when is_atom(kind), do: Atom.to_string(kind)
  defp kind(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp kind(_reason), do: "refused"

  @doc """
  Mails `person` an invitation whose link, `url`, opens the page where they set a password and
  create their account (D-163). It names `inviter`, the person who invited them, when there is
  one, and `application`, the name of the application that brought them in, when one did.
  """
  @spec deliver_invitation(Person.t(), String.t(), Person.t() | nil, String.t() | nil) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_invitation(%Person{} = person, url, inviter, application \\ nil) do
    deliver(person.email, invitation(person, url, inviter, application))
  end

  @doc """
  Mails `person` a link, `url`, that opens the page where they set a new password (D-163). It names
  `requester`, the people manager who asked for it, or says a people manager did when it was an
  agent (`:people_manager`); `nil` when the person asked on the log-in page.
  """
  @spec deliver_password_reset(Person.t(), String.t(), Person.t() | :people_manager | nil) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_password_reset(%Person{} = person, url, requester) do
    deliver(person.email, password_reset(person, url, requester))
  end

  @doc """
  Mails `person` a sign-in link, `url`: an invitation, naming nobody, while they have never signed
  in, and a sign-in link after. Either works for the minutes a sign-in link lives.
  """
  @spec deliver_login_instructions(Person.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_login_instructions(%Person{} = person, url) do
    case person do
      %Person{confirmed_at: nil} -> deliver(person.email, first_sign_in(person, url))
      _ -> deliver(person.email, sign_in(person, url))
    end
  end

  @doc """
  Mails `person`, who holds the address they asked for, the link `url` that confirms it from the
  new mailbox (D-257).
  """
  @spec deliver_update_email_instructions(Person.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_update_email_instructions(%Person{} = person, url) do
    deliver(person.email, address_change(person, url))
  end

  @doc """
  Mails `person`, at their present address, that a change of it to `new_email` was asked for, with
  the link `url` that confirms it from this mailbox (D-257). Whoever did not ask learns of it here.
  """
  @spec deliver_email_change_to_old_address(Person.t(), String.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_email_change_to_old_address(%Person{} = person, new_email, url) do
    deliver(person.email, old_address_change(person, new_email, url))
  end

  @doc """
  Mails `person` that the promotion of `application` to `environment`, asked for by `requester`,
  waits for their approval, with `url`, its review in the console (D-151).
  """
  @spec deliver_promotion_waiting(
          Person.t(),
          {Ehos.Applications.Application.t(), Ehos.Environments.Environment.t(),
           Person.t() | nil},
          String.t()
        ) :: {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_promotion_waiting(%Person{} = person, promotion, url) do
    deliver(person.email, promotion_waiting(promotion, url))
  end

  @doc """
  Mails `person` that the GitHub account `login` is now linked to them (D-222), with `url`, their
  GitHub accounts in the console, where they remove a link they did not make.
  """
  @spec deliver_github_account_linked(Person.t(), String.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_github_account_linked(%Person{} = person, login, url) do
    deliver(person.email, github_account_linked(login, url))
  end

  @doc """
  Mails `person`, who may install licenses, that the Enterprise license of the installation ends
  soon or has ended (D-247): `warning` gives the state, the date in UTC, the days left and the
  labels of the features that stop adding anything new. It leads to the License page.
  """
  @spec deliver_enterprise_warning(Person.t(), %{
          state: :ending | :lapsed,
          date: Date.t(),
          days_left: non_neg_integer(),
          features: [String.t()]
        }) :: {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_enterprise_warning(%Person{} = person, warning) do
    deliver(person.email, enterprise_warning(warning))
  end

  @doc """
  Mails `person` that EHOS refused too many codes after their first factor `first`, a password or
  a link EHOS mailed them (D-257): someone else may know that factor. The mail says how to set a
  new password, and holds no code.
  """
  @spec deliver_second_factor_limit(Person.t(), :password | :mailbox) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_second_factor_limit(%Person{} = person, first) do
    deliver(person.email, second_factor_limit(person, first))
  end

  @doc """
  Mails `person` the link `url` that shows their mailbox before they add their first second factor
  (D-257), which works only in the browser session that asked for it.
  """
  @spec deliver_second_factor_link(Person.t(), String.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_second_factor_link(%Person{} = person, url) do
    deliver(person.email, second_factor_link(person, url))
  end

  @doc """
  Mails `person`, who has no second factor, that every person needs one from `day` (D-257,
  #2952): what changes on that day, and the page that adds one. It holds no link that signs in.
  """
  @spec deliver_second_factor_required(Person.t(), Date.t()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_second_factor_required(%Person{} = person, %Date{} = day) do
    deliver(person.email, second_factor_required(day))
  end

  @doc """
  Mails `person`, who administers the platform, that the governance plane stopped outside an
  upgrade and started again (D-263), once for each of `ends`: its pod, when it ended, to about a
  minute, and when the server that found it started.
  """
  @spec deliver_restarted(Person.t(), [
          %{pod: String.t(), ended_at: DateTime.t(), back_at: DateTime.t()},
          ...
        ]) :: {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_restarted(%Person{} = person, ends) do
    deliver(person.email, restarted(ends))
  end

  @doc """
  Mails `person`, who administers the platform, that EHOS refused many connections and requests
  (D-263): how many, since when, and the address with the most of them, `:all` for the bound of all
  addresses together.
  """
  @spec deliver_refusals(Person.t(), %{
          count: pos_integer(),
          since: DateTime.t(),
          most: {String.t() | :all, pos_integer()} | nil
        }) :: {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_refusals(%Person{} = person, refused) do
    deliver(person.email, refusals(refused))
  end

  @doc """
  Mails `person`, who administers the platform, that many roles changed through applications since
  `since` (D-267): for each application and environment, how many, for how many people, and whether
  a person reached the limit of a day.
  """
  @spec deliver_role_changes(Person.t(), [
          %{
            application: String.t(),
            environment: String.t(),
            changes: non_neg_integer(),
            people: non_neg_integer(),
            since: DateTime.t(),
            stopped?: boolean()
          },
          ...
        ]) :: {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_role_changes(%Person{} = person, changed) do
    deliver(person.email, role_changes(changed))
  end

  defp role_changes(changed) do
    {%{context: installation} = base, console} = base()
    {named, more} = Enum.split(changed, @places_named)

    Map.merge(base, %{
      subject: "Many roles changed through an application in #{installation}",
      preview: "Make sure that the people who use it made these changes.",
      label: "Installation",
      heading: "Many roles changed through an application",
      body:
        [
          {:paragraph,
           "An application can grant and take away its own roles for a person who is signed in to it. These are the applications where EHOS counted many such changes, or refused more of them."}
        ] ++
          Enum.map(named, &{:paragraph, roles_changed(&1)}) ++
          if(more == [],
            do: [],
            else: [
              {:paragraph,
               "The same occurred in #{length(more)} more places. The audit record shows each change."}
            ]
          ) ++
          [
            {:paragraph,
             "Ask the people whom the audit record names if they made these changes. If they did not, another person or a program can control the application. Take the roles away in the console, and tell the team that runs the application."},
            action("Open the audit record", console <> @audit_path),
            administrator_notice(installation)
          ]
    })
  end

  defp roles_changed(%{changes: 0} = changed),
    do: "Application #{changed.application}, environment #{changed.environment}: " <> @stopped

  defp roles_changed(%{changes: changes, people: people} = changed) do
    "Application #{changed.application}, environment #{changed.environment}: " <>
      "#{counted(changes, "role change", "role changes")}, in the name of " <>
      "#{counted(people, "person", "people")}, since #{utc(changed.since)}." <>
      if(changed.stopped?, do: " " <> @stopped, else: "")
  end

  defp counted(1, one, _many), do: "1 #{one}"
  defp counted(count, _one, many), do: "#{count} #{many}"

  defp restarted(ends) do
    {%{context: installation} = base, console} = base()
    {named, more} = Enum.split(ends, @restarts_named)
    pod = List.last(ends).pod

    Map.merge(base, %{
      subject: "EHOS stopped and started again in #{installation}",
      preview: "It was not an upgrade. Look at why it stopped.",
      label: "Installation",
      heading: "EHOS stopped and started again",
      body:
        [
          {:paragraph,
           "The server that serves the console of #{installation} stopped outside an upgrade."}
        ] ++
          Enum.map(named, &{:paragraph, stopped(&1)}) ++
          if(more == [],
            do: [],
            else: [{:paragraph, "It stopped #{length(more)} more times. The logs show each one."}]
          ) ++
          [
            {:paragraph,
             "If you restarted the server yourself, you do not need to do anything. If not, find the reason with this command: " <>
               "`kubectl -n #{Ehos.Cluster.namespace()} describe pod #{pod}`. Under \"Last State\", " <>
               "`OOMKilled` means that EHOS used all of its memory."},
            action("Open the logs of EHOS", console <> @logs_path),
            administrator_notice(installation)
          ]
    })
  end

  # Another server may have answered all the time, as when one of two is lost.
  defp stopped(%{ended_at: ended_at, back_at: back_at}) do
    if DateTime.after?(back_at, ended_at),
      do: "It stopped at about #{utc(ended_at)}, and answered again at about #{utc(back_at)}.",
      else: "One server stopped at about #{utc(ended_at)}. Another server was running."
  end

  defp refusals(%{count: count, since: since, most: most}) do
    {%{context: installation} = base, console} = base()

    Map.merge(base, %{
      subject: "EHOS refused #{count} connections and requests in #{installation}",
      preview: "One address, or many together, sent more than EHOS accepts.",
      label: "Installation",
      heading: "EHOS refused many connections and requests",
      body:
        [
          {:paragraph,
           "Since #{utc(since)}, EHOS refused at least #{count} connections and requests in #{installation}. They were past the limits that keep it running."}
        ] ++
          most_refused(most) ++
          [
            {:paragraph,
             "If you know the address, look for a script or a program there that does not stop. If you do not know it, block it at the firewall of your provider. Do not block your own proxy, or an address inside your cluster."},
            action("Open the security logs", console <> @security_logs_path),
            administrator_notice(installation)
          ]
    })
  end

  defp most_refused(nil), do: []

  defp most_refused({:all, count}),
    do: [
      {:paragraph,
       "All addresses together reached the limit of open connections, #{count} times. While that lasts, new people cannot open the console or an application."}
    ]

  defp most_refused({address, count}),
    do: [{:paragraph, "EHOS counted the most for the address #{address}, at least #{count}."}]

  defp administrator_notice(installation),
    do:
      {:notice,
       [
         "You are told because you administer #{installation}.",
         "EHOS sends at most one such message in an hour."
       ]}

  defp utc(time), do: Calendar.strftime(time, "%H:%M UTC on %-d %B %Y")

  defp second_factor_required(day) do
    {%{context: installation} = base, console} = base()
    date = Calendar.strftime(day, "%-d %B %Y")

    Map.merge(base, %{
      subject: "Set up 2FA by #{date}",
      preview: "From #{date}, #{installation} asks for it at each sign-in.",
      label: "2FA",
      heading: "Set up 2FA by #{date}",
      body: [
        {:paragraph,
         "From #{date}, each person who signs in to #{installation} needs two-factor " <>
           "authentication (2FA): a passkey, or a code from an authenticator app. A stolen " <>
           "password alone then opens nothing."},
        {:paragraph,
         "Your account has no 2FA yet. Set it up on the tab 2FA of your account. If your " <>
           "account has no 2FA on that day, EHOS shows you only that page until you set it up."},
        action("Set up 2FA", "#{console}#{@second_factor_path}")
      ]
    })
  end

  @doc """
  Mails `person` that someone set a new password for their account: in the settings, with a reset
  link, with an invitation, or at the question after a password. It says what to do if it was not
  them, and holds no password.
  """
  @spec deliver_password_changed(Person.t()) :: {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_password_changed(%Person{} = person) do
    deliver(person.email, password_changed(person))
  end

  # As a second factor's notice: most who get it set the password themselves and do nothing, so
  # the way to a new password is a link under its sentence, not a button (#2897).
  defp password_changed(person) do
    {%{context: installation} = base, console} = base()

    Map.merge(base, %{
      subject: "A new password on #{installation}",
      preview: "If it was you, do nothing.",
      label: "Password",
      heading: "A new password",
      body: [
        {:paragraph,
         "Someone set a new password for #{person.email}. EHOS signed out your other sessions " <>
           "and your terminals."},
        {:paragraph, "If it was you, do nothing."},
        {:paragraph,
         "If it was not you, set a new password now. Then tell a person who manages people."},
        reset_link(console)
      ]
    })
  end

  @doc """
  Mails `person` that their second factors changed (D-257): a phone added or removed, new
  recovery codes, their factors removed by a people manager or on the server, or their count of
  wrong codes started again. It names the change, never a secret.
  """
  @spec deliver_second_factor_changed(Person.t(), Ehos.Accounts.SecondFactor.Notice.change()) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_second_factor_changed(%Person{} = person, change) do
    deliver(person.email, second_factor_changed(person, change))
  end

  defp second_factor_changed(person, change) do
    {%{context: installation} = base, console} = base()
    {subject, what} = second_factor_change(change)

    Map.merge(base, %{
      subject: "#{subject} on #{installation}",
      preview: preview(change),
      label: "2FA",
      heading: subject,
      body:
        Enum.map(what_happened(person, change, what), &{:paragraph, &1}) ++
          [next_step(change, console)]
    })
  end

  # Read at compile time, for the guards.
  @own_changes Ehos.Accounts.SecondFactor.Notice.own_changes()

  defp preview(change) when change in @own_changes,
    do: "If it was you, do nothing."

  defp preview(:count_again), do: "If you asked for it, do nothing."
  defp preview(_removed), do: "Set a new password before you sign in again."

  # #2897: most who get a notice made the change and do nothing, so the way to a new password, for
  # someone who did not, is a link under its sentence, not a button that reads as EHOS's request.
  # Factors that someone else removed leave the password alone: everyone sets a new one.
  defp next_step(change, console) when change in [:removed_by_manager, :removed_on_server],
    do: action("Set a new password", reset_url(console))

  defp next_step(_change, console), do: reset_link(console)

  defp what_happened(person, change, what) when change in @own_changes,
    do: [
      "Someone signed in as #{person.email} #{what}. EHOS signed out your other sessions and " <>
        "your terminals.",
      "If it was you, do nothing.",
      not_you(change)
    ]

  defp what_happened(_person, :count_again, what),
    do: [
      "#{what}.",
      "If you asked for it, do nothing.",
      "If you did not ask for it, set a new password now. Then tell a person who manages people."
    ]

  defp what_happened(_person, _removed, what),
    do: [
      "#{what}. EHOS signed you out everywhere, and your password alone no longer signs you in.",
      "Set a new password before you sign in again: select the button below. Then set up " <>
        "2FA again.",
      "If you did not ask for it, tell a person who manages people now."
    ]

  # A phone someone else added makes codes for them until it is removed. Whoever added a first
  # phone also holds its recovery codes, so the owner may not sign in again: a people manager then
  # removes it.
  defp not_you(:added),
    do:
      "If it was not you, tell a person who manages people now. Set a new password. Then " <>
        "remove the authenticator app that you do not know, on the tab 2FA of your account."

  # As for a phone, whoever added it may hold the recovery codes. A passkey alone signs in, so a
  # new password does not shut its holder out: its removal comes before the password.
  defp not_you(:passkey_added),
    do:
      "If it was not you, tell a person who manages people now. Remove the passkey that you do " <>
        "not know, on the tab 2FA of your account. Then set a new password."

  defp not_you(_change),
    do: "If it was not you, set a new password now. Then tell a person who manages people."

  defp second_factor_change(:added),
    do: {"An authenticator app was added", "added an authenticator app to your account"}

  defp second_factor_change(:removed),
    do: {"An authenticator app was removed", "removed an authenticator app from your account"}

  defp second_factor_change(:passkey_added),
    do: {"A passkey was added", "added a passkey to your account"}

  defp second_factor_change(:passkey_removed),
    do: {"A passkey was removed", "removed a passkey from your account"}

  defp second_factor_change(:recovery_codes),
    do: {"New recovery codes", "made new recovery codes, and the old ones stopped working"}

  defp second_factor_change(:removed_by_manager),
    do:
      {"Your 2FA was reset",
       "A person who manages people reset the two-factor authentication (2FA) of your " <>
         "account, and removed your passkeys, authenticator apps and recovery codes"}

  defp second_factor_change(:removed_on_server),
    do:
      {"Your sign-in was reset",
       "The administrator of the installation reset the sign-in of your account with a command " <>
         "on the server, and removed its passkeys, authenticator apps and recovery codes if it " <>
         "had any"}

  defp second_factor_change(:count_again),
    do:
      {"You can enter codes again",
       "A person who manages people let you enter the codes of your two-factor " <>
         "authentication (2FA) again, after too many wrong codes"}

  # D-257: whoever holds only the password cannot add a factor and shut the owner out.
  @spec second_factor_link(Person.t(), String.t()) :: Message.t()
  defp second_factor_link(person, url) do
    {%{context: installation} = base, _console} = base()
    minutes = PersonToken.magic_link_validity_in_minutes()

    Map.merge(base, %{
      subject: "Set up 2FA for your account on #{installation}",
      preview: "It works once, within #{minutes} minutes.",
      label: "2FA",
      heading: "Set up 2FA",
      body: [
        {:paragraph,
         "Someone signed in to #{installation} as #{person.email} and asked to set up " <>
           "two-factor authentication (2FA). If it was you, open the link below in the browser " <>
           "where you asked for it. It works only there."},
        action("Set up 2FA", url),
        {:notice,
         [
           "This link works once, within #{minutes} minutes. It changes nothing until you " <>
             "add a passkey or an authenticator app on the page it opens.",
           "If you did not ask for it, do not open it, and change your password: someone " <>
             "else may know it."
         ]}
      ]
    })
  end

  # D-163: an invitation link, which lives days and sets a password. Brought in through an
  # application, the person reads its name, not the installation's.
  @spec invitation(Person.t(), String.t(), Person.t() | nil, String.t() | nil) :: Message.t()
  defp invitation(person, url, inviter, application) do
    {%{context: installation} = base, console} = base()
    days = PersonToken.invitation_validity_in_days()
    to = application || installation

    invited =
      case inviter do
        %Person{} -> "#{Person.display_name(inviter)} invited you to #{to}."
        nil -> "You are invited to #{to}."
      end

    Map.merge(base, %{
      subject: "Your invitation to #{to}",
      preview: "Create your account within #{days} days, with the link inside.",
      label: "Invitation",
      heading: "You are invited to #{to}",
      body: [
        {:paragraph, invited},
        {:paragraph,
         "Open the link below to create your account for #{person.email}. " <>
           "You set a password there, and you use it to sign in next time."},
        action("Create your account", url),
        {:notice,
         [
           "This link works once, within #{days} days. Do not forward it: " <>
             "whoever opens it can create your account.",
           "If it has expired, ask for a new one on the sign-in page: #{console}#{@log_in_path}",
           "If you did not expect this invitation, ignore this message."
         ]}
      ]
    })
  end

  @spec password_reset(Person.t(), String.t(), Person.t() | :people_manager | nil) :: Message.t()
  defp password_reset(person, url, requester) do
    {%{context: installation} = base, _console} = base()
    minutes = PersonToken.reset_validity_in_minutes()

    asked =
      case requester do
        %Person{} ->
          "#{Person.display_name(requester)} asked EHOS to send you a link that sets a new " <>
            "password for #{person.email}."

        :people_manager ->
          "A people manager asked EHOS to send you a link that sets a new password for " <>
            "#{person.email}."

        nil ->
          "Someone asked for a link that sets a new password for #{person.email}."
      end

    Map.merge(base, %{
      subject: "Set a new password for #{installation}",
      preview: "The link works once, within #{minutes} minutes.",
      label: "New password",
      heading: "Set a new password",
      body: [
        {:paragraph, asked},
        {:paragraph, "Open the link below to set it. Then you sign in with the new password."},
        action("Set a new password", url),
        {:notice,
         [
           "This link works once, within #{minutes} minutes. Do not forward it: " <>
             "whoever opens it can set your password.",
           "Your password works until you set a new one. If you did not ask for this link, " <>
             "ignore this message."
         ]}
      ]
    })
  end

  # A sign-in link for someone who has not joined: an invitation into the installation whose link
  # signs them in, as the login page sends them one.
  @spec first_sign_in(Person.t(), String.t()) :: Message.t()
  defp first_sign_in(person, url) do
    {%{context: installation} = base, console} = base()
    minutes = PersonToken.magic_link_validity_in_minutes()

    invited = "You are invited to #{installation}, an installation of EHOS."

    Map.merge(base, %{
      subject: "Your invitation to #{installation}",
      preview: "Accept it within #{minutes} minutes, with the link inside.",
      label: "Invitation",
      heading: "You are invited to #{installation}",
      body: [
        {:paragraph, invited},
        {:paragraph,
         "Open the link below to confirm your address, #{person.email}, and sign in."},
        action("Accept and sign in", url),
        {:notice,
         [
           login_link_notice(minutes),
           "If it has expired, ask for a new one on the sign-in page: #{console}#{@log_in_path}",
           "If you did not expect this invitation, ignore this message."
         ]}
      ]
    })
  end

  @spec sign_in(Person.t(), String.t()) :: Message.t()
  defp sign_in(person, url) do
    {%{context: installation} = base, _console} = base()
    minutes = PersonToken.magic_link_validity_in_minutes()

    Map.merge(base, %{
      subject: "Your sign-in link for #{installation}",
      preview: "It works once, within #{minutes} minutes.",
      label: "Sign-in link",
      heading: "Sign in to #{installation}",
      body: [
        {:paragraph,
         "Someone asked to sign in to #{installation} as #{person.email}. If it was you, open the link below."},
        action("Sign in", url),
        {:notice,
         [
           login_link_notice(minutes),
           "If you did not ask for it, ignore this message: nobody can sign in without the link."
         ]}
      ]
    })
  end

  # Sent to the address asked for, which may be a stranger's when it was mistyped.
  @spec address_change(Person.t(), String.t()) :: Message.t()
  defp address_change(person, url) do
    {%{context: installation} = base, _console} = base()
    days = PersonToken.change_email_validity_in_days()

    Map.merge(base, %{
      subject: "Confirm your new address for #{installation}",
      preview: "Nothing changes until it is confirmed.",
      label: "Address change",
      heading: "Confirm your new address",
      body: [
        {:paragraph,
         "Someone who signs in to #{installation} asked to sign in as #{person.email} from now on."},
        {:paragraph,
         "If it was you, open the link below while signed in to #{installation}, and confirm. " <>
           "EHOS also sent a link to your present address. Nothing changes until you confirm both."},
        action("Confirm my new address", url),
        {:notice,
         [
           "This link works once, within #{days} days. Do not forward it.",
           "If you did not ask for this change, ignore this message: no account changes."
         ]}
      ]
    })
  end

  # D-257: sent to the address in use, whose owner may not have asked: a thief who has the password
  # cannot move the account without this mailbox.
  @spec old_address_change(Person.t(), String.t(), String.t()) :: Message.t()
  defp old_address_change(person, new_email, url) do
    {%{context: installation} = base, _console} = base()
    days = PersonToken.change_email_validity_in_days()

    Map.merge(base, %{
      subject: "Someone asked to change your address for #{installation}",
      preview: "Nothing changes until this address confirms it.",
      label: "Address change",
      heading: "Confirm the change of your address",
      body: [
        {:paragraph,
         "Someone who signed in to #{installation} as #{person.email} asked to change the address to #{new_email}."},
        {:paragraph,
         "If it was you, open the link below while signed in to #{installation}, and confirm. " <>
           "EHOS also sent a link to the new address. Nothing changes until you confirm both."},
        action("Confirm the change", url),
        {:notice,
         [
           "This link works within #{days} days. Do not forward it.",
           "If you did not ask for this change, do not open the link, and change your password: someone may know it."
         ]}
      ]
    })
  end

  @spec promotion_waiting(
          {Ehos.Applications.Application.t(), Ehos.Environments.Environment.t(),
           Person.t() | nil},
          String.t()
        ) :: Message.t()
  defp promotion_waiting({application, environment, requester}, url) do
    {%{context: installation} = base, _console} = base()

    asked =
      case requester do
        %Person{} -> "#{Person.display_name(requester)} asked"
        nil -> "Someone asked"
      end

    Map.merge(base, %{
      subject: "#{application.name} waits for your approval in #{installation}",
      preview: "A promotion to production waits for you to approve or refuse it.",
      label: "Promotion",
      heading: "#{application.name} waits for your approval",
      body: [
        {:paragraph,
         "#{asked} to promote a candidate of #{application.name} to #{environment.name}, a production environment of #{installation}. You may approve or refuse it."},
        {:paragraph,
         "Its review says what approving it puts in production, and what production would refuse."},
        action("Review the promotion", url),
        {:notice,
         [
           "Nothing reaches production until someone who may approve it does.",
           "You are told because you may approve promotions of #{application.name} there."
         ]}
      ]
    })
  end

  defp enterprise_warning(warning) do
    {%{context: installation} = base, console} = base()
    date = Calendar.strftime(warning.date, "%-d %B %Y")
    features = Enum.join(warning.features, ", ")

    {subject, opening, preview} =
      case warning.state do
        :ending ->
          {"The Enterprise license of #{installation} ends on #{date}",
           "The Enterprise license of #{installation} ends on #{date}, UTC, in #{days(warning.days_left)}. After that, these Enterprise features add nothing new: #{features}.",
           "Install a new Enterprise license before #{date}."}

        :lapsed ->
          {"The Enterprise license of #{installation} ended on #{date}",
           "The Enterprise license of #{installation} ended on #{date}, UTC. These Enterprise features add nothing new now: #{features}.",
           "Install a new Enterprise license to turn its features on again."}
      end

    Map.merge(base, %{
      subject: subject,
      preview: preview,
      label: "License",
      heading: subject,
      body: [
        {:paragraph, opening},
        {:paragraph, "What these features set up still holds."},
        {:paragraph,
         "Install a new Enterprise license on the License page, or with `ehosctl license install <file>`."},
        action("Open the License page", console <> @license_path),
        {:notice, ["You are told because you may install licenses in #{installation}."]}
      ]
    })
  end

  defp days(1), do: "1 day"
  defp days(count), do: "#{count} days"

  @spec github_account_linked(String.t(), String.t()) :: Message.t()
  defp github_account_linked(login, url) do
    {%{context: installation} = base, _console} = base()

    Map.merge(base, %{
      subject: "The GitHub account #{login} is linked to you in #{installation}",
      preview: "Its runs of GitHub Actions now deploy on your behalf.",
      label: "GitHub account",
      heading: "A GitHub account is linked to you",
      body: [
        {:paragraph,
         "Someone signed in with GitHub as #{login} and linked this account to you in #{installation}."},
        {:paragraph,
         "A run of GitHub Actions that #{login} starts in a trusted repository now deploys on your behalf."},
        action("Show your GitHub accounts", url),
        {:notice,
         [
           "If you did not link this account, remove it on that page.",
           "Then tell the administrator of #{installation}: someone used your session to link it."
         ]}
      ]
    })
  end

  @spec second_factor_limit(Person.t(), :password | :mailbox) :: Message.t()
  defp second_factor_limit(person, first) do
    {%{context: installation} = base, console} = base()
    %{codes: codes, minutes: minutes} = SecondFactor.limit()

    Map.merge(base, %{
      subject: "Too many wrong codes for #{installation}",
      preview: "If it was you, wait. Then enter a new code.",
      label: "Sign-in",
      heading: "EHOS refused too many codes",
      body: [
        {:paragraph,
         "Someone entered #{codes} wrong codes for #{person.email} #{after_first(first)}, " <>
           "within #{minutes} minutes. EHOS refuses more codes for up to #{minutes} minutes."},
        {:paragraph,
         "If it was you, wait. Then enter the code that your app shows, or a recovery code."},
        {:paragraph,
         "If it was not you, someone may know your password or read your mail. Set a new " <>
           "password now. Your two-factor authentication (2FA) still keeps them out."},
        reset_link(console)
      ]
    })
  end

  defp after_first(:password), do: "after the correct password"
  defp after_first(:mailbox), do: "after a link that EHOS sent to this address"

  # What every message has: EHOS's name, the installation beside it, and who sent it; and the
  # console's address.
  defp base do
    %{console: console} = Ehos.Console.description()
    installation = Ehos.Console.display_name()

    {%{
       brand: "EHOS",
       context: installation,
       footer: ["Sent by EHOS for #{installation}, #{console}."]
     }, console}
  end

  defp reset_url(console), do: "#{console}/people/reset-password"

  # The way to a new password for someone who did not make a change: a link written out, which a
  # mail program shows as a link, since the layout has no link that is not a button.
  defp reset_link(console),
    do: {:notice, "To set a new password, open this link: #{reset_url(console)}"}

  # The button, and the link written out under it for a mail program that shows no button.
  defp action(label, url),
    do: {:action, %{label: label, url: url, hint: "If the button does not work, open this link:"}}

  defp login_link_notice(minutes) do
    "This link works once, within #{minutes} minutes. Do not forward it: " <>
      "whoever opens it signs in as you."
  end
end
