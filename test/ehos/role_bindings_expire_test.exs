defmodule Ehos.RoleBindingsExpireTest do
  # D-203: a role binding whose end has passed is removed, and the removal recorded.
  use Ehos.DataCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.RoleBindings
  alias Ehos.RoleBindings.Expirer

  @moduletag evidence: "D-203"

  setup do
    application = Repo.insert!(%Application{name: "office"})
    production = environment_fixture(%{type: "production"})
    %{at: {:application, application.id, production.id}}
  end

  test "removes each role binding whose end has passed, recorded once, and keeps the others", c do
    now = DateTime.utc_now(:second)
    ended = binding(c.at, "ehos.data_reader", now)
    earlier = binding(c.at, "ehos.data_writer", DateTime.add(now, -3_600))
    later = binding(c.at, "ehos.data_reader", DateTime.add(now, 1))
    unended = bind_role(person_fixture(), "ehos.log_reader", c.at)

    assert {:ok, removed} = RoleBindings.expire_ended(now)
    assert removed |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort([ended.id, earlier.id])

    assert Repo.all(from b in RoleBinding, where: b.id in ^[later.id, unended.id], select: b.id)
           |> Enum.sort() == Enum.sort([later.id, unended.id])

    {application_id, environment_id} = place(c.at)

    assert %Event{
             outcome: :allowed,
             via: :governance,
             application_id: ^application_id,
             environment_id: ^environment_id,
             details: details
           } = expired(ended)

    assert details == %{
             "binding_id" => ended.id,
             "role" => "ehos.data_reader",
             "expires_at" => DateTime.to_iso8601(now),
             "reason" => "Check the invoices of support ticket 4711"
           }

    # A second pass, as another node's, finds nothing more and records nothing more.
    assert RoleBindings.expire_ended(now) == {:ok, []}
    assert length(Repo.all(from e in Event, where: e.action == "role_binding.expire")) == 2
  end

  test "keeps a role binding extended before the removal reads", c do
    now = DateTime.utc_now(:second)
    extended = binding(c.at, "ehos.data_reader", DateTime.add(now, -60))

    extended
    |> Ecto.Changeset.change(expires_at: DateTime.add(now, 3_600))
    |> Repo.update!()

    assert RoleBindings.expire_ended(now) == {:ok, []}
    assert Repo.get(RoleBinding, extended.id)
  end

  test "the expirer's pass removes what has ended by the clock", c do
    ended = binding(c.at, "ehos.data_reader", DateTime.add(DateTime.utc_now(:second), -1))

    assert [%RoleBinding{id: id}] = Expirer.pass()
    assert id == ended.id
  end

  defp binding({:application, application_id, environment_id}, role, expires_at) do
    Repo.insert!(%RoleBinding{
      principal_id: person_fixture().id,
      role: role,
      application_id: application_id,
      environment_id: environment_id,
      expires_at: expires_at,
      reason: "Check the invoices of support ticket 4711"
    })
  end

  defp place({:application, application_id, environment_id}), do: {application_id, environment_id}

  defp expired(%RoleBinding{principal_id: principal_id}),
    do:
      Repo.one!(
        from e in Event,
          where: e.action == "role_binding.expire" and e.subject_id == ^principal_id
      )
end
