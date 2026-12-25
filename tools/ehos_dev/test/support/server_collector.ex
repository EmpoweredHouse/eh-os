defmodule Ehos.Dev.ServerCollector do
  @moduledoc """
  EHOS's own log collector, run for a test as its pod runs it on a server: the chart's configuration
  in the image the chart pins, with one of its pipelines, over the `/var/log` of a container that
  stands for the server. It needs Docker and Helm.
  """

  import ExUnit.Assertions, only: [assert: 2, flunk: 1]

  @typedoc "A record the pipeline passed on."
  @type entry :: %{
          body: String.t() | nil,
          time: DateTime.t() | nil,
          severity: String.t() | nil,
          attributes: map(),
          resource: map()
        }

  @doc """
  What `pipeline` passes on of the volume `id`, mounted read-only as `/var/log`, once it passed on
  `expected` records. The collector has its pod's user, group, rights and memory. What needs a cluster or a
  store is left out, and a file in `dir` takes the place of the exporters. The container, which the
  caller removes, is `<id>-collector`. It fails after `seconds`.
  """
  @spec collect!(String.t(), Path.t(), String.t(), pos_integer(), pos_integer()) :: [entry()]
  def collect!(id, dir, pipeline, expected, seconds \\ 30) do
    %{config: config, image: image, memory: memory, soft_limit: soft_limit} = chart_collector!()
    settings = Map.put(config["service"]["pipelines"][pipeline], "exporters", ["file"])

    config =
      config
      |> Map.put("exporters", %{"file" => %{"path" => "/out/records.json"}})
      |> Map.update!("receivers", &Map.take(&1, settings["receivers"]))
      |> Map.update!("processors", &Map.take(&1, settings["processors"]))
      |> put_in(["service", "pipelines"], %{pipeline => settings})
      |> put_in(["service", "extensions"], ["file_storage"])
      |> Map.update!("extensions", &Map.take(&1, ["file_storage"]))

    out = Path.join(dir, "out")
    File.mkdir_p!(out)
    # The collector's user is not the one that runs the test.
    File.chmod!(out, 0o777)
    File.write!(Path.join(dir, "config.json"), Jason.encode!(config))

    name = "#{id}-collector"

    _id =
      docker!(
        ~w(run --detach --name #{name} --user 10001:10001 --group-add 0 --cap-drop ALL
         --security-opt no-new-privileges --read-only --network none
         --tmpfs /var/lib/otelcol:uid=10001,gid=10001
         --memory #{memory} --memory-swap #{memory} --env GOMEMLIMIT=#{soft_limit}
         --env POD_IP=127.0.0.1 --env K8S_NODE_NAME=node-1
         --volume #{id}:/var/log:ro --volume #{out}:/out
         --volume #{Path.join(dir, "config.json")}:/etc/otelcol/config.json:ro) ++
          [image, "--config=/etc/otelcol/config.json"]
      )

    check = fn ->
      found = records!(name, dir)
      if length(found) >= expected, do: found
    end

    await!("the collector did not pass on #{expected} lines", check, 4 * seconds)
  rescue
    error ->
      {logs, _status} = docker(["logs", "#{id}-collector"])
      IO.puts(:stderr, String.slice(logs, -4_000, 4_000))
      reraise error, __STACKTRACE__
  end

  @doc "What `check` answers once it is neither `nil` nor `false`; fails with `message` after 30 s."
  @spec await!(String.t(), (-> result | nil | false)) :: result when result: term()
  def await!(message, check), do: await!(message, check, 120)

  defp await!(message, check, attempts) do
    cond do
      found = check.() ->
        found

      attempts == 0 ->
        flunk(message)

      true ->
        Process.sleep(250)
        await!(message, check, attempts - 1)
    end
  end

  @doc "The output of `script`, run by a shell in the container `id`; fails when the script does."
  @spec sh!(String.t(), String.t()) :: String.t()
  def sh!(id, script), do: docker!(["exec", id, "sh", "-c", script])

  @doc "The output of `docker` with `args`; fails when it does."
  @spec docker!([String.t()]) :: String.t()
  def docker!(args) do
    {output, status} = docker(args)
    assert status == 0, "`docker #{Enum.join(args, " ")}` exited with #{status}:\n#{output}"
    output
  end

  @doc "The output and the exit status of `docker` with `args`."
  @spec docker([String.t()]) :: {String.t(), non_neg_integer()}
  def docker(args), do: System.cmd("docker", args, stderr_to_stdout: true)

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

    # Docker writes Kubernetes' Mi as m.
    memory = String.replace_suffix(container["resources"]["limits"]["memory"], "Mi", "m")
    %{"value" => soft_limit} = Enum.find(container["env"], &(&1["name"] == "GOMEMLIMIT"))

    %{
      config: YamlElixir.read_from_string!(config),
      image: container["image"],
      memory: memory,
      soft_limit: soft_limit
    }
  end

  # The file is the collector's user's, so Docker reads it, not the test's user. The collector may
  # still be writing its last line, which the next read has whole.
  defp records!(name, dir) do
    local = Path.join(dir, "records.json")
    {_output, status} = docker(["cp", "#{name}:/out/records.json", local])

    if status == 0,
      do:
        local
        |> File.stream!()
        |> Stream.filter(&String.ends_with?(&1, "\n"))
        |> Enum.flat_map(&(&1 |> Jason.decode!() |> records())),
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
end
