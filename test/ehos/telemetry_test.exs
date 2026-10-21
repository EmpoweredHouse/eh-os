defmodule Ehos.TelemetryTest do
  # Reading the logs EHOS keeps (D-93, D-94, #464): who may read whose, what the store is asked,
  # and what the audit record keeps (FM-16, FM-20, FM-21).
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Deployments.Deployment
  alias Ehos.Telemetry
  alias Ehos.Telemetry.Store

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

  # The store answers `lines`, each one JSON object, and sends each request it gets to the test.
  defp store_answers(lines) do
    test = self()

    Req.Test.stub(Store, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:store, conn.req_headers, URI.decode_query(body)})
      # In chunks of 64 KiB, as a reply comes over the network.
      body = Enum.map_join(lines, "\n", &Jason.encode!/1)
      Enum.reduce_while(chunks(body), Plug.Conn.send_chunked(conn, 200), &send_chunk/2)
    end)
  end

  # The reader stops taking chunks at its bound.
  defp send_chunk(chunk, conn) do
    case Plug.Conn.chunk(conn, chunk) do
      {:ok, conn} -> {:cont, conn}
      {:error, _closed} -> {:halt, conn}
    end
  end

  defp chunks(<<chunk::binary-size(65_536), rest::binary>>), do: [chunk | chunks(rest)]
  defp chunks(rest), do: [rest]

  defp store_untouched do
    Req.Test.stub(Store, fn _conn -> flunk("the store was asked") end)
  end

  defp line(time, message), do: %{"_time" => time, "_msg" => message, "_stream_id" => "x"}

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
      store_answers([
        line("2026-10-13T10:00:01.5Z", "started"),
        line("2026-10-13T10:00:00Z", "up")
      ])

      assert {:ok, %{lines: lines, next: nil}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{})

      assert [%{"_msg" => "started"}, %{"_msg" => "up"}] = lines
      # The store's own stream fields are not the reader's.
      refute Map.has_key?(hd(lines), "_stream_id")

      assert_received {:store, headers, form}
      assert {"accountid", "1"} in headers
      assert {"projectid", "0"} in headers
      assert {"authorization", "Basic " <> Base.encode64("ehos:test-password")} in headers

      assert form["extra_stream_filters"] ==
               ~s({ehos.application="#{c.application.name}",ehos.environment="#{c.staging.name}"})

      # Without since, the last hour, never the whole retention.
      assert {back, "| sort by (_time desc) | limit 101"} = without_since(form["query"])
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
        store_answers([])

        assert {:ok, _page} =
                 Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"grep" => text})

        assert_received {:store, headers, form}
        assert {"accountid", "1"} in headers

        assert form["extra_stream_filters"] ==
                 ~s({ehos.application="#{c.application.name}",ehos.environment="#{c.staging.name}"})

        # The text is one quoted substring: its quotes and backslashes are escaped.
        quoted = text |> String.replace("\\", "\\\\") |> String.replace("\"", "\\\"")

        {_back, query} = without_since(form["query"])
        assert query == ~s[*"#{quoted}"* | sort by (_time desc) | limit 101]
      end
    end

    test "are refused in another environment, and the refusal is recorded (FM-16, FM-21)", c do
      store_untouched()

      assert Telemetry.read(c.reader, {c.application.name, c.production.name}, %{}) ==
               {:error, :forbidden}

      event = latest("telemetry.read")
      assert event.outcome == :refused
      assert event.reason == "missing_capability"
      assert event.environment_id == c.production.id
    end

    test "are refused the next time once the binding is removed (FM-20)", c do
      store_answers([])
      assert {:ok, _page} = Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{})

      Repo.delete!(%RoleBinding{id: c.binding.id})
      store_untouched()

      assert Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{}) ==
               {:error, :forbidden}
    end

    test "of an application that is none are refused to whoever could read none of it", c do
      store_untouched()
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
      store_answers([])

      assert {:ok, _page} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "deployment" => deployment.id,
                 "since" => "2h"
               })

      assert_received {:store, _headers, form}

      [image, rest] = String.split(form["query"], " ", parts: 2)
      assert image == ~s[ehos.image:="#{String.duplicate("ab", 16)}"]
      assert {back, "| sort by (_time desc) | limit 101"} = without_since(rest)
      assert back in 7_200..7_210

      assert latest("telemetry.read").details["image"] == String.duplicate("ab", 16)
    end

    test "of a deployment of another environment are refused as invalid", c do
      deployment = deployment!(c, c.production)
      store_untouched()

      assert {:error, {:invalid, [message]}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "deployment" => deployment.id
               })

      assert message =~ "not one of this environment's"

      assert {:error, {:invalid, _}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "deployment" => "not-an-id"
               })
    end

    test "come a page at a time, with the cursor of the next", c do
      store_answers([
        line("2026-10-13T10:00:03Z", "c"),
        line("2026-10-13T10:00:02Z", "b"),
        line("2026-10-13T10:00:01Z", "a")
      ])

      assert {:ok, %{lines: [%{"_msg" => "c"}, %{"_msg" => "b"}], next: next, since: since}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"limit" => "2"})

      assert_received {:store, _headers, first}
      assert {_back, "| sort by (_time desc) | limit 3"} = without_since(first["query"])

      store_answers([])

      assert {:ok, _page} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "limit" => "2",
                 "since" => DateTime.to_iso8601(since),
                 "after" => next
               })

      # The same range, from where the first page ended.
      assert_received {:store, _headers, second}

      assert second["query"] ==
               "_time:>=#{DateTime.to_iso8601(since)} _time:<2026-10-13T10:00:02.000000000Z" <>
                 " | sort by (_time desc) | limit 3"
    end

    # Lines of one time come in no order: those at the page's edge go to the next page whole.
    test "leave lines of the last time to the next page, rather than skip some", c do
      store_answers([
        line("2026-10-13T10:00:03Z", "c"),
        line("2026-10-13T10:00:02Z", "b1"),
        line("2026-10-13T10:00:02Z", "b2")
      ])

      assert {:ok, %{lines: [%{"_msg" => "c"}], next: next}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"limit" => "2"})

      store_answers([line("2026-10-13T10:00:02Z", "b1"), line("2026-10-13T10:00:02Z", "b2")])

      assert {:ok, %{lines: [%{"_msg" => "b1"}, %{"_msg" => "b2"}], next: nil}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "limit" => "2",
                 "after" => next
               })

      assert_received {:store, _headers, _first}
      assert_received {:store, _headers, %{"query" => query}}
      # Up to and including that time, to the nanosecond: a second written whole would be read
      # by the store to its end.
      assert query =~ " _time:<=2026-10-13T10:00:02.000000000Z |"
    end

    test "read before a time that fills a whole page", c do
      store_answers(for message <- ~w(a b c), do: line("2026-10-13T10:00:02.5Z", message))

      assert {:ok, %{lines: [_, _], next: next}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"limit" => "2"})

      store_answers([])

      assert {:ok, _page} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"after" => next})

      assert_received {:store, _headers, _first}
      assert_received {:store, _headers, %{"query" => query}}
      assert query =~ " _time:<2026-10-13T10:00:02.500000000Z |"
    end

    test "go on after a reply cut at its bound", c do
      # Some 4.5 MiB of lines, newest first, each with a field of 15 KiB, which the bound cuts.
      lines =
        for minute <- 59..55//-1, second <- 59..0//-1 do
          time = "2026-10-13T10:#{pad(minute)}:#{pad(second)}Z"
          time |> line("x") |> Map.put("payload", String.duplicate("y", 15_000))
        end

      store_answers(lines)

      assert {:ok, %{lines: shown, next: next}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"limit" => "1000"})

      assert length(shown) < 300
      store_answers([])

      assert {:ok, _page} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{"after" => next})

      # Lines may follow the last whole one at its time: it goes to the next page, which reads up
      # to and including that time.
      %{"_time" => held_back} = Enum.at(lines, length(shown))
      assert_received {:store, _headers, _first}
      assert_received {:store, _headers, %{"query" => query}}
      assert query =~ " _time:<=#{String.trim_trailing(held_back, "Z")}.000000000Z |"
    end

    test "are refused when the newest line is past the bound, not answered with none", c do
      store_answers([
        "2026-10-13T10:00:00Z"
        |> line("x")
        |> Map.put("payload", String.duplicate("y", 5_000_000))
      ])

      assert Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{}) ==
               {:error, :too_large}

      assert %{outcome: :refused, reason: "too_large"} = latest("telemetry.read")
    end

    test "are refused with what is wrong with the filters, and it is recorded", c do
      store_untouched()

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
      store_answers([])

      assert {:ok, _page} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{
                 "since" => "",
                 "limit" => "",
                 "after" => "",
                 "grep" => ""
               })
    end

    @tag :capture_log
    test "are refused as invalid when the store does not take the query", c do
      Req.Test.stub(Store, &Plug.Conn.send_resp(&1, 400, "cannot parse"))

      assert {:error, {:invalid, _reasons}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{})

      assert %{outcome: :refused, reason: "invalid"} = latest("telemetry.read")
    end

    @tag :capture_log
    test "are unavailable, and recorded so, when the store does not answer", c do
      Req.Test.stub(Store, &Req.Test.transport_error(&1, :econnrefused))

      assert Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{}) ==
               {:error, :unavailable}

      assert %{outcome: :refused, reason: "unavailable"} = latest("telemetry.read")

      Req.Test.stub(Store, &Plug.Conn.send_resp(&1, 503, "busy"))

      assert Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{}) ==
               {:error, :unavailable}
    end

    test "cut a long message, and stop reading past the bound", c do
      long = String.duplicate("é", 10_000)
      store_answers([line("2026-10-13T10:00:00Z", long)])

      assert {:ok, %{lines: [%{"_msg" => message}]}} =
               Telemetry.read(c.reader, {c.application.name, c.staging.name}, %{})

      assert byte_size(message) <= 16 * 1024
      assert String.valid?(message)
      assert String.starts_with?(long, message)
    end
  end

  describe "EHOS's own logs" do
    test "are read at the whole platform, from its own tenant", c do
      store_answers([line("2026-10-13T10:00:00Z", "operator up")])
      assert {:ok, %{lines: [_line]}} = Telemetry.read(c.admin, :platform, %{})

      assert_received {:store, headers, form}
      assert {"accountid", "2"} in headers
      assert form["extra_stream_filters"] == ~s({ehos.application="ehos"})
      assert latest("telemetry.read").application_id == nil
    end

    test "are refused to someone bound on an application only", c do
      store_untouched()
      assert Telemetry.read(c.reader, :platform, %{}) == {:error, :forbidden}
      assert %{outcome: :refused, application_id: nil} = latest("telemetry.read")
    end

    test "take no deployment", c do
      store_untouched()
      assert {:error, {:invalid, _}} = Telemetry.read(c.admin, :platform, %{"deployment" => "x"})
    end
  end

  describe "who reads which logs (D-102)" do
    @describetag evidence: "D-102"

    test "the platform operator reads EHOS's own, and no application's", c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      operator = Scope.for_person(operator)

      store_answers([line("2026-10-13T10:00:00Z", "operator up")])
      assert {:ok, %{lines: [_line]}} = Telemetry.read(operator, :platform, %{})
      assert latest("telemetry.read").capability == "ehos.platform_telemetry.read"
      assert Telemetry.platform_readable?(operator)

      store_untouched()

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

      store_answers([line("2026-10-13T10:00:00Z", "up")])

      assert {:ok, %{lines: [_line]}} =
               Telemetry.read(reader, {c.application.name, c.production.name}, %{})

      store_untouched()
      assert Telemetry.read(reader, :platform, %{}) == {:error, :forbidden}

      assert %{outcome: :refused, capability: "ehos.platform_telemetry.read"} =
               latest("telemetry.read")

      refute Telemetry.platform_readable?(reader)
    end

    test "a refusal of an application that is none is recorded as the application's capability",
         c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      store_untouched()

      assert Telemetry.read(Scope.for_person(operator), {"nothing-here", c.staging.name}, %{}) ==
               {:error, :forbidden}

      assert %{outcome: :refused, capability: "ehos.telemetry.read"} = latest("telemetry.read")
    end

    test "the log reader bound on one environment reads that one alone", c do
      reader = person_fixture()
      bind_role(reader, "ehos.log_reader", {:application, c.application.id, c.staging.id})
      reader = Scope.for_person(reader)

      store_answers([line("2026-10-13T10:00:00Z", "up")])
      assert {:ok, _} = Telemetry.read(reader, {c.application.name, c.staging.name}, %{})

      store_untouched()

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
end
