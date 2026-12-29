defmodule Ehos.Audit do
  @moduledoc """
  Records every decision the platform makes, allowed or refused, and reads the record (D-39).

  A context function that decides wraps its decision in `decide/4`:

      Audit.decide(scope, "role_binding.bind", [capability: "ehos.role_binding.manage"], fn ->
        with :ok <- check(...) do
          binding = Repo.insert!(...)
          {:ok, binding, scope: {:application, a, e}, subject_id: principal_id}
        end
      end)

  An allowed decision's row is inserted in the transaction that makes the change, so the two
  commit together or not at all. A refused one is inserted after that transaction has ended,
  because a refusal may roll back everything else: the last administrator is refused inside a
  transaction. `refused/4` records a refusal that was decided without a transaction, such as a
  console page opened without its capability.

  An action is named from `actions/0`, as a capability is from `Ehos.Authority.catalogue/0`.
  Reading the record needs `ehos.audit.read`, and shows the scopes where it is held.

  A row keeps what a caller sent only as far as `given/1` cuts it: the record is kept longest of
  all, and a console's input can be anything of any length. Behind that cut, every string in a
  row's `details`, a map's keys included, is kept to 1,024 code points: a backstop for a call site
  that forgot it, above anything EHOS bounds.

  The backstop changes a string that is longer than that, holds a NUL, is not UTF-8, or already
  ends as a changed one does. It keeps its first 959 code points, a NUL as U+FFFD, or, for bytes
  that are not UTF-8, what `inspect/1` shows of them, then `#` and the whole string's SHA-256 in
  hex, all 64 digits. So two strings that differ are kept apart, as a map's keys must be, unless
  their SHA-256 collides. It bounds strings, not how many a list or map brings, nor how deep they
  nest.
  """

  use Boundary,
    deps: [Ehos.Authority, Ehos.RateLimit, Ehos.Repo, Ehos.Text],
    exports: [Actor, ChangesOutside, Event, NewerDatabase, NewerDatabaseLog, Unrecorded]

  import Ecto.Query, warn: false

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.{Actor, Event, NewerDatabase, Unrecorded}
  alias Ehos.Authority
  alias Ehos.Authority.Principal
  alias Ehos.Repo
  alias Ehos.Repo.Migrations

  @actions %{
    "session.sign_in" => "Sign in to the console",
    "session.link_request" => "Ask for a sign-in link",
    "session.reset_request" => "Ask for a link that resets one's password",
    "api.call" => "Call EHOS's API with a verified credential",
    "page.open" => "Open a console page that needs a capability",
    "person.email_change_request" => "Ask to change one's own email address",
    "person.email_change_confirm" =>
      "Confirm a change of one's own email address from the old or the new mailbox, or with a " <>
        "people manager's code for the old one (D-257)",
    "person.email_change" =>
      "Change one's own email address, once both mailboxes, or the new one and a code, confirmed it",
    "person.mailbox_code" =>
      "Give a person a code that stands in for their mailbox once, such as a lost old address (D-257)",
    "person.password_change" => "Change one's own password",
    "person.second_factor_link" =>
      "Ask for a link that shows one's mailbox before one's first second factor (D-257)",
    "person.second_factor_add" => "Add a second factor of one's own: a phone (D-257)",
    "person.second_factor_rename" => "Name a second factor of one's own again (D-257)",
    "person.second_factor_remove" => "Remove a second factor of one's own (D-257)",
    "person.recovery_codes" => "Make new recovery codes of one's own (D-257)",
    "person.second_factors_remove" =>
      "Remove all second factors of another person, as a people manager or with a command on " <>
        "the server, after a lost phone (D-257)",
    "person.second_factor_count" =>
      "Let another person enter the codes of their second factor again, after too many wrong " <>
        "codes (D-257)",
    "person.password_reset" => "Have EHOS mail a person a link that resets their password",
    "person.invite" => "Invite a person",
    "person.invitation_resend" =>
      "Have EHOS mail an invited person the invitation link of their application again",
    "person.rename" => "Change a person's name, one's own or someone else's",
    "person.read" => "Read the people (recorded only when refused, D-80)",
    "person.check_capabilities" =>
      "Check which people hold capabilities of an application (recorded only when refused, D-259)",
    "environment.read" => "Read the environments (recorded only when refused, D-82)",
    "resource.read" => "Read the resources (recorded only when refused, D-82)",
    "installation.read" =>
      "Read where the installation runs and what it uses (recorded only when refused, D-90)",
    "installation.domain_read" =>
      "Read the company's DNS records for the installation and their state (recorded only when refused, D-162)",
    "installation.domain_check" =>
      "Check the company's DNS records at its name servers now (recorded only when refused, D-162)",
    "installation.second_factor_requirement" =>
      "Require a second factor of everyone from a date, move the date, or turn it off (D-257)",
    "installation.second_factor_renewal" =>
      "Cover everyone again with the requirement of a second factor, as a new Enterprise license " <>
        "ends a lapse, giving each person it newly covers days to add one (D-257)",
    "installation.four_eyes" =>
      "Start a server with four eyes on promotions as the chart set it (recorded when it changes, D-128)",
    "audit.read" => "Read the audit record (recorded only when refused)",
    "person.disable" => "Disable a person",
    "person.enable" => "Re-enable a person",
    "agent.create" => "Create an agent",
    "role_binding.read" => "Read the role bindings (recorded only when refused)",
    "role_binding.bind" => "Bind a role",
    "role_binding.unbind" => "Remove a role binding",
    "role_binding.expire" =>
      "Remove a role binding to a production environment's data once its end has passed (D-203)",
    "role_binding.expire_set" =>
      "Give a role binding to a production environment's data that had no end the " <>
        "installation's default end, at an upgrade (D-203)",
    "role_binding.bind_from_template" =>
      "Bind roles in an ephemeral environment from its environment template's role entries",
    "manifest.read" => "Read an application's versions (recorded only when refused)",
    "manifest.submit" => "Submit an application manifest",
    "manifest.review" => "Compare a manifest version with the current one",
    "manifest.activate" => "Activate a manifest version in an environment",
    "deployment.read" =>
      "Read an application's deployments in an environment (recorded only when refused)",
    "deployment.preview" => "Preview what deploying a manifest to an environment would change",
    "build.register" =>
      "Register a build of an application: its image, bundle and the commit it came from (D-146)",
    "build.read" => "Read an application's builds (recorded only when refused)",
    "build.expire" =>
      "Remove a build no deployment names, past 30 days or its ref's 50 newest (D-146)",
    "deployment.deploy" => "Deploy an application's image, with its manifest, to an environment",
    "promotion.request" => "Ask to promote a candidate to a production environment (D-105)",
    "promotion.approve" => "Approve a promotion, which decides the production deployment (D-105)",
    "promotion.refuse" => "Refuse a promotion, with a reason (D-105)",
    "promotion.withdraw" =>
      "Withdraw a promotion: by its requester, a newer request, or its candidate gone (D-105)",
    "promotion.read" =>
      "Read an application's candidates and promotions (recorded only when refused)",
    "deployment.rotate" =>
      "Roll a current deployment to a secret's new version, as that secret's setting decided",
    "environment.create" => "Create an environment",
    "environment.remove" => "Remove an environment",
    "environment.extend" => "Extend an ephemeral environment's life",
    "parked_message.deliver" =>
      "Ask the operator to deliver a parked message again to the subscriber that did not take it (D-216)",
    "parked_message.drop" => "Ask the operator to drop a parked message (D-216)",
    "environment.expire" => "Take down an ephemeral environment past its expiry",
    "environment_quota.set" =>
      "Set, change or clear the quota and limits of an environment that is not ephemeral (D-143)",
    "environment_template.create" => "Create a template ephemeral environments are made from",
    "environment_template.update" =>
      "Change a template's seed profile, or whether it is the default",
    "environment_template.remove" => "Remove a template ephemeral environments are made from",
    "environment_template.bind" => "Name a template's default resource for a kind of need",
    "environment_template.unbind" => "Remove a template's default resource for a kind of need",
    "environment_template.set_role_entry" =>
      "Set a role entry on a template: a person and a role of an application (D-161)",
    "environment_template.remove_role_entry" => "Remove a role entry from a template",
    "environment_template.agree_people" =>
      "Agree on a template that an application may read the company's people in the " <>
        "environments made from it (D-161)",
    "environment_template.withdraw_people" =>
      "Withdraw a template's standing agreement that an application may read the company's people",
    "environment_template.set_service_entry" =>
      "Set a service entry on a template: a utility service an application's ephemeral " <>
        "environments get a copy of, from a production environment (D-188)",
    "environment_template.remove_service_entry" => "Remove a service entry from a template",
    "environment_template.agree_service_entry" =>
      "Agree, for an application, to the hosts outside that a service entry's copy reaches (D-188)",
    "environment_template.withdraw_service_entry" =>
      "Withdraw an application's agreement to the hosts of a service entry's copy",
    "environment_template.read_entries" =>
      "List a template's role entries, standing people agreement or service entries for an " <>
        "application (recorded only when refused)",
    "resource.register" => "Register a data resource the chart installs",
    "resource.classify" => "Set whether a data resource serves production or non-production",
    "resource.bind" => "Bind a data resource in an environment",
    "resource.unbind" => "Remove a data resource's binding",
    "resource.data_dropped" =>
      "Record that a binding's data was dropped on purpose, so the next deployment starts empty",
    "resource.left" =>
      "Record what a teardown left on a database outside the installation marked gone, " <>
        "when the binding goes (D-192)",
    "credential.issue" => "Issue a credential",
    "role_binding.grant" =>
      "Grant, through an application, a role that a rule of the granting person's role names",
    "role_binding.revoke" =>
      "Take away, through an application, a role that a rule of the person's role names",
    "credential.exchange" =>
      "Exchange a person's credential, presented by their application, for one to grant a role",
    "credential.assistant_exchange" =>
      "Exchange a person's assistant token, presented by the mcp role, for a credential to one application",
    "sign_in.authorize" => "Sign in to an application's pages through EHOS",
    "sign_in.revoke" => "End a terminal's sign-in",
    "sign_in.agree" => "Agree that another application's pages may get credentials for this one",
    "sign_in.withdraw" =>
      "Withdraw an agreement that another application's pages may get credentials",
    "people.agree" => "Agree that an application may read the company's people in an environment",
    "people.withdraw" =>
      "Withdraw an agreement that an application may read the company's people",
    "people.agree_from_template" =>
      "Agree that an application may read the company's people in an ephemeral environment, " <>
        "from its environment template's standing agreement",
    "mail.agree" =>
      "Agree how far an application may send mail through EHOS in an environment, or change it",
    "mail.withdraw" => "Withdraw an agreement that an application may send mail through EHOS",
    "service.agree" =>
      "Agree that an application may call a utility service in an environment (D-175)",
    "service.withdraw" =>
      "Withdraw a service agreement that an application may call a utility service (D-175)",
    "service.agree_application" =>
      "Agree for an application that it may call a utility service that reaches hosts outside " <>
        "the installation, in an environment (D-175)",
    "service.withdraw_application" =>
      "Withdraw the agreement of an application to the hosts of a utility service it calls (D-175)",
    "domain.read" =>
      "Read the domains mapped to applications (recorded only when refused, D-155)",
    "domain.map" => "Map a domain of the company to an application's entry (D-155)",
    "domain.remove" => "Remove a domain's mapping to an application (D-155)",
    "assistant_client.read" =>
      "Read the AI assistant clients the installation lists (recorded only when refused, D-214)",
    "license.read" => "Read the installation's licenses (recorded only when refused, D-212)",
    "license.install" => "Install a license on the installation (D-212)",
    "license.register" =>
      "Register the installation with the license server, which gives a code to enter (D-212)",
    "license.refresh" => "Send the installation's report to the license server now (D-212)",
    "license.report" => "Send the license server the full report, or only its minimum (D-212)",
    "license.request_enterprise" =>
      "Ask the license server for Enterprise, with a request the installation signs, as EHOS did before D-251 was amended (D-251)",
    "license.open_enterprise_page" =>
      "Open the license server's page to ask for Enterprise, with a token the installation signs (D-251)",
    "assistant_client.add" => "List the URL of an AI assistant's client (D-214)",
    "assistant_client.remove" =>
      "Remove the URL of an AI assistant's client, and end its sign-ins (D-214)",
    "mail.send" => "Send mail through EHOS, as an application's workload",
    "ei_recipient.add" =>
      "Add a recipient of the ei role, with its first key, whose private half is answered once (D-EI)",
    "ei_recipient.remove" =>
      "Remove a recipient of the ei role, and refuse each of its keys (D-EI)",
    "ei_recipient.read" => "List the recipients of the ei role (recorded only when refused)",
    "ei_export.read" =>
      "Read what production applications let out to recipients (recorded only when refused)",
    "ei_pseudonym_key.read" =>
      "Read the fingerprint of the ei role's pseudonym key (recorded only when refused)",
    "ei_pseudonym_key.renew" =>
      "Take a new pseudonym key of the ei role, with new pseudonyms for every recipient (D-EI)",
    "ei_recipient_key.add" => "Add a second key to a recipient of the ei role (D-EI)",
    "ei_recipient_key.remove" => "Remove one key of a recipient of the ei role (D-EI)",
    "ei.read" =>
      "Read through the ei role, as a recipient: the catalog or an application's export (D-EI)",
    "deployment_identity.trust" =>
      "Trust GitHub Actions in a repository to deploy an application's candidates",
    "deployment_identity.untrust" => "Remove an application's trust of a GitHub repository",
    "deployment_identity.exchange" =>
      "Exchange a GitHub Actions token for a credential of a trusted repository's identity",
    "deployment_identity.exchange_refused" =>
      "Exchanges refused before a trust was known, counted once a minute per reason",
    "github_account.claim" =>
      "Claim a GitHub account from a refused run of it, for one's own CI deployments",
    "github_account.confirm" =>
      "Confirm a person's claim of a GitHub account, as a people manager",
    "github_account.link" =>
      "Link one's own GitHub account by signing in with GitHub through the installation's GitHub App",
    "github_account.remove" => "Remove a GitHub account from a person",
    "github_account.withdraw" =>
      "Withdraw a claim of a GitHub account that waited for a people manager, as D-222 ended claims",
    "deployment_identity.read" =>
      "List an application's trusts of GitHub repositories (recorded only when refused)",
    "secret.set" =>
      "Set or rotate an application's secret in an environment, or a template's default, " <>
        "never with its value",
    "secret.delete" => "Delete an application's secret with every version it has",
    "secret.read" => "List an application's secrets, never a value (recorded only when refused)",
    "data.session.open" =>
      "Open a database session on an application's data in an environment, never with a password (D-116)",
    "data.session.end" =>
      "End a database session: by its person, by whoever manages role bindings there, at its " <>
        "end, or by EHOS (D-116)",
    "data.session.read" =>
      "List or read the database sessions on an application's data (recorded only when refused)",
    "data.session.tunnel" =>
      "Open a tunnel to a database session through the data gateway (recorded only when " <>
        "refused, D-195)",
    "rights.change_outside" =>
      "Change a right straight in the database, past EHOS: a report the database adds itself " <>
        "when no decision explains a change (D-266)",
    "telemetry.read" =>
      "Read the logs of an application's environment, or EHOS's own, with the filters, never a line"
  }

  @read "ehos.audit.read"

  # A row keeps at most this many reasons a document was refused, each cut to this many code
  # points: a reason can quote the document.
  @max_refusals 20
  @max_refusal_length 256

  # What a row keeps of anything a caller sent, in code points: an id takes 36.
  @max_given_length 64

  # What a row keeps of any string in its details, in code points (D-46): far more than anything
  # EHOS bounds, a digest of 71 or an address of 160. A string it changes ends in `#` and the
  # whole string's hex SHA-256, all 64 digits, since a caller may search for a collision of fewer:
  # an activation's diff is keyed by role, and a version stored before D-48 can hold a longer one.
  @max_detail_length 1_024
  @detail_digest_length 64
  @detail_kept_length @max_detail_length - @detail_digest_length - 1

  # D-145: how many refusals of one key in a window are rows; past them the rest are counted.
  @recorded_refusals 60
  @recorded_refusals_window_ms 60_000

  @type action :: String.t()

  @typedoc """
  What a row says beyond who, what and the outcome: the capability checked, the scope decided on,
  the principal it was about, and anything else as `details`; and `id`, the row's own, for a
  decision whose answer names its row before it is written, as a read of the `ei` role does.
  """
  @type entry :: [
          id: Ecto.UUID.t(),
          capability: String.t(),
          scope: Authority.scope(),
          subject_id: Ecto.UUID.t() | nil,
          details: map()
        ]

  @doc "The actions the record names, each with what it is."
  @spec actions() :: %{action() => String.t()}
  def actions, do: @actions

  @doc """
  Runs `decide`, a decision, and records it.

  `decide` returns `{:ok, value, entry}`, whose entry is merged into `entry` for the allowed row,
  or `{:error, reason}`, or `{:error, reason, entry}` when the refusal learned something worth
  recording, such as the scope of the binding it refused to remove. The result is `{:ok, value}`
  or `{:error, reason}`. A reason `{code, value}`, whose `code` is an atom, carries back to the
  caller what the refusal found, such as what holds a count; the row keeps `code` alone, and what
  `entry` says of the value.

  With `bounded: true`, a refusal is a row only while `recordable_refusal?/3` allows it: for a
  decision that a person who holds the capability can repeat at will, such as a setting refused
  for its value (D-169). A `:missing_capability`, the capability lost under the lock, counts as
  `:capability`, and any other reason as `:decision`. With `bounded: keys`, a list, it is counted
  against those keys instead of whoever was refused, as `recordable_refusal_against?/3` says: for
  a refusal counted against more than its principal, such as a person through one client (D-214).

  Before `decide` runs, and again before an allowed decision commits, a database that holds a
  migration this release does not ship raises `Ehos.Audit.NewerDatabase`, answered with 503 and
  recorded nowhere: while an upgrade rolls out, a pod of the release before refuses to decide what
  it no longer understands. The transaction rolls back; what `decide` did outside the database
  before the second check stays done.
  """
  @spec decide(
          Scope.t() | nil,
          action(),
          entry(),
          (-> {:ok, value, entry()} | {:error, term()} | {:error, term(), entry()}),
          bounded: boolean() | [String.t()]
        ) :: {:ok, value} | {:error, term()}
        when value: term()
  def decide(scope, action, entry, decide, opts \\ []) when is_function(decide, 0) do
    bounded = opts |> Keyword.validate!(bounded: false) |> Keyword.fetch!(:bounded)
    action = action!(action)

    result =
      Repo.transact(fn ->
        :ok = refuse_if_newer!()

        case decide.() do
          {:ok, value, more} ->
            # Again before the commit: a migration whose locks this decision waited on committed
            # its version row with them, after the first check.
            :ok = refuse_if_newer!()
            insert!(row(scope, action, :allowed, nil, merge(entry, more)))
            {:ok, value}

          {:error, reason, more} ->
            {:error, {:refused, reason, more}}

          {:error, reason} ->
            {:error, {:refused, reason, []}}
        end
      end)

    case result do
      {:ok, value} ->
        {:ok, value}

      {:error, {:refused, reason, more}} ->
        refused_in_decision(scope, action, reason, merge(entry, more), bounded)

      # A transaction inside `decide` rolled back and `decide` went on: nothing was changed.
      {:error, reason} ->
        refused_in_decision(scope, action, reason, entry, bounded)
    end
  end

  @doc """
  Whether an upgrade of EHOS rolls out past this release: the database holds a migration it does
  not ship, so `decide/5` refuses every decision here. One query; a page asks it only when it
  mounts again, as after a decision it refused.
  """
  @spec upgrade_in_progress?() :: boolean()
  def upgrade_in_progress?, do: Migrations.newer?()

  # #1593: a pod of the release before still serves while a new one has migrated; whatever the
  # new release changed, a rule or a row's meaning, this one would decide without it. Inside the
  # decision's transaction, before anything it reads or writes.
  defp refuse_if_newer! do
    if Migrations.newer?(), do: raise(NewerDatabase), else: :ok
  end

  defp refused_in_decision(scope, action, reason, entry, bounded) do
    _recorded =
      recordable_in_decision?(scope, action, reason, bounded) and
        refused(scope, action, reason, entry)

    {:error, reason}
  end

  defp recordable_in_decision?(_scope, _action, _reason, false), do: true

  defp recordable_in_decision?(scope, action, reason, true),
    do: recordable_refusal?(scope, action, kind(reason))

  defp recordable_in_decision?(_scope, action, reason, against) when is_list(against),
    do: recordable_refusal_against?(against, action, kind(reason))

  # D-47: a capability lost while the decision waited for the lock is counted as one the caller
  # lacks, so that cheap refusals in a decision cannot hide it.
  defp kind(:missing_capability), do: :capability
  defp kind(_reason), do: :decision

  @doc """
  What a row keeps of text a caller sent that names nothing EHOS holds, such as a role asked for
  that is not one, or the path of a request (D-46): at most 64 code points, so at most 256 bytes.
  Anything but valid UTF-8 is kept as `inspect/1` shows it, cut the same way, and U+0000, which
  PostgreSQL's jsonb cannot hold, as U+FFFD.
  """
  @spec given(term()) :: String.t()
  def given(text), do: cut(text, @max_given_length)

  @doc """
  Records an allowed decision that another one made: the first administrator's binding, which the
  release command's invitation makes. Call it inside the transaction that makes the change.
  """
  @spec allowed!(Scope.t() | nil, action(), entry()) :: Event.t()
  def allowed!(scope, action, entry),
    do: insert!(row(scope, action!(action), :allowed, nil, entry))

  @doc """
  Records a refusal decided outside a transaction, or after one has rolled back.

  A scope or subject that names nothing, as a console's input can, is kept in `details` instead of
  the columns that refer to it.
  """
  @spec refused(Scope.t() | nil, action(), term(), entry()) :: Event.t()
  def refused(scope, action, reason, entry \\ []) do
    {reason, details} = reason(reason)
    entry = Keyword.update(entry, :details, details, &Map.merge(&1, details))

    scope
    |> row(action!(action), :refused, reason, entry)
    |> existing_references()
    |> insert!()
  end

  @doc """
  Whether a refusal a caller can repeat at will, as a credential calling EHOS's API can, is to be a
  row: at most 60 a minute of each of `keys`, each naming what the refusal is counted against, a
  credential or a principal, on each node (`Ehos.RateLimit`). Past them the caller is refused all
  the same, unrecorded, so one looping on what it may not do cannot fill the record. The refusal is
  counted against the keys in turn, up to the first past its bound, so ask once for each refusal.
  The window opens at the first refusal a key counts (D-145, amending D-39). A refusal past the
  bound is counted, by the key it was past, in EHOS's own logs (`Ehos.Audit.Unrecorded`, #1000).
  """
  @spec recordable?([String.t()]) :: boolean()
  def recordable?(keys) do
    case Enum.find(keys, &past_bound?/1) do
      nil ->
        true

      past ->
        :ok = Unrecorded.count(past)
        false
    end
  end

  @doc """
  Whether a refusal of `action` to `scope` is to be a row, as `recordable?/1` says, counted against
  the action, its kind and whoever was refused: the principal, or else the workload, so that each
  caller loops through a bound of its own. A refusal any credential can repeat at will asks it
  before it records (D-145).

  `kind` is `:capability` for a refusal of what the caller may not do, and `:decision` for one
  that a caller who may do it gets from the decision, such as a value that is not valid. Each kind
  has its own bound, so that cheap refusals where the caller may act do not hide its refusals
  where it may not (D-169).
  """
  @spec recordable_refusal?(Scope.t() | nil, action(), :capability | :decision) :: boolean()
  def recordable_refusal?(scope, action, kind),
    do: recordable_refusal_against?([refused_by(scope)], action, kind)

  @doc """
  Whether a refusal of `action` is to be a row, as `recordable_refusal?/3` says, counted against
  each of `against` in turn instead of whoever was refused: for a refusal that comes before EHOS
  knows who asks, such as a tunnel's, counted against its session as `"session:<id>"` (D-195).
  """
  @spec recordable_refusal_against?([String.t()], action(), :capability | :decision) ::
          boolean()
  def recordable_refusal_against?(against, action, kind),
    do: recordable?(Enum.map(against, &(refusal_key(action, kind) <> &1)))

  defp refusal_key(action, :capability), do: "#{action}_refused:"
  defp refusal_key(action, :decision), do: "#{action}_refused_in_decision:"

  # The principal as `Ehos.Accounts.Scope.principal/1` has it, a person or a deployment identity,
  # read from the scope's fields: the audit record does not call into accounts.
  defp refused_by(%{person: %{id: id}}), do: "principal:#{id}"
  defp refused_by(%{deployment_identity: %{id: id}}), do: "principal:#{id}"
  defp refused_by(%{workload: %{id: id}}), do: "workload:#{id}"
  # D-EI: a recipient's refusals are counted against it, not in the bucket of nobody.
  defp refused_by(%{recipient: %{id: id}}), do: "recipient:#{id}"
  defp refused_by(_scope), do: "principal:"

  defp past_bound?(key) do
    match?(
      {:deny, _retry_after_ms},
      Ehos.RateLimit.current().hit(key, @recorded_refusals_window_ms, @recorded_refusals, 1)
    )
  end

  # What the decision learned is added to what the caller knew; their details are merged.
  defp merge(entry, more) do
    Keyword.merge(entry, more, fn
      :details, known, learned -> Map.merge(known, learned)
      _key, _known, learned -> learned
    end)
  end

  defp action!(action) when is_map_key(@actions, action), do: action

  defp action!(action),
    do: raise(ArgumentError, "#{inspect(action)} is not an action of the audit record")

  defp reason(reason) when is_atom(reason), do: {Atom.to_string(reason), %{}}
  defp reason({code, _found}) when is_atom(code), do: {Atom.to_string(code), %{}}

  defp reason(%Ecto.Changeset{} = changeset),
    do: {"invalid", %{"invalid" => changeset.errors |> Keyword.keys() |> Enum.map(&to_string/1)}}

  defp reason(refusals) when is_list(refusals) do
    kept = refusals |> Enum.take(@max_refusals) |> Enum.map(&cut(&1, @max_refusal_length))
    {"invalid", %{"refusals" => kept}}
  end

  defp row(scope, action, outcome, reason, entry) do
    {application_id, environment_id} = ids(Keyword.get(entry, :scope, :platform))
    entry = acting_for(scope, entry)

    %Event{
      id: Keyword.get(entry, :id),
      actor_id: Actor.actor_id(scope),
      via: Actor.via(scope),
      action: action,
      capability: Keyword.get(entry, :capability),
      outcome: outcome,
      reason: reason,
      application_id: application_id,
      environment_id: environment_id,
      subject_id: Keyword.get(entry, :subject_id),
      details: Keyword.get(entry, :details, %{})
    }
  end

  # D-110, D-112: the row names whom the actor acted for, or the workload beside them.
  defp acting_for(scope, entry) do
    case Actor.details(scope) do
      named when named == %{} -> entry
      named -> Keyword.update(entry, :details, named, &Map.merge(&1, named))
    end
  end

  defp ids({:application, application_id, environment_id}), do: {application_id, environment_id}
  defp ids({:application, application_id}), do: {application_id, nil}
  defp ids(_platform), do: {nil, nil}

  defp existing_references(%Event{} = event) do
    # The row's foreign keys, asked by their tables: the applications and environments are kept by
    # contexts above this one, which a row only names.
    application_id = existing("applications", event.application_id)
    environment_id = application_id && existing("environments", event.environment_id)
    subject_id = existing(Principal, event.subject_id)

    attempted =
      for {key, given, kept} <- [
            {"application_id", event.application_id, application_id},
            {"environment_id", event.environment_id, environment_id},
            {"subject_id", event.subject_id, subject_id}
          ],
          given != kept,
          into: %{},
          do: {key, attempted(given)}

    details =
      if attempted == %{}, do: event.details, else: Map.put(event.details, "attempted", attempted)

    %{
      event
      | application_id: application_id,
        environment_id: environment_id,
        subject_id: subject_id,
        details: details
    }
  end

  # What the caller sent is kept only as far as an id would go: it can be anything a form sent.
  defp attempted(given),
    do: given |> inspect(printable_limit: @max_given_length, limit: 4) |> cut(@max_given_length)

  # Cut by code points, since one grapheme can hold any number of them. A code point takes at most
  # four bytes, so the first `max` of them are within the first `4 * max` bytes, and the rest of a
  # long text is never looked at.
  defp cut(text, max) when is_binary(text) do
    kept =
      text
      |> binary_part(0, min(byte_size(text), 4 * max))
      |> String.codepoints()
      |> Enum.take(max)
      |> Enum.join()

    # jsonb holds no U+0000, so it is kept as the replacement character.
    if String.valid?(kept),
      do: String.replace(kept, <<0>>, "\uFFFD"),
      else: kept |> inspect() |> cut(max)
  end

  defp cut(other, max), do: other |> inspect(printable_limit: max, limit: 4) |> cut(max)

  defp existing(_source, nil), do: nil

  # Only the text form, as the console sends one: Ecto.UUID.cast/1 takes any 16 bytes as a UUID.
  defp existing(source, id) when byte_size(id) == 36 do
    with {:ok, id} <- Ecto.UUID.cast(id),
         true <- Repo.exists?(from r in source, where: r.id == type(^id, Ecto.UUID)) do
      id
    else
      _ -> nil
    end
  end

  defp existing(_source, _id), do: nil

  defp insert!(%Event{} = event), do: Repo.insert!(%{event | details: bounded(event.details)})

  # Every string in maps and lists, a map's keys included. How many there are, how deep, and what
  # a struct or a number holds are left to each call site.
  defp bounded(map) when is_map(map) and not is_struct(map),
    do: Map.new(map, fn {key, value} -> {bounded(key), bounded(value)} end)

  defp bounded(list) when is_list(list), do: Enum.map(list, &bounded/1)

  defp bounded(text) when is_binary(text) do
    if storable_whole?(text) do
      text
    else
      hash = :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)
      cut(text, @detail_kept_length) <> "#" <> hash
    end
  end

  defp bounded(other), do: other

  # Only the last bytes are read, so it costs the same however long the text.
  defp digest_ended?(text) when byte_size(text) > @detail_digest_length do
    case binary_part(text, byte_size(text), -(@detail_digest_length + 1)) do
      <<?#, hex::binary>> -> hex |> :binary.bin_to_list() |> Enum.all?(&hex?/1)
      _other -> false
    end
  end

  defp digest_ended?(_text), do: false

  defp hex?(byte), do: byte in ?0..?9 or byte in ?a..?f

  # A text of more than four bytes a code point has more code points than the bound, so it is
  # never scanned. One that ends as a changed one does is changed too, so no text kept whole is
  # what another is kept as.
  defp storable_whole?(text) do
    byte_size(text) <= 4 * @max_detail_length and Ehos.Text.storable?(text) and
      not digest_ended?(text) and
      (byte_size(text) <= @max_detail_length or
         length(String.codepoints(text)) <= @max_detail_length)
  end

  ## Reading

  @typedoc "A row as the record's screen shows it."
  @type listed :: %{event: Event.t(), actor: String.t() | nil, subject: String.t() | nil}

  @typedoc """
  How a list's principals are shown, by id: `Ehos.Principals.labels/1`, which a list is given,
  since each kind of principal is labelled by a context above this one.
  """
  @type labels :: ([Ecto.UUID.t()] -> %{Ecto.UUID.t() => %{label: String.t()}})

  @doc """
  `:ok` when `scope` holds `ehos.audit.read` anywhere, which the Audit page checks in
  `EhosWeb.Authorize` before it lists anything; otherwise the refusal is recorded as a refused
  `audit.read`, and `{:error, :forbidden}`. EHOS's API asks it before `list_events/2`, which records
  nothing (Stage 7, step 10, #343).
  """
  @spec may_read(Scope.t() | nil) :: :ok | {:error, :forbidden}
  def may_read(scope) do
    if Authority.scopes(scope && scope.person, @read) != [] do
      :ok
    else
      _ = refused(scope, "audit.read", :missing_capability, capability: @read)
      {:error, :forbidden}
    end
  end

  @doc """
  The scopes where `scope`'s person holds `ehos.audit.read`, which bound the rows
  `list_events/3` reads: none for someone who may read none. Nothing is recorded.
  """
  @spec read_scopes(Scope.t() | nil) :: [Authority.scope()]
  def read_scopes(scope), do: Authority.scopes(scope && scope.person, @read)

  @doc """
  The newest rows inside the scopes where the caller holds `ehos.audit.read`, at most `limit`,
  older than the row `before` names when given, as `{occurred_at, id}`, each labelled by `labels`
  (`Ehos.Principals.list_audit_events/2` gives it). Rows without an application, such as people's
  and sign-ins, belong to the whole platform.

  `where:` narrows the rows to one place, `{:application, id}` or `{:environment, id}`, and
  `outcome:` to `:allowed` or `:refused` rows. The limit counts the rows that match, so a page
  holds the newest of them, not the matches among the newest rows.
  """
  @spec list_events(Scope.t() | nil, labels(), keyword()) ::
          {:ok, [listed()]} | {:error, :forbidden}
  def list_events(scope, labels, opts \\ []) when is_function(labels, 1) do
    case read_scopes(scope) do
      [] ->
        {:error, :forbidden}

      held ->
        {:ok, held |> page(opts) |> labelled(labels)}
    end
  end

  defp page(held, opts) do
    limit = Keyword.get(opts, :limit, 200)
    read = reading(held, opts)

    Repo.all(
      from(e in newest(held, limit, read),
        order_by: ^page_order(read.place),
        limit: ^limit,
        preload: [:application, :environment]
      )
    )
  end

  defp reading(held, opts) do
    where = needed_where(Keyword.get(opts, :where), held)
    outcome = Keyword.get(opts, :outcome)

    %{
      where: where,
      outcome: outcome,
      before: Keyword.get(opts, :before),
      place: page_place(where, held, outcome)
    }
  end

  # The platform's reader reads the whole record, and the reader of one place reads it through that
  # place's index. The rows of several places ORed have no index order, so the record was walked
  # back by time until the page was full: 0.1 to 0.2 seconds at 5 million rows for a reader of two
  # quiet applications (#2507). Each place gives its own newest page instead, and PostgreSQL merges
  # the pages in order. The pages are whole rows: their ids read back from the table by IN were
  # joined to the whole record, 0.5 seconds for 60 places at 500 rows a page (#2509).
  defp newest(held, limit, read) do
    if merged?(held),
      do: subquery(places(held, limit, read)),
      else:
        narrowed(
          Enum.reduce(held, dynamic(false), &dynamic(^&2 or ^inside(&1, read.place))),
          read
        )
  end

  defp merged?(held), do: match?([_, _ | _], held) and :platform not in held

  # D-234: each place's page is ordered by its place first, as a page of one place is (#2511), and
  # PostgreSQL sorts each page by time before it merges them. Ordered by time alone, a place whose
  # rows are old walked back through the record by time: 0.1 to 0.2 seconds for 2 places at 1 and
  # 5 million rows, up to 1.8 seconds for 60 places. Sorted, a first page costs about one page a
  # place, read through the place's index: about 1 ms for 2 places, 5 to 40 ms for 60. D-234 names
  # what this does not bound: a place the planner counts as small is read whole, and a later page.
  #
  # UNION ALL, as no two of the places hold the same row once a place another holds is left out:
  # `Authority.scopes/2` names each place once. `where:` narrows the places themselves, so no part
  # compares its place's column twice: a second `=` on it would let the index on the time serve the
  # part again. A union's first query gives the whole union its ORDER BY and LIMIT, so it is one
  # that finds nothing, and each place is a query of its own after it.
  defp places(held, limit, read) do
    held
    |> Enum.reject(fn place ->
      Enum.any?(held, &(&1 != place and Authority.contains?(&1, place)))
    end)
    |> Enum.map(&narrowed_to(&1, read.where))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.reduce(from(e in Event, where: false), fn place, union ->
      union_all(union, ^place_page(place, limit, read))
    end)
  end

  # The part of `place` that `where:` names, or nil when the two share no row.
  defp narrowed_to(place, nil), do: place
  defp narrowed_to({:application, id} = place, {:application, id}), do: place
  defp narrowed_to({:application, id, _environment_id} = place, {:application, id}), do: place

  defp narrowed_to({:application, id}, {:environment, environment_id}),
    do: {:application, id, environment_id}

  defp narrowed_to({:application, _id, environment_id} = place, {:environment, environment_id}),
    do: place

  defp narrowed_to(_place, _where), do: nil

  # Both columns of a place in an environment with `= ANY`, ordered application first: only the
  # index by application and environment gives that order, not the environment's, which reads the
  # rows of every application there.
  defp place_page({:application, application_id}, limit, read),
    do:
      from(e in Event,
        where: e.application_id in ^[application_id],
        order_by: ^page_order({:application, application_id}),
        limit: ^limit
      )
      |> read_from(read)

  defp place_page({:application, application_id, environment_id}, limit, read),
    do:
      from(e in Event,
        where: e.application_id in ^[application_id] and e.environment_id in ^[environment_id],
        order_by: [desc: :application_id, desc: :environment_id, desc: :occurred_at, desc: :id],
        limit: ^limit
      )
      |> read_from(read)

  defp read_from(query, read), do: query |> older_than(read.before) |> decided(read.outcome)

  defp narrowed(within, read) do
    from(e in Event, where: ^within)
    |> older_than(read.before)
    |> placed_in(read.where, read.place)
    |> decided(read.outcome)
  end

  @doc """
  The newest rows whose actor is one of `actor_ids`, at most `limit`, older than the row `before`
  names when given, each labelled by `labels`: what was done in a person's name, by them and by
  the agents they own (D-82), as `Ehos.Principals.list_own_events/2` asks. A row where someone
  else acted on them is not theirs, so it is left out.

  It checks nothing: whoever passes `actor_ids` decides whose rows are read, with no capability.
  The console, EHOS's API and every other caller read through
  `Ehos.Principals.list_own_events/2`, which passes the caller's own.

  Each actor is read on its own, newest first along the index `(actor_id, occurred_at, id)`, and
  the pages merged: one read across all of them could not use the index's order.

  With `shown_to:`, a person, a refused row names its application only where that person may open
  the application, and its environment only where they may also open the application there
  (#1689). A refusal is recorded where it was asked, which is an application or an environment only
  when one of the name asked for exists, so the row would tell whether it does. The application's
  own readers of the record, through `list_events/3`, still see it.
  """
  @spec list_events_by([Ecto.UUID.t()], labels(), keyword()) :: [listed()]
  def list_events_by(actor_ids, labels, opts \\ []) when is_function(labels, 1) do
    limit = Keyword.get(opts, :limit, 200)
    before = Keyword.get(opts, :before)

    actor_ids
    |> Enum.flat_map(&own_page(&1, before, limit))
    # By the instant, not the struct: a DateTime's fields do not compare in time order.
    |> Enum.sort_by(&{DateTime.to_unix(&1.occurred_at, :microsecond), &1.id}, &>=/2)
    |> Enum.take(limit)
    |> placed_for(Keyword.fetch(opts, :shown_to))
    |> Repo.preload([:application, :environment])
    |> labelled(labels)
  end

  defp placed_for(events, :error), do: events

  defp placed_for(events, {:ok, person}) do
    held = Enum.flat_map(Authority.application_page(), &Authority.scopes(person, &1))
    for event <- events, do: placed(event, held)
  end

  defp placed(%Event{outcome: :refused, application_id: application_id} = event, held)
       when is_binary(application_id) do
    cond do
      not Enum.any?(held, &opens?(&1, application_id)) ->
        %{event | application_id: nil, environment_id: nil}

      is_binary(event.environment_id) and
          not Enum.any?(
            held,
            &Authority.contains?(&1, {:application, application_id, event.environment_id})
          ) ->
        %{event | environment_id: nil}

      true ->
        event
    end
  end

  defp placed(event, _held), do: event

  # A binding in one environment of the application opens the application's page too.
  defp opens?({:application, application_id, _environment_id}, application_id), do: true

  defp opens?(scope, application_id),
    do: Authority.contains?(scope, {:application, application_id})

  defp own_page(actor_id, before, limit) do
    Repo.all(
      from(e in Event,
        where: e.actor_id == ^actor_id,
        order_by: [desc: e.occurred_at, desc: e.id],
        limit: ^limit
      )
      |> older_than(before)
    )
  end

  # #2511: a page of one place is ordered by its place first, which only the place's own index
  # gives: (application_id, occurred_at, id) or (environment_id, occurred_at, id). Ordered by time
  # alone, the planner may walk back through the whole record by time instead, as it assumes the
  # place's rows are spread evenly through it: a retired application with a tenth of the record's
  # rows, all old, read 900,000 rows of a million for its page, in 0.3 seconds. The place is
  # compared with `= ANY`, never with `=` (same/3): PostgreSQL drops an ordering by a column `=`
  # fixes, and the time index serves the page again. A later page's cursor still bounds the time
  # index, but then the time index reads every row before the cursor and sorts them, which the
  # planner can count, so it takes it only when those rows are few.
  defp page_order({:application, _id}), do: [desc: :application_id] ++ page_order(nil)
  defp page_order({:environment, _id}), do: [desc: :environment_id] ++ page_order(nil)
  defp page_order(nil), do: [desc: :occurred_at, desc: :id]

  # The page's one place. The page of several places is merged from a page of each, sorted by
  # time, and has none.
  defp page_place(where, held, outcome),
    do: if(merged?(held), do: nil, else: one_place(narrowest(where, held), outcome))

  # Refusals by environment have no index in that order: their page stays in time order. A reader
  # who has the application and the environment fixed reads them in time order through the index
  # of refusals by both (#2510). A `where:` of an environment alone has no such index: a plan
  # walks the refusals' index with the environment as a filter, or reads all of the environment's
  # refusals through the index by both, skipping over the applications, and sorts them.
  defp one_place({:environment, _id}, :refused), do: nil
  defp one_place(place, _outcome), do: place

  # The narrowest place every row of the page shares: the environment that `where:` names or a
  # reader's only scope is in, else the application that `where:` names or a reader's only scope
  # is.
  defp narrowest({:environment, _id} = place, _held), do: place

  defp narrowest(_where, [{:application, _id, environment_id}]),
    do: {:environment, environment_id}

  defp narrowest(nil, [{:application, _id} = place]), do: place
  defp narrowest(where, _held), do: where

  # A `where:` that a reader's only scope already holds is left out: the planner multiplies the two
  # conditions on the same column, takes a place of thousands of rows for a few, and sorts them all.
  defp needed_where({:application, id}, [{:application, id}]), do: nil
  defp needed_where({:application, id}, [{:application, id, _environment_id}]), do: nil
  defp needed_where({:environment, id}, [{:application, _application_id, id}]), do: nil
  defp needed_where(where, _held), do: where

  defp placed_in(query, nil, _place), do: query

  defp placed_in(query, {:application, application_id}, place),
    do: where(query, ^same(:application_id, application_id, place))

  defp placed_in(query, {:environment, environment_id}, place),
    do: where(query, ^same(:environment_id, environment_id, place))

  # The page's place with `= ANY`, as page_order/1 says why; any other with `=`, which lets the
  # index by application and environment give the page in time order with both fixed.
  defp same(:application_id, id, {:application, id}), do: dynamic([e], e.application_id in ^[id])
  defp same(:environment_id, id, {:environment, id}), do: dynamic([e], e.environment_id in ^[id])
  defp same(column, id, _place), do: dynamic([e], field(e, ^column) == ^id)

  defp decided(query, nil), do: query

  # A literal, not a parameter: a generic plan, which a prepared statement may settle on, uses a
  # partial index on refusals only when the query names the outcome itself.
  defp decided(query, :refused), do: where(query, [e], e.outcome == :refused)
  defp decided(query, :allowed), do: where(query, [e], e.outcome == :allowed)

  defp older_than(query, nil), do: query

  # PostgreSQL seeks the index on the time with the row comparison's first column itself, and a
  # place's index after the place.
  defp older_than(query, {occurred_at, id}),
    do:
      where(
        query,
        [e],
        fragment("(?, ?) < (?, ?)", e.occurred_at, e.id, ^occurred_at, type(^id, Ecto.UUID))
      )

  defp labelled(events, labels) do
    labels =
      events
      |> Enum.flat_map(&[&1.actor_id, &1.subject_id])
      |> Enum.reject(&is_nil/1)
      |> labels.()

    for event <- events do
      %{
        event: event,
        actor: label(labels, event.actor_id),
        subject: label(labels, event.subject_id)
      }
    end
  end

  defp label(labels, id) do
    case Map.fetch(labels, id) do
      {:ok, %{label: label}} -> label
      :error -> nil
    end
  end

  defp inside(:platform, _place), do: dynamic(true)

  defp inside({:application, application_id}, place),
    do: same(:application_id, application_id, place)

  defp inside({:application, application_id, environment_id}, place),
    do:
      dynamic(
        ^same(:application_id, application_id, place) and
          ^same(:environment_id, environment_id, place)
      )
end
