defmodule Ehos.Cluster.LandscapeTest do
  # Stage 16's closing test (TESTING.md, "What closes each stage"; docs/plans/
  # stage-16-the-landscape-of-applications.md, step 8; #820): two applications deployed into one
  # environment with their domains' graph documents, by the released `ehosctl`, as a team's
  # pipeline deploys, are taken, kept and joined into one landscape, the same through the API and
  # with `ehosctl landscape` (D-123, P-4):
  #
  # 1. one publishes a name the other subscribes to, and the landscape draws both boxes and the
  #    arrow between them;
  # 2. a reader bound on the subscriber alone sees its box, and the publisher only as the beginning
  #    of the name it subscribes to;
  # 3. a deployment carrying a document published under another application's name is refused,
  #    through the API and through `ehosctl`, recorded, and keeps nothing (FM-21);
  # 4. a deployment carrying a document of a later version of the format is kept, and its
  #    application is named beside the picture with that version;
  # 5. while a later deployment of the subscriber rolls out, and after it fails, the landscape
  #    draws the earlier one's documents.
  #
  # The console's page, which draws the same landscape once its socket connects, and its content
  # security policy are checked by hand in a browser (TESTING.md; D-130, rejected).
  #
  # Both applications are copies of ehos-ledger's image under names of their own, as
  # rollout_test.exs runs it: the image reads only what it is given (D-56). Their documents are
  # eh-os-contract's `ledger` fixture with its names replaced, so each is a whole domain as a
  # pipeline writes it. The setup does each step in order and keeps what each reader was shown,
  # since 3 to 5 change what the environment holds; each test then asserts what it names. New
  # people and a new environment, `landscape-<run>`, every run; the applications `orders` and
  # `dispatch` are kept and registered again. The environment is removed when the run is done,
  # which takes it down whole (D-133), so its copies stop holding the `trial` database's
  # connections; one a dead run left expires.
  #
  # What it needs, as test/cluster/ehosctl_test.exs does (Ehos.Ehosctl): EHOSCTL_RELEASE_TOKEN or
  # EHOSCTL_TEST_BINARY, ehos.localhost resolving to 127.0.0.1, and the pull credential
  # ehos-ledger's image needs.
  #
  # Not async: three deployments roll out, and one waits out its progress deadline. Nothing it
  # prints holds a credential or a password: a failure message reaches CI's log.
  use Ehos.ClusterCase, async: false

  import Ehos.Ehosctl

  alias Ehos.AuthorityFixtures
  alias Ehos.Dev.Cluster
  alias Ehos.GraphDocumentFixtures

  @moduletag timeout: :timer.minutes(40)

  @script "test/support/cluster/landscape.exs"
  @marker "LANDSCAPE"
  @image Ehos.FirstDeployment.image()
  @manifest Ehos.FirstDeployment.manifest()

  # What ehosctl's exit code says of a request EHOS refuses as invalid, a broken document's
  # included (Ehosctl.Output, Ehosctl.Refusal).
  @invalid 2

  # A boundary that no manifest or document holds.
  @boundary "ehos-landscape-test-boundary"

  setup_all do
    require_pull_credential!(@image)

    case :inet.getaddr(String.to_charlist(Cluster.host()), :inet) do
      {:ok, {127, 0, 0, 1}} -> :ok
      other -> flunk("#{Cluster.host()} resolves to #{inspect(other)}, not 127.0.0.1")
    end

    # In the repository rather than a shared temporary directory, the user's alone, as ehosctl
    # asks of where it keeps a sign-in; removed with the sign-ins in it.
    root = Path.expand("_build/cluster-tests/landscape-#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    File.chmod!(root, 0o700)
    on_exit(fn -> File.rm_rf!(root) end)

    suffix =
      (System.system_time(:second) - 1_790_000_000) |> Integer.to_string(36) |> String.downcase()

    # The applications the same each run, the environment its own (see above).
    publisher = "orders"
    subscriber = "dispatch"
    environment = "landscape-#{suffix}"
    on_exit(fn -> remove_environment(environment) end)
    wire = "#{publisher}.month.booked.v1"

    files = fn name, bytes ->
      path = Path.join(root, name)
      File.write!(path, bytes)
      path
    end

    manifest = %{
      publisher => files.("#{publisher}.json", manifest(publisher)),
      subscriber => files.("#{subscriber}.json", manifest(subscriber))
    }

    documents = %{
      publisher: files.("publisher.graph.json", published(publisher)),
      subscriber: files.("subscriber.graph.json", subscribed(subscriber, publisher)),
      foreign: files.("foreign.graph.json", published(publisher)),
      later: files.("later.graph.json", later(published(publisher), 2)),
      moved: files.("moved.graph.json", subscribed(subscriber, "nobody"))
    }

    people =
      governance_eval!(@script, @marker,
        action: "setup",
        run: suffix,
        environment: environment,
        manifests: [File.read!(manifest[publisher]), File.read!(manifest[subscriber])]
      )

    binary = binary!(root)
    url = "https://#{Cluster.host()}"
    deployer = terminal!(root, "deployer", binary)
    reader = terminal!(root, "reader", binary)
    login!(deployer, url, people["deployer"])
    login!(reader, url, people["reader"])

    deploy = fn application, manifest_file, graphs, flags ->
      args =
        [
          "deploy",
          application,
          "--env",
          environment,
          "--image",
          @image,
          "--manifest",
          manifest_file
        ] ++
          Enum.flat_map(graphs, &["--graph", &1]) ++ flags

      json!(deployer, args)
    end

    # 1. Both applications, each with its domain's document, rolled out side by side: ehosctl
    # waits for nothing, and each is awaited below.
    first =
      for {application, document} <- [
            {publisher, documents.publisher},
            {subscriber, documents.subscriber}
          ] do
        deployed = deploy.(application, manifest[application], [document], ["--no-wait"])
        {application, deployed}
      end

    for {_application, deployed} <- first,
        do: await_deployment(%{"id" => deployed["deployment"]}, "active", 600)

    tokens = %{
      deployer: credential!(people["deployer"]),
      reader: credential!(people["reader"])
    }

    shown = fn ->
      for who <- [:deployer, :reader], into: %{} do
        {who,
         %{
           api: api_landscape!(tokens[who], environment),
           ehosctl:
             json!(if(who == :deployer, do: deployer, else: reader), [
               "landscape",
               "--env",
               environment
             ])
         }}
      end
    end

    both = shown.()

    # 3. A document under another application's name, through the API and through ehosctl.
    before_refusals = kept!(environment, people["deployer"])

    api_refusal =
      deploy_over_api!(tokens.deployer, environment, File.read!(manifest[subscriber]), [
        File.read!(documents.foreign)
      ])

    ehosctl_refusal =
      run(deployer, [
        "deploy",
        subscriber,
        "--env",
        environment,
        "--image",
        @image,
        "--manifest",
        manifest[subscriber],
        "--graph",
        documents.foreign,
        "--json"
      ])

    after_refusals = kept!(environment, people["deployer"])

    # 4. The publisher again, with its document and one of a later version of the format.
    again =
      deploy.(publisher, manifest[publisher], [documents.publisher, documents.later], [
        "--no-wait"
      ])

    await_deployment(%{"id" => again["deployment"]}, "active", 600)
    later_shown = api_landscape!(tokens.deployer, environment)

    # 5. The subscriber again, with a readiness its server never answers and a document that no
    # longer subscribes to the publisher's name: neither may reach the picture.
    never_ready =
      files.("#{subscriber}.never-ready.json", never_ready(File.read!(manifest[subscriber])))

    # Not waited for: ehosctl would wait for the outcome, and exit 1 when it is a failure.
    stalled = deploy.(subscriber, never_ready, [documents.moved], ["--no-wait"])

    rolling = %{
      state: deployment_state(stalled),
      shown: api_landscape!(tokens.deployer, environment)
    }

    await_deployment(%{"id" => stalled["deployment"]}, "failed", 600)

    failed = %{
      state: deployment_state(stalled),
      shown: api_landscape!(tokens.deployer, environment)
    }

    %{
      publisher: publisher,
      subscriber: subscriber,
      wire: wire,
      both: both,
      refusal: %{
        api: api_refusal,
        ehosctl: ehosctl_refusal,
        before: before_refusals,
        after: after_refusals
      },
      later: later_shown,
      rolling: rolling,
      failed: failed
    }
  end

  @tag evidence: "D-123"
  test "two applications deployed with their documents are drawn as two boxes and the arrow between them",
       %{both: %{deployer: shown}, publisher: publisher, subscriber: subscriber, wire: wire} do
    picture = picture(shown.api["landscape"])

    assert Enum.sort(picture.applications) == Enum.sort([publisher, subscriber])

    assert picture.wires[wire] == %{
             publishers: [publisher],
             subscribers: [subscriber],
             outside: false
           }

    assert shown.api["beside"]["no_documents"] == []
    assert shown.api["beside"]["no_active_deployment"] == []
  end

  @tag evidence: "P-4"
  test "the API and ehosctl show each reader the same landscape",
       %{both: both} do
    for {who, shown} <- both do
      # D-134 (#890): the API names the deployment each box is drawn from, which the released
      # ehosctl does not print yet (EmpoweredHouse/ehos-tools#403).
      assert shown.ehosctl == Map.delete(shown.api, "deployments"),
             "ehosctl landscape --json differs from the API for the #{who}"

      drawn =
        for %{"application" => application} <- shown.api["landscape"]["nodes"]["domain"],
            uniq: true,
            do: application

      assert shown.api["deployments"] |> Map.keys() |> Enum.sort() == Enum.sort(drawn)
    end
  end

  @tag evidence: "D-123"
  test "a reader bound on the subscriber alone sees its box, and the publisher only in the name it subscribes to",
       %{both: %{reader: shown}, publisher: publisher, subscriber: subscriber, wire: wire} do
    picture = picture(shown.api["landscape"])

    assert picture.applications == [subscriber]
    assert picture.wires[wire] == %{publishers: [], subscribers: [subscriber], outside: true}

    # Nothing else names the publisher: not a box, a contract, or a line beside the picture.
    refute Jason.encode!(shown.api["beside"]) =~ publisher

    for node <-
          shown.api["landscape"]["nodes"]["domain"] ++ shown.api["landscape"]["nodes"]["contract"] do
      refute Jason.encode!(node) =~ publisher, "the reader is shown #{publisher} in #{node["id"]}"
    end
  end

  @tag evidence: "FM-21"
  test "a document published under another application's name is refused through the API and ehosctl, recorded, and keeps nothing",
       %{refusal: refusal, publisher: publisher, subscriber: subscriber} do
    reason =
      ~s(graph document 1: the domain "#{publisher}" publishes "#{publisher}.month.booked.v1", ) <>
        ~s(and only the domain named as the application, "#{subscriber}", may)

    assert {422, %{"error" => "invalid", "reasons" => reasons}} = refusal.api
    assert reason in reasons

    {status, output} = refusal.ehosctl
    assert status == @invalid, "ehosctl deploy exited #{status}:\n#{shown(output)}"
    assert %{"error" => %{"kind" => "invalid", "message" => message}} = json(output)
    assert ("  - " <> reason) in String.split(message, "\n")

    # Two more refusals recorded for the deployer, each with the reason, and nothing kept.
    new = Enum.drop(refusal.after["refused"], length(refusal.before["refused"]))
    assert length(new) == 2

    for event <- new do
      assert event["reason"] == "invalid"
      assert event["capability"] == "ehos.application.deploy"
      assert reason in event["details"]["refusals"]
    end

    assert refusal.after["deployments"] == refusal.before["deployments"]
    assert refusal.after["graph_documents"] == refusal.before["graph_documents"]
  end

  @tag evidence: "D-123"
  test "a document of a later version of the format is kept, and its application is named beside the picture",
       %{later: shown, publisher: publisher, subscriber: subscriber, wire: wire} do
    assert %{"application" => publisher, "versions" => [2]} in shown["beside"]["unread_versions"]

    # Its version 1 is drawn as before.
    picture = picture(shown["landscape"])

    assert picture.wires[wire] == %{
             publishers: [publisher],
             subscribers: [subscriber],
             outside: false
           }
  end

  @tag evidence: "D-123"
  test "while a later deployment rolls out and after it fails, the earlier one's documents are drawn",
       %{
         rolling: rolling,
         failed: failed,
         publisher: publisher,
         subscriber: subscriber,
         wire: wire
       } do
    assert rolling.state in ["pending", "activating"]
    assert failed.state == "failed"

    for shown <- [rolling.shown, failed.shown] do
      picture = picture(shown["landscape"])

      assert picture.wires[wire] == %{
               publishers: [publisher],
               subscribers: [subscriber],
               outside: false
             }

      refute Map.keys(picture.wires) |> Enum.any?(&String.starts_with?(&1, "nobody."))
    end
  end

  # The manifest of ledger, under `name`.
  defp manifest(name),
    do:
      @manifest
      |> File.read!()
      |> Jason.decode!()
      |> AuthorityFixtures.rename_manifest_v2(name)
      |> Jason.encode!()

  defp never_ready(manifest),
    do:
      manifest
      |> Jason.decode!()
      |> put_in(["health", "ready"], "/health/never-ready")
      |> Jason.encode!()

  # eh-os-contract's `ledger` document as the domain `name` writes it, publishing
  # `<name>.month.booked.v1`.
  defp published(name),
    do: document(name, %{"ledger.month.booked.v1" => "#{name}.month.booked.v1"})

  # The same, as `name`, subscribing to `publisher`'s name where the fixture subscribes, as
  # `invoice_issued`, to another domain's.
  defp subscribed(name, publisher) do
    document(name, %{
      "ledger.month.booked.v1" => "#{name}.month.booked.v1",
      subscription("invoice_issued") => "#{publisher}.month.booked.v1"
    })
  end

  # The name the fixture subscribes to as `as`.
  defp subscription(as) do
    fixture = "ledger" |> GraphDocumentFixtures.graph_fixture() |> Jason.decode!()
    %{"from" => id} = Enum.find(fixture["relations"]["subscribed_by"], &(&1["as"] == as))
    Enum.find(fixture["nodes"]["publication"], &(&1["id"] == id))["name"]
  end

  defp later(bytes, version),
    do:
      bytes
      |> Jason.decode!()
      |> Map.put("schema", "eh_os_contract.graph.v#{version}")
      |> Jason.encode!()

  defp document(name, names) do
    "ledger"
    |> GraphDocumentFixtures.graph_fixture()
    |> Jason.decode!()
    |> renamed(names)
    |> Map.put("name", name)
    |> Jason.encode!()
  end

  defp renamed(map, names) when is_map(map),
    do: Map.new(map, fn {k, v} -> {k, renamed(v, names)} end)

  defp renamed(list, names) when is_list(list), do: Enum.map(list, &renamed(&1, names))

  defp renamed(string, names) when is_binary(string),
    do: Enum.reduce(names, string, fn {from, to}, s -> String.replace(s, from, to) end)

  defp renamed(other, _names), do: other

  # What a joined landscape draws: the applications with a box, and each name on the wire with who
  # publishes and who subscribes, and whether nobody drawn publishes it.
  defp picture(landscape) do
    nodes = landscape["nodes"]
    box = Map.new(nodes["domain"], &{&1["id"], &1["application"]})
    owner = Map.new(nodes["contract"], &{&1["id"], box[&1["in"]]})

    wires =
      Map.new(nodes["publication"], fn publication ->
        id = publication["id"]

        {publication["name"],
         %{
           publishers:
             for(r <- landscape["relations"]["publishes"], r["to"] == id, do: owner[r["from"]]),
           subscribers:
             for(
               r <- landscape["relations"]["subscribed_by"],
               r["from"] == id,
               do: owner[r["to"]]
             ),
           outside: publication["outside"] == true
         }}
      end)

    %{applications: nodes["domain"] |> Enum.map(& &1["application"]) |> Enum.uniq(), wires: wires}
  end

  defp api_landscape!(token, environment) do
    case request("/api/v1/environments/#{environment}/landscape",
           headers: [{"authorization", "Bearer #{token}"}]
         ) do
      {:ok, %{status: 200, body: body}} ->
        body

      {:ok, %{status: status}} ->
        flunk("the landscape's route answered #{status}")

      {:error, error} ->
        flunk("the landscape's route did not answer: #{Exception.message(error)}")
    end
  end

  defp deploy_over_api!(token, environment, manifest, documents) do
    body =
      Enum.map_join([{"manifest", manifest} | Enum.map(documents, &{"graph", &1})], fn {name,
                                                                                        bytes} ->
        "--#{@boundary}\r\ncontent-disposition: form-data; name=\"#{name}\"\r\n" <>
          "content-type: application/json\r\n\r\n#{bytes}\r\n"
      end) <> "--#{@boundary}--\r\n"

    query = URI.encode_query(environment: environment, image: @image)

    # Sent once: a retried POST would be refused and recorded twice.
    case request("/api/v1/deployments?" <> query,
           method: :post,
           retry: false,
           receive_timeout: 60_000,
           body: body,
           headers: [
             {"authorization", "Bearer #{token}"},
             {"content-type", "multipart/form-data; boundary=#{@boundary}"}
           ]
         ) do
      {:ok, %{status: status, body: body}} ->
        {status, body}

      {:error, error} ->
        flunk("the deployments route did not answer: #{Exception.message(error)}")
    end
  end

  defp credential!(person) do
    %{"token" => token} =
      governance_eval!(@script, @marker, action: "credential", person_id: person["id"])

    token
  end

  defp kept!(environment, person),
    do:
      governance_eval!(@script, @marker,
        action: "kept",
        environment: environment,
        person_id: person["id"]
      )

  defp deployment_state(deployed) do
    %{"state" => state} =
      deployment_states([%{"id" => deployed["deployment"]}])[deployed["deployment"]]

    state
  end
end
