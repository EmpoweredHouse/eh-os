defmodule Ehos.Credentials.KeysTest do
  use ExUnit.Case, async: true

  alias Ehos.Credentials.Keys

  @moduletag evidence: "D-33"

  @moduletag :tmp_dir

  defp write!(dir, file, contents), do: File.write!(Path.join(dir, file), contents)

  defp pem, do: Keys.generate().current |> Keys.to_pem()

  describe "loading the chart's key files" do
    test "signs with current.pem when it is the only key", %{tmp_dir: dir} do
      write!(dir, "current.pem", pem())

      assert {:ok, %Keys{current: current, all: [current]}} = Keys.load(dir)
    end

    test "verifies with previous.pem during a rotation, and still signs with current.pem",
         %{tmp_dir: dir} do
      current = pem()
      previous = pem()
      write!(dir, "current.pem", current)
      write!(dir, "previous.pem", previous)

      assert {:ok, keys} = Keys.load(dir)
      assert Keys.to_pem(keys.current) == current
      assert keys |> Map.fetch!(:all) |> Enum.map(&Keys.to_pem/1) == [current, previous]
    end

    test "reads the PEM Helm's genPrivateKey \"ed25519\" writes", %{tmp_dir: dir} do
      # Rendered by Helm 4.3.0 from `genPrivateKey "ed25519"`.
      write!(dir, "current.pem", """
      -----BEGIN PRIVATE KEY-----
      MC4CAQAwBQYDK2VwBCIEIDG5GoBPYAXsRzXBEsxDcvUps2+KXH6SscjVlNHj1ea8
      -----END PRIVATE KEY-----
      """)

      assert {:ok, %Keys{current: %{kid: "JI83LE4Yur4t9mIG_OlUIwpLq7bT-zlM93xwMqfNTv8"}}} =
               Keys.load(dir)
    end

    test "refuses a directory without current.pem", %{tmp_dir: dir} do
      write!(dir, "previous.pem", pem())

      assert {:error, message} = Keys.load(dir)
      assert message =~ "current.pem is missing"
    end

    test "refuses a file that is not an Ed25519 private key", %{tmp_dir: dir} do
      public =
        Keys.generate().current.jwk
        |> JOSE.JWK.to_public()
        |> JOSE.JWK.to_pem()
        |> elem(1)

      rsa = JOSE.JWK.generate_key({:rsa, 2048}) |> JOSE.JWK.to_pem() |> elem(1)

      for contents <- ["not a key", public, rsa] do
        write!(dir, "current.pem", contents)
        assert Keys.load(dir) == {:error, "current.pem is not an Ed25519 private key"}
      end

      write!(dir, "current.pem", pem())
      write!(dir, "previous.pem", "not a key")
      assert Keys.load(dir) == {:error, "previous.pem is not an Ed25519 private key"}
    end

    test "refuses the same key as current and previous", %{tmp_dir: dir} do
      key = pem()
      write!(dir, "current.pem", key)
      write!(dir, "previous.pem", key)

      assert Keys.load(dir) == {:error, "previous.pem is current.pem"}
    end
  end

  describe "a key's id" do
    test "is its RFC 7638 thumbprint, as RFC 8037 computes it for an Ed25519 key" do
      # RFC 8037, appendix A.1 and A.3.
      jwk =
        JOSE.JWK.from_map(%{
          "kty" => "OKP",
          "crv" => "Ed25519",
          "d" => "nWGxne_9WmC6hEr0kuwsxERJxWl7MmkZcDusAxyuf2A",
          "x" => "11qYAYKxCrfVS_7TyWQHOg7hcvPapiMlrwIaaPcHURo"
        })

      {_modules, pem} = JOSE.JWK.to_pem(jwk)

      assert %Keys{current: %{kid: "kPrK_qmxVWaYVA9wwBF6Iuo3vVzz7TxHCTwXBygrS4k"}} =
               Keys.from_pems([pem])
    end
  end

  describe "the JSON Web Key Set" do
    test "publishes the public half of every key, with its id, and never a private one" do
      keys = Keys.from_pems([pem(), pem()])

      assert %{"keys" => published} = Keys.jwks(keys)
      assert Enum.map(published, & &1["kid"]) == Enum.map(keys.all, & &1.kid)

      for key <- published do
        assert Map.keys(key) |> Enum.sort() == ["alg", "crv", "kid", "kty", "use", "x"]
        assert %{"alg" => "Ed25519", "use" => "sig", "kty" => "OKP", "crv" => "Ed25519"} = key
      end
    end
  end
end
