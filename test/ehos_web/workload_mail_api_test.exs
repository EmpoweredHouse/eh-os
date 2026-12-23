defmodule EhosWeb.WorkloadMailAPITest do
  # D-140's Confirmation, through the endpoint: an application's workload takes a credential of its
  # own with the client credentials grant and sends mail with it while its mail agreement holds;
  # a person's credential is refused there, and every refusal says why.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Swoosh.TestAssertions
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Credentials.Keys
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Mail.Agreements
  alias Ehos.Operator.Workload, as: OperatorWorkload
  alias Ehos.Repo
  alias Ehos.SignIn.{ClientsImpl, ClientsMock, Token}
  alias EhosWeb.LargeBodies

  @moduletag evidence: "D-140"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  setup :verify_on_exit!

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_apply_application_ok()

    mock_apply_deployment_ok()

    mock_fetch_from_deployments()

    document =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v7", "ehos_yaml" => "ehos.yaml/v6"})
      |> put_in(["needs", "mail"], %{"level" => "internal"})
      |> Jason.encode!()

    {private, public} = key()
    {:ok, deployment} = Deployments.deploy(admin, target, @image, document)
    reconcile(deployment, public)
    ledger = Repo.preload(deployment, :application).application

    %{
      conn: conn,
      admin: admin,
      administrator: administrator,
      target: target,
      ledger: ledger,
      private: private,
      public: public,
      client_id: "ledger/#{target.name}"
    }
  end

  # A key as the operator makes it: its private JWK, and the public half it reports.
  defp key do
    {:ok, workload} =
      OperatorWorkload.from_deployment(%{
        "spec" => %{
          "application" => "ledger",
          "environment" => "production",
          "image" => @image,
          "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
          "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"},
          "mail" => %{"level" => "internal"}
        }
      })

    json = OperatorWorkload.sign_in_key(workload)["stringData"]["client.jwk"]
    {:ok, public} = OperatorWorkload.public_key(json)
    {Jason.decode!(json), public}
  end

  # The operator's status: available, running its digest, with the key; the poller makes it active.
  defp reconcile(%Deployment{} = deployment, public) do
    Deployments.reconcile(
      %{
        deployment.object => %{
          "metadata" => %{"name" => deployment.object, "generation" => 1},
          "spec" => deployment.spec,
          "status" => %{
            "deployment" => deployment.id,
            "image" => deployment.image_digest,
            "clientKey" => public,
            "conditions" => [
              %{"type" => "Available", "status" => "True", "reason" => "Available"},
              %{"type" => "Progressing", "status" => "True", "reason" => "Done", "message" => "."}
            ]
          }
        }
      },
      pending_after: 30_000
    )
  end

  defp assertion(c, jwk \\ nil) do
    claims = %{
      "iss" => c.client_id,
      "sub" => c.client_id,
      "aud" => Credentials.issuer() <> Token.path(),
      "jti" => Ecto.UUID.generate(),
      "iat" => System.os_time(:second),
      "exp" => System.os_time(:second) + 60
    }

    jwk = jwk || c.private

    {_modules, token} =
      jwk
      |> JOSE.JWK.from_map()
      |> JOSE.JWT.sign(%{"alg" => "Ed25519", "kid" => jwk["kid"]}, claims)
      |> JOSE.JWS.compact()

    token
  end

  defp token_request(c, extra \\ %{}) do
    form =
      Map.merge(
        %{
          "grant_type" => "client_credentials",
          "client_assertion_type" => @assertion_type,
          "client_assertion" => assertion(c)
        },
        extra
      )

    c.conn
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(~p"/oauth/token", URI.encode_query(form))
  end

  defp credential(c) do
    body = c |> token_request() |> json_response(200)
    body["access_token"]
  end

  # With its length, as an HTTP client sends it.
  defp send_mail(token, body, headers \\ []) do
    json = Jason.encode!(body)

    build_conn()
    |> prepend_req_headers(headers)
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
    |> put_req_header("content-length", Integer.to_string(byte_size(json)))
    |> post(~p"/api/v1/mail", json)
  end

  # A large message holds the node's place until the process that sent it ends, as a connection's
  # does after its answer: sent from a task, and the place free again once the task has ended.
  defp send_large(token, body) do
    conn = fn -> send_mail(token, body) end |> Task.async() |> Task.await(30_000)
    await_free()
    conn
  end

  # The registry drops a process's place once it learns the process ended.
  defp await_free(tries \\ 100) do
    case LargeBodies.hold(build_conn(), :mail, "test") do
      {:ok, _conn} ->
        LargeBodies.release(:mail)

      {:busy, _holders} when tries > 0 ->
        Process.sleep(10)
        await_free(tries - 1)

      {:busy, holders} ->
        flunk("the node's place for a large body is still held, by #{inspect(holders)}")
    end
  end

  defp stop(pid) do
    ref = Process.monitor(pid)
    Process.unlink(pid)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}
  end

  defp body(c),
    do: %{"to" => [%{"person" => c.administrator.id}], "subject" => "Hello", "text" => "Hello."}

  test "sends while agreed, and refuses at once after a withdrawal", c do
    token = credential(c)

    assert %{"error" => "not_agreed", "reasons" => [_]} =
             token |> send_mail(body(c)) |> json_response(403)

    {:ok, _} = Agreements.agree(c.admin, c.ledger.id, c.target.id, %{level: :internal})

    assert %{"messages" => [%{"sent" => true, "message_id" => "<" <> _, "to" => to}]} =
             token |> send_mail(body(c)) |> json_response(200)

    assert to == %{"person" => c.administrator.id}
    assert_email_sent(to: [{"", c.administrator.email}])

    {:ok, _} = Agreements.withdraw(c.admin, c.ledger.id, c.target.id)

    assert token |> send_mail(body(c)) |> json_response(403) == %{
             "error" => "not_agreed",
             "message" =>
               "This application cannot send mail here now. No mail agreement is given for it, or no active deployment of it here asks for mail. Someone who holds ehos.mail.manage gives the mail agreement on the Installation page.",
             "reasons" => [
               "no mail agreement is given for this application in this environment, or no active deployment of it here asks for mail"
             ]
           }

    assert_no_email_sent()
  end

  # D-147: a call named by an Idempotency-Key, repeated, sends once and is answered the same.
  @tag evidence: "D-147"
  test "answers a repeat of an Idempotency-Key with what the first sent, and sends nothing", c do
    {:ok, _} = Agreements.agree(c.admin, c.ledger.id, c.target.id, %{level: :internal})
    token = credential(c)
    key = [{"idempotency-key", Ecto.UUID.generate()}]

    first = token |> send_mail(body(c), key) |> json_response(200)
    assert_email_sent(to: [{"", c.administrator.email}])
    assert token |> send_mail(body(c), key) |> json_response(200) == first
    assert_no_email_sent()

    assert %{"error" => "idempotency_key_reused", "reasons" => [_]} =
             token |> send_mail(%{body(c) | "text" => "Another."}, key) |> json_response(422)

    assert %{"error" => "invalid", "reasons" => ["Idempotency-Key: " <> _]} =
             token
             |> send_mail(body(c), [{"idempotency-key", "k-1"}, {"idempotency-key", "k-2"}])
             |> json_response(422)

    assert_no_email_sent()
  end

  test "refuses a person's credential, and a message beyond the agreement or not one", c do
    {:ok, _} = Agreements.agree(c.admin, c.ledger.id, c.target.id, %{level: :internal})
    {:ok, %{token: person}} = ehos_credential(c.administrator)

    assert person |> send_mail(body(c)) |> json_response(403) == %{
             "error" => "forbidden",
             "message" => "Only an application's workload sends mail through EHOS.",
             "reasons" => ["only an application's workload sends mail through EHOS"]
           }

    token = credential(c)

    assert %{"error" => "beyond_agreement", "reasons" => ["to[0].address: " <> _]} =
             token
             |> send_mail(%{body(c) | "to" => [%{"address" => "client@example.org"}]})
             |> json_response(403)

    assert %{"error" => "invalid", "reasons" => reasons} =
             token |> send_mail(%{"to" => []}) |> json_response(422)

    assert "to: must list from 1 to 50 recipients" in reasons
    assert_no_email_sent()

    assert [_, _, _] =
             Repo.all(from e in Event, where: e.action == "mail.send" and e.outcome == :refused)
  end

  test "reads a message past the parsers' 8 MB here, and nowhere else", c do
    {:ok, _} = Agreements.agree(c.admin, c.ledger.id, c.target.id, %{level: :internal})
    data = :binary.copy("0123456789", 700_000)

    body =
      Map.put(body(c), "attachments", [
        %{
          "filename" => "big.txt",
          "content_type" => "text/plain",
          "content" => Base.encode64(data)
        }
      ])

    assert byte_size(Jason.encode!(body)) > 8_000_000

    conn = c |> credential() |> send_large(body)
    assert %{"messages" => [%{"sent" => true}]} = json_response(conn, 200)
    # The process that read it ends with the connection, and gives the node's place back.
    assert get_resp_header(conn, "connection") == ["close"]

    assert_email_sent(fn email -> assert hd(email.attachments).data == data end)

    # #980: without a credential that verifies, the route reads no more than any other, and answers
    # a body past that 401 with its challenge, not 413, so a workload whose credential EHOS no
    # longer takes, as after its keys rotate, learns to take a new one.
    # The workload's own credential, signed by a key EHOS no longer holds: a credential taken before
    # its keys rotated.
    {:ok, %{"sub" => workload}} = c |> credential() |> Credentials.verify("ehos")
    %{kid: kid, jwk: jwk} = Keys.generate().current
    {_modules, map} = JOSE.JWK.to_map(jwk)

    {:ok, rotated_out, _claims} =
      Joken.encode_and_sign(
        %{
          "iss" => Credentials.issuer(),
          "sub" => workload,
          "aud" => "ehos",
          "exp" => System.os_time(:second) + 600
        },
        Joken.Signer.create("Ed25519", map, %{"kid" => kid})
      )

    for {header, error} <- [
          {[], "missing"},
          {[{"authorization", "Bearer not-a-credential"}], "malformed"},
          {[{"authorization", "Bearer #{rotated_out}"}], "unknown_key"}
        ] do
      conn =
        Enum.reduce(header, build_conn(), fn {name, value}, conn ->
          put_req_header(conn, name, value)
        end)
        |> put_req_header("content-type", "application/json")
        |> post(~p"/api/v1/mail", Jason.encode!(body))

      assert %{"error" => ^error} = json_response(conn, 401)
      assert [~s(Bearer realm="ehos") <> _] = get_resp_header(conn, "www-authenticate")
      # Over HTTP/1 the parser read part of the body, so the connection ends with this answer.
      assert get_resp_header(conn, "connection") == ["close"]
    end

    {:ok, %{token: person}} = ehos_credential(c.administrator)

    assert_error_sent 413, fn ->
      build_conn()
      |> put_req_header("authorization", "Bearer #{person}")
      |> put_req_header("content-type", "application/json")
      |> post(~p"/api/v1/people", Jason.encode!(body))
    end
  end

  test "reads one large message at a time on a node, and answers another 429", c do
    {:ok, _} = Agreements.agree(c.admin, c.ledger.id, c.target.id, %{level: :internal})
    data = :binary.copy("0123456789", 700_000)
    token = credential(c)

    past_8_mb =
      Map.put(body(c), "attachments", [
        %{
          "filename" => "big.txt",
          "content_type" => "text/plain",
          "content" => Base.encode64(data)
        }
      ])

    # About 3 MB, its text escaped throughout: past the heap Plug decodes a body in by default.
    text = String.duplicate(<<1>>, 256 * 1024)
    escaped = Map.merge(body(c), %{"text" => text, "html" => text})
    assert byte_size(Jason.encode!(escaped)) < 8_000_000

    # Another large message, read and not yet answered.
    test = self()

    holder =
      spawn_link(fn ->
        {:ok, _conn} = LargeBodies.hold(build_conn(), :mail, "another-workload")
        send(test, :held)
        Process.sleep(:infinity)
      end)

    assert_receive :held

    log =
      capture_log(fn ->
        for body <- [past_8_mb, escaped] do
          conn = send_mail(token, body)

          assert json_response(conn, 429) == %{
                   "error" => "too_many_calls",
                   "message" => "Too many calls. Try again in 15 seconds."
                 }

          assert get_resp_header(conn, "retry-after") == ["15"]
          # Part of the body is unread, so over HTTP/1 the connection ends with this answer.
          assert get_resp_header(conn, "connection") == ["close"]
        end
      end)

    {:ok, %{"sub" => workload}} = Credentials.verify(token, "ehos")

    assert log =~
             "A large message of workload #{workload} was refused: the node reads one of " <>
               "workload another-workload"

    refute_email_sent()

    # A message within 8 MB and Plug's default heap costs what any body does.
    conn = send_mail(token, body(c))
    assert %{"messages" => [%{"sent" => true}]} = json_response(conn, 200)
    assert get_resp_header(conn, "connection") == []

    stop(holder)
    await_free()

    for body <- [past_8_mb, escaped] do
      assert %{"messages" => [%{"sent" => true}]} =
               token |> send_large(body) |> json_response(200)
    end
  end

  test "reads a message as large as it takes, its text and HTML escaped throughout", c do
    {:ok, _} = Agreements.agree(c.admin, c.ledger.id, c.target.id, %{level: :internal})
    # JSON writes each character as \u0001: past the heap Plug decodes a body in by default.
    text = String.duplicate(<<1>>, 256 * 1024)
    content = Base.encode64(:binary.copy("0123456789abcdef", 32 * 1024))

    attachments =
      for n <- 1..20,
          do: %{
            "filename" => "part-#{n}.txt",
            "content_type" => "text/plain",
            "content" => content
          }

    body = Map.merge(body(c), %{"text" => text, "html" => text, "attachments" => attachments})

    assert %{"messages" => [%{"sent" => true}]} =
             c |> credential() |> send_large(body) |> json_response(200)

    assert_email_sent(fn email -> assert email.text_body == text end)
  end

  test "decodes a body within its limit in a bounded heap", c do
    # About 13 MB, within the length the route reads, and more than its heap holds decoded.
    dense = "[" <> String.duplicate("{},", div(Ehos.Mail.max_body_bytes(), 4)) <> "{}]"
    assert byte_size(dense) < Ehos.Mail.max_body_bytes() - 100
    token = credential(c)

    body = ~s({"attachments":#{dense}})

    # Refused in the node's place, which the connection gives back as it ends with the answer.
    fn ->
      assert_error_sent 413, fn ->
        build_conn()
        |> put_req_header("authorization", "Bearer #{token}")
        |> put_req_header("content-type", "application/json")
        |> put_req_header("content-length", Integer.to_string(byte_size(body)))
        |> post(~p"/api/v1/mail", body)
      end
    end
    |> Task.async()
    |> Task.await(30_000)

    await_free()
  end

  test "answers mail_disabled while the installation sends no mail", c do
    {:ok, _} = Agreements.agree(c.admin, c.ledger.id, c.target.id, %{level: :internal})
    mock_mail_disabled()

    assert c |> credential() |> send_mail(body(c)) |> json_response(503) == %{
             "error" => "mail_disabled",
             "message" => "This installation sends no mail.",
             "reasons" => ["this installation sends no mail"]
           }
  end

  # The clients of sign-in are those the deployments make, as in a release.
  defp mock_fetch_from_deployments,
    do: stub(ClientsMock, :fetch, &ClientsImpl.fetch/1)

  defp mock_mail_disabled, do: Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)
end
