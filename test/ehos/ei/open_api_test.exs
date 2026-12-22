defmodule Ehos.Ei.OpenApiTest do
  # The role's API description is the wire a recipient's client is written against, before the two
  # meet: its examples must be what its schemas say, and the role's answers what it describes.
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Hammox
  import Plug.Test

  alias Ehos.Ei.{Endpoint, GovernanceMock, InFlight, KeysMock, OpenApi, Router, Settings}

  setup :verify_on_exit!

  @document Jason.decode!(OpenApi.document())
  @examples Path.expand("../../../priv/openapi/ehos.ei/examples", __DIR__)
  @recipient %{id: "0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10", name: "EI", pseudonym_generation: 1}
  @settings %Settings{
    governance: "https://ehos-governance.ehos-system.svc:4444",
    governance_ca: "/etc/ehos/governance-ca/ca.crt",
    token_file: "/var/run/ehos/governance/token",
    issuer: "https://ehos.test",
    pseudonym_key_file: "/etc/ehos/ei-pseudonym/key",
    cursor_key_file: "/etc/ehos/ei-cursor/key"
  }

  test "every example of an answer is what the answer's schema allows" do
    checked =
      for {path, operations} <- @document["paths"],
          {_method, operation} <- operations,
          {status, answer} <- operation["responses"],
          {name, example} <- examples(answer) do
        assert_valid(example, schema(answer), "#{path} #{status} #{name}")
        name
      end

    assert MapSet.new(checked) == MapSet.new(Map.keys(@document["components"]["examples"]))
  end

  test "the key file, the token endpoint's answer and its refusal are what their schemas allow" do
    for {name, file} <- [
          {"KeyFile", "key-file.json"},
          {"TokenResponse", "token-response.json"},
          {"TokenRefusal", "token-refusal.json"}
        ] do
      example = @examples |> Path.join(file) |> File.read!() |> Jason.decode!()

      assert @document["components"]["schemas"][name]["examples"] == [example], name
      assert_valid(example, %{"$ref" => "#/components/schemas/#{name}"}, name)
    end
  end

  test "the schemas refuse what they do not describe, so a check against them means something" do
    page = example("ViewPageWhole")

    for {value, name} <- [
          {Map.delete(example("Catalog"), "recipient"), "Catalog"},
          {Map.delete(page, "readAt"), "ViewPage"},
          {Map.put(page, "removed", nil), "ViewPage"},
          {"p1_short", "Pseudonym"},
          {"p1_7Zr0mQx2bH4kTn8sVw1yAa\n", "Pseudonym"},
          {%{"error" => "teapot", "message" => "m"}, "Refusal"}
        ] do
      refute valid?(value, built(%{"$ref" => "#/components/schemas/#{name}"})),
             "#{name}: #{inspect(value)}"
    end
  end

  describe "the role's answers" do
    setup do
      in_flight = :"ei_in_flight_#{System.unique_integer([:positive])}"
      start_supervised!(InFlight.child_spec(in_flight))
      %{opts: Endpoint.init(settings: @settings, rate: [requests: 600], in_flight: in_flight)}
    end

    test "each answer and refusal of the catalog is what the description says of its path and status",
         c do
      catalog = example("Catalog")
      export = example("ApplicationExport")

      for {path, template, mocked} <- [
            {"/v1/catalog", "/v1/catalog", {:ok, @recipient, catalog}},
            {"/v1/catalog/production/planning", "/v1/catalog/{environment}/{application}",
             {:ok, @recipient, export}},
            {"/v1/catalog", "/v1/catalog", {:error, :invalid_token}},
            {"/v1/catalog/staging/planning", "/v1/catalog/{environment}/{application}",
             {:error, :not_exported}},
            {"/v1/catalog", "/v1/catalog", {:error, {:rate_limited, 3}}},
            {"/v1/catalog", "/v1/catalog", {:error, :unavailable}}
          ] do
        expect(KeysMock, :pseudonym, fn -> String.duplicate("k", 32) end)
        expect(GovernanceMock, :catalog, fn _settings, _token, _fingerprint, _scope -> mocked end)

        if match?({:ok, _recipient, _answer}, mocked),
          do: expect(Ehos.RateLimitMock, :hit, fn _key, _window, _limit, 1 -> {:allow, 1} end)

        conn = Endpoint.call(with_token(conn(:get, path)), c.opts)
        assert_described(conn, template, inspect(mocked))
      end
    end

    test "each answer and refusal of the domain feed is what the description says of its path and status",
         c do
      feed = "/v1/domain/{environment}/{application}/feed"
      current = "/v1/domain/{environment}/{application}/current"

      for {path, template, mocked} <- [
            {"/v1/domain/production/planning/feed", feed, {:ok, @recipient, example("FeedPage")}},
            {"/v1/domain/production/planning/feed", feed,
             {:ok, @recipient, example("FeedPageEnd")}},
            {"/v1/domain/production/planning/feed", feed, {:error, :unknown_item}},
            {"/v1/domain/staging/planning/feed", feed, {:error, :not_exported}},
            {"/v1/domain/production/planning/feed", feed, {:error, :unavailable}},
            {"/v1/domain/production/planning/current", current,
             {:ok, @recipient, example("CurrentDocument")}},
            {"/v1/domain/production/planning/current", current, {:error, :no_document}},
            {"/v1/domain/production/planning/current", current, {:error, :rendering}},
            {"/v1/domain/production/planning/current", current, {:error, :invalid_token}}
          ] do
        expect(KeysMock, :pseudonym, fn -> String.duplicate("k", 32) end)

        if String.ends_with?(path, "feed"),
          do:
            expect(GovernanceMock, :feed, fn _settings, _token, _fp, _scope, _after, _limit ->
              mocked
            end),
          else: expect(GovernanceMock, :current, fn _settings, _token, _fp, _scope -> mocked end)

        if match?({:ok, _recipient, _answer}, mocked),
          do: expect(Ehos.RateLimitMock, :hit, fn _key, _window, _limit, 1 -> {:allow, 1} end)

        conn = Endpoint.call(with_token(conn(:get, path)), c.opts)
        assert_described(conn, template, inspect(mocked))
      end

      conn =
        Endpoint.call(
          with_token(conn(:get, "/v1/domain/production/planning/feed?limit=0")),
          c.opts
        )

      assert_described(conn, feed, "limit 0")
    end

    test "a request without a token, and the role's own rate, are what the description says", c do
      conn = Endpoint.call(conn(:get, "/v1/catalog"), c.opts)
      assert_described(conn, "/v1/catalog", "no token")

      expect(KeysMock, :pseudonym, fn -> String.duplicate("k", 32) end)

      expect(GovernanceMock, :catalog, fn _settings, _token, _fingerprint, _scope ->
        {:ok, @recipient, example("Catalog")}
      end)

      expect(Ehos.RateLimitMock, :hit, fn _key, _window, _limit, 1 -> {:deny, 30_000} end)

      conn = Endpoint.call(with_token(conn(:get, "/v1/catalog")), c.opts)
      assert_described(conn, "/v1/catalog", "the role's rate")
    end

    test "a path the role does not have is a refusal of the described form", c do
      conn = Endpoint.call(conn(:get, "/v2/catalog"), c.opts)

      assert conn.status == 404
      assert_valid(Jason.decode!(conn.resp_body), %{"$ref" => "#/components/schemas/Refusal"}, "")
    end

    test "the description it serves is this document", c do
      conn = Endpoint.call(conn(:get, "/openapi.json"), c.opts)
      assert Jason.decode!(conn.resp_body) == @document
    end
  end

  property "the role takes exactly the environment's and the application's names the description allows" do
    environment = built(%{"$ref" => "#/components/schemas/EnvironmentName"})
    application = built(%{"$ref" => "#/components/schemas/ApplicationName"})
    alphabet = Enum.concat([?a..?z, ?A..?B, ?0..?9, [?-, ?_, ?.]])

    check all name <- one_of([string(alphabet, max_length: 70), string(?a..?z, max_length: 66)]) do
      assert Router.route("GET", ["v1", "catalog", name, "planning"]) != :none ==
               valid?(name, environment),
             name

      assert Router.route("GET", ["v1", "catalog", "production", name]) != :none ==
               valid?(name, application),
             name

      assert Router.route("GET", ["v1", "domain", name, "planning", "feed"]) != :none ==
               valid?(name, environment),
             name

      assert Router.route("GET", ["v1", "domain", "production", name, "current"]) != :none ==
               valid?(name, application),
             name
    end
  end

  # The status and the body of `conn` are an answer the description gives for `template` and that
  # status, with the headers it names.
  defp assert_described(conn, template, what) do
    answer = resolved(@document["paths"][template]["get"]["responses"][to_string(conn.status)])
    assert answer, "#{template} does not describe #{conn.status} (#{what})"
    assert_valid(Jason.decode!(conn.resp_body), schema(answer), "#{template} #{what}")

    for {header, _described} <- answer["headers"] || %{} do
      assert [_value] = Plug.Conn.get_resp_header(conn, String.downcase(header)),
             "#{template} #{conn.status} without #{header}"
    end
  end

  defp assert_valid(value, schema, what) do
    case JSV.validate(value, built(schema)) do
      {:ok, _valid} -> :ok
      {:error, error} -> flunk("#{what}: #{inspect(JSV.normalize_error(error))}")
    end
  end

  defp valid?(value, root), do: match?({:ok, _valid}, JSV.validate(value, root))

  # A schema of the document, with the document's schemas under `$defs`, as JSV resolves them.
  defp built(schema) do
    %{"$defs" => @document["components"]["schemas"]}
    |> Map.merge(schema)
    |> JSON.encode!()
    |> String.replace("#/components/schemas/", "#/$defs/")
    |> JSON.decode!()
    |> Ehos.JsonSchema.ecma()
    |> JSV.build!(formats: true)
  end

  defp resolved(%{"$ref" => "#/components/responses/" <> name}),
    do: @document["components"]["responses"][name]

  defp resolved(answer), do: answer

  defp schema(answer), do: resolved(answer)["content"]["application/json"]["schema"]

  defp examples(answer) do
    for {_name, %{"$ref" => "#/components/examples/" <> name}} <-
          resolved(answer)["content"]["application/json"]["examples"] || %{},
        do: {name, example(name)}
  end

  defp example(name), do: @document["components"]["examples"][name]["value"]

  defp with_token(conn), do: Plug.Conn.put_req_header(conn, "authorization", "Bearer the-token")
end
