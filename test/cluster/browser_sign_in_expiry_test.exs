defmodule Ehos.Cluster.BrowserSignInExpiryTest do
  # Part of Stage 9's closing test (browser_sign_in_test.exs, #198): a person signed in to ledger's
  # pages through EHOS (D-64), as a browser would, keeps their session past their credential's
  # lifetime, renewed through EHOS; a removed binding stops the person within it (FM-20); and while
  # EHOS is stopped, a decided credential still serves and none is renewed (FM-19). `ledger` and
  # `journal` are deployed in `signin`; the deployment, the person and the browser are
  # Ehos.ClusterLedgerSignIn's.
  #
  # A credential lives ten minutes (`Ehos.Credentials.lifetime_seconds/0`), and is not shortened
  # for the test, which would need a configuration EHOS does not have (#198). The checks that need
  # one to expire share one wait, in one test.
  #
  # In the tier `cluster_failover` (D-183): it waits out that lifetime and scales the governance
  # plane to zero. Not async for the same reason: EHOS is put back, ready, before the next module.
  # Nothing here prints a link, a cookie, a code or a credential: a failure message can reach CI's
  # log.
  use Ehos.ClusterCase, async: false, tier: :cluster_failover

  import Ehos.ClusterBrowser, only: [at: 3]
  import Ehos.ClusterLedgerSignIn

  alias Ehos.Dev.Cluster

  @moduletag timeout: :timer.minutes(30)
  @moduletag evidence: "D-64"

  @script "test/support/cluster/browser_sign_in.exs"
  @marker "BROWSER_SIGN_IN"
  @governance ["-n", "ehos-system", "deployment/ehos-governance"]
  @lifetime Ehos.Credentials.lifetime_seconds()

  setup_all do
    set_up!()
  end

  @tag evidence: "FM-20"
  test "a session renews past its credential's lifetime, a removed binding stops the person " <>
         "within it, and while EHOS is stopped decided credentials serve and none renews",
       context do
    keeps = person(context, ["ledger.clerk"])
    loses = person(context, ["ledger.clerk"])
    idle = person(context, ["ledger.clerk"])

    keeps_jar = signed_in!(keeps.jar)
    loses_jar = signed_in!(loses.jar)
    idle_jar = signed_in!(idle.jar)
    signed_in_at = System.monotonic_time(:second)

    {keeps_jar, answer} = record_entry(keeps_jar)
    assert {200, _events} = answer
    {loses_jar, answer} = record_entry(loses_jar)
    assert {200, _events} = answer

    # The binding goes while the session lives; its credential still holds until it expires.
    assert [_unbound] =
             governance_eval!(@script, @marker, action: "unbind", binding_ids: loses.bindings)

    # Past the credential's lifetime, with a margin for the clocks of ledger's pod and this machine.
    wait = @lifetime + 15 - (System.monotonic_time(:second) - signed_in_at)
    if wait > 0, do: Process.sleep(:timer.seconds(wait))

    # Renewed through EHOS with the session's refresh token: the command is decided as the person.
    {keeps_jar, answer} = record_entry(keeps_jar)
    assert {200, %{"events" => [_recorded]}} = answer

    # The person without the binding is refused a new credential, so ledger ends the session
    # (FM-20): a page's command is refused, not decided.
    {_jar, answer} = record_entry(loses_jar)
    assert {401, _refused} = answer

    # The governance plane stopped (FM-19, docs/architecture/evidence/when-something-breaks.md).
    # Put back however the test ends, registered before anything is scaled.
    replicas =
      case kubectl!(["get", "-o", "jsonpath={.spec.replicas}" | @governance])
           |> last_line()
           |> Integer.parse() do
        {count, ""} when count > 0 -> count
        _unread -> 1
      end

    on_exit(fn ->
      kubectl!(["scale", "--replicas=#{replicas}" | @governance])
      kubectl!(["rollout", "status", "--timeout=5m" | @governance])
    end)

    kubectl!(["scale", "--replicas=0" | @governance])

    kubectl!([
      "-n",
      "ehos-system",
      "wait",
      "--for=delete",
      "pod",
      "-l",
      "app.kubernetes.io/component=governance",
      "--timeout=2m"
    ])

    # Traefik may take a moment to see the governance plane's endpoints gone. Since the governance
    # plane ends its own TLS (D-117), a renewal at EHOS then reaches no one.
    Enum.find_value(1..30, fn _second ->
      case token_request() do
        {:error, %Req.TransportError{}} ->
          true

        _other ->
          Process.sleep(1_000)
          nil
      end
    end) || flunk("EHOS's token endpoint still answered")

    # The credential renewed above is still in force: ledger decides with it, with no call to EHOS.
    {_jar, answer} = record_entry(keeps_jar)
    assert {200, %{"events" => [_recorded]}} = answer

    # The session untouched since signing in holds an expired credential, which cannot be renewed:
    # ledger answers that signing in is unavailable, and decides nothing.
    {_jar, answer} = record_entry(idle_jar)
    assert {503, _unavailable} = answer
  end

  # A renewal as a client would send one; with no client assertion it is never granted, and while
  # the governance plane is stopped it reaches no one.
  defp token_request do
    at(Cluster.host(), "/oauth/token",
      method: :post,
      headers: [{"content-type", "application/x-www-form-urlencoded"}],
      body: URI.encode_query(%{"grant_type" => "refresh_token", "refresh_token" => "none"})
    )
  end
end
