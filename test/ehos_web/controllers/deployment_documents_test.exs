defmodule EhosWeb.DeploymentDocumentsTest do
  # D-123, #785: POST /api/v1/deployments takes the application's graph documents with its
  # manifest, as multipart/form-data, each part under its own limit; a body of application/json
  # stays the manifest alone. What a deployment keeps of them is Ehos.Landscape.KeepingTest's.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Audit.Event
  alias Ehos.Deployments.Deployment
  alias Ehos.Landscape
  alias Ehos.Landscape.GraphDocument
  alias Ehos.Repo

  @moduletag evidence: "D-123"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @boundary "ehos-test-boundary"

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_apply_application_ok()

    mock_apply_deployment_ok()

    {:ok, %{token: token}} = ehos_credential(administrator)
    %{token: token, target: target, administrator: administrator}
  end

  # A multipart body of `parts`, each a name and its bytes, as a pipeline's ehosctl would send.
  defp multipart(parts) do
    Enum.map_join(parts, fn {name, bytes} ->
      "--#{@boundary}\r\ncontent-disposition: form-data; name=\"#{name}\"\r\n" <>
        "content-type: application/json\r\n\r\n#{bytes}\r\n"
    end) <> "--#{@boundary}--\r\n"
  end

  defp deploy(c, parts, path \\ "/api/v1/deployments"), do: post_body(c, multipart(parts), path)

  defp post_body(c, body, path \\ "/api/v1/deployments", token \\ :given) do
    query = URI.encode_query(environment: c.target.name, image: @image)

    conn =
      if token == :given,
        do: put_req_header(c.conn, "authorization", "Bearer #{c.token}"),
        else: c.conn

    conn
    |> put_req_header("content-type", "multipart/form-data; boundary=#{@boundary}")
    |> post(path <> "?" <> query, body)
  end

  defp refusals,
    do:
      Repo.all(from e in Event, where: e.action == "deployment.deploy" and e.outcome == :refused)

  defp nothing_deployed?,
    do: not Repo.exists?(Deployment) and not Repo.exists?(GraphDocument) and refusals() == []

  test "deploys the manifest and keeps its graph documents", c do
    conn =
      deploy(c, [
        {"manifest", File.read!(@v2)},
        {"graph", ledger_graph()},
        {"graph", ledger_graph_of_version(2)}
      ])

    assert %{"deployment" => id, "state" => "activating"} = json_response(conn, 201)
    # Read to its end, the body leaves the connection open.
    assert get_resp_header(conn, "connection") == []
    assert [%GraphDocument{domain: "ledger"}] = Landscape.documents(id)
    assert Repo.get!(Deployment, id).graph_skipped_versions == [2]
  end

  test "deploys a manifest alone, in either body, keeping no document", c do
    conn = deploy(c, [{"manifest", File.read!(@v2)}])
    assert %{"deployment" => id} = json_response(conn, 201)
    assert Landscape.documents(id) == []

    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer #{c.token}")
      |> put_req_header("content-type", "application/json")
      |> post(
        "/api/v1/deployments?" <> URI.encode_query(environment: c.target.name, image: @image),
        File.read!(@v2)
      )

    assert %{"deployment" => id} = json_response(conn, 201)
    assert Landscape.documents(id) == []
  end

  test "is 422 for a refused document, with its reasons, and records it", c do
    conn = deploy(c, [{"manifest", File.read!(@v2)}, {"graph", graph_fixture("billing")}])

    assert %{"error" => "invalid", "reasons" => [reason | _]} = json_response(conn, 422)
    assert reason =~ "graph document 1: "
    assert [%Event{reason: "invalid"}] = refusals()
    refute Repo.exists?(Deployment)
  end

  test "is 422 for more documents than a deployment carries, read no further, and records it",
       c do
    documents =
      List.duplicate({"graph", ledger_graph_of_version(2)}, Landscape.max_documents() + 3)

    conn = deploy(c, [{"manifest", File.read!(@v2)} | documents])

    assert %{"reasons" => [reason]} = json_response(conn, 422)
    # #785's review: the parts after the one too many are not read, so not counted.
    assert reason =~ "more than #{Landscape.max_documents()} graph documents"
    assert [%Event{}] = refusals()
  end

  describe "a multipart body answered before anything reads it, and not recorded" do
    test "is 413 for a document past its limit", c do
      large = String.duplicate(" ", Landscape.max_document_bytes() + 1)
      conn = deploy(c, [{"manifest", File.read!(@v2)}, {"graph", large}])

      assert %{"error" => "too_large", "message" => message} = json_response(conn, 413)
      assert message =~ "A graph document is larger than"
      assert nothing_deployed?()
    end

    # D-134 (#884): each within its own limit, and together past theirs.
    test "is 413 for documents past their limit in all", c do
      each = String.duplicate(" ", Landscape.max_document_bytes())
      count = div(Landscape.max_total_bytes(), Landscape.max_document_bytes()) + 1
      conn = deploy(c, [{"manifest", File.read!(@v2)} | List.duplicate({"graph", each}, count)])

      assert %{"error" => "too_large", "message" => message} = json_response(conn, 413)

      assert message ==
               "The graph documents are larger than #{Landscape.max_total_bytes()} bytes in all."

      assert nothing_deployed?()
    end

    # Read in chunks, a part this long is cut off at the limit rather than read whole.
    test "is 413 for a document several times its limit", c do
      large = String.duplicate(" ", 3 * Landscape.max_document_bytes())
      conn = deploy(c, [{"manifest", File.read!(@v2)}, {"graph", large}])

      assert %{"error" => "too_large"} = json_response(conn, 413)
      assert nothing_deployed?()
    end

    test "is 422 for a body that is no multipart one", c do
      conn = post_body(c, "not a multipart body")

      assert %{"error" => "invalid", "message" => message} = json_response(conn, 422)
      assert message =~ "ends before its last part does"
      assert get_resp_header(conn, "connection") == ["close"]
      assert nothing_deployed?()
    end

    test "is 413 for a part whose headers are past their limit", c do
      long = String.duplicate("x", 10_000)

      body =
        "--#{@boundary}\r\ncontent-disposition: form-data; " <>
          ~s(name="manifest"; x="#{long}") <> "\r\n\r\n{}\r\n--#{@boundary}--\r\n"

      conn = post_body(c, body)

      assert %{"error" => "too_large", "message" => "A part's headers are larger" <> _} =
               json_response(conn, 413)

      assert nothing_deployed?()
    end

    test "reads a part with 10 headers, and is 413 for one with more", c do
      # The manifest of the part with 10 is read, and refused for what it says.
      assert %{"error" => "invalid", "message" => message} =
               c |> post_body(part_with_headers(9)) |> json_response(422)

      refute message =~ "header"

      conn = post_body(c, part_with_headers(10))

      assert json_response(conn, 413) == %{
               "error" => "too_large",
               "message" =>
                 "A part's headers are larger than 8192 bytes, or there are more than 10 of them."
             }
    end

    test "is 422 for a part whose header or boundary line Plug cannot read", c do
      for {boundary_line, header} <- [
            {"", "x-value: a\nb"},
            {"", "x\nname: b"},
            {"", "x name: b"},
            {"xyz", "x-value: b"}
          ] do
        body =
          "--#{@boundary}#{boundary_line}\r\n" <>
            "content-disposition: form-data; name=\"manifest\"\r\n" <>
            header <> "\r\n\r\n{}\r\n--#{@boundary}--\r\n"

        assert c |> post_body(body) |> json_response(422) == %{
                 "error" => "invalid",
                 "message" =>
                   "A part's header is not valid: each header a name and a value on one line, " <>
                     "no space in a name, and nothing after a boundary on its line."
               }
      end

      assert nothing_deployed?()
    end

    test "is 413 for a manifest past its limit", c do
      large = String.duplicate(" ", Ehos.Applications.max_manifest_bytes() + 1)
      conn = deploy(c, [{"manifest", large}])

      assert %{"error" => "too_large", "message" => "The manifest is larger than " <> _} =
               json_response(conn, 413)

      assert nothing_deployed?()
    end

    test "is 422 for a body that does not start with its one manifest", c do
      for {parts, said} <- [
            {[{"graph", ledger_graph()}, {"manifest", File.read!(@v2)}], "first part"},
            {[], "holds no part"},
            {[{"manifest", File.read!(@v2)}, {"graph", ledger_graph()}, {"manifest", "{}"}],
             "holds one manifest"}
          ] do
        conn = deploy(c, parts)
        assert %{"error" => "invalid", "message" => message} = json_response(conn, 422)
        assert message =~ said
        assert get_resp_header(conn, "connection") == ["close"]
      end

      assert nothing_deployed?()
    end

    # #785's review: a second manifest was read, as many as were sent, before any was refused.
    test "reads nothing after a second manifest", c do
      large = String.duplicate(" ", 3 * Landscape.max_document_bytes())
      parts = [{"manifest", File.read!(@v2)}, {"manifest", "{}"}, {"graph", large}]

      assert json_response(deploy(c, parts), 422) == %{
               "error" => "invalid",
               "message" => "A deployment's body holds one manifest."
             }

      assert nothing_deployed?()
    end

    test "is 422 for a part of another name", c do
      conn = deploy(c, [{"manifest", File.read!(@v2)}, {"image", @image}])

      assert %{"error" => "invalid", "message" => message} = json_response(conn, 422)

      assert message ==
               "After its manifest, a deployment's body holds parts named graph, then at most " <>
                 "one assistant, then at most one ei_export."

      assert nothing_deployed?()
    end

    @tag evidence: "D-214"
    test "is 422 for a part after the assistant document", c do
      assistant = Ehos.AssistantFixtures.bytes([])

      for after_it <- [{"graph", ledger_graph()}, {"assistant", assistant}] do
        conn = deploy(c, [{"manifest", File.read!(@v2)}, {"assistant", assistant}, after_it])

        assert json_response(conn, 422) == %{
                 "error" => "invalid",
                 "message" => "A deployment's body ends with its part assistant."
               }
      end

      assert nothing_deployed?()
    end

    @tag evidence: "D-214"
    test "is 413 for an assistant document past 1 MiB", c do
      large = String.duplicate(" ", 1_048_577)
      conn = deploy(c, [{"manifest", File.read!(@v2)}, {"assistant", large}])
      assert json_response(conn, 413)["error"] == "too_large"
      assert nothing_deployed?()
    end

    @tag evidence: "D-EI"
    test "is 422 for a part after the export document, or an assistant document after it", c do
      export = Ehos.EiExportFixtures.export_bytes()
      assistant = {"assistant", Ehos.AssistantFixtures.bytes([])}

      for after_it <- [{"graph", ledger_graph()}, {"ei_export", export}, assistant] do
        conn = deploy(c, [{"manifest", File.read!(@v2)}, {"ei_export", export}, after_it])

        assert json_response(conn, 422) == %{
                 "error" => "invalid",
                 "message" => "A deployment's body ends with its part ei_export."
               }
      end

      assert nothing_deployed?()
    end

    @tag evidence: "D-EI"
    test "is 413 for an export document past 1 MiB", c do
      large = String.duplicate(" ", 1_048_577)
      conn = deploy(c, [{"manifest", File.read!(@v2)}, {"ei_export", large}])
      assert json_response(conn, 413)["error"] == "too_large"
      assert nothing_deployed?()
    end
  end

  @tag evidence: "D-214"
  test "deploys the manifest with its graph documents and its assistant document", c do
    assistant = Ehos.AssistantFixtures.bytes([{"ledger.flag_entry", "command"}])

    conn =
      deploy(c, [
        {"manifest", File.read!(@v2)},
        {"graph", ledger_graph()},
        {"assistant", assistant}
      ])

    assert %{"deployment" => id} = json_response(conn, 201)
    assert get_resp_header(conn, "connection") == []
    assert [%GraphDocument{}] = Landscape.documents(id)
    deployment = Repo.get!(Deployment, id)

    assert Ehos.Deployments.assistant_document_in_force(
             deployment.application_id,
             deployment.environment_id
           ) == Jason.decode!(assistant)
  end

  @tag evidence: "D-214"
  test "is 422 for a refused assistant document, with its reasons, and records it", c do
    refused = Ehos.AssistantFixtures.bytes([{"ledger.burn", "command"}])
    conn = deploy(c, [{"manifest", File.read!(@v2)}, {"assistant", refused}])

    assert %{"error" => "invalid", "reasons" => ["assistant document: " <> _]} =
             json_response(conn, 422)

    assert [%Event{reason: "invalid"}] = refusals()
    refute Repo.exists?(Deployment)
  end

  # #785's review: the preview read every document, before the caller was known, to drop them. It
  # reads them once the caller is known, under the deployment's limits, and keeps none (#2048).
  test "a preview takes the same body, and keeps no document", c do
    conn =
      deploy(
        c,
        [{"manifest", File.read!(@v2)}, {"graph", ledger_graph()}, {"graph", ledger_graph()}],
        "/api/v1/deployments/preview"
      )

    assert %{"application" => "ledger", "refusals" => []} = json_response(conn, 200)
    refute Repo.exists?(GraphDocument)

    large = String.duplicate(" ", 3 * Landscape.max_document_bytes())

    conn =
      deploy(
        c,
        [{"manifest", File.read!(@v2)}, {"graph", large}],
        "/api/v1/deployments/preview"
      )

    assert %{"error" => "too_large"} = json_response(conn, 413)
    assert get_resp_header(conn, "connection") == ["close"]

    many = List.duplicate({"graph", "{}"}, Landscape.max_documents() + 1)
    conn = deploy(c, [{"manifest", File.read!(@v2)} | many], "/api/v1/deployments/preview")

    assert json_response(conn, 413) == %{
             "error" => "too_large",
             "message" => "The graph documents are more than #{Landscape.max_documents()}."
           }
  end

  @tag evidence: "D-EI"
  test "deploys the manifest with its assistant document and its export document", c do
    conn =
      deploy(c, [
        {"manifest", File.read!(@v2)},
        {"graph", ledger_graph()},
        {"assistant", Ehos.AssistantFixtures.bytes([])},
        {"ei_export", Ehos.EiExportFixtures.export_bytes()}
      ])

    assert %{"deployment" => id, "state" => "activating"} = json_response(conn, 201)
    deployment = Ehos.Repo.get!(Ehos.Deployments.Deployment, id)
    assert {:exported, kept} = Ehos.EiExport.export_state(deployment)
    assert Ehos.EiExport.document(kept) == Ehos.EiExportFixtures.export_document()
  end

  @tag evidence: "D-EI"
  test "deploys with an export document it refuses, and pauses the export", c do
    refused = Ehos.EiExportFixtures.export_document(%{"application" => "orders"})

    conn =
      deploy(c, [
        {"manifest", File.read!(@v2)},
        {"ei_export", Ehos.EiExportFixtures.export_bytes(refused)}
      ])

    assert %{"deployment" => id, "state" => "activating"} = json_response(conn, 201)

    assert {:paused, ["export document: /application: is orders" <> _]} =
             Ehos.EiExport.export_state(Ehos.Repo.get!(Ehos.Deployments.Deployment, id))
  end

  @tag evidence: "D-EI"
  test "a preview takes the export document after its manifest, and does not read it", c do
    conn =
      deploy(
        c,
        [{"manifest", File.read!(@v2)}, {"ei_export", "not read"}],
        "/api/v1/deployments/preview"
      )

    assert %{"refusals" => []} = json_response(conn, 200)
  end

  # #2048: a preview reads the assistant document that follows its manifest, and says what deploying
  # it would open to an assistant, as the deployment's own check does.
  test "a preview reads the assistant document where a deployment does", c do
    flag = {"ledger.flag_entry", "command"}
    record = {"ledger.record_entry", "command"}
    opened = deploy(c, [{"manifest", File.read!(@v2)}, {"assistant", assistant([flag])}])
    assert %{"deployment" => _} = json_response(opened, 201)

    conn =
      deploy(
        c,
        [{"manifest", File.read!(@v2)}, {"assistant", assistant([flag, record])}],
        "/api/v1/deployments/preview"
      )

    assert %{
             "register" => %{"needed" => true, "held" => true},
             "diff" => %{"capabilities_opened" => ["ledger.record_entry"]},
             "refusals" => []
           } = json_response(conn, 200)

    # After the graph documents, which a preview reads past, as a deployment's body has it.
    conn =
      deploy(
        c,
        [
          {"manifest", File.read!(@v2)},
          {"graph", ledger_graph()},
          {"assistant", assistant([flag, record])}
        ],
        "/api/v1/deployments/preview"
      )

    assert %{"register" => %{"needed" => true}} = json_response(conn, 200)

    # A part after it is refused, as a deployment's is.
    conn =
      deploy(
        c,
        [
          {"manifest", File.read!(@v2)},
          {"assistant", assistant([flag])},
          {"graph", ledger_graph()}
        ],
        "/api/v1/deployments/preview"
      )

    assert %{"error" => "invalid"} = json_response(conn, 422)
  end

  # #2264: an empty list says that the preview read a document opening nothing; a preview of a
  # manifest alone, which reads none, leaves it out.
  test "a preview names capabilities_opened when it read an assistant document, an empty one too",
       c do
    flag = {"ledger.flag_entry", "command"}
    opened = deploy(c, [{"manifest", File.read!(@v2)}, {"assistant", assistant([flag])}])
    assert %{"deployment" => _} = json_response(opened, 201)

    conn =
      deploy(
        c,
        [{"manifest", File.read!(@v2)}, {"assistant", assistant([flag])}],
        "/api/v1/deployments/preview"
      )

    assert %{"diff" => %{"capabilities_opened" => []}} = json_response(conn, 200)

    conn = deploy(c, [{"manifest", File.read!(@v2)}], "/api/v1/deployments/preview")

    refute Map.has_key?(json_response(conn, 200)["diff"], "capabilities_opened")
  end

  defp assistant(capabilities), do: Ehos.AssistantFixtures.bytes(capabilities)

  # #2048's review: a preview reads an assistant document, so it holds a place as a deployment does.
  test "a preview waits while its caller reads another deployment's parts", c do
    {:ok, _owner} = Registry.register(EhosWeb.PartsReaders, "person:#{c.administrator.id}", nil)

    conn = deploy(c, [{"manifest", File.read!(@v2)}], "/api/v1/deployments/preview")

    assert %{"error" => "too_many_calls"} = json_response(conn, 429)
    assert [_seconds] = get_resp_header(conn, "retry-after")
  end

  # #785's review: the parts were read before the caller was authenticated.
  test "reads no part for a caller without a credential", c do
    large = String.duplicate(" ", 3 * Landscape.max_document_bytes())
    body = multipart([{"manifest", File.read!(@v2)}, {"graph", large}])

    conn = post_body(c, body, "/api/v1/deployments", :none)

    assert json_response(conn, 401) == %{
             "error" => "missing",
             "message" => "You are not signed in. Run `ehosctl login`."
           }

    # #785's review: the server would read up to 8 MB of what is left to keep the connection.
    assert get_resp_header(conn, "connection") == ["close"]

    assert nothing_deployed?()
  end

  # #786: the parts were read before EHOS asked whether the caller may deploy anywhere there. A
  # manifest past its limit tells which came first: read, it would be 413.
  @tag evidence: "#786"
  test "refuses, recorded, before reading a part, a caller who may deploy nowhere there", c do
    {:ok, %{token: token}} = ehos_credential(person_fixture())
    large = String.duplicate(" ", Ehos.Applications.max_manifest_bytes() + 1)

    for {path, action} <- [
          {"/api/v1/deployments", "deployment.deploy"},
          {"/api/v1/deployments/preview", "deployment.preview"}
        ] do
      conn = deploy(%{c | token: token}, [{"manifest", large}], path)

      assert %{"error" => "forbidden"} = json_response(conn, 403)
      # The body was not read to its end, so nothing more of it is read to keep the connection.
      assert get_resp_header(conn, "connection") == ["close"]

      assert [%Event{capability: "ehos.application.deploy", details: details}] =
               Repo.all(from e in Event, where: e.action == ^action and e.outcome == :refused)

      assert details == %{"environment" => c.target.name}
    end

    refute Repo.exists?(Deployment)
  end

  # #786's review: a missing parameter or an unknown environment, answered by the action, let any
  # credential make EHOS read the parts first.
  @tag evidence: "#786"
  test "answers a missing parameter or an unknown environment before reading a part", c do
    {:ok, %{token: token}} = ehos_credential(person_fixture())

    body =
      multipart([{"manifest", String.duplicate(" ", Ehos.Applications.max_manifest_bytes() + 1)}])

    for {path, query, status} <- [
          {"/api/v1/deployments", %{environment: "nowhere", image: @image}, 404},
          {"/api/v1/deployments", %{environment: c.target.name}, 422},
          {"/api/v1/deployments", %{image: @image}, 422},
          {"/api/v1/deployments/preview", %{environment: "nowhere"}, 404},
          {"/api/v1/deployments/preview", %{}, 422}
        ] do
      conn =
        c.conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> put_req_header("content-type", "multipart/form-data; boundary=#{@boundary}")
        |> post(path <> "?" <> URI.encode_query(query), body)

      assert json_response(conn, status), inspect({path, query})
      assert get_resp_header(conn, "connection") == ["close"]
    end

    # Neither answer is a decision, so neither is recorded, a preview's included.
    assert nothing_deployed?()
    refute Repo.exists?(from e in Event, where: e.action == "deployment.preview")
  end

  # A manifest part with content-disposition and `extra` headers more.
  defp part_with_headers(extra) do
    headers = Enum.map_join(1..extra//1, "", &"x-header-#{&1}: x\r\n")

    "--#{@boundary}\r\ncontent-disposition: form-data; name=\"manifest\"\r\n" <>
      headers <> "\r\n{}\r\n--#{@boundary}--\r\n"
  end
end
