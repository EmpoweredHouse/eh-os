defmodule Ehos.Workloads do
  @moduledoc """
  Applications' workloads as principals (D-81, D-37 extended): one per application × environment,
  by their ids, made by the decision of the first deployment there whose manifest needs the
  people, or at the application's first request to exchange a signed-in person's credential there
  (D-112), and never removed while the audit record may name it.
  """

  use Boundary,
    deps: [Ehos.Repo],
    exports: [Workload],
    dirty_xrefs: [Ehos.Accounts.Principal]

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts.Principal
  alias Ehos.Repo
  alias Ehos.Workloads.Workload

  @doc """
  The workload of `application_id` in `environment_id`, made with its principal when there is
  none. Call it inside the transaction of the decision that needs it; two that race make one.
  """
  @spec ensure!(Ecto.UUID.t(), Ecto.UUID.t()) :: Workload.t()
  def ensure!(application_id, environment_id) do
    case get(application_id, environment_id) do
      %Workload{} = workload ->
        workload

      nil ->
        principal = Repo.insert!(%Principal{kind: :workload})

        Repo.insert!(
          %Workload{
            id: principal.id,
            application_id: application_id,
            environment_id: environment_id
          },
          on_conflict: :nothing,
          conflict_target: [:application_id, :environment_id]
        )

        # A race lost leaves a principal no workload names, which names nothing and holds nothing.
        Repo.get_by!(Workload, application_id: application_id, environment_id: environment_id)
    end
  end

  @doc "The workload of `application_id` in `environment_id`, or nil."
  @spec get(Ecto.UUID.t(), Ecto.UUID.t()) :: Workload.t() | nil
  def get(application_id, environment_id),
    do: Repo.get_by(Workload, application_id: application_id, environment_id: environment_id)

  @doc "The workload whose principal is `id`, or nil; anything but an id names none."
  @spec fetch(term()) :: Workload.t() | nil
  def fetch(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} when is_binary(id) and byte_size(id) == 36 -> Repo.get(Workload, id)
      _not_an_id -> nil
    end
  end

  @doc "How each workload of `ids` is shown: `<application> in <environment>`."
  @spec labels([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => String.t()}
  def labels(ids) do
    Repo.all(
      from w in Workload,
        join: a in assoc(w, :application),
        join: e in assoc(w, :environment),
        where: w.id in ^ids,
        select: {w.id, a.name, e.name}
    )
    |> Map.new(fn {id, application, environment} -> {id, "#{application} in #{environment}"} end)
  end
end
