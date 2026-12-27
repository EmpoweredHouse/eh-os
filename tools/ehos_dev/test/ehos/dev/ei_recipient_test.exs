defmodule Ehos.Dev.EiRecipientTest do
  # `mix ehos.cluster ei-recipient`, with kubectl mocked: the governance pod is never reached.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.EiRecipient

  setup :verify_on_exit!

  @moduletag :tmp_dir

  @key_file %{
    "format" => "ehos.ei_key/v1",
    "recipient" => %{"id" => "0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10", "name" => "EI"},
    "clientId" => "ei:0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10",
    "tokenEndpoint" => "https://ehos.localhost/oauth/token",
    "roleAddress" => "https://ei.ehos.localhost/",
    "notAfter" => "2027-12-22T12:00:00Z",
    "privateJwk" => %{
      "kty" => "OKP",
      "crv" => "Ed25519",
      "kid" => "kPrK_qmxVWaYVA9wwBF6Iuo3vVzz7TxHCTwXBygrS4k",
      "x" => "11qYAYKxCrfVS_7TyWQHOg7hcvPapiMlrwIaaPcHURo",
      "d" => "nWGxne_9WmC6hEr0kuwsxERJxWl7MmkZcDusAxyuf2A"
    }
  }

  test "adds the recipient in the governance pod, writes its key file for its owner alone, and prints only its id and kid",
       %{tmp_dir: dir} do
    path = Path.join(dir, "ei-key.json")
    mock_eval({"EI_RECIPIENTS " <> Jason.encode!(@key_file) <> "\n", 0})

    assert EiRecipient.add(
             name: "EI",
             key_file: path,
             runner: CommandRunnerMock,
             context: "k3d-ehos"
           ) ==
             {:ok,
              "Added the recipient 0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10 with the key " <>
                "kPrK_qmxVWaYVA9wwBF6Iuo3vVzz7TxHCTwXBygrS4k."}

    assert path |> File.read!() |> Jason.decode!() == @key_file
    assert File.stat!(path).mode |> Bitwise.band(0o777) == 0o600
  end

  test "refuses a key file that exists, and asks the cluster nothing", %{tmp_dir: dir} do
    path = Path.join(dir, "ei-key.json")
    File.write!(path, "kept")

    assert EiRecipient.add(
             name: "EI",
             key_file: path,
             runner: CommandRunnerMock,
             context: "k3d-ehos"
           ) ==
             {:error,
              "#{path} exists. Name a file that does not exist: the key file holds a private " <>
                "key, and the task does not write over a file."}

    assert File.read!(path) == "kept"
  end

  test "refuses a key file it cannot write, and asks the cluster nothing", %{tmp_dir: dir} do
    path = Path.join([dir, "missing", "ei-key.json"])

    assert EiRecipient.add(
             name: "EI",
             key_file: path,
             runner: CommandRunnerMock,
             context: "k3d-ehos"
           ) ==
             {:error, "Cannot write the key file #{path}: no such file or directory"}
  end

  test "deletes the key file when the recipient is not added", %{tmp_dir: dir} do
    path = Path.join(dir, "ei-key.json")

    for {printed, why} <- [
          {{"** (MatchError) no match of right hand side value\n", 1}, ~r/exit status 1/},
          {{~s(EI_RECIPIENTS {"removed":true}\n), 0},
           ~r/\AThe governance pod printed no key file\.\z/}
        ] do
      mock_eval(printed)

      assert {:error, message} =
               EiRecipient.add(
                 name: "EI",
                 key_file: path,
                 runner: CommandRunnerMock,
                 context: "k3d-ehos"
               )

      assert to_string(message) =~ why
      refute File.exists?(path)
    end
  end

  defp mock_eval(printed) do
    expect(CommandRunnerMock, :run, fn "kubectl",
                                       [
                                         "--context",
                                         "k3d-ehos",
                                         "-n",
                                         "ehos-system",
                                         "exec",
                                         "deployment/ehos-governance",
                                         "-c",
                                         "governance",
                                         "--",
                                         "bin/ehos",
                                         "eval",
                                         script
                                       ] ->
      assert script =~ ~r/\Aaction = "add"\nname = "EI"\n/
      assert script =~ "Repo.insert!(%Recipient{"
      printed
    end)
  end
end
