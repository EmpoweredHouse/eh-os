defmodule Ehos.Mail.Agreements do
  @moduledoc """
  Records how far an application's workload may send mail through EHOS, in one environment, as
  someone who holds `ehos.mail.manage` agrees it (D-140).

  A workload asks by `needs.mail` in its `ehos.yaml/v6`, which its deployment's spec carries as
  `mail`: a level, `internal` for the company's people only or `external` for any address as well,
  and the domains its replies go to. Asking is not sending: it sends only while a mail agreement is
  recorded and its active deployment there still asks, at the lower of the two levels and with
  replies only to the domains both name (`sending/2`). The deployment that asks is not held for
  it, as sign-in agreements and people agreements do not hold one.

  - `requests/1` lists, for the Installation page, each application and environment where a
    deployment in force asks, and each agreement given, asked for or no longer;
  - `status/3` says, for the application's environment tab, what it asks there and what is agreed;
  - `agree/4` records an agreement, or changes one, for someone who holds `ehos.mail.manage` at the
    platform, and only at a level and for domains that the deployment that sends asks: the active
    one, or the newest in force that asks while the active one does not;
  - `withdraw/3` removes one, for the same people. It takes effect at the workload's next call,
    since `sending/2` is asked at each one.

  An agreement is keyed by the application's and the environment's ids, so an environment created
  again under a removed one's name inherits none. Each agreement, change and withdrawal is a
  decision in the audit record, allowed or refused.
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Mail.Agreement
  alias Ehos.Principals
  alias Ehos.Repo
  alias Ehos.Workloads

  @manage "ehos.mail.manage"
  @deploy "ehos.application.deploy"
  @register "ehos.application.register"

  # Literal in the queries, as in Ehos.Deployments, for the partial indexes on these states.
  @in_force Deployment.in_force()

  @typedoc "Whom a workload writes to: the company's people only, or any address as well."
  @type level :: :internal | :external

  @typedoc "What a deployment asks, or an agreement allows, or what is in force: a level and domains."
  @type reach :: %{level: level(), reply_domains: [String.t()]}

  @typedoc """
  An application asking to send mail in an environment, or agreed to: what an agreement there may
  cover (`asks`, nil when no deployment in force asks), and the agreement, if one is given, with
  who gave it.
  """
  @type request :: %{
          application: Application.t(),
          environment: Environment.t(),
          asks: reach() | nil,
          agreement: Agreement.t() | nil,
          by: String.t() | nil
        }

  @doc """
  What the Installation page lists, for someone who holds `ehos.mail.manage` at the platform: each
  application asking or agreed to, in an environment not removed, in the order of the
  application's and then the environment's name.
  """
  @spec requests(Scope.t() | nil) :: {:ok, [request()]} | {:error, :forbidden}
  def requests(scope) do
    if Authority.allowed?(scope && scope.person, @manage, :platform),
      do: {:ok, read_requests(asking_query(), agreements_query())},
      else: {:error, :forbidden}
  end

  @doc """
  What `application`'s tab of `environment` shows of its mail, for someone who holds
  `ehos.application.deploy` or `ehos.application.register` for it there, as the tab's deployments
  are: the request and its agreement, or nil when it neither asks nor is agreed to there.
  """
  @spec status(Scope.t() | nil, Application.t(), Environment.t()) ::
          {:ok, request() | nil} | {:error, :forbidden}
  def status(scope, %Application{id: id} = application, %Environment{id: environment_id}) do
    at = {:application, id, environment_id}
    person = scope && scope.person

    if Authority.allowed?(person, @deploy, at) or Authority.allowed?(person, @register, at) do
      asking = asking_query(application.id, environment_id)
      agreed = from [g] in agreements_query(), where: g.application_id == ^application.id
      agreed = from [g] in agreed, where: g.environment_id == ^environment_id

      {:ok, asking |> read_requests(agreed) |> List.first()}
    else
      {:error, :forbidden}
    end
  end

  # D-140: an application asks while a deployment of it in force there asks: the active one, or one
  # on its way to replace it, so a request is seen from the deployment's decision.
  defp asking_query do
    from d in Deployment,
      join: a in assoc(d, :application),
      join: e in assoc(d, :environment),
      where:
        d.state in @in_force and is_nil(e.removed_at) and
          fragment("jsonb_typeof(?->'mail') = 'object'", d.spec),
      select: {a, e, d},
      order_by: [desc: d.inserted_at, desc: d.id]
  end

  defp asking_query(application_id, environment_id) do
    asking = from [d] in asking_query(), where: d.application_id == ^application_id
    from [d] in asking, where: d.environment_id == ^environment_id
  end

  defp agreements_query do
    from g in Agreement,
      join: a in assoc(g, :application),
      join: e in assoc(g, :environment),
      where: is_nil(e.removed_at),
      select: {{a, e}, g}
  end

  # Keyed by the ids: an application and an environment are the same whichever query loaded them.
  # Of several deployments in force, an agreement covers what the one that sends asks (`to_agree/1`).
  defp read_requests(asking, agreements) do
    asking =
      asking
      |> Repo.all()
      |> Enum.group_by(fn {a, e, _deployment} -> {a.id, e.id} end)
      |> Map.new(fn {key, [{a, e, _deployment} | _] = rows} ->
        {key, {{a, e}, rows |> Enum.map(&elem(&1, 2)) |> to_agree()}}
      end)

    agreements = Repo.all(agreements)

    labels =
      agreements |> Enum.map(fn {_pair, g} -> g.agreed_by_id end) |> Principals.labels()

    agreed = Map.new(agreements, fn {{a, e}, g} -> {{a.id, e.id}, {{a, e}, g}} end)

    asking
    |> Map.new(fn {key, {pair, _asks}} -> {key, pair} end)
    |> Map.merge(Map.new(agreed, fn {key, {pair, _g}} -> {key, pair} end))
    |> Enum.sort_by(fn {_key, {application, environment}} ->
      {application.name, environment.name}
    end)
    |> Enum.map(fn {key, {application, environment}} ->
      agreement = with {_pair, g} <- Map.get(agreed, key), do: g

      %{
        application: application,
        environment: environment,
        asks: with({_pair, asks} <- Map.get(asking, key), do: asks),
        agreement: agreement,
        by: agreement && label(labels, agreement.agreed_by_id)
      }
    end)
  end

  defp label(labels, id) do
    case Map.fetch(labels, id) do
      {:ok, %{label: label}} -> label
      :error -> nil
    end
  end

  @typedoc """
  Why an agreement or a withdrawal was refused; each is recorded. `:wider_than_asked` is a level
  the deployment that sends does not ask for, `:domain_not_asked` a reply domain it does not name,
  and `:invalid` a level or a list of domains that is not one.
  """
  @type refusal ::
          :forbidden
          | :not_found
          | :not_requested
          | :wider_than_asked
          | :domain_not_asked
          | :invalid

  @doc """
  Agrees, as a decision of `scope`, how far the workload of the application `application_id` in
  the environment `environment_id` may send mail (D-140): at `level`, `:internal` or `:external`
  (or the same as text), with replies to `reply_domains`. An agreement already given there is
  changed to these, so narrowing or widening it is agreeing again.

  Refused, and recorded: `:forbidden` without `ehos.mail.manage` at the platform; `:not_found`
  when the application is not one, the environment was removed, or it is another application's
  ephemeral environment (D-98, #654); `:not_requested` unless a deployment of the application in
  force there asks for mail, as `requests/1` says; `:wider_than_asked` for `:external` when the
  deployment that sends asks only `:internal`; `:domain_not_asked` for a domain it does not name;
  `:invalid` for anything that is not a level or a list of domains. The deployment that sends is
  the active one, or the newest in force that asks while the active one does not: a reply domain
  or a wider level that a deployment on its way adds is agreed to once it is active.
  """
  @spec agree(Scope.t() | nil, String.t(), String.t(), %{
          optional(:level) => term(),
          optional(:reply_domains) => term()
        }) :: {:ok, Agreement.t()} | {:error, refusal()}
  def agree(scope, application_id, environment_id, agreed) do
    changeset = Agreement.changeset(agreed)
    level = valid(changeset, :level)
    domains = valid(changeset, :reply_domains)

    # What a refusal records, so each domain is cut as any text a caller gives is (D-46); an allowed
    # decision records the agreement's own, which are checked, whole (`decide/6`).
    details = %{
      "level" => level && Atom.to_string(level),
      "reply_domains" => Enum.map(domains || [], &Audit.given/1)
    }

    decide(scope, "mail.agree", application_id, environment_id, details, fn application,
                                                                            environment ->
      with true <- changeset.valid? || {:error, :invalid},
           %{} = asks <- to_agree(application, environment) || {:error, :not_requested},
           :ok <- within(level, domains, asks) do
        {:ok, upsert(scope, application, environment, changeset)}
      end
    end)
  end

  @doc """
  Withdraws, as a decision of `scope`, the agreement that the application's workload may send mail
  in the environment (D-140). Refused, and recorded, as `agree/4` is, and as `:not_found` when no
  agreement is given. Its next call is refused.
  """
  @spec withdraw(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, Agreement.t()} | {:error, refusal()}
  def withdraw(scope, application_id, environment_id) do
    decide(scope, "mail.withdraw", application_id, environment_id, %{}, fn application,
                                                                           environment ->
      case agreement(application.id, environment.id) do
        nil ->
          {:error, :not_found}

        agreement ->
          Repo.delete!(agreement)
          {:ok, agreement}
      end
    end)
  end

  # The decision, under the environment's shared lock, which its removal waits for (D-58), and the
  # application's row, which a deployment of it takes, in the order a deployment takes them: an
  # agreement is decided against what is in force, and not in the middle of a deployment of it.
  defp decide(scope, action, application_id, environment_id, asked, decided) do
    ids = ids(application_id, environment_id)

    entry = [
      capability: @manage,
      scope: at(ids),
      details: Map.merge(details(application_id, environment_id), asked)
    ]

    Audit.decide(scope, action, entry, fn ->
      with :ok <- allowed(scope),
           {application_id, environment_id} <- ids || :not_found,
           %Environment{} = environment <-
             Environments.lock_current(environment_id, :share) || :not_found,
           %Application{} = application <-
             Applications.lock_application(application_id) || :not_found,
           # D-98, #654: another application's preview is none of this one's, however named.
           true <- Environments.of_application?(environment, application.id) || :not_found,
           {:ok, value} <- decided.(application, environment) do
        # An allowed decision names the workload it is for as its subject, so the workload's record
        # shows each agreement and withdrawal; a refused one is found by the application's scope.
        workload = Workloads.get(application.id, environment.id)

        {:ok, value,
         subject_id: workload && workload.id,
         details:
           asked
           |> Map.merge(%{"application" => application.name, "environment" => environment.name})
           |> Map.merge(agreed(value))}
      else
        :not_found -> {:error, :not_found}
        refused -> refused
      end
    end)
  end

  # An event can carry any bytes: only ids in their text form are looked up, and anything else
  # names nothing. Ecto.UUID.cast/1 alone would also take sixteen raw bytes as an id.
  defp ids(application_id, environment_id) do
    if id?(application_id) and id?(environment_id),
      do: {String.downcase(application_id), String.downcase(environment_id)}
  end

  defp id?(id), do: is_binary(id) and byte_size(id) == 36 and Ecto.UUID.cast(id) != :error

  defp at({application_id, environment_id}), do: {:application, application_id, environment_id}
  defp at(nil), do: :platform

  # The agreement given, changed or withdrawn, as it is kept: its domains are among those asked, so
  # whole.
  defp agreed(%Agreement{level: level, reply_domains: domains}),
    do: %{"level" => Atom.to_string(level), "reply_domains" => domains}

  # #1689: by name, the application's when it is one, so a refusal does not tell whether it is.
  defp details(application_id, environment_id),
    do: %{
      "application" => Audit.given(Applications.as_named(application_id)),
      "environment" => Audit.given(Environments.as_named(environment_id))
    }

  defp allowed(scope) do
    if Authority.allowed?(scope && scope.person, @manage, :platform),
      do: :ok,
      else: {:error, :forbidden}
  end

  # A field the changeset holds valid, or nil: a refusal records what of the request was valid.
  defp valid(changeset, field) do
    if Keyword.has_key?(changeset.errors, field),
      do: nil,
      else: Ecto.Changeset.get_field(changeset, field)
  end

  @doc """
  What the deployments of `application` in force in `environment` ask of mail, the widest of
  them, or nil when none asks: what a deployment's review compares its own request with. An
  agreement covers less: what the deployment that sends asks (`agree/4`). It checks no authority:
  its caller has, as `Ehos.Review.preview/3` has checked `ehos.application.deploy`.
  """
  @spec asked(Application.t(), Environment.t()) :: reach() | nil
  def asked(%Application{} = application, %Environment{} = environment) do
    application.id
    |> asking(environment.id)
    |> Enum.map(&reach(&1.spec))
    |> Enum.reduce(nil, fn asks, wider -> if wider, do: widest(asks, wider), else: asks end)
  end

  defp to_agree(%Application{} = application, %Environment{} = environment),
    do: application.id |> asking(environment.id) |> to_agree()

  # The deployments of an application in force in an environment that ask for mail, newest first.
  defp asking(application_id, environment_id),
    do: application_id |> asking_query(environment_id) |> Repo.all() |> Enum.map(&elem(&1, 2))

  # #1231: what an agreement may cover is what the deployment that sends asks, never the union of
  # every deployment in force, which `Ehos.Mail.Agreement` would refuse past 8 domains and which
  # grants a deployment on its way domains it may never send with. The deployment that sends is the
  # active one; while it asks for no mail, or none is active, the newest that asks, which sends
  # once it is active. Each deployment given asks for mail; newest first.
  defp to_agree([]), do: nil

  defp to_agree([newest | _] = deployments),
    do: deployments |> Enum.find(newest, &(&1.state == :active)) |> Map.fetch!(:spec) |> reach()

  defp within(:external, _domains, %{level: :internal}), do: {:error, :wider_than_asked}

  defp within(_level, domains, %{reply_domains: asked}) do
    if Enum.all?(domains, &(&1 in asked)), do: :ok, else: {:error, :domain_not_asked}
  end

  defp upsert(scope, application, environment, changeset) do
    changeset
    |> Ecto.Changeset.change(
      application_id: application.id,
      environment_id: environment.id,
      agreed_by_id: scope.person.id
    )
    |> Repo.insert!(
      on_conflict: {:replace, [:level, :reply_domains, :agreed_by_id, :updated_at]},
      conflict_target: [:application_id, :environment_id]
    )

    agreement(application.id, environment.id)
  end

  defp agreement(application_id, environment_id),
    do: Repo.get_by(Agreement, application_id: application_id, environment_id: environment_id)

  @doc """
  How far the workload of `application_id` in `environment_id` may send mail now (D-140): an
  agreement is given, the environment is not removed, and the application's active deployment
  there asks. It sends at the lower of the level asked and the level agreed, and with replies only
  to the domains both name. Asked at each of its calls, so a withdrawal or a narrower deployment
  refuses the next one. `:none` otherwise, and for anything but an id in its text form.
  """
  @spec sending(term(), term()) :: {:ok, reach()} | :none
  def sending(application_id, environment_id) do
    if id?(application_id) and id?(environment_id),
      do: sending_now(application_id, environment_id),
      else: :none
  end

  defp sending_now(application_id, environment_id) do
    Repo.one(
      from g in Agreement,
        join: e in assoc(g, :environment),
        join: d in Deployment,
        on: d.application_id == g.application_id and d.environment_id == g.environment_id,
        where:
          g.application_id == ^application_id and g.environment_id == ^environment_id and
            is_nil(e.removed_at) and d.state == :active,
        # Only what the spec asks of mail: it is read at each message (#2895).
        select: {g, d.spec["mail"]},
        # One deployment is active there; the newest decides should two ever be, whether or not
        # it asks, so an older one's request never outlives it.
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: 1
    )
    |> case do
      {agreement, %{} = mail} ->
        asks = reach(%{"mail" => mail})

        {:ok,
         %{
           level: narrowest(asks.level, agreement.level),
           reply_domains: Enum.filter(agreement.reply_domains, &(&1 in asks.reply_domains))
         }}

      _none_or_not_asked ->
        :none
    end
  end

  # A deployment's spec carries mail as EHOS wrote it (`Ehos.Deployments.Cluster.spec/2`).
  defp reach(%{"mail" => %{"level" => level} = mail}),
    do: %{level: level(level), reply_domains: Map.get(mail, "replyDomains", [])}

  defp level("internal"), do: :internal
  defp level("external"), do: :external
  defp level(_other), do: nil

  defp widest(a, b) do
    level = if :external in [a.level, b.level], do: :external, else: :internal
    %{level: level, reply_domains: Enum.sort(Enum.uniq(a.reply_domains ++ b.reply_domains))}
  end

  defp narrowest(:external, :external), do: :external
  defp narrowest(_a, _b), do: :internal
end
