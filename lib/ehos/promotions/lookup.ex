defmodule Ehos.Promotions.Lookup do
  @moduledoc """
  What both a promotion's decisions (`Ehos.Promotions`) and its reads (`Ehos.Promotions.Review`,
  `Ehos.Promotions.Overview`) look up: an application, a promotion, its manifest, where it acts,
  whether its requester may still deploy there, who may read an application's promotions, and what
  production runs. None of it decides or records anything.
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Applications.{Application, Manifest, ManifestVersion}
  alias Ehos.Authority
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Deployments.Promotion
  alias Ehos.Environments.Environment
  alias Ehos.Repo

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"
  @approve "ehos.release.approve"

  @doc "The application `name`, or `:not_found`."
  @spec application(String.t()) :: {:ok, Application.t()} | {:error, :not_found}
  def application(name) do
    case Applications.get_application_by_name(name) do
      %Application{} = application -> {:ok, application}
      nil -> {:error, :not_found}
    end
  end

  @doc "The promotion `id`, with what a decision and a review read of it, or `:not_found`."
  @spec promotion(term()) :: {:ok, Promotion.t()} | {:error, :not_found}
  def promotion(id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Promotion{} = promotion <-
           Repo.one(
             from p in Promotion,
               where: p.id == ^id,
               preload: [
                 :application,
                 :environment,
                 :manifest_version,
                 :in_force_deployment,
                 candidate: [:environment, build: :registered_by_person]
               ]
           ) do
      {:ok, promotion}
    else
      _none -> {:error, :not_found}
    end
  end

  # FM-26: what is decided is the candidate's manifest as it was kept, whose digest is the one the
  # promotion names. A rule added since it was kept, as D-220's for a label, can refuse what it
  # holds: production would refuse the deployment then, for the manifest's reasons.
  @doc """
  The kept manifest `version`, parsed; its digest is the one it was kept with. A version that EHOS
  no longer reads, or one that no deployment takes (an `ehos.manifest/v1`), is
  `{:would_be_refused, reasons}`, the first reason saying so.
  """
  @spec parsed(ManifestVersion.t()) ::
          {:ok, map()} | {:error, {:would_be_refused, [String.t(), ...]}}
  def parsed(%ManifestVersion{canonical: canonical, digest: digest}),
    do: canonical |> Manifest.parse() |> read(digest)

  defp read({:error, reasons}, _digest),
    do:
      {:error,
       {:would_be_refused,
        [
          "EHOS no longer reads the candidate's manifest: a rule added since it was kept " <>
            "refuses it. Deploy a candidate whose manifest EHOS reads now."
          | reasons
        ]}}

  # #2390: what a deployment would not take, such as a v1 manifest, which says nothing of the
  # workload, production refuses for the reason the deployment gives.
  defp read({:ok, _parsed} = read, digest),
    do: read |> Deployments.deployable() |> deployable(digest)

  defp deployable({:ok, %{digest: digest} = parsed}, digest), do: {:ok, parsed}
  defp deployable({:error, reasons}, _digest), do: {:error, {:would_be_refused, reasons}}

  @doc "Where the promotion acts: `Ehos.Deployments.Promotion.scope/1`."
  @spec at(Promotion.t()) :: {:application, Ecto.UUID.t(), Ecto.UUID.t()}
  defdelegate at(promotion), to: Promotion, as: :scope

  # The production deployment is the requester's, who must still hold what deploying there needs:
  # their refusal, not the approver's.
  @doc """
  The requester's scope, while they still hold `ehos.application.deploy` at `at`. Whoever holds it
  acts as the requester: only an approval's deployment takes it, under the approval's checks.
  """
  @spec requester(Promotion.t(), Authority.scope()) ::
          {:ok, Scope.t()} | {:error, :requester_cannot_deploy}
  def requester(%Promotion{requested_by_id: id}, at) do
    with %Person{} = person <- Repo.get(Person, id),
         true <- Authority.allowed?(person, @deploy, at) do
      {:ok, Scope.for_person(person)}
    else
      _no_longer -> {:error, :requester_cannot_deploy}
    end
  end

  @doc """
  Whether `scope` may read the application's promotions: it holds `ehos.application.deploy`,
  `ehos.application.register` or `ehos.release.approve` anywhere in it. It is the application's
  check, not an environment's: what is told of one production environment needs a capability there.
  """
  @spec reads?(Scope.t() | nil, Application.t()) :: boolean()
  def reads?(scope, application) do
    principal = scope && scope.person

    Enum.any?([@deploy, @register, @approve], fn capability ->
      principal
      |> Authority.scopes(capability)
      |> Enum.any?(&within?(&1, application))
    end)
  end

  defp within?(:platform, _application), do: true
  defp within?({:application, id}, %Application{id: id}), do: true
  defp within?({:application, id, _environment_id}, %Application{id: id}), do: true
  defp within?(_scope, _application), do: false

  # What production runs: its newest deployment that is active. A rotation still starting has not
  # replaced it yet.
  @doc "The application's newest deployment active in `environment`, or nil."
  @spec running(Application.t(), Environment.t()) :: Deployment.t() | nil
  def running(application, environment) do
    Repo.one(
      from d in Deployment,
        where:
          d.application_id == ^application.id and d.environment_id == ^environment.id and
            d.state == :active,
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: 1
    )
  end

  @doc """
  The id of the assistant document a promotion's review compares the candidate with, and its
  approval is bound to (D-214): that of production's deployment in force when it was requested, nil
  when none was pending, starting or active there then. The promotion is read with its in-force
  deployment preloaded.
  """
  @spec assistant_shown(Promotion.t()) :: Ecto.UUID.t() | nil
  def assistant_shown(%Promotion{in_force_deployment: %Deployment{assistant_document_id: id}}),
    do: id

  def assistant_shown(%Promotion{in_force_deployment_id: nil}), do: nil

  # Read without its preload, it would be bound to no document: refused rather than told.
  def assistant_shown(%Promotion{in_force_deployment_id: id}) when is_binary(id),
    do: raise(ArgumentError, "a promotion is bound with its in-force deployment preloaded")

  @doc """
  The id of the export document a promotion's approval is bound to (D-EI): that of production's
  deployment in force when it was requested, nil when none was, or it carried none. The promotion
  is read with its in-force deployment preloaded.
  """
  @spec ei_export_shown(Promotion.t()) :: Ecto.UUID.t() | nil
  def ei_export_shown(%Promotion{in_force_deployment: %Deployment{ei_export_document_id: id}}),
    do: id

  def ei_export_shown(%Promotion{in_force_deployment_id: nil}), do: nil

  def ei_export_shown(%Promotion{in_force_deployment_id: id}) when is_binary(id),
    do: raise(ArgumentError, "a promotion is bound with its in-force deployment preloaded")

  @doc """
  Whether production's export documents are no longer as `promotion` was asked for against, so
  that its approval is refused (`Ehos.Deployments.ei_export_as_shown?/4`).
  """
  @spec ei_export_moved?(Promotion.t()) :: boolean()
  def ei_export_moved?(%Promotion{} = promotion),
    do:
      not Deployments.ei_export_as_shown?(
        promotion.application_id,
        promotion.environment_id,
        ei_export_shown(promotion),
        promotion.in_force_deployment_id
      )

  @doc """
  Whether production's assistant documents are no longer as `promotion` was asked for against, so
  that its approval is refused (`Ehos.Deployments.assistant_as_shown?/4`, #2466): another document
  is in force, or a deployment decided since that may be in force carries another than
  `assistant_shown/1`.
  """
  @spec assistant_moved?(Promotion.t()) :: boolean()
  def assistant_moved?(%Promotion{} = promotion),
    do:
      not Deployments.assistant_as_shown?(
        promotion.application_id,
        promotion.environment_id,
        assistant_shown(promotion),
        promotion.in_force_deployment_id
      )
end
