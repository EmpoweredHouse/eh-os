defmodule Ehos.TelemetryTest do
  # Reading the logs EHOS keeps (D-93, D-94, #464): who may read whose, what the store is asked,
  # and what the audit record keeps (FM-16, FM-20, FM-21). How the store is asked over HTTP, and
  # its bounds, are Ehos.Telemetry.StoreTest's.
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LogStore
  import Hammox, only: [expect: 3, stub: 3]

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Deployments.Deployment
  alias Ehos.Telemetry

  @moduletag evidence: "D-94"

  @digest "sha256:" <> String.duplicate("ab", 16) <> String.duplicate("0", 32)

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    staging = environment_fixture()
    production = environment_fixture()

    reader = person_fixture()

    binding =
      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, version.application_id, staging.id}
      )

    %{
      admin: Scope.for_person(administrator),
      reader: Scope.for_person(reader),
      binding: binding,
      application: Repo.get!(Ehos.Applications.Application, version.application_id),
      version: version,
      staging: staging,
      production: production
    }
  end

  # D-263: what EHOS asks for itself, in the words the ingress controller writes.
  describe "the connections the ingress controller refused" do
    @from ~U[2027-01-10 11:00:00Z]
    @to ~U[2027-01-10 12:00:00Z]
    @refusals ~s|_time:[2027-01-10T11:00:00Z, 2027-01-10T12:00:00Z) middlewareType:="InFlightConnTCP" error:"max number of connections reached for" \| |

    test "are counted by minute, with no scope and no audit record" do
      asked = @refusals <> "stats by (_time:1m) count() refused"

      expect(Telemetry.StoreMock, :query, fn :security, %{"ehos.source" => "security"}, ^asked ->
        {:ok, [%{"_time" => "2027-01-10T11:58:00Z", "refused" => "60"}], :whole}
      end)

      assert Telemetry.connections_refused(@from, @to) == {:ok, %{~U[2027-01-10 11:58:00Z] => 60}}
      refute Repo.exists?(from e in Event, where: e.action == "telemetry.read")
    end

    test "name the address with the most, or the bound of all addresses" do
      asked =
        @refusals <>
          ~s|extract "reached for <address>" from error \| stats by (address) count() refused | <>
          "| sort by (refused desc) | limit 1"

      for {rows, most} <- [
            {[%{"address" => "203.0.113.7", "refused" => "8"}], {"203.0.113.7", 8}},
            {[%{"address" => "127.0.0.1", "refused" => "9"}], {:all, 9}},
            {[%{"address" => "<a>not an address</a>", "refused" => "9"}], nil},
            {[], nil}
          ] do
        expect(Telemetry.StoreMock, :query, fn :security, _stream, ^asked ->
          {:ok, rows, :whole}
        end)

        assert Telemetry.most_refused(@from, @to) == {:ok, most}
      end
    end

    test "are unavailable when the store refuses the query or does not answer" do
      for reason <- [:unavailable, {:invalid, ["no"]}] do
        stub(Telemetry.StoreMock, :query, fn _tenant, _stream, _logsql -> {:error, reason} end)
        assert Telemetry.connections_refused(@from, @to) == {:error, :unavailable}
        assert Telemetry.most_refused(@from, @to) == {:error, :unavailable}
      end
    end
  end

  defp line(time, message), do: %{"_time" => time, "_msg" => message}

  defp stream(c, environment),
    do: %{"ehos.application" => c.application.name, "ehos.environment" => environment.name}

  # A query with its earliest time taken out, and how long before now that time is, in seconds:
  # every reading has one, an hour back when none is asked for.
  defp without_since(query) do
    [since, rest] = String.split(query, " ", parts: 2)
    "_time:>=" <> at = since
    {:ok, at, 0} = DateTime.from_iso8601(at)
    {DateTime.diff(DateTime.utc_now(), at), rest}
  end

  defp latest(action) do
    Repo.one(
      from e in Event,
        where: e.action == ^action,
        order_by: [desc: e.occurred_at, desc: e.id],
        limit: 1
    )
  end

  describe "an application's logs in an environment" do
    test "are read by whoever holds ehos.telemetry.read there, from its tenant and its stream alone",
         c do
      stub_log_store([
        line("2026-10-13T10:00:01.5Z", "started"),
        line("2026-10-13T10:00:00Z", "up")
      ])

      assert {:ok, %{lines: lines, next: nil}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{})

      assert [%{"_msg" => "started"}, %{"_msg" => "up"}] = lines

      assert_received {:log_store, :query, :applications, stream, logsql}
      assert stream == stream(c, c.staging)

      # Without since, the last hour, never the whole retention.
      assert {back, "| sort by (_time desc) | limit 101"} = without_since(logsql)
      assert back in 3_600..3_610

      # FM-21: an accepted reading is recorded with its scope and filters, and no line.
      event = latest("telemetry.read")
      assert event.outcome == :allowed
      assert event.capability == "ehos.telemetry.read"
      assert event.application_id == c.application.id
      assert event.environment_id == c.staging.id
      assert event.details["lines"] == 2
      refute inspect(event.details) =~ "started"
    end

    # D-94's confirmation: whatever the text, the store is asked within the scope checked. #425's
    # injections, each of which read the other application's lines without the filter.
    test "keep their tenant and stream whatever a person's text says", c do
      for text <- [
            ~s(secret" or ehos.application:billing or "),
            ~s({ehos.application="billing"}),
            ~s[x" | ehos.application:in(ehos.application:billing | fields ehos.application)],
            "\\\" or *"
          ] do
        stub_log_store([])

        assert {:ok, _page} =
                 Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"grep" => text})

        assert_received {:log_store, :query, :applications, stream, logsql}
        assert stream == stream(c, c.staging)

        # The text is one quoted substring: its quotes and backslashes are escaped.
        quoted = text |> String.replace("\\", "\\\\") |> String.replace("\"", "\\\"")

        {_back, query} = without_since(logsql)
        assert query == ~s[*"#{quoted}"* | sort by (_time desc) | limit 101]
      end
    end

    test "are refused in another environment, and the refusal is recorded (FM-16, FM-21)", c do
      stub_log_store_unasked()

      assert Telemetry.read(c.reader, {c.application.name, c.production.name}, %{}) ==
               {:error, :forbidden}

      event = latest("telemetry.read")
      assert event.outcome == :refused
      assert event.reason == "missing_capability"
      assert event.environment_id == c.production.id
    end

    test "are refused the next time once the binding is removed (FM-20)", c do
      stub_log_store([])
      assert {:ok, _page} = Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{})

      Repo.delete!(%RoleBinding{id: c.binding.id})
      stub_log_store_unasked()

      assert Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{}) ==
               {:error, :forbidden}
    end

    test "of an application that is none are refused to whoever could read none of it", c do
      stub_log_store_unasked()
      outsider = Scope.for_person(person_fixture())

      assert Telemetry.read(outsider, {"nothing-here", c.staging.name}, %{}) ==
               {:error, :forbidden}

      assert Telemetry.read(c.admin, {"nothing-here", c.staging.name}, %{}) ==
               {:error, :not_found}

      # Someone bound on the application learns its environment is none.
      assert Telemetry.read(c.reader, {c.application.name, "nowhere"}, %{}) ==
               {:error, :forbidden}

      assert Telemetry.read(c.admin, {c.application.name, "nowhere"}, %{}) ==
               {:error, :not_found}
    end

    test "of one deployment are its image's", c do
      deployment = deployment!(c, c.staging)
      stub_log_store([])

      assert {:ok, _page} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "deployment" => deployment.id,
                 "since" => "2h"
               })

      assert_received {:log_store, :query, :applications, _stream, logsql}

      [image, rest] = String.split(logsql, " ", parts: 2)
      assert image == ~s[ehos.image:="#{String.duplicate("ab", 16)}"]
      assert {back, "| sort by (_time desc) | limit 101"} = without_since(rest)
      assert back in 7_200..7_210

      assert latest("telemetry.read").details["image"] == String.duplicate("ab", 16)
    end

    test "of a deployment of another environment are refused as invalid", c do
      deployment = deployment!(c, c.production)
      stub_log_store_unasked()

      assert {:error, {:invalid, [message]}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "deployment" => deployment.id
               })

      assert message =~ "not one of this environment's"

      assert Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
               "deployment" => "not-an-id"
             }) ==
               {:error, {:invalid, ["deployment is not one of this environment's deployments"]}}
    end

    test "come a page at a time, with the cursor of the next", c do
      stub_log_store([
        line("2026-10-13T10:00:03Z", "c"),
        line("2026-10-13T10:00:02Z", "b"),
        line("2026-10-13T10:00:01Z", "a")
      ])

      assert {:ok, %{lines: [%{"_msg" => "c"}, %{"_msg" => "b"}], next: next, since: since}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"limit" => "2"})

      assert_received {:log_store, :query, :applications, _stream, first}
      assert {_back, "| sort by (_time desc) | limit 3"} = without_since(first)

      stub_log_store([])

      assert {:ok, _page} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "limit" => "2",
                 "since" => DateTime.to_iso8601(since),
                 "after" => next
               })

      # The same range, from where the first page ended.
      assert_received {:log_store, :query, :applications, _stream, second}

      assert second ==
               "_time:>=#{DateTime.to_iso8601(since)} _time:<2026-10-13T10:00:02.000000000Z" <>
                 " | sort by (_time desc) | limit 3"
    end

    # Lines of one time come in no order: those at the page's edge go to the next page whole.
    test "leave lines of the last time to the next page, rather than skip some", c do
      stub_log_store([
        line("2026-10-13T10:00:03Z", "c"),
        line("2026-10-13T10:00:02Z", "b1"),
        line("2026-10-13T10:00:02Z", "b2")
      ])

      assert {:ok, %{lines: [%{"_msg" => "c"}], next: next}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"limit" => "2"})

      stub_log_store([line("2026-10-13T10:00:02Z", "b1"), line("2026-10-13T10:00:02Z", "b2")])

      assert {:ok, %{lines: [%{"_msg" => "b1"}, %{"_msg" => "b2"}], next: nil}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "limit" => "2",
                 "after" => next
               })

      assert_received {:log_store, :query, _tenant, _stream, _first}
      assert_received {:log_store, :query, _tenant, _stream, query}
      # Up to and including that time, to the nanosecond: a second written whole would be read
      # by the store to its end.
      assert query =~ " _time:<=2026-10-13T10:00:02.000000000Z |"
    end

    test "read before a time that fills a whole page", c do
      stub_log_store(for message <- ~w(a b c), do: line("2026-10-13T10:00:02.5Z", message))

      assert {:ok, %{lines: [_, _], next: next}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"limit" => "2"})

      stub_log_store([])

      assert {:ok, _page} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"after" => next})

      assert_received {:log_store, :query, _tenant, _stream, _first}
      assert_received {:log_store, :query, _tenant, _stream, query}
      assert query =~ " _time:<2026-10-13T10:00:02.500000000Z |"
    end

    test "go on after a reply cut at its bound", c do
      # Fewer lines than the page, newest first, but the store stopped reading at its bound.
      lines =
        for second <- 59..30//-1, do: line("2026-10-13T10:00:#{pad(second)}Z", "x")

      stub_log_store(lines, :cut)

      assert {:ok, %{lines: shown, next: next}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"limit" => "1000"})

      assert length(shown) < length(lines)
      stub_log_store([])

      assert {:ok, _page} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"after" => next})

      # Lines may follow the last whole one at its time: it goes to the next page, which reads up
      # to and including that time.
      %{"_time" => held_back} = Enum.at(lines, length(shown))
      assert_received {:log_store, :query, _tenant, _stream, _first}
      assert_received {:log_store, :query, _tenant, _stream, query}
      assert query =~ " _time:<=#{String.trim_trailing(held_back, "Z")}.000000000Z |"
    end

    test "are refused when the newest line is past the bound, not answered with none", c do
      # The store's bound came before its first line ended.
      stub_log_store([], :cut)

      assert Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{}) ==
               {:error, :too_large}

      assert %{outcome: :refused, reason: "too_large"} = latest("telemetry.read")
    end

    test "are refused with what is wrong with the filters, and it is recorded", c do
      stub_log_store_unasked()

      assert {:error, {:invalid, refusals}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "since" => "0999-01-01T00:00:00Z",
                 "limit" => "0",
                 "after" => "1 or 1",
                 # One letter and marks: one character, far more bytes than grep takes.
                 "grep" => "e" <> String.duplicate("\u0301", 2_000)
               })

      assert length(refusals) == 4
      assert %{outcome: :refused, reason: "invalid"} = latest("telemetry.read")
    end

    test "read an empty filter as none", c do
      stub_log_store([])

      assert {:ok, _page} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "since" => "",
                 "limit" => "",
                 "after" => "",
                 "grep" => ""
               })
    end

    test "are refused as invalid when the store does not take the query", c do
      mock_query_refused("the log store does not take this query")

      assert Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{}) ==
               {:error, {:invalid, ["the log store does not take this query"]}}

      assert %{outcome: :refused, reason: "invalid"} = latest("telemetry.read")
    end

    test "are unavailable, and recorded so, when the store does not answer", c do
      stub_log_store_unavailable()

      assert Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{}) ==
               {:error, :unavailable}

      assert %{outcome: :refused, reason: "unavailable"} = latest("telemetry.read")
    end
  end

  describe "EHOS's own logs" do
    test "are read at the whole platform, from its own tenant", c do
      stub_log_store([line("2026-10-13T10:00:00Z", "operator up")])
      assert {:ok, %{lines: [_line]}} = Telemetry.read(c.admin, :platform, %{})

      assert_received {:log_store, :query, :platform, %{"ehos.application" => "ehos"} = stream,
                       _logsql}

      assert map_size(stream) == 1
      assert latest("telemetry.read").application_id == nil
    end

    test "are refused to someone bound on an application only", c do
      stub_log_store_unasked()
      assert Telemetry.read(c.reader, :platform, %{}) == {:error, :forbidden}
      assert %{outcome: :refused, application_id: nil} = latest("telemetry.read")
    end

    test "take no deployment", c do
      stub_log_store_unasked()

      assert Telemetry.read(c.admin, :platform, %{"deployment" => "x"}) ==
               {:error, {:invalid, ["deployment names an application's deployment, not EHOS's"]}}
    end
  end

  describe "the security logs (D-244)" do
    test "are read at the whole platform, from the security tenant, and recorded as such", c do
      stub_log_store([line("2026-10-13T10:00:00Z", "")])
      assert {:ok, %{lines: [_line]}} = Telemetry.read(c.admin, :security, %{})

      assert_received {:log_store, :query, :security, stream, _logsql}
      assert stream == %{"ehos.source" => "security"}

      assert %{
               outcome: :allowed,
               capability: "ehos.security_telemetry.read",
               application_id: nil,
               details: %{"source" => "security"}
             } = latest("telemetry.read")
    end

    test "are refused, and recorded so, to someone bound on an application only", c do
      stub_log_store_unasked()
      assert Telemetry.read(c.reader, :security, %{}) == {:error, :forbidden}

      assert %{
               outcome: :refused,
               capability: "ehos.security_telemetry.read",
               details: %{"source" => "security"}
             } = latest("telemetry.read")
    end

    # A path can hold a token of an application's link, so the platform operator, who reads no
    # application's data (D-102), does not read them.
    test "are refused to the platform operator, who reads EHOS's own", c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      operator = Scope.for_person(operator)
      stub_log_store_unasked()

      assert Telemetry.read(operator, :security, %{}) == {:error, :forbidden}

      assert %{outcome: :refused, capability: "ehos.security_telemetry.read"} =
               latest("telemetry.read")

      refute Telemetry.security_readable?(operator)
      assert Telemetry.security_readable?(c.admin)
    end

    test "take no deployment", c do
      stub_log_store_unasked()

      assert Telemetry.read(c.admin, :security, %{"deployment" => "x"}) ==
               {:error, {:invalid, ["deployment names an application's deployment"]}}

      assert %{outcome: :refused, capability: "ehos.security_telemetry.read"} =
               latest("telemetry.read")
    end
  end

  describe "who reads which logs (D-102)" do
    @describetag evidence: "D-102"

    test "the platform operator reads EHOS's own, and no application's", c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      operator = Scope.for_person(operator)

      stub_log_store([line("2026-10-13T10:00:00Z", "operator up")])
      assert {:ok, %{lines: [_line]}} = Telemetry.read(operator, :platform, %{})
      assert latest("telemetry.read").capability == "ehos.platform_telemetry.read"
      assert Telemetry.platform_readable?(operator)

      stub_log_store_unasked()

      assert Telemetry.read(operator, {c.application.name, c.staging.name}, %{}) ==
               {:error, :forbidden}

      # FM-21: the refusal is recorded, with the capability it lacked.
      assert %{outcome: :refused, capability: "ehos.telemetry.read"} = latest("telemetry.read")
      refute Telemetry.readable?(operator, c.application, c.staging)
    end

    test "the log reader at the whole platform reads every application's, and not EHOS's own",
         c do
      reader = person_fixture()
      bind_role(reader, "ehos.log_reader")
      reader = Scope.for_person(reader)

      stub_log_store([line("2026-10-13T10:00:00Z", "up")])

      assert {:ok, %{lines: [_line]}} =
               Telemetry.read(reader, {c.application.name, c.production.name}, %{})

      stub_log_store_unasked()
      assert Telemetry.read(reader, :platform, %{}) == {:error, :forbidden}

      assert %{outcome: :refused, capability: "ehos.platform_telemetry.read"} =
               latest("telemetry.read")

      refute Telemetry.platform_readable?(reader)
    end

    test "a refusal of an application that is none is recorded as the application's capability",
         c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      stub_log_store_unasked()

      assert Telemetry.read(Scope.for_person(operator), {"nothing-here", c.staging.name}, %{}) ==
               {:error, :forbidden}

      assert %{outcome: :refused, capability: "ehos.telemetry.read"} = latest("telemetry.read")
    end

    test "the log reader bound on one environment reads that one alone", c do
      reader = person_fixture()
      bind_role(reader, "ehos.log_reader", {:application, c.application.id, c.staging.id})
      reader = Scope.for_person(reader)

      stub_log_store([line("2026-10-13T10:00:00Z", "up")])
      assert {:ok, _} = Telemetry.read(reader, {c.application.name, c.staging.name}, %{})

      stub_log_store_unasked()

      assert Telemetry.read(reader, {c.application.name, c.production.name}, %{}) ==
               {:error, :forbidden}
    end
  end

  describe "the store" do
    # D-94: only Ehos.Telemetry.Store knows where the store is and how it is asked.
    test "is named by no other module" do
      for path <- Path.wildcard("lib/**/*.{ex,exs}"),
          path != "lib/ehos/telemetry/store.ex",
          source = File.read!(path),
          pattern <- ["select/logsql", "extra_stream_filters", "accountid", "AccountID"] do
        refute source =~ pattern, "#{path} names #{pattern}"
      end
    end
  end

  defp pad(number), do: number |> Integer.to_string() |> String.pad_leading(2, "0")

  defp deployment!(c, environment) do
    Repo.insert!(%Deployment{
      application_id: c.application.id,
      environment_id: environment.id,
      manifest_version_id: c.version.id,
      image: "ghcr.io/empoweredhouse/office@" <> @digest,
      image_digest: @digest,
      manifest_digest: c.version.digest,
      authority_digest: "sha256:" <> String.duplicate("0", 64),
      names: [],
      object: "#{c.application.name}-#{environment.name}",
      state: :active,
      deployed_by_id: c.admin.person.id
    })
  end

  describe "from_env!/1" do
    @describetag evidence: "D-97"

    doctest Ehos.Telemetry, only: [from_env!: 1]

    test "reads the store from its address and its password's file" do
      env = %{
        "EHOS_TELEMETRY_STORE_URL" => "http://logs.ehos-system.svc:9428",
        "EHOS_TELEMETRY_STORE_PASSWORD_FILE" => "/etc/ehos/telemetry/password"
      }

      assert Telemetry.from_env!(env) == [
               store: %{
                 url: "http://logs.ehos-system.svc:9428",
                 password_file: "/etc/ehos/telemetry/password"
               }
             ]
    end

    test "refuses a store's address without its password's file, naming what is missing" do
      assert_raise ArgumentError,
                   "EHOS_TELEMETRY_STORE_PASSWORD_FILE is required when EHOS_TELEMETRY_STORE_URL is set",
                   fn ->
                     Telemetry.from_env!(%{"EHOS_TELEMETRY_STORE_URL" => "http://logs:9428"})
                   end
    end
  end

  defp mock_query_refused(reason) do
    Hammox.stub(Ehos.Telemetry.StoreMock, :query, fn _tenant, _stream, _logsql ->
      {:error, {:invalid, [reason]}}
    end)
  end
end
