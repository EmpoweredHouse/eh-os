defmodule Ehos.Licensing.ServerTest do
  # D-212 (#2607): the license server's address is read once at boot, and an address the chart
  # would refuse stops the boot without printing it.
  use ExUnit.Case, async: true

  alias Ehos.Licensing.Server

  doctest Server

  test "an address that is not an https URL on port 443 with no query or trailing slash is refused, unprinted" do
    for address <- [
          "http://get-license.empowered.house",
          "https://get-license.empowered.house:8443",
          "https://get-license.empowered.house/?token=secret",
          "https://user:secret@get-license.empowered.house",
          "https://get-license.empowered.house/",
          "https://get-license.empowered.house/secret/"
        ] do
      error =
        assert_raise ArgumentError, fn ->
          Server.from_env!(%{"EHOS_LICENSE_SERVER" => address})
        end

      refute error.message =~ "secret"
      refute error.message =~ "get-license"
    end
  end

  test "an empty address turns the calls off" do
    assert Server.from_env!(%{"EHOS_LICENSE_SERVER" => ""}) == [address: nil]
  end
end
