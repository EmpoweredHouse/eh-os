defmodule Ehos.Dev.ReferenceUsage.Cgroup do
  @moduledoc """
  Reads the memory and CPU of a k3d node, of its k3s, and of every pod on it, from their cgroup v2
  files, with one `docker exec` into the node's container.

  k3d gives its node container a cgroup namespace of its own, so the container's own cgroup is
  `/sys/fs/cgroup` inside it: the node, with k3s's processes in `k3s/` and the pods' under
  `kubepods/`, one cgroup per pod, by its UID (`kubepods/pod<uid>` for a Guaranteed pod,
  `kubepods/<class>/pod<uid>` for the others). A pod's cgroup holds every one of its containers, so
  a pod is read whole, and a pod whose image has no `cat` is read too.

  Memory is the working set, what the kubelet evicts by: `memory.current` less `inactive_file`,
  never below 0. `anon` is read beside it. CPU is the cgroup's `usage_usec`, which only grows; a
  rate is the difference of two readings. Each cgroup's allowed CPUs are its
  `cpuset.cpus.effective`.

  The `docker exec` runs in the node's container, so the node's readings include it. Its shell
  ends with `times`, the CPU it and its programs used, which `parse/1` reads as
  `sampler_cpu_usec`, so a report can say how much of the node's CPU the sampler is.
  """

  @root "/sys/fs/cgroup"

  # Each cgroup that has memory accounting, as a block that opens with its path. A pod that ends
  # while the loop reads it leaves a block without some lines, which `parse/1` drops.
  @script """
  for d in #{@root} #{@root}/k3s #{@root}/kubepods/pod* #{@root}/kubepods/*/pod*; do
    [ -f "$d/memory.current" ] || continue
    echo "== $d"
    echo "current $(cat "$d/memory.current")"
    grep -E '^(anon|inactive_file) ' "$d/memory.stat"
    grep '^usage_usec ' "$d/cpu.stat"
    echo "cpus $(cat "$d/cpuset.cpus.effective")"
  done
  echo "== sampler"
  times
  """

  @typedoc "Bytes of memory."
  @type bytes :: non_neg_integer()

  @typedoc """
  One cgroup at one moment: its working set and its anonymous memory, in bytes, the CPU it has used
  since it was made, in microseconds, and the number of CPUs it may run on.
  """
  @type reading :: %{
          working_set: bytes(),
          anon: bytes(),
          cpu_usec: non_neg_integer(),
          cpus: pos_integer()
        }

  @typedoc """
  The node, its k3s when it has a cgroup of its own, each pod by its UID, and the CPU the reading
  itself used, in microseconds, when its shell printed it.
  """
  @type readings :: %{
          node: reading(),
          k3s: reading() | nil,
          pods: %{String.t() => reading()},
          sampler_cpu_usec: non_neg_integer() | nil
        }

  @doc "The `docker` arguments that read every cgroup of the node container `container`."
  @spec command(String.t()) :: [String.t()]
  def command(container), do: ["exec", container, "sh", "-c", @script]

  @doc """
  Reads the node container `container` through `runner`, an `EhosPlatform.CommandRunner`. A
  `docker` still running after `timeout` milliseconds is killed; a shell it already started in the
  node can stay there.
  """
  @spec read(module(), String.t(), pos_integer()) :: {:ok, readings()} | {:error, String.t()}
  def read(runner, container, timeout) do
    case runner.run_bounded("docker", command(container), timeout) do
      {output, 0} ->
        parse(output)

      {:error, :not_found} ->
        {:error, "`docker` is not installed"}

      {:error, :timeout} ->
        {:error, "reading the node's cgroups took more than #{timeout} ms"}

      {output, status} ->
        {:error,
         "reading the node's cgroups failed (#{status}):\n#{String.slice(output, 0, 2000)}"}
    end
  end

  @doc """
  The readings in what `command/1` printed. A block that lacks a line is left out: its pod ended
  while it was read. Without the node's own block, the output is not of a cgroup v2 node.

      iex> {:ok, readings} = Ehos.Dev.ReferenceUsage.Cgroup.parse(\"""
      ...> == /sys/fs/cgroup
      ...> current 3000
      ...> anon 1000
      ...> inactive_file 500
      ...> usage_usec 42
      ...> cpus 0-1
      ...> \""")
      iex> readings.node
      %{working_set: 2500, anon: 1000, cpu_usec: 42, cpus: 2}
  """
  @spec parse(String.t()) :: {:ok, readings()} | {:error, String.t()}
  def parse(output) do
    split =
      for "== " <> block <- String.split(output, ~r/^(?===\s)/m),
          [path | lines] = String.split(block, "\n", trim: true),
          do: {String.trim(path), lines}

    {sampler, cgroups} = Enum.split_with(split, &match?({"sampler", _lines}, &1))

    blocks =
      for {path, lines} <- cgroups,
          {:ok, reading} <- [reading(lines)],
          into: %{},
          do: {path, reading}

    case Map.pop(blocks, @root) do
      {nil, _rest} ->
        {:error, "the node's container shows no cgroup v2 at #{@root}"}

      {node, rest} ->
        {:ok,
         %{
           node: node,
           k3s: Map.get(rest, @root <> "/k3s"),
           pods: pods(rest),
           sampler_cpu_usec: sampler_usec(sampler)
         }}
    end
  end

  @doc """
  The CPU, in microseconds, in what the shell's `times` printed: the user and system time of the
  shell, then of its programs, as `1m2.500s`. `nil` when it printed something else.

      iex> Ehos.Dev.ReferenceUsage.Cgroup.times_usec(["0m0.010s 0m0.020s", "0m1.000s 0m0.005s"])
      1_035_000
      iex> Ehos.Dev.ReferenceUsage.Cgroup.times_usec(["sh: times: not found"])
      nil
  """
  @spec times_usec([String.t()]) :: non_neg_integer() | nil
  def times_usec(lines) do
    times =
      for line <- lines, [_, m, s] <- Regex.scan(~r/(\d+)m(\d+(?:\.\d+)?)s/, line), do: {m, s}

    if length(times) == 4 do
      Enum.reduce(times, 0, fn {m, s}, sum ->
        sum + String.to_integer(m) * 60_000_000 + round(String.to_float(decimal(s)) * 1_000_000)
      end)
    end
  end

  defp decimal(seconds),
    do: if(String.contains?(seconds, "."), do: seconds, else: seconds <> ".0")

  defp sampler_usec([{"sampler", lines}]), do: times_usec(lines)
  defp sampler_usec(_none), do: nil

  defp pods(blocks) do
    for {path, reading} <- blocks,
        [uid] <- [Regex.run(~r/pod([0-9a-f_-]{36})$/, path, capture: :all_but_first)],
        into: %{},
        do: {String.replace(uid, "_", "-"), reading}
  end

  defp reading(lines) do
    values =
      Map.new(lines, fn line ->
        case String.split(line, " ", parts: 2) do
          [key, value] -> {key, String.trim(value)}
          [key] -> {key, ""}
        end
      end)

    with {:ok, current} <- integer(values["current"]),
         {:ok, anon} <- integer(values["anon"]),
         {:ok, inactive} <- integer(values["inactive_file"]),
         {:ok, usec} <- integer(values["usage_usec"]),
         {:ok, cpus} <- cpu_count(values["cpus"]) do
      {:ok,
       %{working_set: working_set(current, inactive), anon: anon, cpu_usec: usec, cpus: cpus}}
    end
  end

  defp integer(nil), do: :error

  defp integer(value) do
    case Integer.parse(value) do
      {number, ""} when number >= 0 -> {:ok, number}
      _other -> :error
    end
  end

  @doc """
  The working set, as the kubelet counts it: the memory in use less the file cache it can drop
  first, never below 0.

      iex> Ehos.Dev.ReferenceUsage.Cgroup.working_set(3000, 500)
      2500
      iex> Ehos.Dev.ReferenceUsage.Cgroup.working_set(300, 500)
      0
  """
  @spec working_set(bytes(), bytes()) :: bytes()
  def working_set(current, inactive_file)
      when is_integer(current) and is_integer(inactive_file) and current >= inactive_file,
      do: current - inactive_file

  def working_set(current, inactive_file) when is_integer(current) and is_integer(inactive_file),
    do: 0

  @doc """
  The number of CPUs in a cpuset list such as `0-1,4`.

      iex> Ehos.Dev.ReferenceUsage.Cgroup.cpu_count("0-1,4")
      {:ok, 3}
      iex> Ehos.Dev.ReferenceUsage.Cgroup.cpu_count("")
      :error
  """
  @spec cpu_count(String.t() | nil) :: {:ok, pos_integer()} | :error
  def cpu_count(list) when is_binary(list) do
    list
    |> String.split(",", trim: true)
    |> Enum.reduce_while({:ok, 0}, fn range, {:ok, count} ->
      case range_size(range) do
        {:ok, size} -> {:cont, {:ok, count + size}}
        :error -> {:halt, :error}
      end
    end)
    |> case do
      {:ok, 0} -> :error
      result -> result
    end
  end

  def cpu_count(nil), do: :error

  defp range_size(range) do
    case range |> String.trim() |> String.split("-") |> Enum.map(&integer/1) do
      [{:ok, _cpu}] -> {:ok, 1}
      [{:ok, first}, {:ok, last}] when last >= first -> {:ok, last - first + 1}
      _other -> :error
    end
  end
end
