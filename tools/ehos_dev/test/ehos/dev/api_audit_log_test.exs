defmodule Ehos.Dev.ApiAuditLogTest do
  # D-264: the API server's audit log, from real requests to the file EHOS's collector reads, and
  # through the chart's own pipeline. A container of the k3s release the servers run has the policy,
  # the flags and the file of the rendered first-boot document; then the pinned collector reads the
  # same volume as its pod does.
  #
  # It needs Docker, so it is excluded from `mix test` and runs in CI with server_logs_test.exs:
  #
  #     cd tools/ehos_dev && mix test --only server_logs
  use ExUnit.Case, async: false

  import Ehos.Dev.ServerCollector,
    only: [await!: 2, collect!: 4, collect!: 5, docker: 1, docker!: 1, sh!: 2]

  alias Ehos.Dev.CloudInit
  alias EhosPlatform.K3d.Definition

  @moduletag :server_logs
  @moduletag evidence: "D-264"
  @moduletag timeout: :timer.minutes(8)

  @policy "/etc/rancher/k3s/ehos-audit-policy.yaml"
  @log "/var/log/ehos-apiserver/audit.log"

  # What the API server is asked. Every word that must not leave the server starts with `leak`, and
  # one that must not even be in its file, a Secret's value, with `leak-secret`. Each refusal of a
  # Secret is one whose answer can quote the value.
  @requests ~S"""
  k() { kubectl "$@" || true; }
  b64() { printf %s "$1" | base64; }
  k create secret generic s1 --from-literal=k=leak-secret-create
  k create secret generic s1 --from-literal=k=leak-secret-again
  k patch secret s1 --type=merge -p "{\"data\":{\"k\":\"$(b64 leak-secret-patch)\"}}"
  k patch secret s1 --type=merge -p '{"data":{"k":"leak-secret-not-base64"}}'
  k patch secret s1 --type=merge -p '{"data":{"k":["leak-secret-type"]}}'
  k patch secret s1 --type=merge -p '{"data":"leak-secret-no-map"}'
  k patch secret s1 --type=json -p '[{"op":"test","path":"/data/k","value":"leak-secret-json"}]'
  k patch secret s1 --type=merge -p '{"type":"leak-secret-immutable"}'
  k patch secret s1 --type=merge -p '{"leak-secret-unknown":"leak-secret-field"}' --validate=strict
  k get secret s1 -o json >/tmp/s1.json
  sed "s/\"k\": \".*\"/\"k\": \"$(b64 leak-secret-update)\"/" /tmp/s1.json | k replace -f -
  sed 's/"k": ".*"/"k": "leak-secret-update-refused"/' /tmp/s1.json | k replace --validate=false -f -
  printf 'apiVersion: v1\nkind: Secret\nmetadata: {name: s2}\nstringData: {k: leak-secret-apply}\n' >/tmp/s2.yaml
  k apply -f /tmp/s2.yaml
  k apply --server-side --force-conflicts -f /tmp/s2.yaml
  printf 'apiVersion: v1\nkind: Secret\nmetadata: {name: s2}\nstringData: {k: [leak-secret-apply-type]}\n' >/tmp/s3.yaml
  k apply --validate=false -f /tmp/s3.yaml
  k apply --server-side --validate=false -f /tmp/s3.yaml
  k get --raw '/api/v1/namespaces/default/pods/p1/exec?command=%2Fbin%2Fecho&command=leak-argument&stdout=true'
  k get --raw '/api/v1/namespaces/default/pods/p2/exec?command=sh%20leak-one-word&stdout=true'
  k get --raw '/api/v1/namespaces/default/pods/p3/exec?container=c&command=env%3Dleak-variable&stdout=true'
  k get --raw '/api/v1/namespaces/default/services/s:80/proxy/leak-path/exec?command=leak-proxied'
  k get --raw '/api/v1/namespaces/default/configmaps?labelSelector=leak%3Dleak-query'
  k create configmap written --from-literal=k=leak-body
  k create configmap written --from-literal=k=leak-body
  k patch configmap written --type=merge -p '{"data":{"k":["leak-refusal"]}}'
  k create clusterrolebinding of-a-person --clusterrole=view --user=someone
  k get configmap written --as=somebody-else
  k create serviceaccount workload
  T=$(kubectl create token workload)
  printf %s "$T" >/token
  # Without the admin file, whose certificate would be used before the token.
  w() { kubectl --kubeconfig=/dev/null --server=https://127.0.0.1:6443 --insecure-skip-tls-verify --token="$T" "$@" || true; }
  w create configmap by-a-workload
  w get configmaps
  T=leak-unknown-token
  w create configmap by-nobody
  """

  # Lines the API server does not write, which the collector must still not pass on, and the
  # database operator's conflict, which it drops.
  @crafted [
    ~s({"kind":"Event","auditID":"leak-cut-short),
    ~s({"note":"leak-another-object"}),
    ~s({"auditID":"a-1","verb":{"nested":"leak-verb"},"requestURI":"/x"}),
    ~s({"auditID":"a-2","verb":"get","requestURI":"/api/v1/nodes/n/pr%6Fxy/leak-encoded","user":"leak-user","objectRef":{"resource":"nodes","name":"n","subresource":"proxy"},"later":"leak-field"}),
    # Its other conflicts stay.
    ~s({"auditID":"a-3","verb":"update","requestURI":"/x","user":{"username":"system:serviceaccount:cnpg-system:cnpg"},"objectRef":{"resource":"clusters","namespace":"data","name":"c"},"responseStatus":{"code":409}}),
    # The word proxy in a name is not the way into the pod.
    ~s({"auditID":"a-4","verb":"get","requestURI":"/api/v1/namespaces/proxy/pods/proxy-demo/proxy/leak-path?leak-query","objectRef":{"resource":"pods","namespace":"proxy","name":"proxy-demo","subresource":"proxy"}}),
    # An attach joins a program that runs, and the server ignores a command.
    ~s({"auditID":"a-5","verb":"get","requestURI":"/api/v1/namespaces/default/pods/p/attach?command=leak-ignored","objectRef":{"resource":"pods","namespace":"default","name":"p","subresource":"attach"}})
  ]

  @conflict ~s({"auditID":"dropped","verb":"create","requestURI":"/x","objectRef":{"resource":"rolebindings"},"user":{"username":"system:serviceaccount:cnpg-system:cnpg"},"responseStatus":{"code":409}})

  setup_all do
    id = "ehos-api-audit-#{System.unique_integer([:positive])}-#{System.os_time(:second)}"
    dir = Path.join(System.tmp_dir!(), id)
    File.mkdir_p!(dir)

    on_exit(fn ->
      docker(["rm", "-f", "-v", id, "#{id}-collector"])
      docker(["volume", "rm", "-f", id])
      File.rm_rf!(dir)
    end)

    start_server!(id, dir)
    send_requests!(id, dir)
    send_raw_requests!(id)
    rotate!(id)
    modes = sh!(id, "stat -c '%n %a %u:%g' /var/log/ehos-apiserver/*")

    # The API server writes nothing more, so the number of lines holds.
    docker!(["stop", "--time", "20", id])
    server_file = volume!(id, "cat /var/log/ehos-apiserver/*")

    File.write!(
      Path.join(dir, "crafted.log"),
      Enum.map_join(@crafted ++ [@conflict], &(&1 <> "\n"))
    )

    docker!([
      "cp",
      Path.join(dir, "crafted.log"),
      "#{id}:/var/log/ehos-apiserver/audit-crafted.log"
    ])

    volume!(id, "chmod 0640 /var/log/ehos-apiserver/audit-crafted.log")
    volume!(id, "chown 0:0 /var/log/ehos-apiserver/audit-crafted.log")

    events = server_file |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)

    %{
      server_file: server_file,
      events: events,
      modes: modes,
      records: collect!(id, dir, "logs/apiserver", length(events) + length(@crafted))
    }
  end

  test "no value of a Secret is in the server's file, whatever the API server answered",
       %{server_file: file, events: events} do
    refute file =~ "leak-secret"

    for value <- ~w(create patch update apply) do
      refute file =~ Base.encode64("leak-secret-#{value}")
    end

    # The changes themselves are there, so their absence is not what the test saw.
    changes =
      for %{"objectRef" => %{"resource" => "secrets"}} = event <- events,
          event["verb"] in ~w(create update patch),
          event["user"]["username"] == "system:admin",
          do: event

    assert length(changes) >= 14
    assert changes |> Enum.map(& &1["stage"]) |> Enum.uniq() == ["RequestReceived"]
    refute Enum.any?(changes, &Map.has_key?(&1, "responseStatus"))
  end

  test "a rotation keeps the files readable by the group root", %{modes: modes} do
    files = String.split(modes, "\n", trim: true)
    assert length(files) >= 2
    assert Enum.all?(files, &String.ends_with?(&1, " 640 0:0"))
  end

  test "the chart's collector passes on each line once, and nothing a person sent",
       %{records: records, events: events} do
    ids = records |> Enum.map(& &1.attributes["audit_id"]) |> Enum.reject(&is_nil/1)

    # The rotated file's lines and the current one's, with the crafted one that is an event.
    assert Enum.sort(ids) == Enum.sort(~w(a-2 a-3 a-4 a-5) ++ Enum.map(events, & &1["auditID"]))

    leaked = Enum.filter(records, &(&1 |> Jason.encode!() |> String.contains?("leak")))
    assert leaked == []
  end

  test "each line says who did what to which object, and how it ended", %{records: records} do
    texts = Enum.map(records, & &1.body)

    assert "system:admin create secrets default" in texts
    assert "system:admin get secrets default/s1 200" in texts
    assert "system:admin create configmaps default/written 201" in texts
    assert "system:admin create configmaps default/written 409" in texts
    assert "system:admin create clusterrolebindings of-a-person 201" in texts

    # A refused change is recorded; its reads of anything but Secrets are not.
    assert "system:serviceaccount:default:workload create configmaps default 403" in texts
    refute Enum.any?(texts, &(&1 =~ "workload list configmaps"))

    # The program without its arguments, cut at the first character that no plain path has.
    assert Enum.any?(texts, &(&1 =~ ~r"^system:admin get pods/exec default/p1 /bin/echo \d+$"))
    assert Enum.any?(texts, &(&1 =~ ~r"^system:admin get pods/exec default/p2 sh \d+$"))
    assert Enum.any?(texts, &(&1 =~ ~r"^system:admin get pods/exec default/p3 env \d+$"))

    assert "system:serviceaccount:cnpg-system:cnpg update clusters data/c 409" in texts
    assert "(no user) get pods/attach default/p" in texts

    paths = Map.new(records, &{&1.attributes["audit_id"], &1.attributes["path"]})
    assert paths["a-4"] == "/api/v1/namespaces/proxy/pods/proxy-demo/proxy"

    # No program where the query is written so that an argument could pass for it.
    for pod <- ~w(p4 p5 p6 p10 p11 p12 p13) do
      assert "system:serviceaccount:default:workload get pods/exec default/#{pod} 403" in texts
    end

    # A line of over 1 MiB is read whole.
    assert "system:serviceaccount:default:workload get pods/exec default/p8 id 403" in texts

    # A write to a namespace's state, which can change its labels.
    assert "system:serviceaccount:default:workload patch namespaces/status default/default 403" in texts

    assert "system:serviceaccount:default:workload patch pods/status default/p9 403" in texts

    # A token nobody knows is nobody's, also where it asks for a Secret.
    assert "(no user) create configmaps default 401" in texts
    assert "(no user) get secrets default/by-nobody 401" in texts
  end

  test "a client that names many addresses hides no other field", %{records: records} do
    assert %{attributes: attributes} =
             Enum.find(records, &(&1.attributes["object.name"] == "p7"))

    assert %{
             "code" => 403,
             "path" => _path,
             "client" => "raw",
             "access.decision" => "forbid",
             "source_addresses.0" => "::",
             "source_addresses.15" => last
           } = attributes

    # The last is the connection's own, which the client does not choose.
    refute last in ["::", "::1"]
    refute Map.has_key?(attributes, "source_addresses.16")
  end

  test "a record has the fields of the list, each with its event's value, and no other",
       %{records: records, events: events} do
    fields =
      records
      |> Enum.flat_map(&Map.keys(&1.attributes))
      |> Enum.map(&String.replace(&1, ~r/\.\d+$/, ""))
      |> Enum.uniq()
      |> Enum.sort()

    assert fields ==
             ~w(access.decision access.reason audit_id client code ehos.unparsed
                        impersonated.name object.group object.name object.namespace object.resource
                        object.subresource path program reason source_addresses stage user.groups
                        user.key_id user.name verb)

    event =
      Enum.find(events, &(&1["objectRef"]["name"] == "of-a-person" and &1["verb"] == "create"))

    record = Enum.find(records, &(&1.attributes["audit_id"] == event["auditID"]))
    {:ok, written, 0} = DateTime.from_iso8601(event["stageTimestamp"])
    [key_id] = event["user"]["extra"]["authentication.kubernetes.io/credential-id"]

    assert DateTime.compare(record.time, written) == :eq

    assert %{
             "stage" => "ResponseComplete",
             "verb" => "create",
             "user.name" => "system:admin",
             "user.groups.0" => "system:masters",
             "user.key_id.0" => ^key_id,
             "object.group" => "rbac.authorization.k8s.io",
             "object.resource" => "clusterrolebindings",
             "object.name" => "of-a-person",
             "path" => "/apis/rbac.authorization.k8s.io/v1/clusterrolebindings",
             "access.decision" => "allow"
           } = record.attributes

    assert record.attributes["client"] == event["userAgent"]
    assert record.attributes["source_addresses.0"] == hd(event["sourceIPs"])

    assert Enum.any?(records, &(&1.attributes["impersonated.name"] == "somebody-else"))

    assert Enum.any?(
             records,
             &(&1.attributes["path"] == "/api/v1/namespaces/default/services/s:80/proxy")
           )

    for record <- records do
      assert record.resource == %{"ehos.source" => "security", "k8s.node.name" => "node-1"}
    end
  end

  test "a line that is no event loses its text and says so", %{records: records} do
    unparsed = Enum.filter(records, & &1.attributes["ehos.unparsed"])
    assert length(unparsed) == 3
    assert Enum.all?(unparsed, &(&1.body in [nil, ""]))
  end

  # Whoever reaches the API server can have it write these, all but the groups with no credential, so
  # the collector must read full files of each within its pod's memory, if slowly on a small machine:
  # a long name, which is in the line more than once, many addresses, a URL of characters that JSON
  # escapes, and many impersonated groups.
  for {kind, files, count} <- [
        {:name, 24, 5},
        {:addresses, 24, 6},
        {:escaped, 24, 1},
        {:groups, 6, 55}
      ] do
    @tag :tmp_dir
    @tag kind: kind, files: files, count: count
    test "files full of long lines do not take the collector's memory: #{kind}", context do
      assert_flood_read(context.kind, context.files, context.count, context.tmp_dir)
    end
  end

  defp assert_flood_read(kind, number, count, dir) do
    id = "ehos-audit-flood-#{System.unique_integer([:positive])}-#{System.os_time(:second)}"
    files = Path.join(dir, "files")
    File.mkdir_p!(files)

    on_exit(fn ->
      docker(["rm", "-f", "-v", "#{id}-collector"])
      docker(["volume", "rm", "-f", id])
    end)

    event = flood_event(kind)

    ids =
      for file <- 1..number do
        ids = Enum.map(1..count, &"#{file}-#{&1}")
        File.write!(Path.join(files, "audit-#{file}.log"), Enum.map(ids, &flood_line(event, &1)))
        ids
      end

    File.write!(Path.join(files, "audit.log"), flood_line(%{"requestURI" => "/after"}, "after"))
    image = Definition.image(Definition.k3s())

    docker!(
      ~w(run --rm --volume #{id}:/var/log --volume #{files}:/files:ro --entrypoint cp) ++
        [image, "-r", "/files", "/var/log/ehos-apiserver"]
    )

    expected = Enum.sort(["after" | List.flatten(ids)])
    records = collect!(id, dir, "logs/apiserver", length(expected), 120)
    assert records |> Enum.map(& &1.attributes["audit_id"]) |> Enum.sort() == expected
  end

  defp flood_event(:name) do
    name = String.duplicate("a", 1_000_000)
    %{"requestURI" => "/api/v1/pods/#{name}", "objectRef" => %{"name" => name}}
  end

  defp flood_event(:addresses),
    do: %{"requestURI" => "/x", "sourceIPs" => List.duplicate("::", 340_000)}

  defp flood_event(:escaped), do: %{"requestURI" => "/x?" <> String.duplicate("&", 1_000_000)}

  defp flood_event(:groups) do
    impersonated = %{"username" => "p", "groups" => List.duplicate("g", 46_000)}
    %{"requestURI" => "/x", "impersonatedUser" => impersonated}
  end

  # An `&` is written as the API server writes it.
  defp flood_line(event, id) do
    line =
      %{"auditID" => id, "verb" => "get", "responseStatus" => %{"code" => 401}}
      |> Map.merge(event)
      |> Jason.encode!()
      |> String.replace("&", "\\u0026")

    line <> "\n"
  end

  # The servers' release of k3s, with the first-boot document's configuration and files. Files of
  # 2 MB rather than 10 make a rotation cheap, and still take the longest line here, since the API
  # server writes no line that is longer than a file, and what no request here needs is left out.
  defp start_server!(id, dir) do
    files = CloudInit.files(dir)
    image = Definition.image(Definition.k3s())
    config = files["/etc/rancher/k3s/config.yaml"]
    assert config =~ "audit-log-maxsize=10\n"

    File.write!(
      Path.join(dir, "config.yaml"),
      String.replace(config, "audit-log-maxsize=10\n", "audit-log-maxsize=2\n")
    )

    File.write!(Path.join(dir, "policy.yaml"), files[@policy])

    # As /etc/tmpfiles.d/ehos.conf makes them, which server_logs_test.exs shows on Ubuntu.
    docker!(
      ~w(run --rm --volume #{id}:/var/log --entrypoint sh) ++
        [
          image,
          "-c",
          "mkdir -m 0750 /var/log/ehos-apiserver && : >#{@log} && chmod 0640 #{@log}"
        ]
    )

    docker!(
      ~w(run --detach --privileged --name #{id} --publish 127.0.0.1::6443
         --volume #{id}:/var/log --tmpfs /run
         --volume #{Path.join(dir, "config.yaml")}:/etc/rancher/k3s/config.yaml:ro
         --volume #{Path.join(dir, "policy.yaml")}:#{@policy}:ro) ++
        [image] ++
        ~w(server --disable-agent --disable=coredns --disable=local-storage
           --disable=metrics-server --disable=servicelb --disable-helm-controller)
    )

    # The namespace itself: the server makes it after it first answers, refuses a write in it until
    # then, and lists what a missing namespace holds as empty, with 200 (#3053).
    await!("the API server did not make the namespace default", fn ->
      {_output, status} = docker(~w(exec #{id} kubectl get --raw /api/v1/namespaces/default))
      status == 0
    end)
  rescue
    error ->
      {logs, _status} = docker(["logs", "--tail", "40", id])
      IO.puts(:stderr, logs)
      reraise error, __STACKTRACE__
  end

  defp send_requests!(id, dir) do
    File.write!(Path.join(dir, "requests.sh"), @requests)
    docker!(["cp", Path.join(dir, "requests.sh"), "#{id}:/requests.sh"])
    docker!(["exec", id, "sh", "/requests.sh"])
  end

  # Requests that kubectl would write otherwise, as a client of a stolen token's own writes them.
  defp send_raw_requests!(id) do
    token = sh!(id, "cat /token")
    exec = &"/api/v1/namespaces/default/pods/#{&1}/exec?#{&2}"

    assert raw!(id, token, exec.("p4", "%63ommand=sh&command=leak-encoded")) == 403
    assert raw!(id, token, exec.("p5", "command&command=leak-bare")) == 403
    assert raw!(id, token, exec.("p6", "x=1;command=a&command=leak-semicolon")) == 403

    # The server's query parser skips a parameter written like these two, and runs the next one.
    assert raw!(id, token, exec.("p10", "command=id;&command=leak-skipped")) == 403
    assert raw!(id, token, exec.("p11", "command=id%zz&command=leak-skipped")) == 403

    # The same, where what makes the server skip it comes after the collector's cut.
    long = "command=id%20" <> String.duplicate("a", 9_000)
    assert raw!(id, token, exec.("p12", long <> ";&command=leak-skipped")) == 403
    assert raw!(id, token, exec.("p13", long <> "%zz&command=leak-skipped")) == 403

    # Each address of the header is one of the event's.
    headers = "User-Agent: raw\r\nX-Forwarded-For: #{String.duplicate("::,", 200_000)}::1\r\n"
    assert raw!(id, token, exec.("p7", "command=id"), headers) == 403

    # The API server writes an `&` as six bytes, so this line is over 1 MiB.
    assert raw!(id, token, exec.("p8", "command=id" <> String.duplicate("&", 200_000))) == 403

    # kubectl reads the namespace first, and is refused there.
    assert raw!(id, token, "/api/v1/namespaces/default/status", "", "PATCH") == 403
    assert raw!(id, token, "/api/v1/namespaces/default/pods/p9/status", "", "PATCH") == 403

    assert raw!(id, "leak-unknown-token", "/api/v1/namespaces/default/secrets/by-nobody") == 401
  end

  defp raw!(id, token, path, headers \\ "", method \\ "GET") do
    port =
      id
      |> then(&docker!(["port", &1, "6443/tcp"]))
      |> String.trim()
      |> String.split(":")
      |> List.last()

    {:ok, socket} =
      :ssl.connect(~c"127.0.0.1", String.to_integer(port), [
        :binary,
        active: false,
        verify: :verify_none
      ])

    :ok =
      :ssl.send(socket, [
        "#{method} #{path} HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer #{token}\r\n",
        headers,
        "Connection: close\r\n\r\n"
      ])

    {:ok, "HTTP/1.1 " <> <<status::binary-size(3), _rest::binary>>} = :ssl.recv(socket, 0, 10_000)
    :ssl.close(socket)
    String.to_integer(status)
  end

  # A URL is in its line whole, so a few long ones fill a file.
  defp rotate!(id) do
    sh!(id, """
    pad=$(printf 'a%.0s' $(seq 1 60000))
    for n in $(seq 1 40); do
      kubectl get --raw "/api/v1/namespaces/default/configmaps?pad=$pad" >/dev/null
    done
    """)

    await!("the API server did not rotate its file", fn ->
      sh!(id, "ls /var/log/ehos-apiserver") =~ ~r/^audit-.*\.log$/m
    end)
  end

  # A command on the stopped server's volume.
  defp volume!(id, script) do
    image = Definition.image(Definition.k3s())
    docker!(~w(run --rm --volume #{id}:/var/log --entrypoint sh) ++ [image, "-c", script])
  end
end
