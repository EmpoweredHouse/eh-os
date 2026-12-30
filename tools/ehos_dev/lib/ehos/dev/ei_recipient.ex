defmodule Ehos.Dev.EiRecipient do
  @moduledoc """
  `mix ehos.cluster ei-recipient`: adds a recipient of the role `ei` on the local cluster and writes
  its key file, so a person can try the role's API with a client of their own. The cluster has no
  Enterprise license, which `POST /api/v1/ei-recipients` asks for (D-260), so
  `test/support/cluster/ei_recipients.exs` writes the recipient's rows itself in the governance pod
  (`Ehos.Dev.ServerCheck`), and the audit record has no row of the addition.

  The key file holds the recipient's private key. So the task writes it to a file that did not
  exist, readable by its owner alone (mode 0600), before it asks the cluster, and prints only the
  recipient's id and the key's `kid`. If the recipient is not added, it deletes the empty file.
  """

  alias Ehos.Dev.{Cluster, ServerCheck}
  alias EhosPlatform.CommandRunnerImpl

  @script "test/support/cluster/ei_recipients.exs"
  @marker "EI_RECIPIENTS"

  @doc """
  Adds the recipient `name:` and writes its key file to `key_file:`. Takes `runner:`, the
  `EhosPlatform.CommandRunner` that runs `kubectl` (real programs by default), and `context:`, the
  cluster's kubectl context (`Ehos.Dev.Cluster.cluster/1`'s by default).
  """
  @spec add(keyword()) :: {:ok, String.t()} | {:error, String.t()}
  def add(opts) do
    key_file = Keyword.fetch!(opts, :key_file)
    key_file |> created() |> added(key_file, opts)
  end

  # Made before the cluster is asked, so a key is never added that the task cannot write. The
  # path is the one the person running the task named, on their own machine.
  # sobelow_skip ["Traversal.FileModule"]
  defp created(path) do
    case File.open(path, [:write, :exclusive, :binary]) do
      {:ok, io} ->
        File.chmod!(path, 0o600)
        {:ok, io}

      {:error, :eexist} ->
        {:error,
         "#{path} exists. Name a file that does not exist: the key file holds a private key, " <>
           "and the task does not write over a file."}

      {:error, reason} ->
        {:error, "Cannot write the key file #{path}: #{:file.format_error(reason)}"}
    end
  end

  defp added({:error, _why} = error, _path, _opts), do: error

  defp added({:ok, io}, path, opts) do
    result = opts |> recipient() |> written(io)
    :ok = File.close(io)
    kept(result, path)
  end

  defp recipient(opts) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    context = Keyword.get_lazy(opts, :context, fn -> Cluster.context(Cluster.cluster()) end)
    kubectl = &runner.run("kubectl", ["--context", context | &1])

    kubectl
    |> ServerCheck.governance_eval(@script, @marker,
      action: "add",
      name: Keyword.fetch!(opts, :name)
    )
    |> named()
  end

  defp named(
         {:ok,
          %{
            "format" => "ehos.ei_key/v1",
            "recipient" => %{"id" => id},
            "privateJwk" => %{"kid" => kid}
          } = file}
       ),
       do: {:ok, file, id, kid}

  defp named({:ok, _other}), do: {:error, "The governance pod printed no key file."}
  defp named({:error, _why} = error), do: error

  defp written({:ok, file, id, kid}, io) do
    :ok = IO.binwrite(io, Jason.encode_to_iodata!(file, pretty: true))
    {:ok, "Added the recipient #{id} with the key #{kid}."}
  end

  defp written(error, _io), do: error

  defp kept({:ok, _message} = added, _path), do: added

  # The empty file `created/1` made, at the path the person named.
  # sobelow_skip ["Traversal.FileModule"]
  defp kept(error, path) do
    _ = File.rm(path)
    error
  end
end
