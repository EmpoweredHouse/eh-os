defmodule Ehos.Cluster.LandscapeTest do
  # Stage 16's closing test (TESTING.md, "What closes each stage"; docs/plans/
  # stage-16-the-landscape-of-applications.md, step 8; #820): two applications deployed into one
  # environment with their domains' graph documents, by the released `ehosctl`, as a team's
  # pipeline deploys, are drawn as one landscape, the same in the console, through the API and with
  # `ehosctl landscape` (D-123, P-4):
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
  #    draws the earlier one's documents;
  # 6. the landscape page raises no violation of the console's content security policy, in a real
  #    browser that runs its scripts and the graph's code it imports (D-130).
  #
  # Both applications are copies of ehos-ledger's image under names of their own, as
  # rollout_test.exs runs it: the image reads only what it is given (D-56). Their documents are
  # eh-os-contract's `ledger` fixture with its names replaced, so each is a whole domain as a
  # pipeline writes it. The setup does each step in order and keeps what each reader was shown,
  # since 3 to 5 change what the environment holds; each test then asserts what it names. New
  # people every run; the environment `landscape` and the applications `orders` and `dispatch` are
  # kept and deployed again, as deployment_status_test.exs keeps `moves`: an environment of no
  # application cannot be removed once something is deployed there, and a new one each run would
  # gather applications on the `trial` database until it runs out of memory.
  #
  # What it needs, as test/cluster/ehosctl_test.exs does (Ehos.Ehosctl): EHOSCTL_RELEASE_TOKEN or
  # EHOSCTL_TEST_BINARY, ehos.localhost resolving to 127.0.0.1, and the pull credential
  # ehos-ledger's image needs. The browser and Playwright are installed into _build on the first
  # run (Ehos.HeadlessBrowser), which needs Node.js and the network once.
  #
  # Not async: three deployments roll out, and one waits out its progress deadline. Nothing it
  # prints holds a credential or a password: a failure message reaches CI's log.
  use Ehos.ClusterCase, async: false

  import Ehos.Ehosctl
  import Ehos.HeadlessBrowser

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

    # The same each run (see above): each run's deployments supersede the last run's.
    publisher = "orders"
    subscriber = "dispatch"
    environment = "landscape"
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

    browser = start!()

    pages = %{
      deployer: sign_in!(browser, people["deployer"]),
      reader: sign_in!(browser, people["reader"])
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
             ]),
           console: console_landscape!(pages[who], environment)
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
      environment: environment,
      pages: pages,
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

    # The console draws the same.
    assert Enum.sort(shown.console.drawn) == Enum.sort([publisher, subscriber])
    assert "publication:#{wire}" in shown.console.publications
    assert {"publication:#{wire}", :subscribed_by} in shown.console.relations
    assert {"publication:#{wire}", :publishes} in shown.console.relations
  end

  @tag evidence: "P-4"
  test "the console, the API and ehosctl show each reader the same landscape",
       %{both: both} do
    for {who, shown} <- both do
      assert shown.ehosctl == shown.api,
             "ehosctl landscape --json differs from the API for the #{who}"

      picture = picture(shown.api["landscape"])

      assert Enum.sort(shown.console.drawn) == Enum.sort(picture.applications),
             "the console draws other applications than the API names for the #{who}"

      assert Enum.sort(shown.console.publications) ==
               picture.wires |> Map.keys() |> Enum.map(&"publication:#{&1}") |> Enum.sort(),
             "the console draws other names than the API's for the #{who}"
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

    assert shown.console.drawn == [subscriber]
    assert "publication:#{wire}" in shown.console.publications
    refute shown.console.beside =~ publisher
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

  @tag evidence: "D-130"
  test "the landscape page raises no violation of the console's content security policy",
       %{pages: pages, both: both} do
    for {who, page} <- pages do
      assert both[who].console.violations == [],
             "the #{who}'s landscape raised #{inspect(both[who].console.violations)}"

      # The recorder runs on that page: an inline script, which the policy refuses, is recorded,
      # and does not run.
      assert {[%{"directive" => "script-src-elem", "blocked" => "inline"}], false} =
               refused_inline!(page)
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
  # `month_opened`, to another domain's.
  defp subscribed(name, publisher) do
    document(name, %{
      "ledger.month.booked.v1" => "#{name}.month.booked.v1",
      subscription("month_opened") => "#{publisher}.month.booked.v1"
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

  # What the console's page draws once its socket is connected and the graph's code has drawn.
  defp console_landscape!(page, environment) do
    path = "/environments/#{environment}/landscape"
    assert visit!(page, path) == path
    await!(page, "#landscape-canvas .ehg-card", "the landscape's canvas")

    # Both ends of each relation in one read, so a redraw between two reads cannot pair them wrong.
    pairs =
      evaluate!(page, """
      Array.from(document.querySelectorAll("#landscape-canvas .ehg-relation"),
        (e) => [e.getAttribute("data-from"), e.getAttribute("data-to")])
      """)

    relations =
      for [from, to] <- pairs do
        if String.starts_with?(from, "publication:"),
          do: {from, :subscribed_by},
          else: {to, :publishes}
      end

    %{
      drawn:
        page
        |> attributes!("#landscape-drawn a[id^='landscape-application-']", "id")
        |> Enum.map(&String.replace_prefix(&1, "landscape-application-", "")),
      publications:
        page
        |> attributes!("#landscape-canvas .ehg-card[data-kind='publication']", "data-ehg-node")
        |> Enum.uniq(),
      relations: relations,
      beside: page |> texts!("#landscape-beside") |> Enum.join("\n"),
      violations: violations!(page)
    }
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
