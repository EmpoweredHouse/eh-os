defmodule Ehos.RefusingMailAdapter do
  @moduledoc """
  A Swoosh adapter whose relay refuses every message, for tests of what EHOS does when mail cannot
  be sent (D-36).
  """

  use Swoosh.Adapter
  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  @impl true
  def deliver(_email, _config), do: {:error, {:permanent_failure, "550 relay refused"}}
end
