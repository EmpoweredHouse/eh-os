defmodule Ehos.DataAccess.GatewayTest do
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures, only: [person_fixture: 0]
  import Ehos.AuthorityFixtures, only: [bind_role: 3, environment_fixture: 1]
  import Ehos.ResourcesFixtures, only: [resource_fixture: 1]

  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.DataAccess
  alias Ehos.DataAccess.{ClusterMock, Session, Tunnel}
  alias Ehos.DataAccessFixtures
  alias Ehos.RateLimits
  alias Ehos.Repo

  setup do
    application = Repo.insert!(%Application{name: "ledger#{System.unique_integer([:positive])}"})
    staging = environment_fixture(%{type: "ephemeral"})
    resource = resource_fixture(serves: nil)
    person = person_fixture()

    binding = bind_role(person, "ehos.data_reader", {:application, application.id, staging.id})

    key = DataAccessFixtures.session_key()
    c = %{application: application, staging: staging, resource: resource, key: key}
    session = insert_session(c, person)

    Map.merge(c, %{person: person, binding: binding, session: session})
  end

  describe "resolving a tunnel" do
    test "answers the session's instance and end for its key, and reserves a slot", c do
      tunnel = Ecto.UUID.generate()

      assert DataAccess.resolve_tunnel(request(c, tunnel: tunnel)) ==
               {:ok,
                %{
                  host: "#{c.resource.name}-rw.ehos-data.svc",
                  port: 5432,
                  expires_at: c.session.expires_at
                }}

      assert [%Tunnel{id: ^tunnel, replica: "gateway-0"}] = slots(c.session)
    end

    test "refuses another key, an unknown session and a malformed request alike, reserving nothing",
         c do
      other = DataAccessFixtures.session_key()

      for request <- [
            request(c, key: other.fingerprint),
            request(c, session: Ecto.UUID.generate()),
            request(c, session: "not-a-session"),
            request(c, key: "not base64!"),
            request(c, tunnel: "not-a-tunnel"),
            Map.delete(request(c), "replica"),
            %{}
          ] do
        assert DataAccess.resolve_tunnel(request) == {:error, :refused}
      end

      assert slots(c.session) == []
    end

    test "refuses past the session's three tunnels, until a replica's slot lapses", c do
      for _ <- 1..3, do: assert({:ok, _target} = DataAccess.resolve_tunnel(request(c)))

      assert DataAccess.resolve_tunnel(request(c)) == {:error, :too_many}

      lapsed = DateTime.add(DateTime.utc_now(), -31, :second)
      [first | _rest] = slots(c.session)
      Repo.update!(Ecto.Changeset.change(first, reported_at: lapsed))

      assert {:ok, _target} = DataAccess.resolve_tunnel(request(c))
      assert length(slots(c.session)) == 3
    end

    test "refuses a session that ended or expired with why, and one still opening as unknown",
         c do
      ended = insert_session(c, c.person, ended_at: DateTime.utc_now(), end_reason: :deployment)

      assert DataAccess.resolve_tunnel(request(c, session: ended.id)) ==
               {:error, {:ended, :deployment}}

      expired =
        insert_session(c, person_fixture(), expires_at: DateTime.add(DateTime.utc_now(), -1))

      assert DataAccess.resolve_tunnel(request(c, session: expired.id)) ==
               {:error, {:ended, :expired}}

      opening = insert_session(c, person_fixture(), applied_at: nil)
      assert DataAccess.resolve_tunnel(request(c, session: opening.id)) == {:error, :refused}
    end

    @tag evidence: "FM-20"
    test "ends the session as revoked when its person no longer holds the right, recorded", c do
      Hammox.expect(ClusterMock, :end_session, fn name, _at ->
        assert name == Session.object_name(c.session)
        :ok
      end)

      Repo.delete!(c.binding)

      assert DataAccess.resolve_tunnel(request(c)) == {:error, {:ended, :revoked}}

      assert %Session{end_reason: :revoked, verifier: nil} = Repo.get(Session, c.session.id)
      assert [%Event{details: %{"reason" => "revoked"}}] = events("data.session.end")
      assert slots(c.session) == []
    end
  end

  describe "recording a refused tunnel" do
    @tag evidence: "FM-21"
    test "records another key against the session's person, by nobody, and nothing for a session that is not",
         c do
      other = DataAccessFixtures.session_key()

      for request <- [request(c, session: Ecto.UUID.generate()), request(c, session: "nope"), %{}] do
        assert DataAccess.resolve_tunnel(request) == {:error, :refused}
      end

      assert events("data.session.tunnel") == []

      assert DataAccess.resolve_tunnel(request(c, key: other.fingerprint)) == {:error, :refused}

      assert [event] = events("data.session.tunnel")

      assert Map.take(event, [:outcome, :reason, :actor_id, :via, :subject_id, :details]) == %{
               outcome: :refused,
               reason: "not_the_key",
               actor_id: nil,
               via: :api,
               subject_id: c.person.id,
               details: %{"session" => c.session.id, "replica" => "gateway-0"}
             }

      assert {event.application_id, event.environment_id} == {c.application.id, c.staging.id}
    end

    @tag evidence: "FM-21"
    test "records a refusal after the session's key as its person's: three tunnels, ended, opening",
         c do
      for _ <- 1..3, do: assert({:ok, _target} = DataAccess.resolve_tunnel(request(c)))
      assert DataAccess.resolve_tunnel(request(c)) == {:error, :too_many}

      ended = insert_session(c, c.person, ended_at: DateTime.utc_now(), end_reason: :deployment)

      assert DataAccess.resolve_tunnel(request(c, session: ended.id)) ==
               {:error, {:ended, :deployment}}

      waiting = person_fixture()
      opening = insert_session(c, waiting, applied_at: nil)
      assert DataAccess.resolve_tunnel(request(c, session: opening.id)) == {:error, :refused}

      assert events("data.session.tunnel")
             |> Enum.map(&{&1.reason, &1.actor_id, &1.subject_id, &1.details})
             |> Enum.sort() ==
               Enum.sort([
                 {"too_many", c.person.id, c.person.id,
                  %{"session" => c.session.id, "replica" => "gateway-0"}},
                 {"ended", c.person.id, c.person.id,
                  %{"session" => ended.id, "replica" => "gateway-0", "end_reason" => "deployment"}},
                 {"not_applied", waiting.id, waiting.id,
                  %{"session" => opening.id, "replica" => "gateway-0"}}
               ])
    end

    @tag evidence: "FM-21"
    test "does not record a refusal of either kind past the session's bound, and records another session's",
         c do
      other = DataAccessFixtures.session_key()
      by_key = "data.session.tunnel_refused:session:#{c.session.id}"
      in_decision = "data.session.tunnel_refused_in_decision:session:#{c.session.id}"
      RateLimits.stub_hits(%{by_key => {:deny, 0}, in_decision => {:deny, 0}})

      for _ <- 1..3, do: assert({:ok, _target} = DataAccess.resolve_tunnel(request(c)))
      assert DataAccess.resolve_tunnel(request(c)) == {:error, :too_many}
      assert DataAccess.resolve_tunnel(request(c, key: other.fingerprint)) == {:error, :refused}

      assert_received {:hit, ^by_key, 60_000, 60, 1}
      assert_received {:hit, ^in_decision, 60_000, 60, 1}
      assert events("data.session.tunnel") == []

      opening = insert_session(c, person_fixture(), applied_at: nil)
      assert DataAccess.resolve_tunnel(request(c, session: opening.id)) == {:error, :refused}
      assert [%Event{reason: "not_applied"}] = events("data.session.tunnel")
    end

    test "records a refusal on the pool it is given, the gateway's", c do
      test = self()
      pool = Process.whereis(Repo)

      Hammox.stub(Ehos.RateLimitMock, :hit, fn _key, _window, _limit, _increment ->
        send(test, {:counted_on, Repo.get_dynamic_repo()})
        {:allow, 1}
      end)

      other = DataAccessFixtures.session_key()

      assert DataAccess.resolve_tunnel(request(c, key: other.fingerprint), repo: pool) ==
               {:error, :refused}

      assert_received {:counted_on, ^pool}
      assert [%Event{reason: "not_the_key"}] = events("data.session.tunnel")
    end

    @tag evidence: "FM-21"
    test "does not record another key past the replica's bound, whichever session it names", c do
      other = DataAccessFixtures.session_key()
      replica = "data.session.tunnel_refused:replica:gateway-0"
      RateLimits.stub_hits(%{replica => {:deny, 0}})

      assert DataAccess.resolve_tunnel(request(c, key: other.fingerprint)) == {:error, :refused}

      session = "data.session.tunnel_refused:session:#{c.session.id}"
      assert_received {:hit, ^session, 60_000, 60, 1}
      assert_received {:hit, ^replica, 60_000, 60, 1}
      assert events("data.session.tunnel") == []

      another = insert_session(c, person_fixture())

      assert DataAccess.resolve_tunnel(request(c, session: another.id, key: other.fingerprint)) ==
               {:error, :refused}

      another_key = "data.session.tunnel_refused:session:#{another.id}"
      assert_received {:hit, ^another_key, 60_000, 60, 1}
      assert_received {:hit, ^replica, 60_000, 60, 1}
      assert events("data.session.tunnel") == []

      ended = insert_session(c, c.person, ended_at: DateTime.utc_now(), end_reason: :ended)

      assert DataAccess.resolve_tunnel(request(c, session: ended.id)) ==
               {:error, {:ended, :ended}}

      assert [%Event{reason: "ended"}] = events("data.session.tunnel")
    end
  end

  describe "ending a revoked session after the answer" do
    test "ends it under the supervisor it is given", c do
      Hammox.expect(ClusterMock, :end_session, fn _name, _at -> :ok end)
      ending = start_supervised!({Task.Supervisor, max_children: 5})
      Repo.delete!(c.binding)

      assert DataAccess.resolve_tunnel(request(c), ending: ending) == {:error, {:ended, :revoked}}

      for pid <- Task.Supervisor.children(ending) do
        ref = Process.monitor(pid)
        assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 1_000
      end

      assert %Session{end_reason: :revoked} = Repo.get(Session, c.session.id)
    end

    test "ends its row before the answer when the supervisor is full, and leaves its object to the watch",
         c do
      ending = start_supervised!({Task.Supervisor, max_children: 0})
      Repo.delete!(c.binding)

      assert DataAccess.resolve_tunnel(request(c), ending: ending) == {:error, {:ended, :revoked}}
      assert %Session{end_reason: :revoked} = Repo.get(Session, c.session.id)
    end
  end

  describe "a replica's check" do
    test "keeps what it reports open, releases and acknowledges what it closed, and closes nothing",
         c do
      {open, closed} = {Ecto.UUID.generate(), Ecto.UUID.generate()}
      {:ok, _} = DataAccess.resolve_tunnel(request(c, tunnel: open))
      {:ok, _} = DataAccess.resolve_tunnel(request(c, tunnel: closed))

      assert check(%{
               "replica" => "gateway-0",
               "open" => [tunnel(open, c.session)],
               "closed" => [tunnel(closed, c.session)]
             }) == {:ok, %{close: [], acknowledged: [closed]}}

      assert [%Tunnel{id: ^open}] = slots(c.session)
    end

    test "releases only the replica's own slots when it reports a tunnel closed", c do
      tunnel = Ecto.UUID.generate()
      {:ok, _} = DataAccess.resolve_tunnel(request(c, tunnel: tunnel))

      assert check(%{
               "replica" => "gateway-1",
               "open" => [],
               "closed" => [tunnel(tunnel, c.session)]
             }) == {:ok, %{close: [], acknowledged: [tunnel]}}

      assert [%Tunnel{id: ^tunnel, replica: "gateway-0"}] = slots(c.session)
    end

    test "keeps a slot it has not reported yet until it lapses, as its tunnel may register later",
         c do
      {:ok, _} = DataAccess.resolve_tunnel(request(c))
      [slot] = slots(c.session)
      # Resolved 29 seconds ago and never reported since.
      at = DateTime.add(DateTime.utc_now(), -29, :second)
      Repo.update!(Ecto.Changeset.change(slot, inserted_at: at, reported_at: at))

      assert check(%{"replica" => "gateway-0", "open" => [], "closed" => []}) ==
               {:ok, %{close: [], acknowledged: []}}

      assert [%Tunnel{}] = slots(c.session)
    end

    test "releases a slot it reported open once and now leaves out", c do
      tunnel = Ecto.UUID.generate()
      {:ok, _} = DataAccess.resolve_tunnel(request(c, tunnel: tunnel))
      report = fn open -> %{"replica" => "gateway-0", "open" => open, "closed" => []} end

      assert {:ok, _} = check(report.([tunnel(tunnel, c.session)]))
      assert [%Tunnel{id: ^tunnel}] = slots(c.session)

      assert {:ok, _} = check(report.([]))
      assert slots(c.session) == []
    end

    test "releases nothing a later report confirmed when an earlier one is applied after it", c do
      tunnel = Ecto.UUID.generate()
      {:ok, _} = DataAccess.resolve_tunnel(request(c, tunnel: tunnel))
      earlier = DateTime.add(DateTime.utc_now(), -5, :second)

      # The later report, which has the tunnel, is applied first.
      assert {:ok, _} =
               check(%{
                 "replica" => "gateway-0",
                 "open" => [tunnel(tunnel, c.session)],
                 "closed" => []
               })

      # The earlier one, taken before the tunnel registered, arrives late.
      assert {:ok, _} =
               check(%{"replica" => "gateway-0", "open" => [], "closed" => []}, earlier)

      assert [%Tunnel{id: ^tunnel}] = slots(c.session)
    end

    test "orders a replica's reports by its own clock, whichever arrives first", c do
      tunnel = Ecto.UUID.generate()
      {:ok, _} = DataAccess.resolve_tunnel(request(c, tunnel: tunnel))
      now = DateTime.utc_now()

      # The later report names the tunnel and arrives first.
      assert {:ok, _} =
               check(
                 %{
                   "replica" => "gateway-0",
                   "open" => [tunnel(tunnel, c.session)],
                   "closed" => []
                 },
                 now
               )

      # The earlier one, taken before the tunnel registered, arrives after it.
      assert {:ok, _} =
               check(
                 %{
                   "replica" => "gateway-0",
                   "open" => [],
                   "closed" => [],
                   "asOf" => now |> DateTime.add(-5, :second) |> DateTime.to_iso8601()
                 },
                 DateTime.add(now, 1, :second)
               )

      assert [%Tunnel{id: ^tunnel}] = slots(c.session)
    end

    test "lets a stale report release what it reports closed, and nothing it leaves out", c do
      {closing, kept} = {Ecto.UUID.generate(), Ecto.UUID.generate()}
      {:ok, _} = DataAccess.resolve_tunnel(request(c, tunnel: closing))
      {:ok, _} = DataAccess.resolve_tunnel(request(c, tunnel: kept))
      now = DateTime.utc_now()
      both = [tunnel(closing, c.session), tunnel(kept, c.session)]

      assert {:ok, _} = check(%{"replica" => "gateway-0", "open" => both, "closed" => []}, now)

      assert {:ok, %{acknowledged: [^closing]}} =
               check(
                 %{
                   "replica" => "gateway-0",
                   "open" => [],
                   "closed" => [tunnel(closing, c.session)],
                   "asOf" => now |> DateTime.add(-5, :second) |> DateTime.to_iso8601()
                 },
                 DateTime.add(now, 1, :second)
               )

      assert [%Tunnel{id: ^kept}] = slots(c.session)
    end

    test "refuses a report that does not say when it was taken" do
      for as_of <- [nil, "not a time"] do
        report =
          %{"replica" => "gateway-0", "open" => [], "closed" => []}
          |> then(&if(as_of, do: Map.put(&1, "asOf", as_of), else: &1))

        assert DataAccess.check_tunnels(report, received: DateTime.utc_now()) ==
                 {:error, :invalid}
      end
    end

    test "brings back no slot whose close was taken when an older report is applied late", c do
      tunnel = Ecto.UUID.generate()
      {:ok, _} = DataAccess.resolve_tunnel(request(c, tunnel: tunnel))
      older = DateTime.add(DateTime.utc_now(), -5, :second)
      open = %{"replica" => "gateway-0", "open" => [tunnel(tunnel, c.session)], "closed" => []}

      assert {:ok, _} = check(open)

      assert {:ok, _} =
               check(%{
                 "replica" => "gateway-0",
                 "open" => [],
                 "closed" => [tunnel(tunnel, c.session)]
               })

      assert slots(c.session) == []

      # Taken while the tunnel was still open, it arrives after its close was taken.
      assert {:ok, _} = check(open, older)
      assert slots(c.session) == []
    end

    test "lets an older report applied late refresh a slot, never move it back", c do
      tunnel = Ecto.UUID.generate()
      {:ok, _} = DataAccess.resolve_tunnel(request(c, tunnel: tunnel))
      open = %{"replica" => "gateway-0", "open" => [tunnel(tunnel, c.session)], "closed" => []}
      now = DateTime.utc_now()

      assert {:ok, _} = check(open, now)
      assert {:ok, _} = check(open, DateTime.add(now, -5, :second))

      assert [%Tunnel{reported_at: ^now}] = slots(c.session)
    end

    test "keeps a lapsed slot that a check reports open, and lets a reported close win", c do
      tunnel = Ecto.UUID.generate()
      {:ok, _} = DataAccess.resolve_tunnel(request(c, tunnel: tunnel))
      [slot] = slots(c.session)
      lapsed = DateTime.add(DateTime.utc_now(), -31, :second)
      Repo.update!(Ecto.Changeset.change(slot, inserted_at: lapsed, reported_at: lapsed))

      assert {:ok, _} =
               check(%{
                 "replica" => "gateway-0",
                 "open" => [tunnel(tunnel, c.session)],
                 "closed" => []
               })

      assert [%Tunnel{id: ^tunnel}] = slots(c.session)

      assert check(%{
               "replica" => "gateway-0",
               "open" => [tunnel(tunnel, c.session)],
               "closed" => [tunnel(tunnel, c.session)]
             }) == {:ok, %{close: [], acknowledged: [tunnel]}}

      assert slots(c.session) == []
    end

    test "names the sessions whose tunnels close: ended, expired, gone", c do
      ended = insert_session(c, c.person, ended_at: DateTime.utc_now(), end_reason: :ended)

      expired =
        insert_session(c, person_fixture(), expires_at: DateTime.add(DateTime.utc_now(), -1))

      gone = Ecto.UUID.generate()

      assert {:ok, %{close: close}} =
               check(%{
                 "replica" => "gateway-1",
                 "open" =>
                   Enum.map(
                     [c.session.id, ended.id, expired.id, gone],
                     &tunnel(Ecto.UUID.generate(), &1)
                   ),
                 "closed" => []
               })

      assert Enum.sort_by(close, & &1.session) ==
               Enum.sort_by(
                 [
                   %{session: ended.id, end_reason: :ended},
                   %{session: expired.id, end_reason: :expired},
                   %{session: gone, end_reason: :gone}
                 ],
                 & &1.session
               )

      assert [%Tunnel{replica: "gateway-1"}] = slots(c.session)
    end

    @tag evidence: "FM-20"
    test "ends a session whose person lost the right, and names it revoked", c do
      Hammox.expect(ClusterMock, :end_session, fn _name, _at -> :ok end)
      {:ok, _} = DataAccess.resolve_tunnel(request(c))
      Repo.delete!(c.binding)
      [slot] = slots(c.session)

      assert check(%{
               "replica" => "gateway-0",
               "open" => [tunnel(slot.id, c.session)],
               "closed" => []
             }) ==
               {:ok, %{close: [%{session: c.session.id, end_reason: :revoked}], acknowledged: []}}

      assert %Session{end_reason: :revoked} = Repo.get(Session, c.session.id)
    end

    @tag evidence: "D-203"
    test "ends a session in production at the check after its role binding's end, with no watch",
         c do
      production = environment_fixture(%{type: "production"})
      at = {:application, c.application.id, production.id}
      binding = bind_role(c.person, "ehos.data_reader", at)
      session = insert_session(c, c.person, environment_id: production.id)
      Hammox.expect(ClusterMock, :end_session, fn _name, _at -> :ok end)
      {:ok, _} = DataAccess.resolve_tunnel(request(c, session: session.id))
      [slot] = slots(session)

      # Shortened to now: the session's own end is still an hour away.
      binding
      |> Ecto.Changeset.change(expires_at: DateTime.utc_now(:second))
      |> Repo.update!()

      assert check(%{
               "replica" => "gateway-0",
               "open" => [tunnel(slot.id, session)],
               "closed" => []
             }) ==
               {:ok, %{close: [%{session: session.id, end_reason: :revoked}], acknowledged: []}}

      assert %Session{end_reason: :revoked} = Repo.get(Session, session.id)
    end

    test "refuses a report it cannot read", c do
      for report <- [
            %{},
            %{"replica" => "gateway-0", "open" => "all", "closed" => []},
            %{
              "replica" => "gateway-0",
              "open" => [%{"tunnel" => "x", "session" => c.session.id}],
              "closed" => []
            }
          ] do
        assert check(report) == {:error, :invalid}
      end
    end
  end

  describe "the data CA" do
    test "answers the certificate and the SHA-256 of its key" do
      pem = File.read!("test/support/fixtures/certificates/ca-ehos-localhost.pem")
      Hammox.stub(Ehos.DataAccess.SettingsMock, :data_ca, fn -> {:ok, pem} end)

      [{:Certificate, der, :not_encrypted}] = :public_key.pem_decode(pem)
      {:Certificate, tbs, _, _} = :public_key.pkix_decode_cert(der, :plain)
      spki = :public_key.der_encode(:SubjectPublicKeyInfo, elem(tbs, 7))

      assert DataAccess.data_ca() ==
               {:ok, %{certificate: pem, key_sha256: Base.encode64(:crypto.hash(:sha256, spki))}}
    end

    test "answers the gateway CA the same way" do
      pem = File.read!("test/support/fixtures/certificates/ca-ehos-localhost.pem")
      Hammox.stub(Ehos.DataAccess.SettingsMock, :gateway_ca, fn -> {:ok, pem} end)

      assert {:ok, %{certificate: ^pem, key_sha256: sha}} = DataAccess.gateway_ca()
      assert byte_size(Base.decode64!(sha)) == 32
    end

    test "is missing when the installation gives none, or not a certificate" do
      Hammox.stub(Ehos.DataAccess.SettingsMock, :data_ca, fn -> {:error, :missing} end)
      assert DataAccess.data_ca() == {:error, :missing}

      Hammox.stub(Ehos.DataAccess.SettingsMock, :data_ca, fn -> {:ok, "not a certificate"} end)
      assert DataAccess.data_ca() == {:error, :missing}
    end
  end

  # A report as the internal listener hands it on, with the time it took the request; taken then
  # by the replica's clock unless it says otherwise.
  defp check(report, received \\ DateTime.utc_now()) do
    report = Map.put_new(report, "asOf", DateTime.to_iso8601(received))
    DataAccess.check_tunnels(report, received: received)
  end

  defp request(c, overrides \\ []) do
    %{
      "session" => Keyword.get(overrides, :session, c.session.id),
      "key" => Keyword.get(overrides, :key, c.key.fingerprint),
      "replica" => "gateway-0",
      "tunnel" => Keyword.get(overrides, :tunnel, Ecto.UUID.generate())
    }
  end

  defp tunnel(id, %Session{id: session}), do: tunnel(id, session)
  defp tunnel(id, session), do: %{"tunnel" => id, "session" => session}

  defp slots(%Session{id: id}),
    do: Repo.all(from t in Tunnel, where: t.session_id == ^id, order_by: t.inserted_at)

  defp events(action), do: Repo.all(from e in Event, where: e.action == ^action)

  defp insert_session(c, person, fields \\ []) do
    now = DateTime.utc_now()

    struct!(
      %Session{
        person_id: person.id,
        application_id: c.application.id,
        environment_id: c.staging.id,
        resource_id: c.resource.id,
        level: :read,
        role: "ehos_s_" <> String.pad_leading("#{System.unique_integer([:positive])}", 20, "0"),
        verifier: if(Keyword.has_key?(fields, :ended_at), do: nil, else: "SCRAM-SHA-256$x"),
        public_key: c.key.public_key,
        opened_at: now,
        applied_at: now,
        expires_at: DateTime.add(now, 3_600, :second)
      },
      fields
    )
    |> Repo.insert!()
  end
end
