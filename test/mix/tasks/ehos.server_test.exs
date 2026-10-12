defmodule Mix.Tasks.Ehos.ServerTest do
  # Replaces the Mix shell and EHOS_STATE_PASSPHRASE, so it must not run beside tests that read
  # either. Without the passphrase every command stops before it runs a program, which is what
  # lets the task run here: what each command does is covered by ehos_platform's EhosPlatform.ServerTest
  # (D-92).
  use ExUnit.Case, async: false

  alias Mix.Tasks.Ehos.Server

  setup do
    passphrase = System.get_env("EHOS_STATE_PASSPHRASE")
    System.delete_env("EHOS_STATE_PASSPHRASE")
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      if passphrase, do: System.put_env("EHOS_STATE_PASSPHRASE", passphrase)
    end)
  end

  test "runs each command, which says what it needs" do
    for args <- [~w(up), ~w(tunnel), ~w(tunnel --close --port 17443), ~w(status), ~w(down --yes)] do
      error = assert_raise Mix.Error, fn -> Server.run(args ++ ~w(--name trial)) end
      assert error.message =~ "EHOS_STATE_PASSPHRASE"
    end
  end

  test "takes the options up passes on" do
    error =
      assert_raise Mix.Error, fn ->
        Server.run(
          ~w(up --ssh-from 192.0.2.0/24 --ssh-from 198.51.100.0/24 --availability-domain 2 --replace) ++
            ~w(--provider gcp --region europe-west4 --gcp-project p --aws-profile a)
        )
      end

    assert error.message =~ "EHOS_STATE_PASSPHRASE"

    for size <- [~w(--ocpus 1 --memory-gb 6), ~w(--instance-type t4g.xlarge)] do
      error = assert_raise Mix.Error, fn -> Server.run(~w(up) ++ size) end
      assert error.message =~ "EHOS_STATE_PASSPHRASE"
    end
  end

  test "takes a size on up alone, which resizes the server" do
    for args <- [~w(status --ocpus 1), ~w(down --yes --instance-type t4g.large)] do
      error = assert_raise Mix.Error, fn -> Server.run(args) end
      assert error.message =~ "are for `up`"
    end
  end

  test "removes nothing when down is not confirmed" do
    send(self(), {:mix_shell_input, :yes?, false})

    Server.run(~w(down))

    assert_received {:mix_shell, :yes?, [question]}
    assert question =~ "ehos-trial"
    assert_received {:mix_shell, :info, ["Nothing removed"]}
  end

  test "says how to use it" do
    for args <- [[], ~w(up down), ~w(restart)] do
      error = assert_raise Mix.Error, fn -> Server.run(args) end
      assert error.message =~ "Usage: mix ehos.server"
    end
  end
end
