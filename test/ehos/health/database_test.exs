defmodule Ehos.Health.DatabaseTest do
  use Ehos.DataCase, async: true

  alias Ehos.Health.Database

  test "the governance plane is ready when its database answers" do
    assert Database.ready() == :ok
  end
end
