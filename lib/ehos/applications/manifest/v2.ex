defmodule Ehos.Applications.Manifest.V2 do
  @moduledoc """
  Reads an application manifest `ehos.manifest/v2` to `v11`: an `ehos.yaml` that `ehos_contract`
  has extended with what the application's contracts offer (D-52). Every key of that `ehos.yaml`
  but `schema` is at the same path, and `ehos_yaml` names the version it was written in.

  The versions differ in the `ehos.yaml` versions they take, so that a manifest EHOS accepted keeps
  the meaning it had when a later `ehos.yaml` arrives: v2 takes `ehos.yaml/v1` and `/v2`, v3 also
  `/v3` (`needs.people`), v4 also `/v4` (`needs.database.seed` and `needs.secrets`), v5 the same
  as v4, v6 also `/v5` (`needs.egress`), v7 also `/v6` (`needs.mail`), v8 also `/v7`
  (`needs.compute`), and v9 also `/v8` (`kind` and `needs.services`). v5 adds one thing beside
  them, which every later version keeps: a role may say which of the manifest's other roles it may
  grant.

  v10 takes what v9 takes, and two keys the contracts add, not `ehos.yaml` (D-41):
  `offers.publishes`, the integration events the application publishes, and `needs.subscribes`,
  those of other applications it subscribes to. A utility service's manifest has neither. v11 is v10
  that also takes `ehos.yaml/v9`, whose `needs.people` is a mapping (D-259).

  From v9, a manifest whose `kind` is `service` is a utility service's (D-175): it offers no
  capability and no role, and names no contract. Every other manifest offers at least one of each.

  `offers` is validated as v1's capabilities and roles are, except that a capability may be a
  query or a recording. `needs`, `serves`, `health` and, from `ehos.yaml/v2`, `sign_in` are
  validated as an `ehos.yaml` of the version `ehos_yaml` names, by
  `Ehos.Applications.EhosYaml.read/1`, and the manifest keeps them as written beside what EHOS
  reads from them, defaults applied, in `runtime`. `sign_in.applications` names other applications
  only, never the manifest's own.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.Manifest.{Contract, Engine, Offers, Strict, Subscription, Subscriptions}

  @type t :: %__MODULE__{}

  @schema "ehos.manifest/v2"
  # D-81: the versions of ehos.yaml each manifest version takes.
  @ehos_yamls %{
    "ehos.manifest/v2" => ~w(ehos.yaml/v1 ehos.yaml/v2),
    "ehos.manifest/v3" => ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3),
    "ehos.manifest/v4" => ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3 ehos.yaml/v4),
    "ehos.manifest/v5" => ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3 ehos.yaml/v4),
    "ehos.manifest/v6" => ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3 ehos.yaml/v4 ehos.yaml/v5),
    "ehos.manifest/v7" =>
      ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3 ehos.yaml/v4 ehos.yaml/v5 ehos.yaml/v6),
    "ehos.manifest/v8" =>
      ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3 ehos.yaml/v4 ehos.yaml/v5 ehos.yaml/v6 ehos.yaml/v7),
    "ehos.manifest/v9" =>
      ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3 ehos.yaml/v4 ehos.yaml/v5 ehos.yaml/v6 ehos.yaml/v7
         ehos.yaml/v8),
    # D-41: v10 takes what v9 takes; it adds `offers.publishes` and `needs.subscribes`, which come
    # from the contracts.
    "ehos.manifest/v10" =>
      ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3 ehos.yaml/v4 ehos.yaml/v5 ehos.yaml/v6 ehos.yaml/v7
         ehos.yaml/v8),
    "ehos.manifest/v11" =>
      ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3 ehos.yaml/v4 ehos.yaml/v5 ehos.yaml/v6 ehos.yaml/v7
         ehos.yaml/v8 ehos.yaml/v9)
  }
  @ehos_yaml_keys ~w(needs serves health sign_in)
  # D-175: `kind` is a key of `ehos.yaml/v8`, so a manifest that takes it has it at its top level,
  # as it has every key of its `ehos.yaml`. An earlier version refuses it as a field it lacks.
  @kind_from "ehos.yaml/v8"

  # D-52: every key a manifest accepts under `needs`, marked `:authority` when it widens what the
  # application may do, and so is part of the authority form, or `:runtime` when it asks the
  # environment for something to run with. `egress`, the hosts outside the installation the
  # workload reaches, is the first `:authority` one (D-135); a key the contract adds, such as
  # D-41's subscription to another application's events, is marked here before it is accepted. The
  # two migrations that compute stored versions' authority digests, `20260929120000` and
  # `20261006000001` (D-76), write the authority keys out themselves: a key marked `:authority`
  # here is given to both. A test fails while a key of any `ehos.yaml` version's `needs` is not
  # marked.
  @needs %{
    "database" => :runtime,
    "people" => :runtime,
    # D-140: asking to send mail widens nothing until someone who holds `ehos.mail.manage`
    # agrees, per environment, as reading the people waits for a people manager.
    "mail" => :runtime,
    # D-143: how much a workload asks for is held to its environment's quota at deploy, which an
    # administrator sets, and changing it takes only the right to deploy.
    "compute" => :runtime,
    "secrets" => :runtime,
    # D-175: asking for a utility service widens nothing until a service agreement for it holds,
    # per environment, as reading the people waits.
    "services" => :runtime,
    "egress" => :authority,
    # D-41: the integration events of other applications the application takes in, a key the
    # contracts add from v10, read by `Ehos.Applications.Manifest.Subscriptions`, never by
    # `ehos.yaml`.
    "subscribes" => :authority
  }
  @contract_needs ~w(subscribes)

  @primary_key false
  embedded_schema do
    field :schema, :string
    field :ehos_yaml, :string
    field :application, :string
    embeds_one :engine, Engine
    embeds_many :contracts, Contract
    embeds_one :offers, Offers
    # `ehos.yaml`'s keys as the document has them, after they are validated, and what EHOS reads
    # from them.
    field :needs, :any, virtual: true
    field :serves, :any, virtual: true
    field :health, :any, virtual: true
    field :sign_in, :any, virtual: true
    field :kind, :any, virtual: true
    field :runtime, :any, virtual: true
    # D-41: `needs.subscribes`, read apart from `ehos.yaml`'s keys.
    field :subscribes, :any, virtual: true, default: []
  end

  @doc "The first version this module reads."
  @spec schema() :: String.t()
  def schema, do: @schema

  @doc "The versions this module reads, oldest first."
  @spec schemas() :: [String.t()]
  def schemas, do: @ehos_yamls |> Map.keys() |> Enum.sort_by(&version_number/1)

  defp version_number("ehos.manifest/v" <> number), do: String.to_integer(number)

  @doc """
  The ehos.yaml versions the manifest version `schema` takes; v2's for anything else, so that a
  document of no version is told v2's.
  """
  @spec ehos_yamls(term()) :: [String.t()]
  def ehos_yamls(schema), do: Map.get(@ehos_yamls, schema, @ehos_yamls[@schema])

  @doc "The keys under `needs` a manifest accepts, each marked `:authority` or `:runtime` (D-52)."
  @spec needs() :: %{String.t() => :authority | :runtime}
  def needs, do: @needs

  @doc "The keys under `needs` that are part of the authority form (D-52)."
  @spec authority_needs() :: [String.t()]
  def authority_needs, do: for({key, :authority} <- @needs, do: key)

  @doc "Whether the manifest version `schema` has `kind`, and so may be a utility service's."
  @spec kind?(term()) :: boolean()
  def kind?(schema), do: @kind_from in ehos_yamls(schema)

  # The keys of `ehos.yaml` at the top level of the manifest version `schema`.
  defp ehos_yaml_keys(schema),
    do: if(kind?(schema), do: ["kind" | @ehos_yaml_keys], else: @ehos_yaml_keys)

  # D-175: what the document says, before its `ehos.yaml` is read, so its offers are held to the
  # kind it says. A `kind` that is not one is refused when the `ehos.yaml` is read.
  defp service?(params, schema), do: kind?(schema) and params["kind"] == "service"

  @doc false
  @spec changeset(map()) :: Ecto.Changeset.t()
  def changeset(params) do
    schema = if params["schema"] in schemas(), do: params["schema"], else: @schema
    accepted = ehos_yamls(schema)
    service? = service?(params, schema)

    params =
      Strict.as_the_schema_has_them(params, arrays: ~w(contracts), objects: ~w(engine offers))

    changeset =
      %__MODULE__{}
      |> cast(params, [:schema, :ehos_yaml, :application])
      |> Strict.refuse_unknown(
        params,
        ~w(schema ehos_yaml application engine contracts offers) ++ ehos_yaml_keys(schema),
        schema
      )
      |> validate_required([:schema, :application])
      |> validate_required(:ehos_yaml,
        message:
          "is required: it names the version of ehos.yaml that needs, serves, health and " <>
            "sign_in are in"
      )
      |> validate_inclusion(:ehos_yaml, accepted,
        message: "must be a version of ehos.yaml #{schema} takes: #{Enum.join(accepted, ", ")}"
      )
      |> Strict.validate_application()

    application = Strict.valid_application(changeset)

    changeset
    |> cast_embed(:engine, with: &Engine.changeset(&1, &2, schema))
    |> cast_embed(:contracts, with: &Contract.changeset(&1, &2, schema))
    |> cast_offers(application, schema, service?)
    |> Strict.validate_unique_names(:contracts)
    |> no_contract(service?)
  end

  defp cast_offers(changeset, application, schema, false = _service?) do
    cast_embed(changeset, :offers,
      required: true,
      required_message: offers_required(schema),
      with: &Offers.changeset(&1, &2, application, schema)
    )
  end

  # D-175: a utility service offers nothing, so `offers` may be left out, and is empty if given.
  defp cast_offers(changeset, _application, schema, true = _service?),
    do: cast_embed(changeset, :offers, with: &Offers.none(&1, &2, schema))

  defp offers_required(schema) do
    if kind?(schema),
      do:
        "is required: the capabilities and roles the application offers. A utility service, " <>
          "which offers none, says kind: service",
      else: "is required: the capabilities and roles the application offers"
  end

  defp no_contract(changeset, false = _service?), do: changeset

  defp no_contract(changeset, true = _service?) do
    case get_field(changeset, :contracts) do
      [] ->
        changeset

      _contracts ->
        add_error(
          changeset,
          :contracts,
          "is not for a utility service, which has no contract: remove it"
        )
    end
  end

  @doc """
  Reads `needs`, `serves`, `health`, `sign_in` and, from v9, `kind` as an `ehos.yaml` of the
  version `ehos_yaml` names, and holds `sign_in.applications` and `needs.services` to other
  applications than the manifest's own.

  Returns what EHOS reads from them, or each reason they are refused, naming the value's path.
  When `ehos_yaml` names no version EHOS accepts, they are not read, and the reason is
  `changeset/1`'s.
  """
  @spec read_runtime(map()) :: {:ok, EhosYaml.t()} | {:error, [String.t()]}
  def read_runtime(%{"ehos_yaml" => version} = params) do
    if version in ehos_yamls(params["schema"]) do
      params
      |> Map.take(ehos_yaml_keys(params["schema"]))
      |> without_contract_needs(params["schema"])
      |> Map.put("schema", version)
      |> with_application(params)
      |> EhosYaml.read()
      |> runtime(params["application"])
    else
      {:error, []}
    end
  end

  def read_runtime(_params), do: {:error, []}

  # D-41: from v10, `needs` also holds keys the contracts add, which `ehos.yaml` does not have and
  # `read_subscribes/1` reads. A `needs` left with nothing is no `needs`. In an earlier version they
  # stay, and `ehos.yaml` refuses them as keys it does not have.
  defp without_contract_needs(data, schema),
    do: if(Strict.events?(schema), do: drop_contract_needs(data), else: data)

  defp drop_contract_needs(%{"needs" => %{} = needs} = data) do
    case Map.drop(needs, @contract_needs) do
      empty when empty == %{} -> Map.delete(data, "needs")
      rest -> Map.put(data, "needs", rest)
    end
  end

  defp drop_contract_needs(data), do: data

  @doc """
  Reads `needs.subscribes` of a v10 or later manifest (D-41), as
  `Ehos.Applications.Manifest.Subscriptions` holds it. An earlier version, a `needs` that is not an
  object, or a refused version is read as subscribing to nothing: `ehos.yaml` or `changeset/1`
  says why it is refused.
  """
  @spec read_subscribes(map()) ::
          {:ok, [Subscription.t()]} | {:error, Ecto.Changeset.t()}
  def read_subscribes(%{"schema" => schema, "needs" => %{} = needs} = params) do
    if Strict.events?(schema) and schema in schemas() do
      application = if Ehos.Applications.name?(params["application"]), do: params["application"]

      needs
      |> Map.take(@contract_needs)
      |> Subscriptions.changeset(application, schema, service?(params, schema))
      |> apply_action(:parse)
      |> subscriptions()
    else
      {:ok, []}
    end
  end

  def read_subscribes(_params), do: {:ok, []}

  defp subscriptions({:ok, %Subscriptions{subscribes: subscribes}}), do: {:ok, subscribes}
  defp subscriptions({:error, changeset}), do: {:error, changeset}

  @doc false
  # The manifest, valid, with the subscriptions `read_subscribes/1` read.
  @spec put_subscribes(t(), [Subscription.t()]) :: t()
  def put_subscribes(%__MODULE__{} = manifest, subscribes),
    do: %{manifest | subscribes: subscribes}

  # D-175: a file that may be a utility service's names it in `application`, which such a file
  # requires and never lists among the services it calls. The manifest has its application at the
  # same path, and checks it itself, so a reason the file gives for that key alone is the
  # manifest's already.
  defp with_application(data, %{"application" => application}) do
    if EhosYaml.kind?(data["schema"]),
      do: Map.put(data, "application", application),
      else: data
  end

  defp with_application(data, _params), do: data

  defp runtime({:ok, model}, application), do: own_application(model, application)

  defp runtime({:error, errors}, _application),
    do: {:error, for(error <- errors, error.path != "application", do: reason(error))}

  # D-66, D-69: the list is of the others; its own application it always gets credentials for.
  defp own_application(%EhosYaml{sign_in: %{applications: applications}} = model, application) do
    case Enum.find_index(applications, &(&1 == application)) do
      nil -> {:ok, model}
      index -> {:error, ["sign_in.applications[#{index}]: is the manifest's own application"]}
    end
  end

  defp own_application(model, _application), do: {:ok, model}

  defp reason(%{path: "", message: message}), do: message
  defp reason(%{path: path, message: message}), do: "#{path}: #{message}"

  @doc false
  # The manifest, valid, with `ehos.yaml`'s keys as the document has them and as EHOS reads them.
  @spec put_runtime(t(), map(), EhosYaml.t()) :: t()
  def put_runtime(%__MODULE__{} = manifest, params, %EhosYaml{} = runtime) do
    %{
      manifest
      | needs: Map.get(params, "needs"),
        serves: Map.get(params, "serves"),
        health: Map.fetch!(params, "health"),
        sign_in: Map.get(params, "sign_in"),
        kind: Map.get(params, "kind"),
        runtime: runtime
    }
  end
end
