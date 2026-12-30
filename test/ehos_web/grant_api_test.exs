defmodule EhosWeb.GrantAPITest do
  # D-112's Confirmation: a person grants, through their application, the role their rule names,
  # and revokes it; everything beyond the rule is refused and recorded. Not async: its mocks are
  # global (`set_mox_global`).
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import EhosWeb.SignInFlow
  import Ehos.RateLimits
  import Hammox
  import Phoenix.LiveViewTest

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Credentials
  alias Ehos.FreshRecord
  alias Ehos.Mailer.{DeliveryImpl, DeliveryMock}
  alias Ehos.Repo
  alias Ehos.SignIn.{Client, ClientsMock}
  alias Ehos.Workloads

  @moduletag evidence: "D-112"

  @exchange "urn:ietf:params:oauth:grant-type:token-exchange"
  @access_token "urn:ietf:params:oauth:token-type:access_token"

  setup :set_mox_global

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{name: "production-#{System.unique_integer([:positive])}"})

    # office's accountant may grant its client; the client may grant nothing.
    ruled =
      manifest_fixture()
      |> update_in(["roles"], fn roles ->
        roles ++
          [
            %{
              "name" => "office.client",
              "label" => "Klient",
              "capabilities" => ["office.open_month"]
            }
          ]
      end)
      |> put_in(["roles", Access.at(0), "may_grant"], ["office.client"])
      |> as_v5()

    version = submit_manifest!(administrator, ruled)
    {:ok, _} = put_in_force(admin, version, production)
    application = Repo.get!(Application, version.application_id)

    own = "#{application.name}/#{production.name}"
    own_address = "https://#{application.name}.#{production.name}.ehos.test"
    key = JOSE.JWK.generate_key({:okp, :Ed25519})
    {_modules, public} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()

    client = %Client{
      client_id: own,
      redirect_uri: own_address <> "/auth/ehos/callback",
      post_logout_redirect_uri: own_address <> "/",
      jwks: %{"keys" => [Map.put(public, "alg", "Ed25519")]},
      own: own,
      resources: %{own_address => own}
    }

    mock_fetch(%{own => client})

    scope = {:application, application.id, production.id}
    grace = person_fixture()
    bind_role(grace, "office.accountant", scope)

    %{
      client: client,
      key: key,
      grace: grace,
      application: application,
      production: production,
      admin: admin,
      scope: scope
    }
  end

  # The credential the workload gets for `person` by exchanging their sign-in's.
  defp exchanged(context, person) do
    subject = signed_in(context, person)["access_token"]

    context
    |> client_auth()
    |> Map.merge(%{
      "grant_type" => @exchange,
      "subject_token" => subject,
      "subject_token_type" => @access_token,
      "audience" => "ehos"
    })
    |> token()
    |> json_response(200)
    |> Map.fetch!("access_token")
  end

  defp as(credential), do: put_req_header(build_conn(), "authorization", "Bearer " <> credential)

  defp grant(credential, body),
    do: credential |> as() |> post(~p"/api/v1/role-bindings/grants", body)

  defp revoke(credential, person_id, role),
    do: credential |> as() |> delete(~p"/api/v1/role-bindings/grants/#{person_id}/#{role}")

  defp rows(action, outcome),
    do:
      Repo.all(
        from e in Event,
          where: e.action == ^action and e.outcome == ^outcome,
          order_by: e.occurred_at
      )

  defp bound?(person_id, role, context),
    do:
      Repo.exists?(
        from b in RoleBinding,
          where:
            b.principal_id == ^person_id and b.role == ^role and
              b.application_id == ^context.application.id and
              b.environment_id == ^context.production.id
      )

  defp workload(context), do: Workloads.ensure!(context.application.id, context.production.id)

  # #798: what a binding made by a grant keeps is shown wherever bindings are listed.
  describe "a granted binding, listed" do
    setup context do
      email = "representative-#{System.unique_integer([:positive])}@client.example"

      %{"person" => %{"id" => id}, "role_binding" => %{"id" => binding_id}} =
        context
        |> exchanged(context.grace)
        |> grant(%{"email" => email, "role" => "office.client"})
        |> json_response(201)

      # A binding made in the console, of the same role, keeps no grant.
      other = person_fixture()

      {:ok, console} =
        Ehos.RoleBindings.bind(context.admin, other.id, "office.client", context.scope)

      %{granted: binding_id, representative: id, console: console.id}
    end

    test "the API answers who granted it, under which rule and through which application",
         context do
      administrator = context.admin.person

      listed =
        context.admin
        |> Credentials.issue(:ehos)
        |> then(fn {:ok, %{token: token}} -> as(token) end)
        |> get(~p"/api/v1/role-bindings")
        |> json_response(200)
        |> Map.fetch!("role_bindings")
        |> Map.new(&{&1["id"], &1})

      assert %{
               "granted_by" => grace_email,
               "rule" => "office.accountant",
               "through" => through
             } = listed[context.granted]

      assert grace_email == context.grace.email
      assert through == context.application.name

      assert %{"granted_by" => admin_email, "rule" => nil, "through" => nil} =
               listed[context.console]

      assert admin_email == administrator.email
    end

    test "the bindings page and the person's own roles mark it, and not a console binding",
         context do
      administrator = context.admin.person
      representative = Repo.get!(Person, context.representative)

      {:ok, view, _html} =
        build_conn() |> log_in_person(administrator) |> live(~p"/bindings/#{representative.id}")

      assert has_element?(
               view,
               "#bindings-#{context.granted} .granted[data-rule='office.accountant']"
             )

      assert has_element?(view, "#bindings-#{context.granted} .granted", context.grace.email)

      # One sentence, as it reads.
      assert has_element?(
               view,
               "#bindings-#{context.granted} .granted",
               "granted by #{context.grace.email} through #{context.application.name}, under the rule of"
             )

      {:ok, mine, _html} =
        build_conn() |> log_in_person(representative) |> live(~p"/account/roles")

      assert has_element?(mine, "#my-bindings-#{context.granted} .granted")

      {:ok, other, _html} =
        build_conn()
        |> log_in_person(administrator)
        |> live(~p"/bindings/#{Repo.get!(RoleBinding, context.console).principal_id}")

      refute has_element?(other, "#bindings-#{context.console} .granted")
    end

    test "the person's own roles through the API say who gave them, and nothing of a console one",
         context do
      representative = Repo.get!(Person, context.representative)
      {:ok, %{token: token}} = ehos_credential(representative)

      %{"roles" => roles} = token |> as() |> get(~p"/api/v1/me/roles") |> json_response(200)
      # D-131: and ehos.member, which the credential for EHOS's API needed.
      assert [role] = Enum.reject(roles, &(&1["role"] == "ehos.member"))

      assert role["grant"] == %{
               "by" => context.grace.email,
               "rule" => "office.accountant",
               "through" => context.application.name
             }

      other = Repo.get!(RoleBinding, context.console).principal_id |> then(&Repo.get!(Person, &1))
      {:ok, %{token: token}} = ehos_credential(other)

      %{"roles" => roles} = token |> as() |> get(~p"/api/v1/me/roles") |> json_response(200)
      assert [%{"grant" => nil}] = Enum.reject(roles, &(&1["role"] == "ehos.member"))
    end
  end

  describe "granting" do
    test "a person whose role may grant client invites a new person, who is mailed a link and bound client there",
         context do
      credential = exchanged(context, context.grace)
      email = "representative-#{System.unique_integer([:positive])}@client.example"

      body =
        credential
        |> grant(%{
          "email" => email,
          "name" => "Rita Representative",
          "role" => "office.client"
        })
        |> json_response(201)

      assert %{"delivery" => "mailed", "person" => %{"email" => ^email, "state" => "invited"}} =
               body

      assert %{"role" => "office.client", "bound" => "now"} = body["role_binding"]

      person = Accounts.get_person_by_email(email)
      assert person.name == "Rita Representative"
      assert bound?(person.id, "office.client", context)
      # D-131: a process brought them in; nobody let them into the console.
      refute Ehos.Authority.console?(person)

      binding = Repo.get!(RoleBinding, body["role_binding"]["id"])
      assert binding.granted_by_id == context.grace.id
      assert binding.granted_under == "office.accountant"
      assert binding.granted_through_id == workload(context).id

      assert_received {:email, %Swoosh.Email{to: [{"", ^email}]} = sent}
      assert sent.text_body =~ "/people/log-in/"
      refute Jason.encode!(body) =~ "/people/log-in/"
      # D-163: an invitation link that names this application, and takes the person there.
      assert sent.subject == "Your invitation to #{context.application.name}"

      assert [%{context: "invitation"} = token] =
               Repo.all(from t in Ehos.Accounts.PersonToken, where: t.person_id == ^person.id)

      assert {token.application_id, token.environment_id} ==
               {context.application.id, context.production.id}

      assert [row] = rows("role_binding.grant", :allowed)
      assert row.actor_id == context.grace.id
      assert row.subject_id == person.id
      assert row.application_id == context.application.id
      assert row.environment_id == context.production.id
      assert row.details["workload"] == workload(context).id
      assert row.details["rule"] == "office.accountant"
      assert row.details["role"] == "office.client"
    end

    test "a person who has joined is bound, mailed nothing, and not made twice", context do
      credential = exchanged(context, context.grace)
      joined = person_fixture()

      body =
        credential
        |> grant(%{
          "email" => joined.email,
          "name" => "Another Name",
          "role" => "office.client"
        })
        |> json_response(201)

      assert body["delivery"] == "none"
      assert body["person"]["id"] == joined.id
      refute Ehos.Authority.console?(joined)
      assert Repo.get!(Person, joined.id).name == joined.name
      assert bound?(joined.id, "office.client", context)
      refute_received {:email, _}

      # Again: nothing new is bound, and the answer says so.
      again =
        credential
        |> grant(%{"email" => joined.email, "role" => "office.client"})
        |> json_response(200)

      assert again["role_binding"]["bound"] == "before"

      assert Repo.aggregate(from(b in RoleBinding, where: b.principal_id == ^joined.id), :count) ==
               1
    end

    test "a role beyond the rule, a platform role and another application's are refused, recorded",
         context do
      credential = exchanged(context, context.grace)
      email = "nobody-#{System.unique_integer([:positive])}@client.example"

      for {role, status, error} <- [
            {"office.accountant", 403, "beyond_rule"},
            {"ehos.administrator", 422, "unknown_role"},
            {"payroll.client", 422, "unknown_role"}
          ] do
        assert %{"error" => ^error} =
                 credential
                 |> grant(%{"email" => email, "role" => role})
                 |> json_response(status),
               role
      end

      assert is_nil(Accounts.get_person_by_email(email))
      refusals = rows("role_binding.grant", :refused)
      assert Enum.map(refusals, & &1.reason) == ["beyond_rule", "unknown_role", "unknown_role"]
      assert Enum.all?(refusals, &(&1.actor_id == context.grace.id))
      assert Enum.all?(refusals, &(&1.details["workload"] == workload(context).id))
    end

    test "a disabled person is not granted, and nothing is mailed", context do
      credential = exchanged(context, context.grace)
      disabled = person_fixture()
      {:ok, _} = Accounts.disable_person(context.admin, disabled)

      assert %{"error" => "person_disabled"} =
               credential
               |> grant(%{"email" => disabled.email, "role" => "office.client"})
               |> json_response(409)

      refute bound?(disabled.id, "office.client", context)
      refute_received {:email, _}
    end

    test "without mail, the grant is refused as mail_required", context do
      credential = exchanged(context, context.grace)
      mock_mail_disabled()

      email = "late-#{System.unique_integer([:positive])}@client.example"

      assert credential
             |> grant(%{"email" => email, "role" => "office.client"})
             |> json_response(409) == %{
               "error" => "mail_required",
               "message" =>
                 "This installation sends no mail, so it cannot send the person their sign-in link. Ask someone who manages people to invite them."
             }

      assert is_nil(Accounts.get_person_by_email(email))
      assert [%{reason: "mail_required"}] = rows("role_binding.grant", :refused)
    end

    test "a malformed request is refused before anything is decided", context do
      credential = exchanged(context, context.grace)

      for body <- [
            %{"role" => "office.client"},
            %{"email" => "a@b.example"},
            %{"email" => "a@b.example", "role" => "office.client", "name" => 7}
          ] do
        assert %{"error" => "invalid"} = credential |> grant(body) |> json_response(422)
      end

      assert credential
             |> grant(%{"email" => "not an email", "role" => "office.client"})
             |> json_response(422) == %{
               "error" => "invalid_email",
               "message" => "That is not an email address."
             }

      assert rows("role_binding.grant", :allowed) == []
    end
  end

  describe "names, links and limits" do
    test "a name EHOS cannot keep is refused as invalid_name, and nobody is registered",
         context do
      credential = exchanged(context, context.grace)
      email = "long-#{System.unique_integer([:positive])}@client.example"

      assert credential
             |> grant(%{
               "email" => email,
               "name" => String.duplicate("n", 10_000),
               "role" => "office.client"
             })
             |> json_response(422) == %{
               "error" => "invalid_name",
               "message" =>
                 "That name cannot be a person's: it is too long or holds a control character."
             }

      assert is_nil(Accounts.get_person_by_email(email))
    end

    test "a person another invitation brought keeps no name the grant gives", context do
      credential = exchanged(context, context.grace)
      email = "pending-#{System.unique_integer([:positive])}@client.example"
      {:ok, pending} = Accounts.register_person(%{email: email})

      credential
      |> grant(%{"email" => email, "name" => "Chosen By Grace", "role" => "office.client"})
      |> json_response(201)

      assert Repo.get!(Person, pending.id).name == nil
    end

    test "granting again ends the earlier link, and past three links an hour no new one is made",
         context do
      credential = exchanged(context, context.grace)
      email = "again-#{System.unique_integer([:positive])}@client.example"
      body = %{"email" => email, "role" => "office.client"}

      credential |> grant(body) |> json_response(201)
      person = Accounts.get_person_by_email(email)
      [first] = Repo.all(from t in Ehos.Accounts.PersonToken, where: t.person_id == ^person.id)

      for _again <- 2..3, do: credential |> grant(body) |> json_response(200)

      tokens = Repo.all(from t in Ehos.Accounts.PersonToken, where: t.person_id == ^person.id)
      assert length(tokens) == 1
      refute hd(tokens).id == first.id

      # Past the limit the role is still bound, no link is made, and the last one still holds.
      assert %{"delivery" => "held"} = credential |> grant(body) |> json_response(200)

      assert [held] =
               Repo.all(from t in Ehos.Accounts.PersonToken, where: t.person_id == ^person.id)

      assert held.id == hd(tokens).id
    end

    test "a role granted past the limit of links ends the sign-in link handed out before it",
         context do
      credential = exchanged(context, context.grace)
      email = "handed-#{System.unique_integer([:positive])}@client.example"
      body = %{"email" => email, "role" => "office.client"}

      credential |> grant(body) |> json_response(201)
      for _again <- 2..3, do: credential |> grant(body) |> json_response(200)
      person = Accounts.get_person_by_email(email)
      credential |> revoke(person.id, "office.client") |> json_response(200)

      # A link the console hands over when it cannot mail: given out without the role.
      {:ok, _person, handed} = Accounts.invite_person(email)

      assert %{"delivery" => "held", "role_binding" => %{"bound" => "now"}} =
               credential |> grant(body) |> json_response(201)

      assert Accounts.get_person_by_magic_link_token(handed) == nil

      assert %{details: %{"bound" => "now", "sign_in_links_expired" => 1}} =
               List.last(rows("role_binding.grant", :allowed))
    end

    test "a relay that refuses answers not_mailed and keeps the binding, and asking again mails",
         context do
      credential = exchanged(context, context.grace)
      email = "relay-#{System.unique_integer([:positive])}@client.example"
      body = %{"email" => email, "role" => "office.client"}
      mock_deliver_refused_once()

      {conn, _log} =
        ExUnit.CaptureLog.with_log(fn -> grant(credential, body) end)

      assert json_response(conn, 502) == %{
               "error" => "not_mailed",
               "message" =>
                 "The role is granted, but the mail could not be sent. Grant it again to send a new link."
             }

      person = Accounts.get_person_by_email(email)
      assert bound?(person.id, "office.client", context)

      assert %{"delivery" => "mailed", "role_binding" => %{"bound" => "before"}} =
               credential |> grant(body) |> json_response(200)

      assert_received {:email, %Swoosh.Email{to: [{"", ^email}]}}
    end
  end

  describe "the API's limit" do
    # The route answers not_found to a call the limit lets through: the limit is the plug's.
    test "counts a presented credential's calls by the workload and the person, then by the workload at four times that",
         context do
      graces = exchanged(context, context.grace)
      workload = workload(context).id
      by_person = "grants_api:presented:#{workload}:#{context.grace.id}"
      nobody = Ecto.UUID.generate()

      by_workload = "grants_api:presented:#{workload}"

      stub_hits(%{by_person => {:deny, 30_000}})
      limited = revoke(graces, nobody, "office.client")

      assert json_response(limited, 429) == %{
               "error" => "too_many_calls",
               "message" => "Too many calls. Try again in 31 seconds."
             }

      assert get_resp_header(limited, "retry-after") == ["31"]
      assert_received {:hit, ^by_person, 60_000, 120, 1}
      refute_received {:hit, ^by_workload, _window_ms, _limit, _increment}

      stub_hits(%{by_workload => {:deny, 30_000}})
      assert graces |> revoke(nobody, "office.client") |> json_response(429)
      assert_received {:hit, ^by_person, 60_000, 120, 1}
      assert_received {:hit, ^by_workload, 60_000, 480, 1}

      stub_hits()
      assert graces |> revoke(nobody, "office.client") |> json_response(404)
    end

    test "counts a person's own credential apart from what a workload carried for them",
         context do
      Ehos.Authority.bind_member(context.grace)
      {:ok, own} = Credentials.issue(Scope.api(context.grace), :ehos)
      stub_hits()

      # Refused by the grant, not by the limit.
      assert own.token |> revoke(Ecto.UUID.generate(), "office.client") |> json_response(403) ==
               %{
                 "error" => "forbidden",
                 "message" =>
                   "Only a person, through their application, grants a role under a rule."
               }

      grace = context.grace.id
      assert_received {:hit, "grants_api:" <> ^grace, 60_000, 120, 1}
      refute_received {:hit, "grants_api:presented:" <> _key, _window_ms, _limit, _increment}
    end
  end

  describe "who may call it" do
    test "a workload's own credential, and a person's own, are refused", context do
      Ehos.Authority.bind_member(context.grace)
      {:ok, own} = Credentials.issue(Scope.api(context.grace), :ehos)

      assert own.token
             |> grant(%{"email" => "x@client.example", "role" => "office.client"})
             |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "Only a person, through their application, grants a role under a rule."
             }

      {:ok, workloads} =
        Credentials.issue_for_workload(workload(context), context.client.client_id)

      assert workloads.token
             |> grant(%{"email" => "x@client.example", "role" => "office.client"})
             |> json_response(403) == %{
               "error" => "workload",
               "message" =>
                 "An application's credential may only read the people, check what they may do in " <>
                   "the application, and send mail."
             }

      assert is_nil(Accounts.get_person_by_email("x@client.example"))
    end

    # D-145: a workload's own refused calls are rows up to the bound, counted apart from a person's
    # credential it presented, so its own cannot hide that one.
    test "a workload's own refusals past the bound do not hide a presented credential's",
         context do
      workload = workload(context)
      {:ok, workloads} = Credentials.issue_for_workload(workload, context.client.client_id)
      stub_hits(%{"api_refused:workload:#{workload.id}" => {:deny, 30_000}})

      assert workloads.token
             |> grant(%{"email" => "x@client.example", "role" => "office.client"})
             |> json_response(403) == %{
               "error" => "workload",
               "message" =>
                 "An application's credential may only read the people, check what they may do in " <>
                   "the application, and send mail."
             }

      refused = fn ->
        Repo.all(
          from e in Event,
            where: e.action == "api.call" and e.outcome == :refused,
            select: e.subject_id
        )
      end

      assert refused.() == []

      assert context
             |> exchanged(context.grace)
             |> as()
             |> get(~p"/api/v1/me/roles")
             |> json_response(403) == %{
               "error" => "presented",
               "message" =>
                 "A credential an application exchanged for you may only grant a role its rule lets yours give, through that application."
             }

      assert context.grace.id in refused.()
    end

    test "a presented credential cannot do what the person's own could", context do
      # Grace manages bindings there; her own credential binds, the one her application presented
      # does not.
      bind_role(
        context.grace,
        "ehos.application.administrator",
        {:application, context.application.id}
      )

      credential = exchanged(context, context.grace)
      other = person_fixture()

      assert credential
             |> as()
             |> post(~p"/api/v1/role-bindings", %{
               "principal" => other.id,
               "role" => "office.accountant",
               "application" => context.application.name,
               "environment" => context.production.name
             })
             |> json_response(403) == %{
               "error" => "presented",
               "message" =>
                 "A credential an application exchanged for you may only grant a role its rule lets yours give, through that application."
             }

      refute bound?(other.id, "office.accountant", context)
    end
  end

  describe "revoking" do
    test "under the rule unbinds the role there, whoever bound it, recorded", context do
      credential = exchanged(context, context.grace)
      client = person_fixture()
      bind_role(client, "office.client", context.scope)

      assert %{"role_binding" => %{"role" => "office.client"}} =
               credential |> revoke(client.id, "office.client") |> json_response(200)

      refute bound?(client.id, "office.client", context)

      assert [row] = rows("role_binding.revoke", :allowed)
      assert row.actor_id == context.grace.id
      assert row.subject_id == client.id
      assert row.details["rule"] == "office.accountant"
      assert row.details["workload"] == workload(context).id
    end

    test "beyond the rule, or with no such binding, is refused", context do
      credential = exchanged(context, context.grace)
      colleague = person_fixture()
      bind_role(colleague, "office.accountant", context.scope)

      assert credential |> revoke(colleague.id, "office.accountant") |> json_response(403) == %{
               "error" => "beyond_rule",
               "message" =>
                 "None of your roles here may grant that role. Its rule is in the application's contract."
             }

      assert bound?(colleague.id, "office.accountant", context)

      assert credential |> revoke(colleague.id, "office.client") |> json_response(404) == %{
               "error" => "not_found",
               "message" => "There is no such role binding here."
             }

      assert credential |> revoke("not-an-id", "office.client") |> json_response(404) == %{
               "error" => "not_found",
               "message" => "There is no such role binding here."
             }
    end
  end

  describe "the limit of a day (D-267)" do
    @describetag evidence: "D-267"

    test "refuses a person's next change, and neither another person's nor a role bound before",
         context do
      credential = exchanged(context, context.grace)
      client = person_fixture()
      body = %{"email" => client.email, "role" => "office.client"}

      changed(context, 98)
      credential |> grant(body) |> json_response(201)
      # Bound already: it changes nothing, so it is not counted.
      credential |> grant(body) |> json_response(200)
      credential |> revoke(client.id, "office.client") |> json_response(200)

      new = "past-#{System.unique_integer([:positive])}@client.example"

      assert credential |> grant(%{body | "email" => new}) |> json_response(429) == %{
               "error" => "too_many_role_changes",
               "message" =>
                 "You changed 100 roles through this application in 24 hours, the most EHOS allows. " <>
                   "Try again later, or ask someone who manages role bindings to make the change in the console."
             }

      # The refusal takes back the person it registered, and is recorded.
      assert is_nil(Accounts.get_person_by_email(new))
      assert [%{reason: "too_many_role_changes"}] = rows("role_binding.grant", :refused)

      bound = person_fixture()
      bind_role(bound, "office.client", context.scope)

      assert %{"error" => "too_many_role_changes"} =
               credential |> revoke(bound.id, "office.client") |> json_response(429)

      assert bound?(bound.id, "office.client", context)

      assert %{"role_binding" => %{"bound" => "before"}} =
               credential |> grant(%{body | "email" => bound.email}) |> json_response(200)

      colleague = person_fixture()
      bind_role(colleague, "office.accountant", context.scope)

      context |> exchanged(colleague) |> grant(body) |> json_response(201)
    end

    test "answers before the limit of new people, and a refused grant takes none of those",
         context do
      credential = exchanged(context, context.grace)
      changed(context, 100)

      new =
        &%{
          "email" => "#{&1}-#{System.unique_integer([:positive])}@client.example",
          "role" => "office.client"
        }

      # The workload's 100 new people are gone for whoever asks for one.
      stub_hits(%{"grants:new_people:#{workload(context).id}" => {:deny, 1_000}})

      assert %{"error" => "too_many_role_changes"} =
               credential |> grant(new.("mine")) |> json_response(429)

      colleague = person_fixture()
      bind_role(colleague, "office.accountant", context.scope)

      assert %{"error" => "too_many_invitations"} =
               context |> exchanged(colleague) |> grant(new.("theirs")) |> json_response(429)
    end

    test "is counted by an index of its own, whatever else the person did", context do
      {ref, me} = {make_ref(), self()}

      :telemetry.attach(
        ref,
        [:ehos, :repo, :query],
        fn _event, _times, query, _config ->
          if self() == me and query.query =~ "count(" and query.query =~ "role_binding.revoke",
            do: send(me, {ref, query.query, query.params})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(ref) end)

      context
      |> exchanged(context.grace)
      |> grant(%{"email" => person_fixture().email, "role" => "office.client"})
      |> json_response(201)

      assert_received {^ref, sql, params}

      # On a record of the test's own, where the person made 5,000 other decisions in the same place
      # that day: every other index reads them all, so the planner's choice is no tie (#2996).
      FreshRecord.create!()
      changed(context, 3)
      exchanged_often(context, 5_000)
      Repo.query!("ANALYZE audit_events")

      # A prepared statement is planned with its values, and may settle on a plan made without them.
      # EXPLAIN (GENERIC_PLAN) with values bound still plans with them, so the statement is prepared
      # for the second; that plan reads none of the values EXECUTE needs.
      nulls = Enum.map_join(params, ", ", fn _value -> "NULL" end)
      Repo.query!("SET LOCAL plan_cache_mode = force_generic_plan")
      Repo.query!("PREPARE role_changes_count AS " <> sql)
      generic = explained("EXECUTE role_changes_count(#{nulls})")
      Repo.query!("DEALLOCATE role_changes_count")
      assert generic =~ "actor_id = $1"

      Repo.query!("SET LOCAL plan_cache_mode = force_custom_plan")

      for plan <- [explained(sql, params), generic] do
        assert plan =~ "using audit_events_role_changes_index on"
        # The index answers the whole condition: no row is read to be left out.
        refute plan =~ "Filter:"
      end
    end

    test "counts what the person changed in the last 24 hours", context do
      changed(context, 100, -25 * 3600)

      context
      |> exchanged(context.grace)
      |> grant(%{"email" => person_fixture().email, "role" => "office.client"})
      |> json_response(201)
    end
  end

  # `count` roles Grace changed there, `seconds` from now.
  defp changed(context, count, seconds \\ -60) do
    at = DateTime.add(DateTime.utc_now(), seconds)

    for _change <- 1..count do
      Repo.insert!(%Event{
        occurred_at: at,
        actor_id: context.grace.id,
        via: :api,
        action: "role_binding.revoke",
        outcome: :allowed,
        application_id: context.application.id,
        environment_id: context.production.id
      })
    end
  end

  defp explained(sql, params \\ []),
    do: Enum.map_join(Repo.query!("EXPLAIN (COSTS OFF) " <> sql, params).rows, "\n", &hd/1)

  # `count` decisions of Grace there that changed no role, a minute ago.
  defp exchanged_often(context, count) do
    at = DateTime.add(DateTime.utc_now(), -60)

    decisions =
      for _decision <- 1..count do
        %{
          id: Ecto.UUID.generate(),
          occurred_at: at,
          actor_id: context.grace.id,
          via: :api,
          action: "credential.exchange",
          outcome: :allowed,
          application_id: context.application.id,
          environment_id: context.production.id,
          details: %{}
        }
      end

    {^count, _} = Repo.insert_all(Event, decisions)
  end

  # The clients of sign-in are exactly `clients`, by client_id.
  defp mock_fetch(clients), do: stub(ClientsMock, :fetch, &Map.fetch(clients, &1))

  defp mock_mail_disabled, do: Hammox.stub(Ehos.Mailer.SettingsMock, :enabled?, fn -> false end)

  # The relay refuses the first message, and takes the next.
  defp mock_deliver_refused_once do
    Hammox.expect(DeliveryMock, :deliver, fn _email ->
      {:error, {:permanent_failure, "550 relay refused"}}
    end)

    Hammox.stub(DeliveryMock, :deliver, &DeliveryImpl.deliver/1)
  end
end
