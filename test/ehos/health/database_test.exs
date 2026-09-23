defmodule Ehos.Health.DatabaseTest do
  use Ehos.DataCase, async: true

  alias Ehos.Health.Database

  test "the governance plane is ready when its database answers" do
    assert Database.ready() == :ok
  end

  # The pool logs the connection it drops when the query times out.
  @tag :capture_log
  test "a database slower than the timeout makes it not ready, with the reason" do
    assert {:error, "database: " <> _reason} = Database.check("SELECT pg_sleep(1)", 50)
  end
end
