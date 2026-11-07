defmodule Ehos.Environments.EphemeralIdsTest do
  # D-110, D-121: the environments a deployment identity of an application reaches.
  use Ehos.DataCase, async: true

  import Ehos.AuthorityFixtures

  alias Ehos.Applications.Application
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Template}

  @moduletag evidence: "D-110"

  setup do
    application = Repo.insert!(%Application{name: "app#{System.unique_integer([:positive])}"})
    other = Repo.insert!(%Application{name: "app#{System.unique_integer([:positive])}"})

    %{
      application: application,
      own: Enum.map(1..2, fn _n -> of(environment_fixture(), application) end),
      removed: of(environment_fixture(), application, removed_at: DateTime.utc_now(:second)),
      production: environment_fixture(%{type: "production"}),
      theirs: of(environment_fixture(), other)
    }
  end

  test "are the application's ephemeral environments that are not removed, by name", c do
    expected = c.own |> Enum.sort_by(& &1.name) |> Enum.map(& &1.id)

    assert Environments.ephemeral_ids(c.application.id, nil) == expected
  end

  test "pinned by name, are the one of them named so", c do
    [_first, second] = c.own

    assert Environments.ephemeral_ids(c.application.id, second.name) == [second.id]
  end

  test "pinned to a removed, a production or another application's environment, are none", c do
    for environment <- [c.removed, c.production, c.theirs] do
      assert Environments.ephemeral_ids(c.application.id, environment.name) == []
    end
  end

  test "ephemeral_id?/3 answers as ephemeral_ids/2 names, for one environment, in any case", c do
    [first, second] = c.own

    assert Environments.ephemeral_id?(c.application.id, nil, first.id)
    assert Environments.ephemeral_id?(c.application.id, nil, String.upcase(first.id))
    refute Environments.ephemeral_id?(c.application.id, second.name, first.id)

    for environment <- [c.removed, c.production, c.theirs] do
      refute Environments.ephemeral_id?(c.application.id, nil, environment.id)
    end
  end

  defp of(environment, application, set \\ []) do
    template = Repo.insert!(%Template{name: "t-#{System.unique_integer([:positive])}"})

    {1, _} =
      Repo.update_all(from(e in Environment, where: e.id == ^environment.id),
        set:
          [application_id: application.id, expires_at: expires_at(), template_id: template.id] ++
            set
      )

    Repo.reload!(environment)
  end

  defp expires_at, do: DateTime.utc_now() |> DateTime.add(3600) |> DateTime.truncate(:second)
end
