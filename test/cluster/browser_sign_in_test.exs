defmodule Ehos.Cluster.BrowserSignInTest do
  # Stage 9's closing test (TESTING.md, "What closes each stage"; #198): a person signs in to the
  # pages of an application EHOS deployed, through EHOS (D-64), as a browser would, over HTTP with a
  # cookie jar and no browser: the application sends them to EHOS, EHOS to the application's
  # callback, and the application's pages then send commands as them.
  #
  # The application is `ehos-ledger`'s image, by digest, whose pages send a command as the person
  # (`/session/api`), to another application with the credential EHOS issues them there
  # (`/session/applications/<name>/commands/<capability>`), and grant and revoke a role under the
  # person's rule through `EhOsContract.Auth.Grants` (`/session/grants`, D-112). That other
  # application is an earlier ehos-ledger image deployed as `journal`: EHOS names every capability
  # under its application, and the image's engine knows only `ledger.*`, so `journal` refuses the
  # person's command as `missing_capability`, which it decides only for a credential it verified;
  # one it did not verify is a 401. Both are deployed in an environment of their own, `signin`, so
  # that the other closing tests keep theirs; the deployment, the person and the browser are
  # Ehos.ClusterLedgerSignIn's.
  #
  # A session past its credential's lifetime, and EHOS stopped (FM-20), are in
  # browser_sign_in_expiry_test.exs.
  #
  # Not async: it was for the governance plane's stop, which moved to
  # browser_sign_in_expiry_test.exs, and whether these tests may run beside other modules is not
  # yet checked. Nothing here prints a link, a cookie, a code or a credential: a failure message
  # can reach CI's log.
  use Ehos.ClusterCase, async: false

  import Ehos.ClusterLedgerSignIn

  @moduletag timeout: :timer.minutes(20)
  @moduletag evidence: "D-64"

  @script "test/support/cluster/browser_sign_in.exs"
  @marker "BROWSER_SIGN_IN"

  setup_all do
    context = set_up!()

    # An earlier run may have left its agreement in place.
    _withdrawn = decide("withdraw", context)

    context
  end

  defp decide(action, context) do
    governance_eval!(@script, @marker,
      action: action,
      client: "ledger",
      application_id: context.application_ids["journal"],
      environment_id: context.environment_id
    )
  end

  # ledger's call to journal as the person, with the credential EHOS issues them for journal; with
  # `at: :self`, that credential sent to ledger's own API instead.
  defp journal_command(jar, opts \\ []) do
    query = if opts[:at] == :self, do: "?at=self", else: ""
    entry = %{entry_id: "entry-#{System.unique_integer([:positive])}", amount: 100}

    page_command(
      jar,
      "/session/applications/journal/commands/ledger.record_entry" <> query,
      entry
    )
  end

  @tag evidence: "FM-21"
  test "a person with no role in ledger is refused at EHOS, and the refusal is recorded",
       context do
    nobody = person(context, [])

    # Matched apart from the jar, which a signed-in result would print.
    case sign_in_to_ledger(nobody.jar) do
      {:refused, status} -> assert status == 403
      {:signed_in, _jar} -> flunk("a person with no role was signed in to ledger")
    end

    assert "no_role" in governance_eval!(@script, @marker,
             action: "refusals",
             email: nobody.email
           )
  end

  @tag evidence: "D-70"
  test "ledger's pages get journal's credential only once journal's side agreed, and each " <>
         "application refuses the other's credential",
       context do
    clerk = person(context, ["ledger.clerk", "journal.clerk"])
    on_exit(fn -> decide("withdraw", context) end)

    # Before journal's side agrees, EHOS refuses the person a credential there. ledger remembers a
    # refusal for ten minutes, so this session is not used again.
    early = signed_in!(clerk.jar)
    {_jar, answer} = journal_command(early)
    assert {403, %{"error" => "credential_refused"}} = answer

    assert %{"agreed" => _id} = decide("agree", context)
    jar = signed_in!(clerk.jar)

    # journal verifies the credential, and its engine decides the command: the person is a clerk
    # of journal, not of the image's `ledger.record_entry` (see the module's comment).
    {jar, answer} = journal_command(jar)
    assert {403, %{"refused" => "missing_capability"}} = answer

    # journal's credential is refused by ledger, which it was not issued for.
    {jar, answer} = journal_command(jar, at: :self)
    assert {401, _refused} = answer

    # ledger's own credential still serves ledger.
    {_jar, answer} = record_entry(jar)
    # The image's contract has an id since ehos-ledger#9, which its events' types carry.
    assert {200, %{"events" => [%{"type" => "ledger.entries.recorded"}]}} = answer
  end

  # D-112's grant through an application, against EHOS itself: ledger's page exchanges the clerk's
  # credential and calls EHOS's grant routes. This installation sends no mail, so a grant the rule
  # allows is refused before anyone is invited (#773); EHOS's own tests show a grant that invites
  # (test/ehos_web/grant_api_test.exs). A revocation needs no mail.
  @tag evidence: "D-112"
  test "a clerk grants and revokes an auditor through ledger's pages, under ledger's rule, and " <>
         "each is recorded, the revocation naming the rule",
       context do
    clerk = person(context, ["ledger.clerk"])
    auditor = person(context, ["ledger.auditor"])
    newcomer = "newcomer-#{System.unique_integer([:positive])}@sign-in.test"
    jar = signed_in!(clerk.jar)

    {jar, answer} =
      page_request(jar, :post, "/session/grants",
        json: %{email: newcomer, role: "ledger.auditor", name: "Newcomer"}
      )

    assert {409, %{"error" => "mail_required"}} = answer

    # The clerk's rule names the auditor's role, not their own.
    {jar, answer} =
      page_request(jar, :post, "/session/grants", json: %{email: newcomer, role: "ledger.clerk"})

    assert {403, %{"error" => "beyond_rule"}} = answer

    # The auditor's role an administrator bound is taken back under the rule, whoever bound it.
    [binding] = auditor.bindings

    {jar, answer} =
      page_request(jar, :delete, "/session/grants/#{auditor.id}/ledger.auditor", [])

    assert {200, %{"role_binding_id" => ^binding, "role" => "ledger.auditor"}} = answer

    # Gone: revoking again finds no binding.
    {_jar, answer} =
      page_request(jar, :delete, "/session/grants/#{auditor.id}/ledger.auditor", [])

    assert {404, %{"error" => "not_found"}} = answer

    assert [
             %{
               "action" => "role_binding.grant",
               "outcome" => "refused",
               "reason" => "mail_required"
             },
             %{
               "action" => "role_binding.grant",
               "outcome" => "refused",
               "reason" => "beyond_rule"
             },
             %{
               "action" => "role_binding.revoke",
               "outcome" => "allowed",
               "role" => "ledger.auditor",
               "rule" => "ledger.clerk"
             },
             %{"action" => "role_binding.revoke", "outcome" => "refused", "reason" => "not_found"}
           ] = governance_eval!(@script, @marker, action: "grants", email: clerk.email)
  end
end
