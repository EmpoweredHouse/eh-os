defmodule Ehos.ReleaseProductionEndsTest do
  # D-203: bin/migrate gives each role binding to a production environment's data that has no end
  # the installation's default end, after the migrations.
  use Ehos.DataCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Release

  @moduletag evidence: "D-203"

  @reason "Bound before bindings at production had an end (D-203)"

  setup do
    Hammox.stub(Ehos.DataAccess.SettingsMock, :production_binding, fn ->
      %{default_duration: 7_200, max_duration: 604_800}
    end)

    application = Repo.insert!(%Application{name: "office"})
    production = environment_fixture(%{type: "production"})
    staging = environment_fixture(%{type: "ephemeral"})

    %{
      production: {:application, application.id, production.id},
      staging: {:application, application.id, staging.id}
    }
  end

  test "gives a data role's role binding in production with no end the default end, and records it",
       c do
    reader = binding("ehos.data_reader", c.production)
    writer = binding("ehos.data_writer", c.production)
    before = DateTime.utc_now(:second)

    assert Release.end_unended_production() == :ok

    for unended <- [reader, writer] do
      assert %RoleBinding{expires_at: expires_at, reason: @reason} =
               Repo.get!(RoleBinding, unended.id)

      assert DateTime.diff(expires_at, before) in 7_200..7_201

      assert [%Event{outcome: :allowed, via: :release, details: details} = event] =
               expire_set(unended)

      assert {event.application_id, event.environment_id} == place(c.production)

      assert details == %{
               "role" => unended.role,
               "expires_at" => DateTime.to_iso8601(expires_at),
               "reason" => @reason
             }
    end
  end

  test "leaves every other role binding as it is", c do
    ends = DateTime.add(DateTime.utc_now(:second), 3_600)

    kept = [
      binding("ehos.data_reader", c.production, {ends, "Check the invoices of ticket 4711"}),
      binding("ehos.data_reader", c.staging),
      binding("ehos.application_administrator", c.production),
      binding("ehos.log_reader", c.production)
    ]

    assert Release.end_unended_production() == :ok

    for binding <- kept do
      assert Repo.get!(RoleBinding, binding.id) == binding
      assert expire_set(binding) == []
    end
  end

  test "run again, or by two pods at once, records each role binding once and keeps its end", c do
    unended = binding("ehos.data_reader", c.production)

    [:ok, :ok] =
      Enum.map(1..2, fn _pod -> Task.async(&Release.end_unended_production/0) end)
      |> Task.await_many()

    ended = Repo.get!(RoleBinding, unended.id)
    assert Release.end_unended_production() == :ok

    assert Repo.get!(RoleBinding, unended.id) == ended
    assert [%Event{}] = expire_set(unended)
  end

  defp binding(role, {:application, application_id, environment_id}, ends \\ {nil, nil}) do
    {expires_at, reason} = ends

    Repo.insert!(%RoleBinding{
      principal_id: person_fixture().id,
      role: role,
      application_id: application_id,
      environment_id: environment_id,
      expires_at: expires_at,
      reason: reason
    })
  end

  defp place({:application, application_id, environment_id}), do: {application_id, environment_id}

  defp expire_set(%RoleBinding{principal_id: principal_id}),
    do:
      Repo.all(
        from e in Event,
          where: e.action == "role_binding.expire_set" and e.subject_id == ^principal_id
      )
end
