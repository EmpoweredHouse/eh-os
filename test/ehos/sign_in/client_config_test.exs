defmodule Ehos.SignIn.ClientConfigTest do
  # D-113: the installation's limits replace D-66's for every workload's client, and the terminal's
  # stay its own. Not async: the limits are the application's environment.
  use ExUnit.Case, async: false

  alias Ehos.SignIn
  alias Ehos.SignIn.Client

  @moduletag evidence: "D-113"

  setup do
    previous = Application.get_env(:ehos, Client)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:ehos, Client, previous),
        else: Application.delete_env(:ehos, Client)
    end)
  end

  test "a workload's limits are the installation's, and the terminal's are unchanged" do
    terminal = Client.limits(:terminal)
    Application.put_env(:ehos, Client, workload_limits: %{absolute: 2_592_000, idle: 1_209_600})

    assert Client.limits(:workload) == %{absolute: 2_592_000, idle: 1_209_600}
    assert SignIn.absolute_limit_seconds() == 2_592_000
    assert Client.limits(:terminal) == terminal
  end
end
