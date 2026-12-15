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

      # Only the mode is kept, and on a failure only kubectl's stderr: the command line also holds
      # the release's cookie.
      case kubectl_stdout(args ++ ["cat", "/proc/1/cmdline"]) do
        {command_line, _stderr, 0} ->
          modes =
            for ["-mode", mode] <- Enum.chunk_every(String.split(command_line, <<0>>), 2, 1),
                do: mode

          assert modes == ["interactive"], "#{deployment} runs in mode #{inspect(modes)}"

        {_command_line, stderr, status} ->
          flunk("#{deployment}: kubectl exec exited #{status}: #{stderr}")
      end
    end
  end
end
