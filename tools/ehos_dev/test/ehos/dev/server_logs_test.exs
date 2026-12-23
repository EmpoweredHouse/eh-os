defmodule Ehos.Dev.ServerLogsTest do
  # D-245: the server's own lines, from a real SSH login, real sudo commands and a unit named k3s to
  # the file EHOS's collector reads, and through the chart's own pipeline. A container of the servers'
  # Ubuntu runs systemd, its journal, rsyslog and logrotate, with the files and the commands of the
  # rendered first-boot document; then the pinned collector reads the same volume as its pod does.
  #
  # It needs Docker and downloads packages, so it is excluded from `mix test`. CI runs it in Check
  # when a pull request changes what Cluster waits for:
  #
  #     cd tools/ehos_dev && mix test --only server_logs
  use ExUnit.Case, async: false

  alias Ehos.Dev.CloudInit

  @moduletag :server_logs
  @moduletag evidence: "D-245"
  @moduletag timeout: :timer.minutes(8)

  # The release every module's server runs (deploy/tofu/*/main.tf). Not pinned by digest, as its
  # packages are not: a server takes Ubuntu's updates of sshd, sudo and rsyslog too.
  @ubuntu "ubuntu:24.04"

  @dockerfile """
  FROM #{@ubuntu}
  RUN apt-get update -qq \\
   && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \\
        systemd systemd-sysv rsyslog logrotate sudo openssh-server openssh-client >/dev/null \\
   && useradd -m -s /bin/bash operator1 \\
   && echo 'operator1 ALL=(ALL) NOPASSWD:SETENV: ALL' >/etc/sudoers.d/operator1 \\
   && chmod 0440 /etc/sudoers.d/operator1
  RUN printf '#!/bin/sh\\necho "k3s-line level=info"\\nexec sleep infinity\\n' >/usr/local/bin/k3s \\
   && chmod +x /usr/local/bin/k3s \\
   && printf '[Service]\\nExecStart=/usr/local/bin/k3s server\\n' >/etc/systemd/system/k3s.service \\
   && systemctl enable ssh
  CMD ["/sbin/init"]
  """

  # What a person types over SSH. Every word that must not leave the server starts with `leak`.
  @session ~S"""
  sudo LEAKVAR=leak-variable /bin/echo --password=leak-argument
  mkdir -p "/tmp/a (command continued)" "/tmp/b ; COMMAND=/usr/bin/true"
  cd "/tmp/a (command continued)" && sudo /usr/bin/id leak-continued >/dev/null 2>&1
  cd "/tmp/b ; COMMAND=/usr/bin/true" && sudo /usr/bin/stat leak-directory >/dev/null 2>&1
  cd /
  echo 'Defaults log_format=json' | sudo tee /etc/sudoers.d/json >/dev/null
  sudo LEAKVAR=leak-json-variable /usr/bin/id leak-json-argument >/dev/null 2>&1
  sudo rm /etc/sudoers.d/json
  sudo /usr/bin/printf %s "$(head -c 3000 /dev/zero | tr '\0' a) leak-long" >/dev/null
  true
  """

  # Lines no sudo of this Ubuntu writes, which the collector must still not pass on.
  @crafted [
    # Not the rule's JSON: cut short, and another object.
    ~s({"time":"2026-12-23T10:00:00+00:00","program":"sudo","message":" u : USER=root ; COMMAND=/bin/x leak-cut-short),
    ~s({"note":"leak-another-object"}),
    ~s({"time":"2026-12-23T10:00:00+00:00","program":"sudo","message":{"nested":"leak-nested"}}),
    # A command's variables with no command after them.
    ~s({"time":"2026-12-23T10:00:00+00:00","host":"h","program":"sudo","pid":"-","level":"notice","message":" crafted1 : TTY=pts/0 ; PWD=/ ; USER=root ; GROUP=adm ; ENV=A=leak-group"}),
    ~s({"time":"2026-12-23T10:00:00+00:00","host":"h","program":"sudo","pid":"-","level":"notice","message":" crafted2 : TTY=pts/0 ; PWD=/ ; COMMAND=/bin/x leak-no-user"}),
    # A refused command, whose arguments copy sudo's own order.
    ~s({"time":"2026-12-23T10:00:00+00:00","host":"h","program":"sudo","pid":"-","level":"notice","message":" crafted3 : a password is required ; TTY=pts/0 ; PWD=/ ; USER=root ; COMMAND=/bin/ls leak-copy ; USER=x ; COMMAND=/bin/y leak-copy"}),
    # A variable that ends as a command would, at the end of a long line's first part.
    ~s({"time":"2026-12-23T10:00:00+00:00","host":"h","program":"sudo","pid":"-","level":"notice","message":" crafted5 : PWD=/ ; USER=root ; ENV=A=leak-empty X= ; COMMAND="}),
    # A user of a directory service, whose name can hold a space.
    ~s({"time":"2026-12-23T10:00:00+00:00","host":"h","program":"sudo","pid":"-","level":"notice","message":" crafted 6 : \(command continued\) leak-space"}),
    # A refusal that quotes what the person typed, with sudo's mark in it: the line keeps the rest.
    ~s({"time":"2026-12-23T10:00:00+00:00","host":"h","program":"sudo","pid":"-","level":"notice","message":" crafted7 : user not allowed to change directory to /tmp/X : \(command continued\) Y ; PWD=/ ; USER=root ; COMMAND=/usr/bin/id leak-refused"}),
    # rsyslog's fold of equal lines.
    ~s({"time":"2026-12-23T10:00:00+00:00","host":"h","program":"sudo","pid":"-","level":"notice","message":" message repeated 2 times: [ crafted4 : \(command continued\) leak-folded]"})
  ]

  setup_all do
    id = "ehos-server-logs-#{System.unique_integer([:positive])}-#{System.os_time(:second)}"
    dir = Path.join(System.tmp_dir!(), id)
    File.mkdir_p!(dir)

    on_exit(fn ->
      docker(["rm", "-f", id, "#{id}-collector"])
      docker(["volume", "rm", "-f", id])
      File.rm_rf!(dir)
    end)

    start_server!(id, dir)
    before = lines(id, "node.log")

    sh!(id, "logrotate -f /etc/logrotate.d/ehos && logger -t sshd after-rotation && sleep 1")
    after_rotation = lines(id, "node.log")
    rotated = lines(id, "node.log.1")
    modes = sh!(id, "stat -c '%n %U %G %a' /var/log/ehos /var/log/ehos/node.log")

    crafted = Enum.map_join(@crafted, "\n", & &1)
    File.write!(Path.join(dir, "crafted.log"), crafted <> "\n")
    docker!(["cp", Path.join(dir, "crafted.log"), "#{id}:/root/crafted.log"])
    sh!(id, "cat /root/crafted.log >>/var/log/ehos/node.log")

    %{
      before: before,
      after_rotation: after_rotation,
      rotated: rotated,
      modes: modes,
      records: collect!(id, dir)
    }
  end

  test "an SSH login, sudo and k3s reach the file through the journal", %{before: before} do
    assert find(before, "sshd", "Accepted publickey for operator1")
    assert find(before, "sudo", "operator1 : PWD=/home/operator1 ; USER=root")
    assert find(before, "k3s", "k3s-line")

    # Only the rule's programs and fields: no field of the journal, such as `_CMDLINE`.
    assert before |> Enum.map(& &1["program"]) |> Enum.uniq() |> Enum.sort() == ~w(k3s sshd sudo)

    assert before |> Enum.flat_map(&Map.keys/1) |> Enum.uniq() |> Enum.sort() ==
             ~w(host level message pid program time)

    # The test makes the arguments the collector must cut: here they still are.
    assert Enum.any?(before, &(&1["message"] =~ "leak-argument"))
    assert Enum.any?(before, &(&1["message"] =~ "leak-variable"))
    assert Enum.any?(before, &(&1["message"] =~ "(command continued)"))
    assert Enum.any?(before, &(&1["message"] =~ "leak-json-argument"))
  end

  test "a rotation keeps the file readable by the group root, and its lines", %{} = server do
    assert find(server.after_rotation, "sshd", "after-rotation")
    assert Enum.all?(server.before, &(&1 in server.rotated))
    assert server.modes =~ "/var/log/ehos syslog root 2750"
    assert server.modes =~ "/var/log/ehos/node.log syslog root 640"
  end

  test "the chart's collector passes on no argument or variable of sudo", %{records: records} do
    leaked = Enum.filter(records, &(&1 |> Jason.encode!() |> String.contains?("leak")))
    assert leaked == []

    bodies = Enum.map(records, & &1.body)

    # sudo's lines still say who, as whom and which program; a directory does not stand for it.
    assert "operator1 : PWD=/home/operator1 ; USER=root ; COMMAND=/bin/echo" in bodies

    assert "operator1 : PWD=/tmp/a (command continued) ; USER=root ; COMMAND=/usr/bin/id" in bodies

    assert "operator1 : PWD=/tmp/b ; COMMAND=/usr/bin/true ; USER=root ; COMMAND=/usr/bin/stat" in bodies

    assert "operator1 : (command continued)" in bodies
    assert "crafted1 : TTY=pts/0 ; PWD=/ ; USER=root ; GROUP=adm" in bodies
    assert "crafted2 : TTY=pts/0 ; PWD=/" in bodies

    assert "crafted3 : a password is required ; TTY=pts/0 ; PWD=/ ; USER=root ; COMMAND=/bin/ls" in bodies

    assert "crafted5 : PWD=/ ; USER=root" in bodies
    assert "crafted 6 : (command continued)" in bodies

    assert ("crafted7 : user not allowed to change directory to /tmp/X : (command continued) Y ; " <>
              "PWD=/ ; USER=root ; COMMAND=/usr/bin/id") in bodies

    assert "message repeated 2 times: [ crafted4 : (command continued)" in bodies
  end

  test "the chart's collector keeps the other lines, both files' and each line's time",
       %{records: records, before: before, after_rotation: after_rotation} do
    # The rotated file's lines and the current one's, each once, with the crafted ones.
    assert length(records) == length(before) + length(after_rotation) + length(@crafted)

    login = Enum.find(records, &(&1.body =~ "Accepted publickey for operator1"))
    line = find(before, "sshd", "Accepted publickey for operator1")
    {:ok, written, 0} = DateTime.from_iso8601(line["time"])
    assert DateTime.compare(login.time, written) == :eq
    assert login.severity == "INFO" or login.severity == "info"
    assert login.attributes["program"] == "sshd"

    for record <- records do
      assert record.resource["ehos.source"] == "security"
      assert record.resource["k8s.node.name"] == "node-1"
    end
  end

  test "a line that is not the rule's, or sudo's in JSON, loses its text and says so",
       %{records: records, before: before} do
    unparsed = Enum.filter(records, & &1.attributes["ehos.unparsed"])
    in_json = Enum.count(before, &(&1["message"] =~ "@cee:"))
    assert in_json > 0
    assert length(unparsed) == 3 + in_json
    assert Enum.all?(unparsed, &(&1.body in [nil, ""]))
  end

  # The first boot, as far as the server's own lines go: the document's files, then its own commands
  # up to the download of k3s, whose unit then starts, as k3s's installer would have it.
  defp start_server!(id, dir) do
    File.write!(Path.join(dir, "Dockerfile"), @dockerfile)
    docker!(["build", "--quiet", "--tag", "ehos-server-logs-test", dir])

    # systemd needs its own cgroups and mounts, so the container is privileged.
    docker!(
      ~w(run --detach --privileged --name #{id} --volume #{id}:/var/log --tmpfs /run --tmpfs /tmp:exec) ++
        ["ehos-server-logs-test"]
    )

    await!("systemd did not start", fn ->
      {state, _status} = docker(["exec", id, "systemctl", "is-system-running"])
      String.trim(state) in ~w(running degraded)
    end)

    document = CloudInit.document(dir)
    files = Map.new(document["write_files"], &{&1["path"], &1})

    for path <- CloudInit.server_logs_paths() do
      %{"content" => content, "permissions" => mode} = files[path]
      local = Path.join(dir, Path.basename(path) <> Path.basename(Path.dirname(path)))
      File.write!(local, content)
      docker!(["cp", local, "#{id}:#{path}"])
      sh!(id, "chown root:root #{path} && chmod #{mode} #{path}")
    end

    [["sh", "-c", install]] =
      Enum.filter(document["runcmd"], &(Enum.at(&1, 2) =~ "k3s-install.sh"))

    [first_boot, _download] = String.split(install, "curl ", parts: 2)
    sh!(id, first_boot <> "systemctl start k3s")

    sh!(id, """
    su - operator1 -c 'umask 077; mkdir -p ~/.ssh
      ssh-keygen -q -t ed25519 -N "" -f ~/.ssh/id_ed25519; cp ~/.ssh/id_ed25519.pub ~/.ssh/authorized_keys'
    """)

    File.write!(Path.join(dir, "session.sh"), @session)
    docker!(["cp", Path.join(dir, "session.sh"), "#{id}:/var/lib/session.sh"])

    sh!(
      id,
      "chmod 0644 /var/lib/session.sh; su - operator1 -c " <>
        "'ssh -o StrictHostKeyChecking=no -o BatchMode=yes localhost bash -s </var/lib/session.sh'"
    )

    await!("the session's last line did not reach the file", fn ->
      find(lines(id, "node.log"), "sshd", "session closed for user operator1")
    end)
  end

  # The chart's own configuration in the image it pins, as its pod runs it: the same user, group and
  # rights, the server's /var/log/ehos read-only, and the pipeline `logs/node` alone. What needs a
  # cluster or a store is left out, and a file takes the place of the exporters.
  defp collect!(id, dir) do
    %{config: config, image: image} = chart_collector!()

    pipeline = Map.put(config["service"]["pipelines"]["logs/node"], "exporters", ["file"])

    config =
      config
      |> Map.put("exporters", %{"file" => %{"path" => "/out/records.json"}})
      |> Map.update!("receivers", &Map.take(&1, pipeline["receivers"]))
      |> Map.update!("processors", &Map.take(&1, pipeline["processors"]))
      |> put_in(["service", "pipelines"], %{"logs/node" => pipeline})
      |> put_in(["service", "extensions"], ["file_storage"])
      |> Map.update!("extensions", &Map.take(&1, ["file_storage"]))

    out = Path.join(dir, "out")
    File.mkdir_p!(out)
    # The collector's user is not the one that runs the test.
    File.chmod!(out, 0o777)
    File.write!(Path.join(dir, "config.json"), Jason.encode!(config))

    name = "#{id}-collector"

    docker!(
      ~w(run --detach --name #{name} --user 10001:10001 --group-add 0 --cap-drop ALL
         --security-opt no-new-privileges --read-only --network none
         --tmpfs /var/lib/otelcol:uid=10001,gid=10001
         --env POD_IP=127.0.0.1 --env K8S_NODE_NAME=node-1
         --volume #{id}:/var/log:ro --volume #{out}:/out
         --volume #{Path.join(dir, "config.json")}:/etc/otelcol/config.json:ro) ++
        [image, "--config=/etc/otelcol/config.json"]
    )

    # Every line in both files, whose number does not change now.
    expected =
      id |> sh!("cat /var/log/ehos/node.log /var/log/ehos/node.log.1 | wc -l") |> String.trim()

    await!("the collector did not pass on #{expected} lines", fn ->
      found = records!(name, dir)
      if length(found) >= String.to_integer(expected), do: found
    end)
  rescue
    error ->
      {logs, _status} = docker(["logs", "#{id}-collector"])
      IO.puts(:stderr, String.slice(logs, -4_000, 4_000))
      reraise error, __STACKTRACE__
  end

  defp chart_collector! do
    {output, 0} =
      System.cmd(
        "helm",
        ~w(template ehos #{Ehos.Dev.path("deploy/charts/ehos")} --namespace ehos-system
           --set governance.host=ehos.example.com
           --set image.digest=sha256:#{String.duplicate("a", 64)}
           --show-only templates/telemetry-platform-collector.yaml)
      )

    documents = YamlElixir.read_all_from_string!(output)
    config = Enum.find(documents, &(&1["kind"] == "ConfigMap"))["data"]["config.yaml"]

    [container] =
      Enum.find(documents, &(&1["kind"] == "DaemonSet"))["spec"]["template"]["spec"]["containers"]

    %{config: YamlElixir.read_from_string!(config), image: container["image"]}
  end

  # The file is the collector's user's, so Docker reads it, not the test's user.
  defp records!(name, dir) do
    local = Path.join(dir, "records.json")
    {_output, status} = docker(["cp", "#{name}:/out/records.json", local])

    if status == 0,
      do: local |> File.stream!() |> Enum.flat_map(&(&1 |> Jason.decode!() |> records())),
      else: []
  end

  defp records(%{"resourceLogs" => resources}) do
    for %{"scopeLogs" => scopes} = resource <- resources,
        %{"logRecords" => records} <- scopes,
        record <- records do
      %{
        body: get_in(record, ["body", "stringValue"]),
        time: time(record["timeUnixNano"]),
        severity: record["severityText"],
        attributes: attributes(record),
        resource: attributes(resource["resource"])
      }
    end
  end

  # A line that is not the rule's has no time of its own, only when it was read.
  defp time(nil), do: nil

  defp time(nanoseconds),
    do: nanoseconds |> String.to_integer() |> DateTime.from_unix!(:nanosecond)

  defp attributes(holder) do
    Map.new(holder["attributes"] || [], fn %{"key" => key, "value" => value} ->
      {key, value |> Map.values() |> List.first()}
    end)
  end

  defp lines(id, file) do
    id
    |> sh!("cat /var/log/ehos/#{file}")
    |> String.split("\n", trim: true)
    |> Enum.map(&Jason.decode!/1)
  end

  defp find(lines, program, text),
    do: Enum.find(lines, &(&1["program"] == program and &1["message"] =~ text))

  defp await!(message, check, attempts \\ 120) do
    cond do
      found = check.() -> found
      attempts == 0 -> flunk(message)
      true -> Process.sleep(250) && await!(message, check, attempts - 1)
    end
  end

  defp sh!(id, script), do: docker!(["exec", id, "sh", "-c", script])

  defp docker!(args) do
    {output, status} = docker(args)
    assert status == 0, "`docker #{Enum.join(args, " ")}` exited with #{status}:\n#{output}"
    output
  end

  defp docker(args), do: System.cmd("docker", args, stderr_to_stdout: true)
end
