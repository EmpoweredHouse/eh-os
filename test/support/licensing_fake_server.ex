defmodule Ehos.LicensingFakeServer do
  @moduledoc """
  A license server that answers from the protocol's examples (D-212, the licensing plan's
  decision 5), for the tests of the installation's client. Each request must be the one the next
  example names, by method and path, and must carry what that example's request carries: an
  assertion or a report signed with the installation's test key, of the same `typ`, with the same
  claims' names, addressed to the same server. It is answered with the example's response, byte
  for byte as its file holds it, and kept, so a test reads what the client sent.

  The installation's test key is the installation's own (`install_identity!/0`), and the release
  trusts the four test signing keys with their editions and roles (`keys/0`).
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import ExUnit.Assertions

  alias Ehos.Licensing.{InstallationKey, Keys}
  alias Ehos.LicensingProtocolExamples, as: Examples
  alias Ehos.Repo

  @doc "The example `name`, as its file holds it."
  @spec example(String.t()) :: map()
  def example(name),
    do: Examples.dir() |> Path.join(name <> ".json") |> File.read!() |> Jason.decode!()

  @doc "The installation's identity is the examples' installation key."
  @spec install_identity!() :: :ok
  def install_identity! do
    key = Examples.keys()["installation"]
    {_modules, private} = JOSE.JWK.to_map(key.jwk)

    {1, _rows} =
      Repo.insert_all(InstallationKey, [%{id: true, kid: key.kid, private_jwk: private}],
        on_conflict: {:replace, [:kid, :private_jwk]},
        conflict_target: [:id]
      )

    :ok
  end

  @doc "A release's keys that trust the test keys, each with its edition and role, and revoke none."
  @spec keys() :: Keys.t()
  def keys do
    roles = %{
      "ce" => {:ce, :signing},
      "ee" => {:ee, :signing},
      "ce_standby" => {:ce, :standby},
      "ee_standby" => {:ee, :standby}
    }

    trusted =
      Map.new(roles, fn {role, {edition, kind}} ->
        key = Examples.keys()[role]
        {key.kid, %{jwk: JOSE.JWK.to_public(key.jwk), edition: edition, role: kind}}
      end)

    %Keys{keys: trusted, revoked_kids: MapSet.new(), revoked_jtis: %{}}
  end

  @doc """
  Starts a server that answers the examples `names`, in their order. Answers its handle: give
  `plug/1` to the client, and read `requests/1` after.
  """
  @spec start([String.t()]) :: pid()
  def start(names) do
    {:ok, pid} = Agent.start_link(fn -> %{next: Enum.map(names, &example/1), seen: []} end)
    pid
  end

  @doc "Req.Test's `plug:` that answers from the server `server`."
  @spec plug(pid()) :: (Plug.Conn.t() -> Plug.Conn.t())
  def plug(server), do: &answer(server, &1)

  @doc "What the client sent, each as `{path, form or body}`, in order."
  @spec requests(pid()) :: [{String.t(), map() | String.t()}]
  def requests(server), do: server |> Agent.get(& &1.seen) |> Enum.reverse()

  defp answer(server, conn) do
    example =
      Agent.get_and_update(server, fn
        %{next: [example | rest]} = state -> {example, %{state | next: rest}}
        %{next: []} = state -> {nil, state}
      end)

    assert example, "the client sent #{conn.request_path} after the last example"
    request = example["request"]
    assert conn.method == request["method"]
    assert conn.request_path == request["path"]
    {:ok, body, conn} = Plug.Conn.read_body(conn)
    sent = sent(conn, body, request)
    Agent.update(server, &%{&1 | seen: [{conn.request_path, sent} | &1.seen]})

    response = example["response"]

    conn =
      Enum.reduce(response["headers"], conn, fn {name, value}, conn ->
        Plug.Conn.put_resp_header(conn, name, value)
      end)

    Plug.Conn.send_resp(conn, response["status"], Jason.encode!(response["body"]))
  end

  defp sent(conn, body, %{"form" => form}) do
    assert Plug.Conn.get_req_header(conn, "content-type") == [
             "application/x-www-form-urlencoded"
           ]

    sent = URI.decode_query(body)
    assert Map.keys(sent) |> Enum.sort() == form |> Map.keys() |> Enum.sort()
    assert sent["client_id"] == form["client_id"]
    assert_signed(sent["client_assertion"], form["client_assertion"])
    sent
  end

  defp sent(conn, body, %{"body" => report}) do
    assert Plug.Conn.get_req_header(conn, "content-type") == ["application/jwt"]
    assert_signed(body, report)
    body
  end

  # The token holds under the installation's key, and has the example's header and the same
  # claims' names, with the same issuer, and the examples' server as its audience.
  defp assert_signed(token, example_token) do
    key = Examples.keys()["installation"]
    # A token that does not hold fails the request here, and so the test.
    {true, payload, _jws} = JOSE.JWS.verify_strict(key.jwk, ["Ed25519"], token)
    claims = Jason.decode!(payload)
    expected = example_token |> JOSE.JWS.peek_payload() |> Jason.decode!()
    header = token |> JOSE.JWS.peek_protected() |> Jason.decode!()
    assert header == example_token |> JOSE.JWS.peek_protected() |> Jason.decode!()
    assert Enum.sort(Map.keys(claims)) == Enum.sort(Map.keys(expected))
    assert Map.take(claims, ["iss", "sub", "cnf"]) == Map.take(expected, ["iss", "sub", "cnf"])
    assert claims["aud"] == Examples.server()
  end
end
