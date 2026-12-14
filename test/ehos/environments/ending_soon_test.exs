defmodule Ehos.Environments.EndingSoonTest do
  # #2369: the ephemeral environments in the last quarter of their life, which Home offers to
  # extend, counted from their creation or their last extension.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Template}

  @now ~U[2026-12-14 12:00:00Z]

  setup do
    application = Repo.insert!(%Application{name: "end#{System.unique_integer([:positive])}"})
    template = Repo.insert!(%Template{name: "end#{System.unique_integer([:positive])}"})
    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, application.id})

    %{application: application, template: template, scope: Scope.for_person(deployer)}
  end

  test "lists an environment in the last quarter of its life, the soonest to end first", c do
    # 100 hours of life: the last quarter starts 25 hours before the end.
    later = ephemeral!(c, at(-75), at(25))
    sooner = ephemeral!(c, at(-90), at(10))

    listed = Environments.ending_soon(c.scope, [c.application.id], @now)

    assert Enum.map(listed, & &1.name) == [sooner.name, later.name]
    assert Enum.map(listed, & &1.application.name) == [c.application.name, c.application.name]
  end

  test "leaves out an environment before the last quarter of its life", c do
    ephemeral!(c, at(-74), at(26))

    assert Environments.ending_soon(c.scope, [c.application.id], @now) == []
  end

  test "counts the life from the last extension", c do
    # Made 90 hours ago, but extended 10 hours ago for 20 hours: half of that life is left.
    ephemeral!(c, at(-90), at(10), extended_at: at(-10))

    assert Environments.ending_soon(c.scope, [c.application.id], @now) == []
  end

  test "leaves out an environment already past its end, and one removed", c do
    ephemeral!(c, at(-100), at(-1))
    ephemeral!(c, at(-90), at(10), removed_at: at(-1))

    assert Environments.ending_soon(c.scope, [c.application.id], @now) == []
  end

  test "lists only the environments of the applications asked for", c do
    ephemeral!(c, at(-90), at(10))

    assert Environments.ending_soon(c.scope, [], @now) == []
    assert Environments.ending_soon(c.scope, [Ecto.UUID.generate()], @now) == []
  end

  test "lists nothing to a person who may not extend the environment", c do
    ephemeral!(c, at(-90), at(10))
    log_reader = person_fixture()
    bind_role(log_reader, "ehos.log_reader", {:application, c.application.id})

    assert Environments.ending_soon(Scope.for_person(log_reader), [c.application.id], @now) == []
    assert Environments.ending_soon(nil, [c.application.id], @now) == []
  end

  test "lists the environments of each application the person may deploy, and of no other", c do
    readable = Repo.insert!(%Application{name: "end#{System.unique_integer([:positive])}"})
    deployer = Ehos.Repo.preload(c.scope.person, [])
    bind_role(deployer, "ehos.log_reader", {:application, readable.id})
    ending = ephemeral!(c, at(-90), at(10))
    ephemeral!(%{c | application: readable}, at(-90), at(10))

    listed = Environments.ending_soon(c.scope, [readable.id, c.application.id], @now)

    assert Enum.map(listed, & &1.name) == [ending.name]
  end

  defp at(hours), do: DateTime.add(@now, hours, :hour)

  defp ephemeral!(c, inserted_at, expires_at, attrs \\ []) do
    Repo.insert!(
      struct!(
        %Environment{
          name: "pr-#{System.unique_integer([:positive])}",
          type: :ephemeral,
          application_id: c.application.id,
          template_id: c.template.id,
          inserted_at: inserted_at,
          expires_at: expires_at
        },
        attrs
      )
    )
  end
end
