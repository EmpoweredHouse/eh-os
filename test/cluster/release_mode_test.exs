defmodule Ehos.Cluster.ReleaseModeTest do
  # D-224: each role of EHOS's image loads a module the first time it calls it. The start script
  # passes the mode to the BEAM, which is the process 1 of each pod, so its command line shows the
  # mode the role really runs in, read without starting a second BEAM in the pod.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-224"
  @moduletag timeout: :timer.minutes(2)

  test "each role of EHOS's image runs in interactive mode" do
    roles = [
      {namespace(), "ehos-governance", "governance"},
      {namespace(), "ehos-operator", "operator"},
      {"ehos-data", "ehos-keeper", "keeper"}
    ]

    for {ns, deployment, container} <- roles do
      args = ["-n", ns, "exec", "deploy/#{deployment}", "-c", container, "--"]
      {command_line, _stderr, 0} = kubectl_stdout(args ++ ["cat", "/proc/1/cmdline"])

      # Only the mode is kept: the command line also holds the release's cookie.
      modes =
        for ["-mode", mode] <- Enum.chunk_every(String.split(command_line, <<0>>), 2, 1),
            do: mode

      assert modes == ["interactive"], "#{deployment} runs in mode #{inspect(modes)}"
    end
  end
end
