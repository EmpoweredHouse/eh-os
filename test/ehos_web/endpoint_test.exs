defmodule EhosWeb.EndpointTest do
  use ExUnit.Case, async: true

  alias EhosWeb.Endpoint

  describe "session_options/1" do
    test "marks the session cookie Secure when the public address is HTTPS" do
      assert Endpoint.session_options(true)[:secure] == true
    end

    test "leaves it usable over plain HTTP in development and tests" do
      assert Endpoint.session_options(false)[:secure] == false
      assert Endpoint.session_options() == Endpoint.session_options(false)
    end

    test "keeps the cookie's name, signing and SameSite" do
      options = Endpoint.session_options(true)

      assert options[:key] == "_ehos_key"
      assert options[:store] == :cookie
      assert options[:same_site] == "Lax"
    end
  end
end
