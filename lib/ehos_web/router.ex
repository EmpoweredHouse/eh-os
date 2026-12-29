defmodule EhosWeb.Router do
  @moduledoc """
  Routes every request of the console, of sign-in's OpenID Connect endpoints and of EHOS's API to
  its controller or LiveView. The console's routes and the authorization endpoint pass `:browser`,
  and each API scope a pipeline that authenticates the caller, each with a rate limit. The
  well-known documents, the schemas and the OAuth endpoints a client calls (`/oauth/token`,
  `/revoke`, `/userinfo`) are public, and each authenticates for itself. What needs no sign-in is
  counted by the caller's address (`EhosWeb.AnonymousCalls`, D-262).
  """
  use EhosWeb, :router

  import EhosWeb.PersonAuth

  pipeline :browser do
    # Only the application's own origin may supply scripts, styles, connections and frames.
    plug :put_secure_browser_headers, %{
      "content-security-policy" =>
        "default-src 'self'; img-src 'self' data:; object-src 'none'; " <>
          "base-uri 'self'; form-action 'self'; frame-ancestors 'none'"
    }

    plug :put_root_layout, html: {EhosWeb.Layouts, :root}
    plug :fetch_session
    # D-262: a visitor is counted before the CSRF check and before any query, so what fails the
    # check counts too. Only what draws the refusal's page comes before it.
    plug EhosWeb.Plugs.AnonymousCalls, :pages
    plug :accepts, ["html"]
    plug :fetch_live_flash
    plug :protect_from_forgery
    plug :fetch_current_scope_for_person
  end

  # D-262: the forms that ask EHOS to mail a link, after `:browser`, which counts them as pages.
  pipeline :mails_link do
    plug EhosWeb.Plugs.AnonymousCalls, :mail
  end

  # D-262: the public documents a program reads.
  pipeline :keys do
    plug EhosWeb.Plugs.AnonymousCalls, :keys
  end

  pipeline :schemas do
    plug EhosWeb.Plugs.AnonymousCalls, :schemas
  end

  pipeline :api do
    plug :accepts, ["json"]

    # D-33: a credential for the audience `ehos`; each call is authorized by the function it reaches.
    plug EhosWeb.Plugs.APIAuth

    # D-91: the old paths, /api/…, say they are deprecated.
    plug EhosWeb.Plugs.DeprecatedAPI
  end

  scope "/", EhosWeb do
    pipe_through :browser

    get "/", PageController, :home

    # D-222 (#2349): the GitHub App's one callback URL. Reached with or without a console
    # session: one without it ends the state it names and sends the browser to sign in.
    get "/github-accounts/callback", GitHubLinkController, :callback
  end

  # D-33: the public keys applications verify credentials with, and D-44: the issuer document
  # beside them. Public: a verifier fetches them without a session or a credential, whatever it
  # accepts.
  scope "/.well-known", EhosWeb do
    pipe_through :keys

    get "/jwks.json", JWKSController, :show
    get "/ehos-issuer", IssuerController, :show
  end

  # D-214: the endpoints the MCP Inspector's page calls from a loopback origin, with no credentials;
  # a preflight request is answered by the plug, and any other OPTIONS by an action that does
  # nothing, never by the endpoint's own.
  pipeline :loopback_cors do
    plug EhosWeb.Plugs.LoopbackCORS
  end

  scope "/.well-known", EhosWeb do
    pipe_through [:loopback_cors, :keys]

    # D-64: OpenID Connect discovery, beside D-44's document.
    get "/openid-configuration", SignInController, :discovery
    options "/openid-configuration", SignInController, :preflight
  end

  # D-64: the authorization endpoint of sign-in, in the browser's session, so that the person
  # signed in to the console is the person signed in to the application. Each endpoint of the
  # protocol is mounted by name; nothing else of it answers.
  scope "/oauth", EhosWeb do
    pipe_through :browser

    get "/authorize", SignInController, :authorize
    get "/authorize/continue", SignInController, :continue
    # D-214: the person's answer on an assistant's consent page, with its CSRF token.
    post "/authorize/consent", SignInController, :consent
    get "/end_session", SignInController, :end_session
    post "/end_session", SignInController, :confirm_end_session
    get "/end_session/done", SignInController, :signed_out
  end

  # D-64: the endpoints a client calls itself, with no session and no CSRF token; the token
  # endpoint authenticates it by its assertion, userinfo by the credential it presents.
  scope "/oauth", EhosWeb do
    pipe_through :loopback_cors

    post "/token", SignInController, :token
    options "/token", SignInController, :preflight
    # D-89: the terminal revokes its own sign-in (RFC 7009); D-214: an assistant its own.
    post "/revoke", SignInController, :revoke
    options "/revoke", SignInController, :preflight
  end

  scope "/oauth", EhosWeb do
    get "/userinfo", SignInController, :userinfo

    # A form's body may carry the token (RFC 6750 §2.2); an action of its own, so no GET reaches it.
    post "/userinfo", SignInController, :userinfo_form
  end

  # D-51: the JSON Schema of each version of ehos.yaml, public for the same reason; D-146: and of
  # a bundle's index.
  scope "/schemas", EhosWeb do
    pipe_through :schemas

    get "/ehos.yaml/:file", SchemaController, :show
    get "/ehos.bundle/:file", SchemaController, :bundle
  end

  # D-97: a live tail of the logs answers server-sent events, which `accepts` would refuse; a
  # refusal before the stream starts, and an error, is the API's JSON all the same.
  pipeline :api_events do
    plug :put_format, :json
    plug EhosWeb.Plugs.APIAuth
    plug EhosWeb.Plugs.DeprecatedAPI
  end

  # Stage 7, steps 8 to 11 (#337, #340, #343, #349): the environments and resources, role bindings,
  # an application's versions, the audit record and the installation, as their pages manage them,
  # at most 600 calls a minute per principal.
  pipeline :platform_api do
    plug EhosWeb.Plugs.RateLimit, name: :platform_api, limit: 600, window_ms: 60_000
  end

  # #1388: the two routes that check or register a document, an ehos.yaml or an application manifest,
  # at most 60 calls a minute per person, counted together with the console's two pages that do.
  pipeline :documents_api do
    plug EhosWeb.Plugs.RateLimit, EhosWeb.DocumentChecks.plug_opts()
  end

  # Stage 7, step 5 (#328): what a person's terminal reads of itself, at most 600 calls a minute per
  # principal, as the people are read.
  pipeline :me_api do
    plug EhosWeb.Plugs.RateLimit, name: :me_api, limit: 600, window_ms: 60_000
  end

  # D-80: the people, read and managed through the API, at most 600 calls a minute per principal.
  pipeline :people_api do
    plug EhosWeb.Plugs.RateLimit, name: :people_api, limit: 600, window_ms: 60_000
  end

  # D-110: the routes a pipeline's credential may call, and only these: making, extending and
  # removing an ephemeral environment of its application, deploying there, and reading them; and,
  # since D-146, registering a build of its application. A
  # person's credential is admitted as on every route; Ehos.Authority keeps the pipeline in its
  # application's ephemeral environments. No other route shares this pipeline.
  pipeline :deployment_identity_api do
    plug :accepts, ["json"]
    plug EhosWeb.Plugs.APIAuth, deployment_identities: true
    plug EhosWeb.Plugs.DeprecatedAPI
    plug EhosWeb.Plugs.RateLimit, name: :deployment_identity_api, limit: 600, window_ms: 60_000
  end

  # D-81: reading the people admits an application's workload too, while its agreement holds, and so
  # does the check of what they may do in it (D-259).
  pipeline :api_reading_people do
    plug :accepts, ["json"]
    plug EhosWeb.Plugs.APIAuth, workloads: true
    plug EhosWeb.Plugs.DeprecatedAPI
  end

  # D-140: sending mail takes an application's workload alone, while its mail agreement holds: at
  # most 60 calls a minute, each up to 50 messages, and a day's messages counted in Ehos.Mail.
  pipeline :api_sending_mail do
    plug :accepts, ["json"]
    plug EhosWeb.Plugs.APIAuth, workloads: true
    plug EhosWeb.Plugs.RateLimit, name: :mail_api, limit: 60, window_ms: 60_000
  end

  # D-112: granting and revoking a role under a rule, and only these, admit a person's credential
  # their application's workload presented; no other route does.
  pipeline :grants_api do
    plug :accepts, ["json"]
    plug EhosWeb.Plugs.APIAuth, grants: true
    plug EhosWeb.Plugs.DeprecatedAPI
    plug EhosWeb.Plugs.RateLimit, name: :grants_api, limit: 120, window_ms: 60_000
  end

  # D-91: what this EHOS is and what it works with, for any credential for its API, a workload's
  # included, since a workload reading the people is a client of `ehos.api` too; at most 600 calls
  # a minute per principal.
  pipeline :discovery_api do
    plug :accepts, ["json"]
    plug EhosWeb.Plugs.APIAuth, workloads: true, deployment_identities: true
    plug EhosWeb.Plugs.RateLimit, name: :discovery_api, limit: 600, window_ms: 60_000
  end

  scope "/api/v1", EhosWeb do
    pipe_through :discovery_api

    get "/", DiscoveryController, :show
  end

  # D-91: EHOS's API is `ehos.api/v1`, at /api/v1. Its routes answered at /api before, and still do
  # through 0.5, for the clients built against them, workloads reading the people (D-81) among them;
  # 0.6 removes them (CHANGELOG.md, "Deprecated"). Only /api/v1 is listed by `GET /api/v1`.
  for prefix <- ["/api/v1", "/api"] do
    scope prefix, EhosWeb do
      pipe_through [:api, :documents_api]

      post "/applications/manifests", ManifestController, :create
      post "/ehos-yaml/check", EhosYamlController, :check
    end

    # D-112: granting and revoking a role under a rule, the only routes a person's credential their
    # application presented reaches.
    scope prefix, EhosWeb do
      pipe_through :grants_api

      post "/role-bindings/grants", GrantController, :create
      delete "/role-bindings/grants/:person/:role", GrantController, :delete
    end

    scope prefix, EhosWeb do
      pipe_through :deployment_identity_api

      # D-146: registering a build admits a pipeline's credential from any ref its trust
      # accepts, on this route alone beyond those D-110 lists; reading builds is for people.
      post "/applications/:name/builds", BuildController, :create

      post "/deployments", DeploymentController, :create

      # P-4 (#373): what a deployment would do, as the deploy page shows it before it is confirmed.
      post "/deployments/preview", DeploymentController, :preview
    end

    scope prefix, EhosWeb do
      pipe_through [:deployment_identity_api, :platform_api]

      post "/environments", EnvironmentController, :create
      get "/environments/:name", EnvironmentController, :show
      delete "/environments/:name", EnvironmentController, :delete
      post "/environments/:name/extend", EnvironmentController, :extend
      # D-216 (#2108): deliver again, or drop, what a subscriber did not take.
      post "/environments/:name/parked", EnvironmentController, :parked

      # #413: an application's deployments in an environment, as its page's tab shows them.
      get "/applications/:name/environments/:environment/deployments",
          DeploymentController,
          :history
    end

    scope prefix, EhosWeb do
      pipe_through [:api, :platform_api]

      get "/applications/:name/builds", BuildController, :index
      get "/applications/:name/builds/:id/openapi", BuildController, :openapi

      # D-123 (#791): an environment's landscape, for what the caller may see there; and the
      # environments whose landscape the caller may read (ehos-tools#546).
      get "/environments/:name/landscape", LandscapeController, :show
      get "/landscape/environments", LandscapeController, :environments
      # D-41 (#1918): the integration events in force in an environment, for what the caller may
      # see there.
      get "/environments/:name/events", EventsController, :index
      # D-134 (#890): what a deployment carried of its graph documents, and one of them.
      get "/applications/:name/deployments/:id/graph", DeploymentGraphController, :index
      get "/applications/:name/deployments/:id/graph/:kind/:ref", DeploymentGraphController, :show

      get "/environments", EnvironmentController, :index
      # D-143 (#1013): an environment's own quota and limits.
      patch "/environments/:name", EnvironmentController, :update
      post "/environments/:name/bindings", EnvironmentController, :bind
      delete "/environments/:name/bindings/:id", EnvironmentController, :unbind
      # #1682 (D-170): a binding's data dropped on purpose; the next deployment starts empty.
      delete "/environments/:name/bindings/:id/data-ready", EnvironmentController, :data_dropped
      # Stage 8, step 1 (#468, D-98): the templates ephemeral environments are made from.
      get "/environment-templates", EnvironmentTemplateController, :index
      post "/environment-templates", EnvironmentTemplateController, :create
      get "/environment-templates/:name", EnvironmentTemplateController, :show
      patch "/environment-templates/:name", EnvironmentTemplateController, :update
      delete "/environment-templates/:name", EnvironmentTemplateController, :delete
      post "/environment-templates/:name/bindings", EnvironmentTemplateController, :bind
      delete "/environment-templates/:name/bindings/:kind", EnvironmentTemplateController, :unbind
      get "/resources", ResourceController, :index
      # D-170 (#1712): one resource, with what the last check of a database outside found.
      get "/resources/:name", ResourceController, :show
      post "/resources/:name/classify", ResourceController, :classify
      get "/role-bindings", RoleBindingController, :index
      get "/role-bindings/roles", RoleBindingController, :roles
      get "/role-bindings/principals", RoleBindingController, :principals
      post "/role-bindings", RoleBindingController, :create
      delete "/role-bindings/:id", RoleBindingController, :delete
      get "/applications/:name/versions", VersionController, :index
      get "/applications/:name/versions/:digest/review", VersionController, :review
      # P-4 (#374): the console's two agreements, D-70's and D-81's.
      get "/applications/:name/environments/:environment/sign-in",
          AgreementController,
          :sign_in_requests

      post "/applications/:name/environments/:environment/sign-in/:client",
           AgreementController,
           :sign_in_agree

      delete "/applications/:name/environments/:environment/sign-in/:client",
             AgreementController,
             :sign_in_withdraw

      # D-105 (#515): an application's candidates, and their promotions to production.
      get "/applications/:name/promotions", PromotionController, :index
      post "/applications/:name/promotions", PromotionController, :create
      get "/promotions", PromotionController, :waiting
      get "/promotions/:id", PromotionController, :show
      post "/promotions/:id/approve", PromotionController, :approve
      post "/promotions/:id/refuse", PromotionController, :refuse
      post "/promotions/:id/withdraw", PromotionController, :withdraw

      get "/people-agreements", AgreementController, :people_requests

      post "/applications/:name/environments/:environment/people",
           AgreementController,
           :people_agree

      delete "/applications/:name/environments/:environment/people",
             AgreementController,
             :people_withdraw

      # D-140: how far an application may send mail through EHOS, per environment.
      get "/mail-agreements", AgreementController, :mail_requests

      post "/applications/:name/environments/:environment/mail",
           AgreementController,
           :mail_agree

      delete "/applications/:name/environments/:environment/mail",
             AgreementController,
             :mail_withdraw

      # D-175: which application may call which utility service, per environment.
      get "/applications/:name/environments/:environment/services",
          ServiceAgreementController,
          :index

      post "/applications/:name/environments/:environment/callers/:caller",
           ServiceAgreementController,
           :agree

      delete "/applications/:name/environments/:environment/callers/:caller",
             ServiceAgreementController,
             :withdraw

      # D-175: the calling application's side, where the utility service names a host outside.
      post "/applications/:name/environments/:environment/services/:service",
           ServiceAgreementController,
           :agree_for_application

      delete "/applications/:name/environments/:environment/services/:service",
             ServiceAgreementController,
             :withdraw_for_application

      # D-110, D-222: the GitHub accounts linked to people, for a people manager.
      get "/github-accounts", GitHubAccountController, :list
      delete "/github-accounts/:id", GitHubAccountController, :remove

      get "/audit", AuditController, :index
      get "/installation", InstallationController, :show
      # D-158, D-162 (#1282): the company's DNS records for the installation, and a check now.
      # D-257 (#2952): whether a second factor is required of everyone, and from which day.
      get "/installation/second-factor-requirement", SecondFactorRequirementController, :show
      put "/installation/second-factor-requirement", SecondFactorRequirementController, :update

      delete "/installation/second-factor-requirement",
             SecondFactorRequirementController,
             :delete

      get "/installation/domain", InstallationDomainController, :show
      post "/installation/domain/check", InstallationDomainController, :check
      # D-155 (#1371): the domains of the company mapped to applications.
      get "/domains", DomainController, :index
      post "/domains", DomainController, :create
      get "/domains/:name", DomainController, :show
      delete "/domains/:name", DomainController, :delete
      # D-214 (#2159): the AI assistants' clients the installation lists.
      get "/assistant-clients", AssistantClientController, :index
      post "/assistant-clients", AssistantClientController, :create
      delete "/assistant-clients/:id", AssistantClientController, :delete
      # D-EI: the recipients of the ei role and their keys.
      get "/ei-recipients", EiRecipientController, :index
      post "/ei-recipients", EiRecipientController, :create
      delete "/ei-recipients/:id", EiRecipientController, :delete
      post "/ei-recipients/:id/keys", EiRecipientController, :add_key
      delete "/ei-recipients/:id/keys/:kid", EiRecipientController, :remove_key
      get "/ei-exports", EiExportController, :index
      get "/ei-pseudonym-key", EiPseudonymKeyController, :show
      post "/ei-pseudonym-key", EiPseudonymKeyController, :renew
      # D-212 (#2589): the installation's licenses, and one installed from its file.
      get "/license", LicenseController, :show
      post "/license", LicenseController, :create

      # D-212 (#2607): registration with the license server, a report now, and the report's extent.
      post "/license/register", LicenseController, :register
      post "/license/refresh", LicenseController, :refresh
      put "/license/report", LicenseController, :report

      # D-251: the address of the license server's page to ask for Enterprise.
      post "/license/enterprise-page", LicenseController, :enterprise_page

      # #503 (D-99, D-103): an application's secrets in an environment, and its templates'
      # defaults; never a value back.
      get "/applications/:name/environments/:environment/secrets", SecretController, :index

      put "/applications/:name/environments/:environment/secrets/:secret",
          SecretController,
          :update

      delete "/applications/:name/environments/:environment/secrets/:secret",
             SecretController,
             :delete

      get "/applications/:name/templates/:template/secrets", SecretController, :index
      put "/applications/:name/templates/:template/secrets/:secret", SecretController, :update

      delete "/applications/:name/templates/:template/secrets/:secret",
             SecretController,
             :delete

      # D-161 (#1298): who an ephemeral environment made from a template gives the application's
      # roles to, and whether it lets the application read the people directory.
      get "/applications/:name/templates/:template/role-entries", TemplateEntryController, :index

      post "/applications/:name/templates/:template/role-entries",
           TemplateEntryController,
           :create

      delete "/applications/:name/templates/:template/role-entries/:id",
             TemplateEntryController,
             :delete

      get "/applications/:name/templates/:template/people", TemplateEntryController, :people

      post "/applications/:name/templates/:template/people",
           TemplateEntryController,
           :people_agree

      delete "/applications/:name/templates/:template/people",
             TemplateEntryController,
             :people_withdraw

      # D-188 (#1744): the utility services an ephemeral environment made from a template gets a
      # copy of, for the application.
      get "/applications/:name/templates/:template/service-entries",
          TemplateServiceEntryController,
          :index

      post "/applications/:name/templates/:template/service-entries",
           TemplateServiceEntryController,
           :create

      delete "/applications/:name/templates/:template/service-entries/:service",
             TemplateServiceEntryController,
             :delete

      put "/applications/:name/templates/:template/service-entries/:service/application",
          TemplateServiceEntryController,
          :agree

      delete "/applications/:name/templates/:template/service-entries/:service/application",
             TemplateServiceEntryController,
             :withdraw

      # D-110 (#530): an application's trusts of GitHub repositories, each its deployment identity.
      get "/applications/:name/deployment-trusts", DeploymentTrustController, :index
      post "/applications/:name/deployment-trusts", DeploymentTrustController, :create
      delete "/applications/:name/deployment-trusts/:id", DeploymentTrustController, :delete

      # #464: the logs, an application's in an environment and EHOS's own (D-93).
      get "/applications/:name/environments/:environment/logs", LogController, :index
      get "/platform/logs", LogController, :platform
      # D-244: the security logs, the ingress controller's access log and the cluster's own.
      get "/platform/security-logs", LogController, :security

      # D-116, D-171 (#1606): a person's data sessions on an application's data.
      post "/applications/:name/environments/:environment/sessions",
           DataSessionController,
           :create

      get "/applications/:name/environments/:environment/sessions",
          DataSessionController,
          :index

      get "/sessions", DataSessionController, :mine
      get "/sessions/:id", DataSessionController, :show
      delete "/sessions/:id", DataSessionController, :delete
      # D-179 (#1623): the data CA, which `ehosctl login` keeps.
      get "/data-ca", DataSessionController, :data_ca
    end

    scope prefix, EhosWeb do
      pipe_through [:api_events, :platform_api]

      # D-97: the same logs, followed as they come.
      get "/applications/:name/environments/:environment/logs/tail", LogController, :tail
      get "/platform/logs/tail", LogController, :platform_tail
      get "/platform/security-logs/tail", LogController, :security_tail
    end

    scope prefix <> "/me", EhosWeb do
      pipe_through [:api, :me_api]

      get "/roles", MeController, :roles
      get "/applications", MeController, :applications
      get "/activity", MeController, :activity
      get "/agents", MeController, :agents
      post "/agents", MeController, :create_agent
      # D-110, D-222: one's GitHub accounts, linked by signing in with GitHub.
      get "/github-accounts", GitHubAccountController, :mine
      delete "/github-accounts/:id", GitHubAccountController, :remove
      # D-222 (#2349): `ehosctl github link` starts an attempt, opens its page in the browser and
      # reads how it ended.
      post "/github-accounts/attempts", GitHubAccountController, :start_attempt
      get "/github-accounts/attempts/:id", GitHubAccountController, :attempt
      # P-4 (#375): one's terminals, signed out as one's settings sign them out.
      get "/terminals", MeController, :terminals
      delete "/terminals/:id", MeController, :sign_out_terminal
      # D-214 (#2134): one's assistant sign-ins, ended as one's AI assistants page ends them.
      get "/assistant-sign-ins", MeController, :assistant_sign_ins
      delete "/assistant-sign-ins/:id", MeController, :end_assistant_sign_in

      # D-214, D-215 (#2195): the MCP server's addresses and the AI assistants one may sign in from.
      get "/assistants", MeController, :assistants
    end

    scope prefix <> "/people", EhosWeb do
      pipe_through [:api_reading_people, :people_api]

      get "/", PeopleController, :index
      get "/:id", PeopleController, :show
    end

    scope prefix <> "/people", EhosWeb do
      pipe_through [:api, :people_api]

      post "/", PeopleController, :create
      patch "/:id", PeopleController, :update
      post "/:id/disable", PeopleController, :disable
      post "/:id/enable", PeopleController, :enable
      # D-163: a link that sets a new password, mailed to the person only.
      post "/:id/password-reset", PeopleController, :reset_password
      # D-207: the invitation link of an application again, mailed to the person only.
      post "/:id/invitation-resend", PeopleController, :resend_invitation
      # D-257: a code that stands in for the person's mailbox once, shown to the people manager.
      post "/:id/mailbox-codes", PeopleController, :give_mailbox_code
      # D-257: after a lost phone, every second factor of the person removed, or their count of
      # wrong codes started again.
      delete "/:id/second-factors", PeopleController, :remove_second_factors
      post "/:id/second-factor-count", PeopleController, :count_again
      # P-4 (#375): every terminal of a person, signed out as the people page signs them out.
      delete "/:id/terminals", PeopleController, :sign_out_terminals
    end
  end

  # D-259: an application's workload asks which people hold its capabilities, counted with its reads
  # of the people. The context refuses a person's credential.
  scope "/api/v1/people", EhosWeb do
    pipe_through [:api_reading_people, :people_api]

    post "/capability-checks", PeopleController, :check_capabilities
  end

  # D-140: an application's workload sending mail, only under the versioned path, which is the only
  # one since 0.5.
  scope "/api/v1", EhosWeb do
    pipe_through :api_sending_mail

    post "/mail", MailController, :create
  end

  # #1147: a path the API does not have is refused as the API refuses, no_route, for any credential
  # a route of the API admits; with none it is refused 401 as on every route, so a caller without a
  # credential learns nothing about which paths exist. Last, so it takes only what no route above
  # does; `GET /api/v1` does not list it. It answers JSON whatever the request accepts, an error it
  # raises included, and is not marked deprecated under /api, since no route there was; at most 600
  # calls a minute per principal, as discovery is.
  pipeline :api_unknown_path do
    plug :put_format, :json
    plug EhosWeb.Plugs.APIAuth, workloads: true, deployment_identities: true, grants: true
    plug EhosWeb.Plugs.RateLimit, name: :unknown_path_api, limit: 600, window_ms: 60_000
  end

  for prefix <- ["/api/v1", "/api"] do
    scope prefix, EhosWeb do
      pipe_through :api_unknown_path

      match :*, "/*path", UnknownPathController, :no_route, warn_on_verify: true
    end
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:ehos, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    # LiveDashboard renders inline scripts, which the browser pipeline's policy forbids. These
    # routes exist only in development, so the policy is lifted for them alone.
    pipeline :dev_tools do
      plug :drop_content_security_policy
      # An application's message is shown as it was sent, scripts included (#1023).
      plug EhosWeb.Plugs.SandboxedMailbox
    end

    # D-123: the graph canvas under the console's own policy, which is the point of the page, so
    # it is not behind :dev_tools (#691).
    scope "/dev", EhosWeb do
      pipe_through [:browser, :require_authenticated_person]

      live_session :dev_graph,
        on_mount: [EhosWeb.StorableText, {EhosWeb.PersonAuth, :require_authenticated}] do
        live "/graph", DevGraphLive
      end
    end

    # D-261: a live page, whose connection only a signed-in person opens.
    scope "/dev" do
      pipe_through [:browser, :require_authenticated_person, :dev_tools]

      live_dashboard "/dashboard", metrics: EhosWeb.Telemetry
    end

    scope "/dev" do
      pipe_through [:browser, :dev_tools]

      # Open to a visitor, who reads their sign-in link there.
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end

    defp drop_content_security_policy(conn, _opts),
      do: delete_resp_header(conn, "content-security-policy")
  end

  ## Authentication routes

  # D-49: every live_session mounts EhosWeb.StorableText first, since a websocket's mounts, patches
  # and events never pass the endpoint's plug.

  scope "/", EhosWeb do
    pipe_through [:browser, :require_authenticated_person]

    # D-131: a person's own account, and the console's settings in their browser, whether or not
    # they may open the console.
    live_session :account,
      on_mount: [
        EhosWeb.StorableText,
        {EhosWeb.PersonAuth, :require_authenticated},
        EhosWeb.Navigation
      ] do
      # D-230: the account's pages under /account; these open in sudo mode, but its theme.
      live "/account/profile", PersonLive.Settings, :edit
      live "/account/profile/confirm-email/:token", PersonLive.Settings, :confirm_email
      live "/account/sign-ins", MySignInsLive, :index
      live "/account/profile/theme", SystemSettingsLive, :index
    end

    # D-131: the console, for whoever holds `ehos.console.use`.
    # D-247: the banner before the Enterprise license ends, on each console page, in its layout.
    live_session :require_authenticated_person,
      layout: {EhosWeb.Layouts, :console},
      on_mount: [
        EhosWeb.StorableText,
        {EhosWeb.PersonAuth, :require_authenticated},
        {EhosWeb.Authorize, :console},
        EhosWeb.Navigation,
        EhosWeb.EnterpriseWarning
      ] do
      # Console pages: each names the capability it needs (EhosWeb.Authorize, D-31).
      live "/people", PeopleLive, :index
      live "/applications", ApplicationsLive, :index
      # D-230: each page of an object is under its object, and each tab under its id.
      live "/applications/:name", ApplicationLive, :show
      # D-235: its versions, each with its step on the way to production, and their promotions,
      # reviewed and approved there (D-105). The deploy page is declared before a promotion's id.
      live "/applications/:name/promotions", PromotionsLive, :index
      live "/applications/:name/promotions/deploy", DeployLive, :new
      live "/applications/:name/promotions/:id", PromotionsLive, :show
      live "/applications/:name/environments", ApplicationEnvironmentsLive, :index
      live "/applications/:name/environments/:environment", ApplicationEnvironmentLive, :show
      live "/applications/:name/previews", ApplicationPreviewsLive, :index
      live "/applications/:name/access", ApplicationAccessLive, :index
      # D-155: the domains of the company mapped to this application.
      live "/applications/:name/domains", ApplicationDomainsLive, :index
      live "/applications/:name/secrets", ApplicationSecretsLive, :index
      live "/applications/:name/logs", LogsLive, :index
      # D-110 (#530): the repositories whose GitHub Actions may deploy its candidates.
      live "/applications/:name/settings", DeploymentTrustsLive, :index
      # D-134 (#890): a deployment's domain, from the graph documents it carried.
      live "/applications/:name/deployments/:id/graph", DeploymentGraphLive, :show

      live "/installation", InstallationLive, :index
      live "/installation/mail", InstallationMailLive, :index
      live "/installation/environments", EnvironmentsLive, :index
      live "/installation/environments/:name", EnvironmentLive, :show
      live "/installation/templates", TemplatesLive, :index
      live "/installation/templates/new", TemplatesLive, :new
      live "/installation/templates/:name", TemplatesLive, :show
      live "/installation/templates/:name/edit", TemplatesLive, :edit
      live "/installation/resources", ResourcesLive, :index
      # D-170 (#1712): one resource, with what the check of a database outside found.
      live "/installation/resources/:name", ResourceLive, :show
      # D-158, D-162 (#1282): the company's DNS records for the installation's domain.
      live "/installation/domains", InstallationDomainLive, :index
      # D-155 (#1371): the domains of the company mapped to applications.
      live "/installation/domains/applications", DomainsLive, :index
      # D-214 (#2159): the AI assistants' clients the installation lists.
      live "/installation/assistant-clients", AssistantClientsLive, :index
      # D-EI: the recipients of the ei role, and what applications let out to them.
      live "/installation/empowered-intelligence", EiRecipientsLive, :index
      # D-212 (#2589): the installation's licenses.
      live "/installation/license", LicenseLive, :index
      # D-257 (#2952): whether a second factor is required of everyone, and from which day.
      live "/installation/second-factor", SecondFactorRequirementLive, :index
      live "/installation/logs", PlatformLogsLive, :index
      # D-244: the security logs, under the same tab.
      live "/installation/logs/security", SecurityLogsLive, :index
      live "/installation/audit", AuditLive, :index

      live "/account/roles", MyRolesLive, :index
      # D-110, D-222: one's GitHub accounts.
      live "/account/profile/github", GitHubAccountsLive, :index
      # D-214, D-215 (#2195): the MCP server's addresses, how to add one, and one's assistant
      # sign-ins; one's own, so no capability beyond the console's.
      live "/account/assistants", MyAssistantsLive, :index
      live "/account/credentials", CredentialsLive, :index
      live "/account/data-sessions", MyDataSessionsLive, :index
      live "/account/activity", MyActivityLive, :index

      # D-230: the pages that draw the frame of no object keep their address.
      live "/promotions", WaitingPromotionsLive, :index
      live "/deploy", DeployLive, :new
      # D-123 (#799): its applications as one system, for whoever may see one of them there; the
      # page of the menu (#1079), to which the environment's own address leads.
      live "/landscape", LandscapeLive, :index
      live "/environments/:name/landscape", LandscapeLive, :show
      live "/domains/:name", DomainLive, :show
      live "/bindings", BindingsLive, :index
      live "/bindings/:principal", BindingsLive, :principal
      live "/ehos-yaml", EhosYamlLive, :index
    end

    post "/people/update-password", PersonSessionController, :update_password
  end

  # D-257: one's own second factors, apart from the other pages of the account. While a second
  # factor is required of everyone, a session without one opens this page alone (#2952), so its
  # plug and its hook let that session in. The hook runs before the page's own sudo hook, which
  # needs the person. The link the page mails opens it with its token.
  scope "/", EhosWeb do
    pipe_through [:browser, :require_authenticated_person_or_second_factor_due]

    live_session :second_factor,
      on_mount: [
        EhosWeb.StorableText,
        {EhosWeb.PersonAuth, :require_authenticated_or_second_factor_due},
        EhosWeb.Navigation
      ] do
      live "/account/second-factor", PersonLive.Settings.SecondFactors, :index
      live "/account/second-factor/:token", PersonLive.Settings.SecondFactors, :link
    end
  end

  scope "/", EhosWeb do
    pipe_through [:browser, :require_authenticated_person]

    # D-222 (#2349): the GitHub accounts page's form, which asks for a recent sign-in, keeps the
    # PKCE verifier in the session and sends the browser to GitHub.
    post "/github-accounts/link", GitHubLinkController, :link

    # D-175 (#1599): the console's link to a utility service's OpenAPI file, a download the
    # builds tab offers; who may read it is `Ehos.Builds.openapi/3`'s, as on the API's route.
    get "/applications/:name/builds/:id/openapi", BuildController, :openapi
  end

  scope "/", EhosWeb do
    pipe_through [:browser]

    # D-261: the pages of a visitor are controllers' pages. Only a signed-in person opens the live
    # socket, so a `live` route here would be drawn and never connect.
    get "/people/log-in", LogInController, :new
    get "/people/reauthenticate", LogInController, :reauthenticate
    # D-257: the question for a second factor, between a password and the session.
    get "/people/second-factor", SecondFactorController, :new
    post "/people/passkey-options", PasskeyController, :options
    get "/people/log-in/:token", MailedLinkController, :show
    # D-163: "Forgot your password?", for anyone, signed in or not.
    get "/people/reset-password", PasswordResetController, :new

    post "/people/log-in", PersonSessionController, :create
    delete "/people/log-in/sign-in", PersonSessionController, :cancel_sign_in
    delete "/people/log-out", PersonSessionController, :delete
  end

  scope "/", EhosWeb do
    pipe_through [:browser, :mails_link]

    post "/people/log-in/link", LogInController, :request_link
    post "/people/reset-password", PasswordResetController, :create
  end
end
