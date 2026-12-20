defmodule Ehos.AuditTest do
  use Ehos.DataCase, async: true, group: :office_application

  import ExUnit.CaptureIO
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.MigrationsFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.People
  alias Ehos.Principals
  alias Ehos.RateLimits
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
          Repo.insert!(%Ehos.Authority.Principal{kind: :agent})
          {:error, :changed_my_mind}
        end)

      assert result == {:error, :changed_my_mind}
      assert [%Event{outcome: :refused, reason: "changed_my_mind"}] = events("agent.create")
      assert Repo.all(from p in Ehos.Authority.Principal, where: p.kind == :agent) == []
    end

    @tag evidence: "FM-21"
    test "that is bounded records a refusal only within the bound of a refusal in a decision",
         %{admin: admin} do
      key = "agent.create_refused_in_decision:principal:#{admin.person.id}"
      refuse = fn -> {:error, :changed_my_mind} end

      RateLimits.stub_hits(%{key => {:deny, 0}})

      assert Audit.decide(admin, "agent.create", [], refuse, bounded: true) ==
               {:error, :changed_my_mind}

      assert_received {:hit, ^key, 60_000, 60, 1}
      assert events("agent.create") == []

      RateLimits.stub_hits()

      assert Audit.decide(admin, "agent.create", [], refuse, bounded: true) ==
               {:error, :changed_my_mind}

      assert [%Event{outcome: :refused, reason: "changed_my_mind"}] = events("agent.create")
    end

    @tag evidence: "FM-21"
    test "that is bounded counts a capability lost in it as missing, apart from its other refusals",
         %{admin: admin} do
      in_decision = "agent.create_refused_in_decision:principal:#{admin.person.id}"
      capability = "agent.create_refused:principal:#{admin.person.id}"
      RateLimits.stub_hits(%{in_decision => {:deny, 0}})

      assert Audit.decide(admin, "agent.create", [], fn -> {:error, :missing_capability} end,
               bounded: true
             ) == {:error, :missing_capability}

      assert_received {:hit, ^capability, 60_000, 60, 1}
      refute_received {:hit, ^in_decision, _window_ms, _limit, _increment}
      assert [%Event{outcome: :refused, reason: "missing_capability"}] = events("agent.create")
    end

    test "that is not bounded records each refusal, and asks no bound", %{admin: admin} do
      RateLimits.stub_hits()

      assert Audit.decide(admin, "agent.create", [], fn -> {:error, :changed_my_mind} end) ==
               {:error, :changed_my_mind}

      refute_received {:hit, _key, _window_ms, _limit, _increment}
      assert [%Event{outcome: :refused}] = events("agent.create")
    end

    test "takes no option it does not know", %{admin: admin} do
      assert_raise ArgumentError, ~r/unknown keys \[:bound\]/, fn ->
        Audit.decide(admin, "agent.create", [], fn -> {:ok, :x, []} end, bound: true)
      end
    end

    @tag evidence: "#1593"
    test "is not made, nor recorded, once a newer release migrated the database",
         %{admin: admin} do
      refute Audit.upgrade_in_progress?()
      apply_unknown_migration()

      assert Audit.upgrade_in_progress?()

      error =
        assert_raise Audit.NewerDatabase, fn ->
          Audit.decide(admin, "agent.create", [], fn -> send(self(), :decided) end)
        end

      assert Plug.Exception.status(error) == 503
      assert Exception.message(error) =~ "An upgrade of EHOS is in progress"
      refute_received :decided
      assert events("agent.create") == []
    end

    @tag evidence: "#1593"
    test "is not committed when a newer release migrated the database while it was made",
         %{admin: admin} do
      # As a migration whose locks the decision waited on commits its version row with them.
      decide = fn ->
        Repo.insert!(%Ehos.Authority.Principal{kind: :agent})
        apply_unknown_migration()
        {:ok, :made, []}
      end

      assert_raise Audit.NewerDatabase, fn -> Audit.decide(admin, "agent.create", [], decide) end

      assert events("agent.create") == []
      assert Repo.all(from p in Ehos.Authority.Principal, where: p.kind == :agent) == []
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
      {:ok, _} = put_in_force(admin, version, staging)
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
          "office.accountant",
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
        People.invite_person(Scope.for_person(operator), "x@example.com", & &1)

      {:error, :joined} = People.invite_person(c.admin, operator.email, & &1)

      assert ["forbidden", "joined"] ==
               for(e <- events("person.invite"), e.outcome == :refused, do: e.reason)
    end

    test "a manifest refused", c do
      {:error, [_ | _]} = Applications.submit_manifest(c.admin, "{}")

      assert %Event{reason: "invalid", details: %{"refusals" => [_ | _]}} =
               latest("manifest.submit")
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
    # What a deployment records of the version it puts in force, under "activation" (D-52).
    @tag evidence: "D-32"
    test "putting a version in force keeps its diff, a role's growth included", c do
      narrow =
        put_in(manifest_fixture(), ["roles", Access.at(0), "capabilities"], [
          "office.open_month"
        ])

      staging = environment_fixture()

      {:ok, _} =
        put_in_force(c.admin, submit_manifest!(c.administrator, narrow), staging)

      wide = submit_manifest!(c.administrator)
      {:ok, details} = put_in_force(c.admin, wide, staging)

      assert details["authority"] == "changed"

      assert details["diff"]["roles_grown"] == %{
               "office.accountant" => ["office.retrigger_verification"]
             }
    end

    test "putting a version in force where no role grew keeps the same shape of diff", c do
      staging = environment_fixture()
      {:ok, details} = put_in_force(c.admin, submit_manifest!(c.administrator), staging)

      assert %{"roles_grown" => %{}, "roles_shrunk" => %{}} = details["diff"]
    end

    # #185: what a diff of names cannot see is recorded beside it.
    test "putting a version in force records a label or principals changed under the same name",
         c do
      staging = environment_fixture()
      {:ok, _} = put_in_force(c.admin, submit_manifest!(c.administrator), staging)

      relabelled =
        manifest_fixture()
        |> put_in(["capabilities", Access.at(0), "label"], "Otwarcie")
        |> put_in(["capabilities", Access.at(0), "principals"], ["agent", "human"])

      {:ok, details} =
        put_in_force(c.admin, submit_manifest!(c.administrator, relabelled), staging)

      assert details["diff"]["capabilities_added"] == []

      # Of each change, only what changed: the kind stayed a command, so it is not kept.
      assert details["redescribed"] == [
               %{
                 "name" => "office.open_month",
                 "from" => %{"label" => "Otwarcie miesiąca księgowego", "principals" => ["human"]},
                 "to" => %{"label" => "Otwarcie", "principals" => ["agent", "human"]}
               }
             ]
    end

    test "putting a version in force records a role relabelled", c do
      staging = environment_fixture()
      {:ok, _} = put_in_force(c.admin, submit_manifest!(c.administrator), staging)
      relabelled = put_in(manifest_fixture(), ["roles", Access.at(0), "label"], "Główna księgowa")

      {:ok, details} =
        put_in_force(c.admin, submit_manifest!(c.administrator, relabelled), staging)

      assert details["redescribed"] == [
               %{
                 "name" => "office.accountant",
                 "from" => %{"label" => "Księgowa"},
                 "to" => %{"label" => "Główna księgowa"}
               }
             ]
    end

    test "putting a version in force that changes no description records none", c do
      staging = environment_fixture()
      {:ok, details} = put_in_force(c.admin, submit_manifest!(c.administrator), staging)

      assert details["redescribed"] == []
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

      # D-131: the first administrator, and the member every invitation makes.
      assert [{:release, person.id, "ehos.administrator"}, {:release, person.id, "ehos.member"}] ==
               for(
                 bind <- events("role_binding.bind"),
                 do: {bind.via, bind.subject_id, bind.details["role"]}
               )
    end
  end

  describe "what a caller sent" do
    # Far more than any row should hold, and within what the console's socket accepts.
    @long 100_000

    defp long(char), do: String.duplicate(char, @long)

    # At most 64 code points: what an id that names nothing is kept as.
    defp cut?(kept, char),
      do:
        is_binary(kept) and byte_size(kept) <= 256 and length(String.codepoints(kept)) <= 64 and
          String.starts_with?(kept, char)

    setup %{administrator: administrator, admin: admin} do
      version = submit_manifest!(administrator)
      staging = environment_fixture()
      {:ok, _} = put_in_force(admin, version, staging)
      %{staging: staging, scope: {:application, version.application_id, staging.id}}
    end

    test "is kept to at most 64 code points, as valid UTF-8" do
      for {given, char} <- [
            {long("r"), "r"},
            {"e" <> String.duplicate("\u{E0100}", 1_000), "e"},
            {"\xFF" <> long("x"), "<<"},
            {%{long("k") => long("v")}, "%{"}
          ] do
        kept = Audit.given(given)
        assert cut?(kept, char)
        assert String.valid?(kept)
      end

      assert Audit.given("office.accountant") == "office.accountant"
    end

    test "as a role is cut until it is found to be a role, then kept whole", c do
      grace = person_fixture()

      for binding_scope <- [c.scope, :platform, :not_offered] do
        {:error, _} = RoleBindings.bind(c.admin, grace.id, long("r"), binding_scope)
      end

      {:error, :forbidden} =
        RoleBindings.bind(Scope.for_person(grace), grace.id, long("r"), c.scope)

      refused = for e <- events("role_binding.bind"), do: {e.reason, e.details["role"]}

      assert length(refused) == 4
      assert Enum.all?(refused, fn {_reason, role} -> cut?(role, "r") end)

      # A role the version in force has is kept whole, longer than what is cut: the longest D-48
      # allows.
      role = "office." <> String.duplicate("a", 63)
      version = submit_manifest!(c.administrator, with_role(manifest_fixture(), role))
      {:ok, _} = put_in_force(c.admin, version, c.staging)

      {:ok, _} = RoleBindings.bind(c.admin, grace.id, role, c.scope)
      {:error, :already_bound} = RoleBindings.bind(c.admin, grace.id, role, c.scope)

      assert for(
               e <- events("role_binding.bind"),
               e.details["role"] == role,
               do: {e.outcome, e.reason}
             ) == [{:allowed, nil}, {:refused, "already_bound"}]
    end

    test "as a binding's id is kept only when it is a UUID", c do
      missing = Ecto.UUID.generate()

      # Sixteen bytes are a UUID's raw form to Ecto, and no binding's id as the console sends one.
      for id <- [long("b"), "abcdefghijklmnop", <<0::128>>, missing] do
        {:error, :not_found} = RoleBindings.unbind(c.admin, id)
      end

      assert for(e <- events("role_binding.unbind"), do: {e.reason, e.details}) == [
               {"not_found", %{}},
               {"not_found", %{}},
               {"not_found", %{}},
               {"not_found", %{"binding_id" => missing}}
             ]
    end

    test "with a NUL, which jsonb cannot hold, is still recorded", c do
      grace = person_fixture()

      {:error, :unknown_role} = RoleBindings.bind(c.admin, grace.id, "a\0b", c.scope)
      assert %Event{details: %{"role" => "a\uFFFDb"}} = latest("role_binding.bind")
    end

    test "as a manifest's field that looks like a message's placeholder is refused, and recorded",
         c do
      [role | _] = manifest_fixture()["roles"]
      placeholder = put_in(manifest_fixture()["roles"], [%{role | "capabilities" => ["%{zz_q}"]}])

      assert {:error, refusals} =
               Applications.submit_manifest(c.admin, Jason.encode!(placeholder))

      assert Enum.any?(refusals, &(&1 =~ "%{zz_q}"))

      assert %Event{reason: "invalid", details: %{"refusals" => recorded}} =
               latest("manifest.submit")

      assert Enum.any?(recorded, &(&1 =~ "%{zz_q}"))
    end

    test "as a principal's id is one only in its text form", c do
      grace = person_fixture()
      raw = Ecto.UUID.dump!(grace.id)

      assert RoleBindings.bind(c.admin, raw, "office.accountant", c.scope) ==
               {:error, :unknown_principal}

      assert %Event{reason: "unknown_principal", subject_id: nil} = latest("role_binding.bind")
    end

    test "as an agent's name is cut when refused, and an agent's own name is kept whole", c do
      {:error, %Ecto.Changeset{}} = Agents.create_agent(c.admin, long("n"))
      {:error, :forbidden} = Agents.create_agent(nil, long("n"))

      # One grapheme, of a hundred thousand and one code points.
      {:error, %Ecto.Changeset{}} = Agents.create_agent(c.admin, "n" <> long("\u0301"))

      eighty = String.duplicate("m", 80)
      {:ok, _} = Agents.create_agent(c.admin, eighty)

      assert [invalid, forbidden, grapheme, allowed] = events("agent.create")
      assert cut?(invalid.details["name"], "n")
      assert cut?(grapheme.details["name"], "n")
      assert cut?(forbidden.details["name"], "n")
      assert allowed.details["name"] == eighty
    end

    test "as an address invited is at most 160 code points, however few graphemes", c do
      address = "a" <> long("\u0301") <> "@example.com"

      assert {:error, %Ecto.Changeset{}} = People.invite_person(c.admin, address, & &1)

      assert %Event{reason: "invalid", details: %{"delivery" => delivery} = details} =
               latest("person.invite")

      assert details == %{"delivery" => delivery, "invalid" => ["email"]}
    end

    test "as a manifest's refusals is cut, each to at most 256 code points", c do
      {:error, [_ | _]} =
        Applications.submit_manifest(
          c.admin,
          # One field's name of a single grapheme, cut by code points all the same.
          Jason.encode!(%{long("k") => 1, ("j" <> long("\u0301")) => 2})
        )

      assert %Event{reason: "invalid", details: %{"refusals" => refusals}} =
               latest("manifest.submit")

      assert length(refusals) >= 2
      assert Enum.all?(refusals, &(length(String.codepoints(&1)) <= 256))
    end

    test "as an environment's name the release command refused is cut" do
      assert_raise ArgumentError, fn -> Release.print_environment(long("E"), long("t")) end

      assert %Event{reason: "invalid", details: %{"name" => name, "type" => type}} =
               latest("environment.create")

      assert cut?(name, "E")
      assert cut?(type, "t")
    end

    test "a call site kept whole is still cut to 1,024 code points in each string", c do
      # What EHOS holds is kept whole: a digest, and strings as long as the bound, in code points.
      digest = "sha256:" <> String.duplicate("0", 64)
      whole = String.duplicate("w", 1_024)
      wide = String.duplicate("\u00E9", 1_024)
      widest = String.duplicate("\u{10FFFF}", 1_024)

      # A string the backstop changes keeps its first 959 code points, then `#` and the hex
      # SHA-256 of the whole string.
      stood_in = fn text, kept ->
        kept <> "#" <> (:sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower))
      end

      # A text written to look like what another is kept as is changed too; one that only
      # resembles it is kept whole.
      forged = stood_in.(long("k") <> "1", String.duplicate("k", 959))
      forged_nul = stood_in.("a\0b", "a\uFFFDb")
      hex = :sha256 |> :crypto.hash("x") |> Base.encode16(case: :lower)

      resembling = [
        "x#" <> String.upcase(hex),
        "x#" <> hex <> "\n",
        "x#" <> binary_part(hex, 1, 63)
      ]

      details = %{
        "name" => long("n"),
        "names" => [long("l"), whole, wide, widest, String.duplicate("\u00E9", 1_025)],
        # Two keys alike for far longer than the bound stay two.
        (long("k") <> "1") => %{"nested" => long("d")},
        (long("k") <> "2") => 2,
        forged => 3,
        "digest" => digest,
        "nul" => "a\0b",
        "forged_nul" => forged_nul,
        "resembling" => resembling,
        "bytes" => <<0xFF, ?x>>,
        "diff" => %{roles_grown: %{"office.accountant" => ["office.close"]}},
        "count" => 3
      }

      {:ok, :done} =
        Audit.decide(c.admin, "agent.create", [details: details], fn -> {:ok, :done, []} end)

      {:error, :forbidden} =
        Audit.decide(c.admin, "agent.create", [details: details], fn -> {:error, :forbidden} end)

      _ = Audit.refused(nil, "agent.create", :forbidden, details: details)

      cut = %{
        "name" => stood_in.(long("n"), String.duplicate("n", 959)),
        "names" => [
          stood_in.(long("l"), String.duplicate("l", 959)),
          whole,
          wide,
          widest,
          stood_in.(String.duplicate("\u00E9", 1_025), String.duplicate("\u00E9", 959))
        ],
        forged => %{"nested" => stood_in.(long("d"), String.duplicate("d", 959))},
        stood_in.(long("k") <> "2", String.duplicate("k", 959)) => 2,
        stood_in.(forged, String.duplicate("k", 959)) => 3,
        "digest" => digest,
        "nul" => forged_nul,
        "forged_nul" => stood_in.(forged_nul, forged_nul),
        "resembling" => resembling,
        "bytes" => stood_in.(<<0xFF, ?x>>, inspect(<<0xFF, ?x>>)),
        "diff" => %{"roles_grown" => %{"office.accountant" => ["office.close"]}},
        "count" => 3
      }

      assert for(e <- events("agent.create"), do: {e.outcome, e.details}) == [
               {:allowed, cut},
               {:refused, cut},
               {:refused, cut}
             ]

      for e <- events("agent.create"), text <- strings(e.details) do
        assert length(String.codepoints(text)) <= 1_024
      end
    end
  end

  defp strings(map) when is_map(map), do: Enum.flat_map(map, fn {k, v} -> [k | strings(v)] end)
  defp strings(list) when is_list(list), do: Enum.flat_map(list, &strings/1)
  defp strings(text) when is_binary(text), do: [text]
  defp strings(_other), do: []

  # `document` with one more role, which grants what its first role grants.
  defp with_role(document, name) do
    [first | _] = document["roles"]
    Map.update!(document, "roles", &[%{first | "name" => name, "label" => "Long"} | &1])
  end

  describe "the catalogue" do
    # D-222: no code writes these any more, and the rows written before keep their actions: D-110's
    # claims and confirmations, and the withdrawals of the claims that waited, which the migration
    # to D-222 wrote.
    # D-251, amended on 20 December 2026: EHOS no longer sends the Enterprise request, and the
    # record keeps the requests it sent.
    @recorded_before [
      "github_account.claim",
      "github_account.confirm",
      "github_account.withdraw",
      "license.request_enterprise"
    ]

    test "names every action recorded, and every action is recorded somewhere in the code" do
      # Audit records one action itself, a refused read of the record; its catalogue and its
      # moduledoc's example are not code that records, so they are left out.
      [before_catalogue, after_catalogue] =
        "lib/ehos/audit.ex"
        |> File.read!()
        |> String.replace(~r/@moduledoc """.*?\n  """\n/s, "", global: false)
        |> String.split(~r/@actions %\{.*?\n  \}\n/s, parts: 2)

      sources =
        for path <- Path.wildcard("lib/**/*.ex"),
            path != "lib/ehos/audit.ex",
            into: before_catalogue <> after_catalogue,
            do: File.read!(path)

      for {action, _description} <- Audit.actions(), action not in @recorded_before do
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

      {:ok, all} = Principals.list_audit_events(c.admin)
      {:ok, scoped} = Principals.list_audit_events(Scope.for_person(reader))

      assert Enum.any?(all, &(&1.event.action == "agent.create"))
      assert scoped != []
      assert Enum.all?(scoped, &(&1.event.application_id == version.application_id))
      assert Enum.any?(all, &(&1.actor == c.administrator.email))

      assert Principals.list_audit_events(Scope.for_person(person_fixture())) ==
               {:error, :forbidden}
    end
  end

  describe "narrowing" do
    setup %{administrator: administrator} do
      office = submit_manifest!(administrator)
      name = "other#{System.unique_integer([:positive])}"
      other = submit_manifest!(administrator, rename_manifest(manifest_fixture(), name))
      environment = environment_fixture()

      %{
        office: Repo.get!(Applications.Application, office.application_id),
        other: Repo.get!(Applications.Application, other.application_id),
        environment: environment
      }
    end

    # Rows later than any a fixture records, so they are the newest, oldest first.
    defp record!(rows) do
      start = DateTime.add(DateTime.utc_now(), 3600, :second)

      for {{application, environment, outcome}, n} <- Enum.with_index(rows) do
        Repo.insert!(%Event{
          occurred_at: DateTime.add(start, n, :second),
          via: :api,
          action: "role_binding.grant",
          outcome: outcome,
          reason: if(outcome == :refused, do: "missing_capability"),
          application_id: application && application.id,
          environment_id: environment && environment.id
        })
      end
    end

    defp ids({:ok, listed}), do: Enum.map(listed, & &1.event.id)

    test "to an application's refusals counts the limit in the rows that match", c do
      [old, older_kept, newest_kept | _rest] =
        record!([
          {c.office, nil, :refused},
          {c.office, nil, :refused},
          {c.office, nil, :refused},
          {c.office, nil, :allowed},
          {c.office, nil, :allowed},
          {c.other, nil, :refused}
        ])

      assert ids(
               Principals.list_audit_events(c.admin,
                 where: {:application, c.office.name},
                 outcome: :refused,
                 limit: 2
               )
             ) == [newest_kept.id, older_kept.id]

      assert old.id not in ids(Principals.list_audit_events(c.admin, limit: 2))
    end

    test "to an environment shows its rows of every application", c do
      [in_office, in_other, _elsewhere] =
        record!([
          {c.office, c.environment, :allowed},
          {c.other, c.environment, :refused},
          {c.office, nil, :allowed}
        ])

      assert ids(Principals.list_audit_events(c.admin, where: {:environment, c.environment.name})) ==
               [in_other.id, in_office.id]

      assert ids(
               Principals.list_audit_events(c.admin,
                 where: {:environment, c.environment.name},
                 outcome: :allowed
               )
             ) == [in_office.id]
    end

    test "a place's later page holds its next rows, for a filter and for a reader of the place",
         c do
      environment_reader = person_fixture()

      bind_role(
        environment_reader,
        "ehos.application_administrator",
        {:application, c.office.id, c.environment.id}
      )

      [first, second, elsewhere, third, fourth] =
        record!([
          {c.office, c.environment, :allowed},
          {c.office, c.environment, :refused},
          {c.other, c.environment, :allowed},
          {c.office, c.environment, :allowed},
          {c.office, c.environment, :allowed}
        ])

      cursor = {third.occurred_at, third.id}

      for {scope, where} <- [
            {c.admin, {:application, c.office.name}},
            {c.admin, {:environment, c.environment.name}},
            {Scope.for_person(environment_reader), nil},
            {Scope.for_person(environment_reader), {:application, c.office.name}}
          ] do
        assert ids(Principals.list_audit_events(scope, where: where, limit: 2)) ==
                 [fourth.id, third.id]

        assert ids(Principals.list_audit_events(scope, where: where, limit: 2, before: cursor)) ==
                 if(where == {:environment, c.environment.name},
                   do: [elsewhere.id, second.id],
                   else: [second.id, first.id]
                 )
      end
    end

    test "inside the scopes the reader holds, to a place outside them shows nothing", c do
      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator", {:application, c.office.id})
      record!([{c.office, nil, :refused}, {c.other, nil, :refused}])

      assert Principals.list_audit_events(Scope.for_person(reader),
               where: {:application, c.other.name}
             ) == {:ok, []}
    end

    test "to a name no application or environment has shows nothing, and still refuses", c do
      for where <- [{:application, "nothing-has-this"}, {:environment, "nothing-has-this"}] do
        assert Principals.list_audit_events(c.admin, where: where) == {:ok, []}

        assert Principals.list_audit_events(Scope.for_person(person_fixture()), where: where) ==
                 {:error, :forbidden}
      end
    end

    test "for a reader of two applications counts the limit across both, newest first", c do
      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator", {:application, c.office.id})
      bind_role(reader, "ehos.application_administrator", {:application, c.other.id})

      [_oldest, in_other, in_office, _newest_elsewhere] =
        record!([
          {c.office, nil, :allowed},
          {c.other, nil, :refused},
          {c.office, nil, :allowed},
          {nil, nil, :allowed}
        ])

      assert {:ok, listed} = Principals.list_audit_events(Scope.for_person(reader), limit: 2)

      assert Enum.map(listed, &{&1.event.id, &1.event.application.name}) ==
               [{in_office.id, c.office.name}, {in_other.id, c.other.name}]
    end

    test "for a reader of two applications narrows each to its refusals", c do
      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator", {:application, c.office.id})
      bind_role(reader, "ehos.application_administrator", {:application, c.other.id})

      [refused_in_office, refused_in_other, _allowed_in_office, _allowed_in_other] =
        record!([
          {c.office, nil, :refused},
          {c.other, nil, :refused},
          {c.office, nil, :allowed},
          {c.other, nil, :allowed}
        ])

      assert ids(
               Principals.list_audit_events(Scope.for_person(reader), outcome: :refused, limit: 2)
             ) == [refused_in_other.id, refused_in_office.id]
    end

    test "for a reader of two places narrows each place to the place a filter names", c do
      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator", {:application, c.office.id})

      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, c.other.id, c.environment.id}
      )

      [office_there, office_alone, other_there, _other_alone] =
        record!([
          {c.office, c.environment, :allowed},
          {c.office, nil, :allowed},
          {c.other, c.environment, :allowed},
          {c.other, nil, :allowed}
        ])

      scope = Scope.for_person(reader)

      assert ids(Principals.list_audit_events(scope, where: {:environment, c.environment.name})) ==
               [other_there.id, office_there.id]

      assert ids(Principals.list_audit_events(scope, where: {:application, c.other.name})) ==
               [other_there.id]

      # The application's own setup left older rows of its own.
      assert ids(
               Principals.list_audit_events(scope, where: {:application, c.office.name}, limit: 2)
             ) ==
               [office_alone.id, office_there.id]

      # Another environment: the application narrowed to it holds no row, the other place none.
      assert Principals.list_audit_events(scope,
               where: {:environment, environment_fixture().name}
             ) ==
               {:ok, []}
    end

    test "for a reader who holds a row in two places lists it once, and pages on", c do
      reader = person_fixture()
      bind_role(reader, "ehos.application_administrator", {:application, c.office.id})

      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, c.office.id, c.environment.id}
      )

      [first, second, third] =
        record!([
          {c.office, c.environment, :allowed},
          {c.office, nil, :allowed},
          {c.office, c.environment, :allowed}
        ])

      scope = Scope.for_person(reader)

      assert ids(Principals.list_audit_events(scope, limit: 2)) == [third.id, second.id]

      # Older rows of the application's own setup follow the first row on the next page.
      [next | _older] =
        ids(
          Principals.list_audit_events(scope, limit: 2, before: {second.occurred_at, second.id})
        )

      assert next == first.id
    end

    test "offers the places the reader holds the record in", c do
      in_application = person_fixture()
      bind_role(in_application, "ehos.application_administrator", {:application, c.office.id})
      in_environment = person_fixture()

      bind_role(
        in_environment,
        "ehos.application_administrator",
        {:application, c.other.id, c.environment.id}
      )

      places = Principals.audit_places(c.admin)

      assert Principals.audit_places(Scope.for_person(in_application)) ==
               [{:application, c.office.name}]

      assert Principals.audit_places(Scope.for_person(in_environment)) ==
               [{:application, c.other.name}, {:environment, c.environment.name}]

      assert Principals.audit_places(Scope.for_person(person_fixture())) == []

      assert Enum.filter(places, &match?({:application, _name}, &1)) ==
               Enum.sort([{:application, c.office.name}, {:application, c.other.name}])

      assert {:environment, c.environment.name} in places
    end
  end
end
