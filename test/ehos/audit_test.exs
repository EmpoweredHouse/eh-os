defmodule Ehos.AuditTest do
  use Ehos.DataCase, async: true

  import ExUnit.CaptureIO
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Release
  alias Ehos.RoleBindings

  @moduletag evidence: "D-39"

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  defp latest(action), do: action |> events() |> List.last()

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator, admin: Scope.for_person(administrator)}
  end

  describe "the table" do
    setup %{admin: admin} do
      {:ok, _} = Agents.create_agent(admin, "a row to change")
      %{event: latest("agent.create")}
    end

    test "refuses UPDATE, DELETE and TRUNCATE even to the owner", %{event: event} do
      id = Ecto.UUID.dump!(event.id)

      for sql <- [
            "UPDATE audit_events SET reason = 'x' WHERE id = $1",
            "DELETE FROM audit_events WHERE id = $1"
          ] do
        assert {:error, %Postgrex.Error{postgres: %{code: :restrict_violation}}} =
                 Repo.query(sql, [id])
      end

      assert {:error, %Postgrex.Error{postgres: %{code: :restrict_violation}}} =
               Repo.query("TRUNCATE audit_events")
    end

    test "lets the governance plane's role only add and read", %{event: event} do
      id = Ecto.UUID.dump!(event.id)
      Repo.query!("SET LOCAL ROLE ehos_app")

      for sql <- [
            "UPDATE audit_events SET reason = 'x' WHERE id = $1",
            "DELETE FROM audit_events WHERE id = $1"
          ] do
        assert {:error, %Postgrex.Error{postgres: %{code: :insufficient_privilege}}} =
                 Repo.query(sql, [id])
      end

      assert {:error, %Postgrex.Error{postgres: %{code: :insufficient_privilege}}} =
               Repo.query("TRUNCATE audit_events")

      assert {:ok, %{rows: [[1]]}} =
               Repo.query("SELECT count(*) FROM audit_events WHERE id = $1", [id])

      assert %Event{} = Audit.refused(nil, "page.open", :missing_capability)
    end
  end

  describe "a decision" do
    test "that is allowed commits with its row", %{admin: admin} do
      grace = person_fixture()

      {:ok, binding} = RoleBindings.bind(admin, grace.id, "ehos.platform_operator", :platform)

      event = latest("role_binding.bind")
      assert event.outcome == :allowed
      assert event.actor_id == admin.person.id
      assert event.subject_id == grace.id
      assert event.capability == "ehos.role_binding.manage"
      assert event.details["role"] == "ehos.platform_operator"
      assert Repo.get(RoleBinding, binding.id)
    end

    test "whose change fails leaves no allowed row, and records the refusal", %{admin: admin} do
      result =
        Audit.decide(admin, "agent.create", [], fn ->
          Repo.insert!(%Ehos.Accounts.Principal{kind: :agent})
          {:error, :changed_my_mind}
        end)

      assert result == {:error, :changed_my_mind}
      assert [%Event{outcome: :refused, reason: "changed_my_mind"}] = events("agent.create")
      assert Repo.all(from p in Ehos.Accounts.Principal, where: p.kind == :agent) == []
    end

    test "names an action from the catalogue, or does not run" do
      assert_raise ArgumentError, ~r/not an action/, fn ->
        Audit.decide(nil, "people.delete", [], fn -> {:ok, :x, []} end)
      end
    end

    test "kept by a refusal names only what exists, and keeps the rest as attempted" do
      event =
        Audit.refused(nil, "role_binding.bind", :forbidden,
          scope: {:application, Ecto.UUID.generate(), "nonsense"},
          subject_id: "not-an-id"
        )

      assert event.application_id == nil
      assert event.subject_id == nil
      assert %{"application_id" => _, "subject_id" => _} = event.details["attempted"]
    end

    test "kept by a refusal keeps no more of an id than an id would take" do
      for given <- [
            String.duplicate("x", 10_000),
            String.duplicate("ł", 10_000),
            # Strings of one grapheme each, of a thousand four-byte code points.
            Map.new(~w(a b c d), &{&1, "e" <> String.duplicate("\u{E0100}", 1_000)}),
            String.to_integer(String.duplicate("9", 1_000)),
            %{String.duplicate("k", 1_000) => [1, 2, 3, 4, 5], "k" => %{"k" => "v"}}
          ] do
        event = Audit.refused(nil, "role_binding.bind", :forbidden, subject_id: given)
        assert byte_size(event.details["attempted"]["subject_id"]) <= 256
      end
    end
  end

  describe "every kind of refusal leaves a row" do
    @describetag evidence: "FM-21"

    setup %{administrator: administrator, admin: admin} do
      version = submit_manifest!(administrator)
      staging = environment_fixture()
      {:ok, _} = Applications.activate(admin, version, staging)
      %{app: version.application_id, staging: staging, version: version}
    end

    test "binding: outside the binder's scope, escalation, and beyond an agent's owner", c do
      app_admin = person_fixture()
      bind_role(app_admin, "ehos.application_administrator", {:application, c.app})
      scope = Scope.for_person(app_admin)
      {:ok, agent} = Agents.create_agent(scope, "bot")

      {:error, :forbidden} =
        RoleBindings.bind(scope, app_admin.id, "ehos.platform_operator", :platform)

      {:error, :escalation} =
        RoleBindings.bind(scope, app_admin.id, "ehos.administrator", {:application, c.app})

      {:error, :beyond_owner} =
        RoleBindings.bind(
          c.admin,
          agent.id,
          "taxvision.accountant",
          {:application, c.app, c.staging.id}
        )

      reasons =
        for e <- events("role_binding.bind"), e.outcome == :refused, do: {e.reason, e.actor_id}

      assert {"forbidden", app_admin.id} in reasons
      assert {"escalation", app_admin.id} in reasons
      assert {"beyond_owner", c.administrator.id} in reasons

      escalation = Enum.find(events("role_binding.bind"), &(&1.reason == "escalation"))
      assert escalation.application_id == c.app
      assert escalation.details["role"] == "ehos.administrator"
    end

    test "removing the last administrator, which is refused inside a transaction", c do
      [binding] = Repo.all_by(RoleBinding, principal_id: c.administrator.id)

      {:error, :last_administrator} = RoleBindings.unbind(c.admin, binding.id)

      event = latest("role_binding.unbind")
      assert event.outcome == :refused
      assert event.reason == "last_administrator"
      assert event.subject_id == c.administrator.id
      assert event.details["role"] == "ehos.administrator"
    end

    test "disabling oneself, and the last administrator", c do
      {:error, :self} = Accounts.disable_person(c.admin, c.administrator)

      assert %Event{outcome: :refused, reason: "self", subject_id: subject} =
               latest("person.disable")

      assert subject == c.administrator.id
    end

    test "inviting without the capability, and inviting someone who has joined", c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      {:error, :forbidden} =
        Accounts.invite_person(Scope.for_person(operator), "x@example.com", & &1)

      {:error, :joined} = Accounts.invite_person(c.admin, operator.email, & &1)

      assert ["forbidden", "joined"] ==
               for(e <- events("person.invite"), e.outcome == :refused, do: e.reason)
    end

    test "a manifest refused, and an activation another one overtook", c do
      {:error, [_ | _]} = Applications.submit_manifest(c.admin, "{}")

      {:error, :changed} =
        Applications.activate(c.admin, c.version, c.staging, replacing: Ecto.UUID.generate())

      assert %Event{reason: "invalid", details: %{"refusals" => [_ | _]}} =
               latest("manifest.submit")

      assert %Event{reason: "changed", application_id: app, environment_id: env} =
               latest("manifest.activate")

      assert {app, env} == {c.app, c.staging.id}
    end

    @tag evidence: "D-49"
    test "a manifest refused keeps each reason to at most 512 bytes, and why it was refused", c do
      chosen = String.duplicate("ą", 100_000)

      document =
        manifest_fixture()
        |> Map.put(chosen, true)
        |> put_in(["roles", Access.at(0), "capabilities"], ["taxvision.#{chosen}"])
        |> Jason.encode!()

      {:error, messages} = Applications.submit_manifest(c.admin, document)
      assert Enum.any?(messages, &(byte_size(&1) > 512))

      assert %Event{reason: "invalid", details: %{"refusals" => refusals}} =
               latest("manifest.submit")

      assert length(refusals) == length(messages)
      assert Enum.all?(refusals, &(byte_size(&1) <= 512 and String.valid?(&1)))
      assert Enum.any?(refusals, &(&1 =~ "…" and &1 =~ ", which this manifest does not declare"))

      # 254 bytes from each end split a two-byte letter each, and those halves are dropped.
      split = Audit.refused(c.admin, "manifest.submit", ["x" <> chosen <> "x"])
      letters = String.duplicate("ą", 126)
      assert split.details["refusals"] == ["x#{letters}…#{letters}x"]
    end

    @tag evidence: "D-49"
    test "any string a row keeps is at most 512 bytes and without NUL, so the row is written",
         c do
      grace = Scope.for_person(person_fixture())

      {:error, _} = Agents.create_agent(grace, String.duplicate("n", 100_000))
      assert %Event{outcome: :refused, details: %{"name" => name}} = latest("agent.create")
      assert byte_size(name) <= 512 and name =~ "…"

      {:error, _} = Agents.create_agent(grace, "a\u0000b")
      assert %Event{details: %{"name" => "a\uFFFDb"}} = latest("agent.create")

      {:error, _} = Agents.create_agent(grace, "a" <> String.duplicate("\u0301", 300))
      assert %Event{outcome: :refused, reason: "invalid"} = latest("agent.create")

      {:error, _} = Agents.create_agent(grace, <<"a", 0xFF, "b">>)

      assert %Event{outcome: :refused, reason: "invalid", details: %{"name" => "a\uFFFDb"}} =
               latest("agent.create")

      nul = put_in(manifest_fixture(), ["roles", Access.at(0), "capabilities"], ["a\u0000b"])
      {:error, [_ | _]} = Applications.submit_manifest(c.admin, Jason.encode!(nul))

      assert %Event{details: %{"refusals" => [refusal]}} = latest("manifest.submit")
      assert refusal =~ "names a\uFFFDb, which this manifest does not declare"

      {:error, _} = RoleBindings.unbind(c.admin, String.duplicate("i", 100_000))
      assert %Event{details: %{"binding_id" => id}} = latest("role_binding.unbind")
      assert byte_size(id) <= 512 and id =~ "…"
    end

    @tag evidence: "D-49"
    test "any binary a row keeps is valid UTF-8 without NUL, at most 512 bytes, and marks what it replaced",
         c do
      # No "…" among them, so the one a cut adds can be found.
      pieces = [<<0>>, <<0xFF>>, <<0xE2, 0x82>>, "é", "😀", "a", "\u0301"]

      for _ <- 1..300 do
        given =
          for _ <- 1..Enum.random(1..900), into: <<>>, do: Enum.random(pieces)

        event = Audit.refused(c.admin, "agent.create", :invalid, details: %{"name" => given})
        kept = event.details["name"]

        assert String.valid?(kept) and not String.contains?(kept, <<0>>), inspect(given)
        assert byte_size(kept) <= 512, inspect(given)

        # What is not UTF-8 is marked, never dropped: a short string is kept cleaned, and a long
        # one keeps a start and an end of the cleaned string around one cut.
        cleaned = given |> String.replace_invalid("\uFFFD") |> String.replace(<<0>>, "\uFFFD")

        if byte_size(cleaned) <= 512 do
          assert kept == cleaned, inspect(given)
        else
          assert [head, tail] = String.split(kept, "…"), inspect(given)
          assert String.starts_with?(cleaned, head) and String.ends_with?(cleaned, tail)
          assert byte_size(head) >= 251 and byte_size(tail) >= 251, inspect(given)
        end
      end
    end

    test "a submission refused names the application it was for", c do
      app_admin = person_fixture()
      bind_role(app_admin, "ehos.application_administrator", {:application, c.app})
      payroll = Jason.encode!(rename_manifest(manifest_fixture(), "payroll"))

      {:error, :forbidden} = Applications.submit_manifest(Scope.for_person(app_admin), payroll)

      assert %Event{reason: "forbidden", details: %{"application" => "payroll"}} =
               latest("manifest.submit")
    end

    test "an agent created by nobody" do
      {:error, :forbidden} = Agents.create_agent(nil, "bot")

      assert %Event{outcome: :refused, reason: "forbidden", actor_id: nil} =
               latest("agent.create")
    end
  end

  describe "what is allowed is recorded with what it changed" do
    @tag evidence: "D-32"
    test "an activation keeps its diff, a role's growth included", c do
      narrow =
        put_in(manifest_fixture(), ["roles", Access.at(0), "capabilities"], [
          "taxvision.open_month"
        ])

      staging = environment_fixture()

      {:ok, _} =
        Applications.activate(c.admin, submit_manifest!(c.administrator, narrow), staging)

      wide = submit_manifest!(c.administrator)
      {:ok, _} = Applications.activate(c.admin, wide, staging)

      event = latest("manifest.activate")
      assert event.outcome == :allowed
      assert event.details["digest"] == wide.digest

      assert event.details["diff"]["roles_grown"] == %{
               "taxvision.accountant" => ["taxvision.retrigger_verification"]
             }
    end

    test "an activation where no role grew keeps the same shape of diff", c do
      staging = environment_fixture()
      {:ok, _} = Applications.activate(c.admin, submit_manifest!(c.administrator), staging)

      assert %{"roles_grown" => %{}, "roles_shrunk" => %{}} =
               latest("manifest.activate").details["diff"]
    end

    test "disabling someone already disabled says it changed nothing", c do
      grace = person_fixture()
      {:ok, _} = Accounts.disable_person(c.admin, grace)
      {:ok, _} = Accounts.disable_person(c.admin, grace)

      assert [false, true] ==
               for(e <- events("person.disable"), do: e.details["already_disabled"])
    end

    test "the release command's invitation, and the first administrator it makes" do
      Repo.delete_all(RoleBinding)
      email = unique_person_email()

      capture_io(fn -> Release.print_invitation(email) end)

      person = Accounts.get_person_by_email(email)
      invite = latest("person.invite")
      assert {invite.via, invite.actor_id, invite.subject_id} == {:release, nil, person.id}

      bind = latest("role_binding.bind")

      assert {bind.via, bind.subject_id, bind.details["role"]} ==
               {:release, person.id, "ehos.administrator"}
    end
  end

  describe "the catalogue" do
    test "names every action recorded, and every action is recorded somewhere in the code" do
      sources =
        for path <- Path.wildcard("lib/**/*.ex"),
            path != "lib/ehos/audit.ex",
            into: "",
            do: File.read!(path)

      for {action, _description} <- Audit.actions() do
        assert sources =~ ~s("#{action}"), "#{action} is in the catalogue but never recorded"
      end
    end
  end

  describe "reading" do
    test "at the platform shows every row, and at an application only that application's", c do
      version = submit_manifest!(c.administrator)
      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator", {:application, version.application_id})
      {:error, :forbidden} = Agents.create_agent(nil, "a platform row")

      {:ok, all} = Audit.list_events(c.admin)
      {:ok, scoped} = Audit.list_events(Scope.for_person(reader))

      assert Enum.any?(all, &(&1.event.action == "agent.create"))
      assert scoped != []
      assert Enum.all?(scoped, &(&1.event.application_id == version.application_id))
      assert Enum.any?(all, &(&1.actor == c.administrator.email))

      assert Audit.list_events(Scope.for_person(person_fixture())) == {:error, :forbidden}
    end
  end
end
