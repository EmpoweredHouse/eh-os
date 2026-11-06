defmodule Ehos.Deployments.LandscapeDrawing do
  @moduledoc false

  # An environment's landscape, joined from the graph documents its active deployments carried
  # (D-123, D-134), and how an application's box in it is described (#1079). The documents are
  # Ehos.Landscape's; the deployments are read here. Its callers name Ehos.Deployments, where each
  # function is documented.

  import Ecto.Query

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Landscape
  alias Ehos.Repo
  alias EhOsContract.GraphRenderer.Landscape, as: Join

  @spec description(Ecto.UUID.t(), Ecto.UUID.t()) ::
          :described | :none | {:unread, [pos_integer()]} | nil
  def description(application_id, environment_id) do
    latest =
      Repo.one(
        from d in Deployment,
          where:
            d.application_id == ^application_id and d.environment_id == ^environment_id and
              d.state == :active,
          order_by: [desc: d.inserted_at, desc: d.id],
          limit: 1
      )

    cond do
      is_nil(latest) -> nil
      Landscape.carried?(latest.id) -> :described
      latest.graph_skipped_versions != [] -> {:unread, latest.graph_skipped_versions}
      true -> :none
    end
  end

  @spec of_environment(Scope.t() | nil | {:held, [Ehos.Authority.scope()]}, Environment.t()) ::
          Ehos.Deployments.landscape()
  def of_environment(scope, %Environment{id: environment_id} = environment) do
    # Each application asked once whether it has a deployment there, by the index on an
    # application's deployments in an environment, not every deployment the environment had (#791).
    deployed =
      Repo.all(
        from a in Application,
          as: :application,
          where:
            exists(
              from d in Deployment,
                where:
                  d.application_id == parent_as(:application).id and
                    d.environment_id == ^environment_id,
                select: 1
            ),
          select: {a.id, a.name}
      )
      |> Map.new()

    visible = Ehos.Deployments.visible_applications(scope, environment, Map.keys(deployed))

    visible
    |> drawn(deployed, environment_id)
    |> Map.put(:hidden_applications, hidden(environment, Map.keys(deployed) -- visible))
  end

  # D-137: how many of the applications deployed there that the reader may not see are running
  # there, by the rule that decides the boxes, so not one D-98 keeps out of another application's
  # ephemeral environment.
  defp hidden(environment, unseen) do
    case Enum.filter(unseen, &Environments.of_application?(environment, &1)) do
      [] ->
        0

      candidates ->
        Repo.one(
          from d in Deployment,
            where:
              d.environment_id == ^environment.id and d.state == :active and
                d.application_id in type(^candidates, {:array, :binary_id}),
            select: count(d.application_id, :distinct)
        )
    end
  end

  defp drawn([], _deployed, _environment_id), do: landscape([], [], %{})

  defp drawn(visible, deployed, environment_id) do
    active =
      Repo.all(
        from d in Deployment,
          where:
            d.environment_id == ^environment_id and d.application_id in ^visible and
              d.state == :active,
          distinct: d.application_id,
          order_by: [d.application_id, desc: d.inserted_at, desc: d.id]
      )

    landscape(visible, active, deployed)
  end

  defp landscape(visible, active, deployed) do
    # D-134: the landscape joins the domains' documents alone.
    carried = Landscape.carried(Enum.map(active, & &1.id), :domains)

    drawn =
      for deployment <- active do
        %{
          application: deployed[deployment.application_id],
          documents: Map.get(carried, deployment.id, []),
          skipped: deployment.graph_skipped_versions
        }
      end
      |> Enum.sort_by(& &1.application)

    # #1078: an application whose deployment carried no document read here is an entry too, which
    # the canvas draws as a box nothing describes.
    entries =
      Enum.flat_map(drawn, fn
        %{application: application, documents: []} -> [{application, :none}]
        d -> for document <- d.documents, do: {d.application, document.document}
      end)

    landscape = Join.join(entries)
    with_active = MapSet.new(active, & &1.application_id)

    %{
      landscape: landscape,
      # The applications with a box, each once in the order of their boxes: every one with an
      # `active` deployment, since one nothing describes has a box too (#1078).
      drawn: entries |> Enum.map(&elem(&1, 0)) |> Enum.uniq(),
      # D-134: the deployment each box is drawn from, where its domain's contracts are opened.
      deployments: for(d <- active, into: %{}, do: {deployed[d.application_id], d.id}),
      no_active_deployment:
        for(id <- visible, not MapSet.member?(with_active, id), do: deployed[id]) |> Enum.sort(),
      no_documents: for(%{documents: [], skipped: []} = d <- drawn, do: d.application),
      unread_versions:
        for(
          %{skipped: [_ | _]} = d <- drawn,
          do: %{application: d.application, versions: d.skipped}
        )
    }
  end
end
