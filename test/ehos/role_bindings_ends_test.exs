defmodule Ehos.RoleBindingsEndsTest do
  use Ehos.DataCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.RoleBindings

  # D-203: a role binding of ehos.data_reader or ehos.data_writer in a production environment has
  # an end and its binder's reason, and no other role binding has either.
  @moduletag evidence: "D-203"

  @reason "Check the invoices of support ticket 4711"
  @day 86_400

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    version = submit_manifest!(administrator, manifest_fixture())
    staging = environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})
    production = environment_fixture(%{type: "production"})
    {:ok, _} = put_in_force(admin, version, staging)
    {:ok, _} = put_in_force(admin, version, production)

    %{
      administrator: administrator,
      admin: admin,
      app: version.application_id,
      staging: staging.id,
      production: production.id,
      person: person_fixture()
    }
  end

  describe "a role binding to a production environment's data" do
    test "ends after the installation's default and keeps its reason, trimmed", c do
      before = DateTime.utc_now() |> DateTime.truncate(:second)

      assert {:ok, binding} =
               RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
                 reason: "  #{@reason}  "
               })

      assert binding.reason == @reason
      assert_ends_in(binding, before, @day)
      assert Repo.get!(RoleBinding, binding.id).expires_at == binding.expires_at

      assert %Event{outcome: :allowed, details: details} = last_bind(c.person)
      assert details["reason"] == @reason
      assert details["expires_at"] == DateTime.to_iso8601(binding.expires_at)
    end

    test "ends after the duration its binder gives, up to the installation's maximum", c do
      before = DateTime.utc_now() |> DateTime.truncate(:second)

      assert {:ok, reader} =
               RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
                 duration: 4 * 3_600,
                 reason: @reason
               })

      assert {:ok, writer} =
               RoleBindings.bind(c.admin, c.person.id, "ehos.data_writer", at(c), %{
                 duration: 7 * @day,
                 reason: @reason
               })

      assert_ends_in(reader, before, 4 * 3_600)
      assert_ends_in(writer, before, 7 * @day)
    end

    test "is refused without a reason, and recorded", c do
      for reason <- [nil, "", "   \t "] do
        assert RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
                 reason: reason
               }) == {:error, :reason_required}
      end

      assert RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c)) ==
               {:error, :reason_required}

      assert %Event{outcome: :refused, reason: "reason_required"} = last_bind(c.person)
      assert Repo.all(from b in RoleBinding, where: b.principal_id == ^c.person.id) == []
    end

    test "is refused a reason that is too short, too long, or not one line of visible text", c do
      for reason <- [
            "Too short",
            String.duplicate("a", 501),
            # A bidirectional override, a zero-width space, a line and a paragraph separator, a
            # line feed, a control character and a private-use one.
            "Check ticket " <> <<0x202E::utf8>> <> "4711 today",
            "Check ticket\u200B 4711 today",
            "Check ticket\u2028 4711 today",
            "Check ticket\u2029 4711 today",
            "Check ticket\n 4711 today",
            "Check ticket\u0007 4711 today",
            "Check ticket\uE000 4711 today",
            4711
          ] do
        assert RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
                 reason: reason
               }) == {:error, :invalid_reason},
               "#{inspect(reason)} was not refused"
      end

      # A reason of megabytes is refused before it is counted.
      assert RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
               reason: String.duplicate("a", 8_000_000)
             }) == {:error, :invalid_reason}

      # Code points are counted, not letters: an e and its combining accent are two of them.
      assert RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
               reason: String.duplicate("e\u0301", 251)
             }) == {:error, :invalid_reason}

      # 10 and 500 code points are both taken, an accented letter counted once.
      assert {:ok, _binding} =
               RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
                 reason: "Zażółć 123"
               })

      assert {:ok, _binding} =
               RoleBindings.bind(c.admin, c.person.id, "ehos.data_writer", at(c), %{
                 reason: String.duplicate("é", 500)
               })
    end

    test "is refused a duration under an hour, past the maximum, or not whole seconds", c do
      for duration <- [3_599, 7 * @day + 1, 0, -3_600, "3600", 3_600.0] do
        assert RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
                 duration: duration,
                 reason: @reason
               }) == {:error, :invalid_duration},
               "#{inspect(duration)} was not refused"
      end

      assert %Event{outcome: :refused, reason: "invalid_duration"} = last_bind(c.person)
    end

    test "is refused past a maximum the installation lowered", c do
      Hammox.stub(Ehos.DataAccess.SettingsMock, :production_binding, fn ->
        %{default_duration: 3_600, max_duration: 7_200}
      end)

      assert RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
               duration: 3 * 3_600,
               reason: @reason
             }) == {:error, :invalid_duration}

      before = DateTime.utc_now() |> DateTime.truncate(:second)

      assert {:ok, binding} =
               RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
                 reason: @reason
               })

      assert_ends_in(binding, before, 3_600)
    end

    test "bound again gets the new end, reason and binder in the same row, and the audit keeps the old",
         c do
      other = person_fixture()
      bind_role(other, "ehos.administrator")

      {:ok, first} =
        RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
          duration: 4 * 3_600,
          reason: @reason
        })

      before = DateTime.utc_now() |> DateTime.truncate(:second)

      assert {:ok, again} =
               RoleBindings.bind(
                 Scope.for_person(other),
                 c.person.id,
                 "ehos.data_reader",
                 at(c),
                 %{duration: 2 * @day, reason: "Close the audit of the year 2026"}
               )

      assert again.id == first.id
      # The console says which one it extended, and which one it made.
      assert {first.extended, again.extended} == {false, true}
      assert again.granted_by_id == other.id
      assert again.reason == "Close the audit of the year 2026"
      assert_ends_in(again, before, 2 * @day)

      assert %RoleBinding{granted_by_id: granted_by, reason: reason, expires_at: expires_at} =
               Repo.get!(RoleBinding, first.id)

      assert {granted_by, reason, expires_at} == {other.id, again.reason, again.expires_at}

      assert %Event{outcome: :allowed, actor_id: actor, details: details} = last_bind(c.person)
      assert actor == other.id
      assert details["replaced_expires_at"] == DateTime.to_iso8601(first.expires_at)
      assert details["replaced_reason"] == @reason
      assert details["replaced_granted_by"] == c.administrator.id
      assert details["reason"] == "Close the audit of the year 2026"
    end

    test "bound again over one whose end has passed and that is not removed yet", c do
      ended =
        Repo.insert!(%RoleBinding{
          principal_id: c.person.id,
          role: "ehos.data_reader",
          application_id: c.app,
          environment_id: c.production,
          granted_by_id: c.administrator.id,
          expires_at: DateTime.utc_now() |> DateTime.add(-60) |> DateTime.truncate(:second),
          reason: @reason
        })

      assert {:ok, again} =
               RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", at(c), %{
                 reason: @reason
               })

      assert again.id == ended.id
      assert DateTime.compare(again.expires_at, DateTime.utc_now()) == :gt
    end

    test "is decided as a first role binding is: an application's administrator binds no writer",
         c do
      application_administrator = person_fixture()

      bind_role(
        application_administrator,
        "ehos.application_administrator",
        {:application, c.app}
      )

      assert RoleBindings.bind(
               Scope.for_person(application_administrator),
               c.person.id,
               "ehos.data_writer",
               at(c),
               %{reason: @reason}
             ) == {:error, :escalation}
    end

    test "bound again is decided as a first binding is: a binder who could not make it changes nothing",
         c do
      {:ok, writer} =
        RoleBindings.bind(c.admin, c.person.id, "ehos.data_writer", at(c), %{reason: @reason})

      application_administrator = person_fixture()

      bind_role(
        application_administrator,
        "ehos.application_administrator",
        {:application, c.app}
      )

      assert RoleBindings.bind(
               Scope.for_person(application_administrator),
               c.person.id,
               "ehos.data_writer",
               at(c),
               %{duration: 3_600, reason: "Cut this access short today"}
             ) == {:error, :escalation}

      assert Repo.get!(RoleBinding, writer.id) == %{writer | sign_in_links_ended: 0}
    end
  end

  describe "any other role binding" do
    test "is refused a reason or a duration", c do
      for {role, where, terms} <- [
            {"ehos.data_reader", {:application, c.app, c.staging}, %{reason: @reason}},
            {"ehos.data_reader", {:application, c.app}, %{duration: 3_600}},
            {"ehos.log_reader", at(c), %{reason: @reason}},
            {"ehos.log_reader", at(c), %{reason: @reason, duration: 3_600}},
            {"office.accountant", at(c), %{reason: @reason}}
          ] do
        assert RoleBindings.bind(c.admin, c.person.id, role, where, terms) ==
                 {:error, :not_expiring},
               "#{role} at #{inspect(where)} was not refused"
      end

      assert %Event{outcome: :refused, reason: "not_expiring"} = last_bind(c.person)
    end

    test "has no end and no reason, and bound again is still refused", c do
      where = {:application, c.app, c.staging}

      assert {:ok, binding} = RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", where)
      assert {binding.expires_at, binding.reason} == {nil, nil}

      assert RoleBindings.bind(c.admin, c.person.id, "ehos.data_reader", where) ==
               {:error, :already_bound}

      assert {:ok, binding} = RoleBindings.bind(c.admin, c.person.id, "ehos.log_reader", at(c))
      assert {binding.expires_at, binding.reason} == {nil, nil}
    end
  end

  describe "the database" do
    test "refuses an end without a reason, and a reason without an end", c do
      for {expires_at, reason} <- [
            {DateTime.utc_now() |> DateTime.truncate(:second), nil},
            {nil, @reason}
          ] do
        assert_raise Ecto.ConstraintError, fn ->
          Repo.insert!(%RoleBinding{
            principal_id: c.person.id,
            role: "ehos.data_reader",
            application_id: c.app,
            environment_id: c.production,
            expires_at: expires_at,
            reason: reason
          })
        end
      end
    end
  end

  defp at(c), do: {:application, c.app, c.production}

  # The end counts from the governance plane's clock when the role binding was made.
  defp assert_ends_in(%RoleBinding{expires_at: expires_at}, before, seconds) do
    after_ = DateTime.utc_now() |> DateTime.add(1) |> DateTime.truncate(:second)
    from = DateTime.add(before, seconds)
    to = DateTime.add(after_, seconds)

    assert DateTime.compare(expires_at, from) != :lt and DateTime.compare(expires_at, to) != :gt,
           "#{expires_at} is not #{seconds} seconds after it was made"
  end

  defp last_bind(person),
    do:
      Repo.one!(
        from e in Event,
          where: e.action == "role_binding.bind" and e.subject_id == ^person.id,
          order_by: [desc: e.occurred_at],
          limit: 1
      )
end
