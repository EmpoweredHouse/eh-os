defmodule Ehos.Deployments.Addresses do
  @moduledoc false

  # Where a deployment's public entries are served (D-55). Its callers name Ehos.Deployments.

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.{Application, ManifestVersion}
  alias Ehos.Credentials
  alias Ehos.Deployments.{Deployment, Serving}
  alias Ehos.Environments.Environment
  alias Ehos.Repo

  import Ecto.Query, only: [from: 2]

  # A host name, which a public entry's address is, has at most 253 characters, and a label of it,
  # which an entry's name is, 63 (RFC 1035).
  @max_host_length 253
  @max_label_length 63

  # A candidate is in an ephemeral environment, where no domain is mapped (D-155): its canonical
  # addresses, with no read of what the deployments serve.
  @spec addresses_of(Deployment.t(), Application.t(), Environment.t()) :: [String.t()]
  def addresses_of(%Deployment{} = deployment, application, environment),
    do: addresses(deployment, application, environment, Serving.none())

  # D-55: a public entry is served at `<entry's name>.<environment>.<domain>`; D-155: and at its
  # mapped domain, as `shown/3` says.
  @spec addresses(Deployment.t() | nil, Application.t(), Environment.t()) :: [String.t()]
  def addresses(nil, _application, _environment), do: []

  def addresses(%Deployment{} = deployment, application, environment),
    do:
      addresses(
        deployment,
        application,
        environment,
        Serving.served(application.id, environment.id)
      )

  defp addresses(%Deployment{manifest_version: version}, application, environment, served) do
    domain = URI.parse(Credentials.issuer()).host

    now = Ehos.Clock.current().utc_now()

    for %{"name" => name, "public" => true} <- ManifestVersion.document(version)["serves"] || [],
        canonical = "https://" <> host(application.name, name, environment, domain),
        address <- shown(canonical, name, served, now),
        do: address
  end

  # D-155: where a person opens the entry `entry`, from `served`, what `Serving.served/2` gives.
  # A mapped domain is shown only once its certificate is ready and unexpired at `now`, and only
  # where the governance plane wrote that it is not lost: a lost domain, whose DNS no longer
  # agrees, may lead outside the installation, and a row written before EHOS wrote "lost" says
  # nothing until the next DNS check serves it again. The canonical address, then such a domain,
  # so both while the workload moves to it. The domain alone once the governance plane has
  # switched it and the canonical address does not serve: withdrawn, or its certificate not
  # confirmed, as while a removal brings it back. Which domains are switched or lost is the governance plane's word, never the
  # operator's report.
  defp shown(canonical, entry, served, now) do
    reports =
      for report <- served.reported,
          report["entry"] == entry,
          ready?(report, now),
          not_lost?(served.domains, report),
          do: report

    alone =
      for report <- reports,
          switched?(served.domains, report),
          report["canonical"] != "Served",
          do: mapped(report)

    if alone == [], do: [canonical | Enum.map(reports, &mapped/1)], else: alone
  end

  defp mapped(report), do: "https://" <> report["name"]

  # cert-manager's Ready, with its expiry when it gives one, as Ehos.Domains.Progress reads it: a
  # report kept from before the certificate expired is not ready.
  defp ready?(report, now) do
    certificate = report["certificate"] || %{}
    certificate["ready"] == "True" and unexpired?(certificate["notAfter"], now)
  end

  defp unexpired?(nil, _now), do: true

  defp unexpired?(not_after, now) do
    case DateTime.from_iso8601(not_after) do
      {:ok, at, _offset} -> DateTime.after?(at, now)
      {:error, _reason} -> false
    end
  end

  defp not_lost?(domains, %{"entry" => entry, "name" => name}),
    do: Enum.any?(domains, &match?(%{"entry" => ^entry, "name" => ^name, "lost" => false}, &1))

  defp switched?(domains, %{"entry" => entry, "name" => name}),
    do: Enum.any?(domains, &match?(%{"entry" => ^entry, "name" => ^name, "switched" => true}, &1))

  # D-55: as the operator's Ingress names it, from the domain the chart sets for both.
  @spec host(
          String.t(),
          String.t(),
          %{:name => String.t(), optional(atom()) => any()},
          String.t() | nil
        ) ::
          String.t()
  def host(application, entry, environment, domain),
    do: "#{Ehos.Cluster.entry_name(application, entry)}.#{environment.name}.#{domain}"

  @spec max_host_length() :: pos_integer()
  def max_host_length, do: @max_host_length

  @spec max_label_length() :: pos_integer()
  def max_label_length, do: @max_label_length

  @spec pages([{Ecto.UUID.t(), Ecto.UUID.t()}]) :: %{{Ecto.UUID.t(), Ecto.UUID.t()} => String.t()}
  def pages([]), do: %{}

  def pages(pairs) do
    wanted = MapSet.new(pairs)
    application_ids = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    environment_ids = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
    served = Serving.served_in(application_ids, environment_ids)
    now = Ehos.Clock.current().utc_now()

    Repo.all(
      from d in Deployment,
        join: a in assoc(d, :application),
        join: e in assoc(d, :environment),
        where:
          d.application_id in ^application_ids and d.environment_id in ^environment_ids and
            d.state == :active and is_nil(e.removed_at) and not is_nil(d.client_key) and
            fragment("jsonb_typeof(?->'signIn') = 'object'", d.spec),
        select: {{d.application_id, d.environment_id}, {a.name, e.name}}
    )
    |> Enum.filter(fn {pair, _names} -> MapSet.member?(wanted, pair) end)
    |> Map.new(fn {pair, {application, environment}} ->
      shown =
        shown(
          web_address(application, environment),
          "web",
          Map.get(served, pair, Serving.none()),
          now
        )

      {pair, hd(shown)}
    end)
  end

  @spec bound_applications(Scope.t() | nil) :: [Ehos.Deployments.bound_application()]
  def bound_applications(scope) do
    for bound <- Credentials.bound_roles(scope),
        do: Map.put(bound, :address, web_address(bound.application, bound.environment))
  end

  @spec web_address(String.t(), String.t()) :: String.t()
  def web_address(application, environment), do: entry_address(application, environment, "web")

  @spec entry_address(String.t(), String.t(), String.t()) :: String.t()
  def entry_address(application, environment, entry)
      when is_binary(application) and is_binary(environment) and is_binary(entry) do
    domain = URI.parse(Credentials.issuer()).host
    "https://" <> host(application, entry, %{name: environment}, domain)
  end
end
