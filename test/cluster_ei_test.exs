defmodule Ehos.ClusterEiTest do
  # Ehos.ClusterEi's own logic, which needs no cluster: a key file holds a recipient's private key,
  # so a cluster test that cannot read one fails with the names of its fields alone, never the file.
  use ExUnit.Case, async: true

  alias Ehos.ClusterEi

  @key_file %{"recipient" => %{}, "privateJwk" => %{"d" => "the-private-part"}}

  test "a key file of another shape fails with the names of its fields alone" do
    for read <- [&ClusterEi.remove_key!/1, &ClusterEi.remove_recipient!/1, &ClusterEi.token/1] do
      error = assert_raise ExUnit.AssertionError, fn -> read.(@key_file) end

      assert error.message ==
               ~s(A key file of another shape, with the fields ["privateJwk", "recipient"])
    end
  end

  test "a key file that is not a JSON object fails without it" do
    error =
      assert_raise ExUnit.AssertionError, fn -> ClusterEi.remove_key!("the-private-part") end

    assert error.message == "A key file that is not a JSON object"
  end
end
