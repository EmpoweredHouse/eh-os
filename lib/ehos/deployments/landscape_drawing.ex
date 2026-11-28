defmodule Ehos.Deployments.LandscapeDrawing do
  @moduledoc false

  # An environment's landscape, joined from the graph documents its active deployments carried
  # (D-123, D-134), and how an application's box in it is described (#1079). The documents are
  # Ehos.Landscape's; the deployments are read here. Its callers name Ehos.Deployments, where each
  # function is documented.

  import Ecto.Query

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Landscape
  alias Ehos.Landscape.Names
  alias Ehos.Repo
  alias EhosContract.GraphRenderer.Landscape, as: Join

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

    landscape = drawn(visible, deployed, environment_id)

    landscape
    |> Map.put(:hidden_applications, hidden(environment, Map.keys(deployed) -- visible))
    |> Map.put(:events, events(environment_id, visible, deployed, landscape.declared))
    |> Map.delete(:declared)
  end

  # D-41, D-137 as D-41 amends it: for each publisher the reader may see there, each of its names,
  # in force (its version in force publishes it, with its fields) or declared (only the documents
  # its box is drawn from publish it); the readers of the name the reader may see, granted (their
  # version in force subscribes to it, whether or not they have a box) or declared (only their
  # documents subscribe); and how many applications the reader may not see are granted the name.
  # Nothing of a publisher the reader may not see.
  defp events(_environment_id, [], _deployed, _declared), do: []

  defp events(environment_id, visible, deployed, declared) do
    seen = MapSet.new(visible, &deployed[&1])

    in_force =
      environment_id
      |> Applications.events_in_force(Applications.applications_in_force(environment_id))
      |> Map.new(&{&1.application, &1})

    # Each name, with the applications whose version in force subscribes to it: read once, not
    # once for each name of each publisher.
    granted =
      for {reader, events} <- in_force, name <- events.subscribes, reduce: %{} do
        by_name -> Map.update(by_name, name, [reader], &[reader | &1])
      end

    seen
    |> Enum.sort()
    |> Enum.map(fn publisher ->
      %{
        application: publisher,
        publications: publications(publisher, {in_force, granted}, declared, seen)
      }
    end)
    |> Enum.reject(&(&1.publications == []))
  end

  defp publications(publisher, {in_force, granted_by_name}, declared, seen) do
    approved =
      in_force |> Map.get(publisher, %{publishes: []}) |> Map.fetch!(:publishes)

    by_name = Map.new(approved, &{&1.name, &1})

    only_declared =
      declared
      |> Map.get(publisher, %{published: MapSet.new()})
      |> Map.fetch!(:published)
      |> Enum.reject(&Map.has_key?(by_name, &1))

    for name <- Enum.sort(Map.keys(by_name) ++ only_declared) do
      granted = granted_by_name |> Map.get(name, []) |> List.delete(publisher)
      {named, hidden} = Enum.split_with(granted, &MapSet.member?(seen, &1))

      declaring =
        for {reader, names} <- declared,
            reader != publisher,
            not Enum.member?(granted, reader),
            MapSet.member?(names.subscribed, name),
            do: %{application: reader, state: :declared}

      publication(name, by_name[name])
      |> Map.merge(%{
        readers:
          Enum.sort_by(
            for(reader <- named, do: %{application: reader, state: :granted}) ++ declaring,
            & &1.application
          ),
        hidden_readers: length(hidden)
      })
    end
  end

  defp publication(name, nil),
    do: %{name: name, state: :declared, fields: nil, idempotent_on: nil}

  defp publication(name, approved),
    do: %{
      name: name,
      state: :in_force,
      fields: approved.fields,
      idempotent_on: approved.idempotent_on
    }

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
        ),
      # D-41: the names each drawn application's documents publish and subscribe to.
      declared:
        Map.new(drawn, fn d ->
          {d.application,
           %{
             published: d.documents |> Enum.map(&Names.published(&1.document)) |> union(),
             subscribed: d.documents |> Enum.map(&Names.subscribed(&1.document)) |> union()
           }}
        end)
    }
  end

  defp union(sets), do: Enum.reduce(sets, MapSet.new(), &MapSet.union/2)
end
