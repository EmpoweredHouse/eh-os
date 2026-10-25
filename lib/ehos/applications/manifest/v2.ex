defmodule Ehos.Applications.Manifest.V2 do
  @moduledoc """
  An application manifest `ehos.manifest/v2` to `v8`: an `ehos.yaml` that
  `eh-os-contract` has extended with what the application's contracts offer (D-52). Every key of
  that `ehos.yaml` but `schema` is at the same path, and `ehos_yaml` names the version it was
  written in. They differ only there: v2's `ehos_yaml` is `ehos.yaml/v1` or `/v2`, v3's may also
  be `ehos.yaml/v3`, with `needs.people` (D-81), and v4's `ehos.yaml/v4`, with
  `needs.database.seed` (D-98) and `needs.secrets` (D-99), so that a manifest EHOS accepted keeps the meaning it had when a
  later `ehos.yaml` arrives. v5 takes the `ehos.yaml` versions v4 does, and is the first in which
  a role may say which of the manifest's other roles it may grant (D-112); v6's `ehos_yaml` may
  also be `ehos.yaml/v5`, with `needs.egress` (D-135), v7's `ehos.yaml/v6`, with `needs.mail`
  (D-140), and v8's `ehos.yaml/v7`, with `needs.compute` (D-143).

  `offers` is validated as v1's capabilities and roles are, except that a capability may be a query or a recording (D-73). `needs`, `serves`, `health` and, from
  `ehos.yaml/v2`, `sign_in` are validated as an `ehos.yaml` of the version `ehos_yaml` names, by
  `Ehos.Applications.EhosYaml.read/1`, and the manifest keeps them as written beside what EHOS
  reads from them, defaults applied, in `runtime`. `sign_in.applications` names other applications
  only, never the manifest's own (D-69).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.Manifest.{Contract, Engine, Offers, Strict}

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
      ~w(ehos.yaml/v1 ehos.yaml/v2 ehos.yaml/v3 ehos.yaml/v4 ehos.yaml/v5 ehos.yaml/v6 ehos.yaml/v7)
  }
  @ehos_yaml_keys ~w(needs serves health sign_in)

  # D-52: every key a manifest accepts under `needs`, marked `:authority` when it widens what the
  # application may do, and so is part of the authority form, or `:runtime` when it asks the
  # environment for something to run with. `egress`, the hosts outside the installation the
  # workload reaches, is the first `:authority` one (D-135); a key the contract adds, such as
  # D-41's subscription to another application's facts, is marked here before it is accepted. The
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
    # D-143: how much a workload asks for is bounded by its environment's quota, which an
    # administrator sets, and changing it takes only the right to deploy. Kubernetes' quota holds
    # it; the governance plane's check at deploy is the plan's step 2, not built yet.
    "compute" => :runtime,
    "secrets" => :runtime,
    "egress" => :authority
  }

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
    field :runtime, :any, virtual: true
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

  @doc false
  @spec changeset(map()) :: Ecto.Changeset.t()
  def changeset(params) do
    schema = if params["schema"] in schemas(), do: params["schema"], else: @schema
    accepted = ehos_yamls(schema)

    params =
      Strict.as_the_schema_has_them(params, arrays: ~w(contracts), objects: ~w(engine offers))

    changeset =
      %__MODULE__{}
      |> cast(params, [:schema, :ehos_yaml, :application])
      |> Strict.refuse_unknown(
        params,
        ~w(schema ehos_yaml application engine contracts offers) ++ @ehos_yaml_keys,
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
    |> cast_embed(:offers,
      required: true,
      required_message: "is required: the capabilities and roles the application offers",
      with: &Offers.changeset(&1, &2, application, schema)
    )
    |> Strict.validate_unique_names(:contracts)
  end

  @doc """
  Reads `needs`, `serves`, `health` and `sign_in` as an `ehos.yaml` of the version `ehos_yaml`
  names, and holds `sign_in.applications` to other applications than the manifest's own.

  Returns what EHOS reads from them, or each reason they are refused, naming the value's path.
  When `ehos_yaml` names no version EHOS accepts, they are not read, and the reason is
  `changeset/1`'s.
  """
  @spec read_runtime(map()) :: {:ok, EhosYaml.t()} | {:error, [String.t()]}
  def read_runtime(%{"ehos_yaml" => version} = params) do
    if version in ehos_yamls(params["schema"]) do
      data = params |> Map.take(@ehos_yaml_keys) |> Map.put("schema", version)

      case EhosYaml.read(data) do
        {:ok, model} -> own_application(model, params["application"])
        {:error, errors} -> {:error, Enum.map(errors, &reason/1)}
      end
    else
      {:error, []}
    end
  end

  def read_runtime(_params), do: {:error, []}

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
        runtime: runtime
    }
  end
end
