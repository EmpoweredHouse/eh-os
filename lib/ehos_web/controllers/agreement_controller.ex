defmodule EhosWeb.AgreementController do
  @moduledoc """
  Makes, through EHOS's API, the three agreements the console makes, for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated. Each call goes through the function the console
  calls, which authorizes, decides and records, so a refusal leaves the record the console's
  leaves. The context module of each agreement names the records that define it:

  - **Sign-in**: that another application's pages may get credentials for an
    application in an environment, as the application's environment tab agrees. Listed with
    `GET /api/v1/applications/:name/environments/:environment/sign-in`, agreed with `POST` and
    withdrawn with `DELETE` on `…/sign-in/:client`, for someone who holds
    `ehos.application.deploy` for the application there, or, to list, `ehos.application.register`
    (`Ehos.SignIn.Agreements`);
  - **The people**: how far an application's workload may read the company's people in an
    environment, as the people page agrees. Listed with `GET /api/v1/people-agreements`, agreed with
    `POST` and withdrawn with `DELETE` on `/api/v1/applications/:name/environments/:environment/people`,
    for someone who holds `ehos.people.manage` at the platform (`Ehos.People.Agreements`). `POST`'s
    body is `list`, `company` or `application`, and `capabilities`, `check` or left out; a request
    with neither leaves an agreement that stands as it is;
  - **Mail**: how far an application's workload may send mail through EHOS in an
    environment, as the Installation page agrees. Listed with `GET /api/v1/mail-agreements`, agreed
    or changed with `POST` and withdrawn with `DELETE` on
    `/api/v1/applications/:name/environments/:environment/mail`, for someone who holds
    `ehos.mail.manage` at the platform (`Ehos.Mail.Agreements`). `POST`'s body is `level`,
    `internal` or `external`, and `reply_domains`, a list, empty when left out.

  An application and an environment are named by their names. A refusal answers
  `{"error", "message"}` with `docs/refusals.md`'s code and the console's own sentence: 403
  `forbidden`, 404 `not_found`, 409 `not_requested` when no deployment in force asks, and
  409 `wider_than_asked` for people and mail, or `domain_not_asked` for mail, beyond what it asks.
  It answers 422 `invalid` for what is not the parts of a people agreement, or a level or domains
  that are none. Nothing is
  looked up before the caller is checked: a people agreement is decided, and recorded, by the
  context from the first step, as the people page's is; a sign-in name that is none is refused as
  one that exists, but for someone who may deploy across the platform, who hears 404.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Applications
  alias Ehos.Authority
  alias Ehos.Environments
  alias Ehos.Mail.Agreements, as: Mail
  alias Ehos.People.{Agreement, Parts}
  alias Ehos.People.Agreements, as: People
  alias Ehos.SignIn.Agreements, as: SignIn
  alias EhosWeb.ApplicationLive
  alias EhosWeb.InstallationMailLive
  alias EhosWeb.NamedParts
  alias EhosWeb.PeopleLive

  @doc "Each application whose pages ask for the application there, or are agreed to."
  @spec sign_in_requests(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def sign_in_requests(conn, params) do
    sign_in_named(conn, params, &listing_refusal/2, fn application, environment ->
      case SignIn.requests(conn.assigns.current_scope, application, environment) do
        {:ok, requests} ->
          json(conn, %{
            application: application.name,
            environment: environment.name,
            requests: Enum.map(requests, &sign_in_request/1)
          })

        {:error, :forbidden} ->
          refuse(conn, :forbidden, :forbidden, listing_refusal(application, environment))
      end
    end)
  end

  defp listing_refusal(application, environment),
    do:
      "Reading #{application.name}'s sign-in in #{environment.name} needs " <>
        "ehos.application.deploy or ehos.application.register for it there."

  @doc "Agrees that the client's pages may get credentials for the application there."
  @spec sign_in_agree(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def sign_in_agree(conn, params), do: sign_in_decide(conn, params, "agree", &SignIn.agree/4)

  @doc "Withdraws that agreement."
  @spec sign_in_withdraw(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def sign_in_withdraw(conn, params),
    do: sign_in_decide(conn, params, "withdraw", &SignIn.withdraw/4)

  defp sign_in_decide(conn, %{"client" => client} = params, action, decide) do
    forbidden = &ApplicationLive.Environment.agreement_refusal(:forbidden, &1, &2)

    sign_in_named(conn, params, forbidden, fn application, environment ->
      case decide.(conn.assigns.current_scope, client, application, environment) do
        {:ok, _agreement} ->
          json(conn, %{
            application: application.name,
            environment: environment.name,
            client: client,
            agreed: action == "agree"
          })

        {:error, reason} ->
          refused(
            conn,
            reason,
            ApplicationLive.Environment.agreement_refusal(reason, application, environment)
          )
      end
    end)
  end

  @doc "Each application asking to read the people in an environment, or agreed to."
  @spec people_requests(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def people_requests(conn, _params) do
    case People.requests(conn.assigns.current_scope) do
      {:ok, requests} ->
        json(conn, %{requests: Enum.map(requests, &people_request/1)})

      {:error, :forbidden} ->
        refuse(
          conn,
          :forbidden,
          :forbidden,
          "Reading which applications may read the people needs ehos.people.manage."
        )
    end
  end

  @doc "Agrees how far the application's workload may read the people there, or changes it."
  @spec people_agree(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def people_agree(conn, params) do
    {named, conn} = NamedParts.given(conn, params)
    people_decide(conn, params, "agree", &People.agree(&1, &2, &3, named))
  end

  @doc "Withdraws that agreement."
  @spec people_withdraw(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def people_withdraw(conn, params),
    do: people_decide(conn, params, "withdraw", &People.withdraw/3)

  # As the people page does, the decision is the context's from the first step: it checks
  # `ehos.people.manage` before it looks anything up, and records every refusal, `not_found` for an
  # application or an environment that is none, or was removed, included. A name that is none is
  # given to it as it was sent, which names nothing and is kept in the record.
  defp people_decide(conn, %{"name" => name, "environment" => environment_name}, action, decide) do
    application = Applications.get_application_by_name(name)
    environment = its_environment(application, environment_name)

    case decide.(
           conn.assigns.current_scope,
           (application && application.id) || name,
           (environment && environment.id) || environment_name
         ) do
      {:ok, agreement} ->
        parts = if action == "agree", do: parts(agreement), else: %{list: nil, capabilities: nil}

        json(
          conn,
          Map.merge(parts, %{
            application: name,
            environment: environment_name,
            agreed: action == "agree"
          })
        )

      {:error, reason} ->
        refused(conn, reason, PeopleLive.reading_refusal(reason))
    end
  end

  @doc "Each application asking to send mail in an environment, or agreed to."
  @spec mail_requests(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def mail_requests(conn, _params) do
    case Mail.requests(conn.assigns.current_scope) do
      {:ok, requests} ->
        json(conn, %{requests: Enum.map(requests, &mail_request/1)})

      {:error, :forbidden} ->
        refuse(conn, :forbidden, :forbidden, InstallationMailLive.mail_refusal(:forbidden))
    end
  end

  @doc "Agrees how far the application's workload may send mail there, or changes it."
  @spec mail_agree(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def mail_agree(conn, params) do
    agreed = %{level: params["level"], reply_domains: Map.get(params, "reply_domains", [])}
    mail_decide(conn, params, "agree", &Mail.agree(&1, &2, &3, agreed))
  end

  @doc "Withdraws that agreement."
  @spec mail_withdraw(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def mail_withdraw(conn, params), do: mail_decide(conn, params, "withdraw", &Mail.withdraw/3)

  # As for the people, the decision is the context's from the first step, which checks
  # `ehos.mail.manage` before it looks anything up and records every refusal.
  defp mail_decide(conn, %{"name" => name, "environment" => environment_name}, action, decide) do
    application = Applications.get_application_by_name(name)
    environment = its_environment(application, environment_name)

    case decide.(
           conn.assigns.current_scope,
           (application && application.id) || name,
           (environment && environment.id) || environment_name
         ) do
      {:ok, agreement} ->
        json(conn, %{
          application: name,
          environment: environment_name,
          agreed: action == "agree",
          level: if(action == "agree", do: agreement.level),
          reply_domains: if(action == "agree", do: agreement.reply_domains, else: [])
        })

      {:error, reason} ->
        refused(conn, reason, InstallationMailLive.mail_refusal(reason))
    end
  end

  # The application and the environment the path names. One that is none, or was removed, is 404
  # only for someone who may deploy across the platform; anyone else is refused as for one that
  # exists, with the same sentence, so a name is not learnt by trying it (as `Applications.named/2`
  # answers a version's caller). Neither is recorded: the console never offers a name that is none.
  defp sign_in_named(
         conn,
         %{"name" => name, "environment" => environment_name},
         forbidden,
         decided
       ) do
    application = Applications.get_application_by_name(name)

    case {application, its_environment(application, environment_name)} do
      {%{} = application, %{} = environment} ->
        decided.(application, environment)

      _none ->
        person = conn.assigns.current_scope && conn.assigns.current_scope.person

        if Authority.allowed?(person, "ehos.application.deploy", :platform),
          do:
            refuse(
              conn,
              :not_found,
              :not_found,
              "No application is named #{name}, or no environment #{environment_name}."
            ),
          else:
            refuse(
              conn,
              :forbidden,
              :forbidden,
              forbidden.(%{name: name}, %{name: environment_name})
            )
    end
  end

  # D-98, #654: the environment of that name, unless it is another application's ephemeral one,
  # which holds nothing of this one and is answered as none.
  defp its_environment(application, environment_name) do
    with %{} = environment <- Environments.get_environment_by_name(environment_name),
         true <- is_nil(application) or Environments.of_application?(environment, application.id),
         do: environment,
         else: (_none -> nil)
  end

  defp refused(conn, :forbidden, message), do: refuse(conn, :forbidden, :forbidden, message)
  defp refused(conn, :not_found, message), do: refuse(conn, :not_found, :not_found, message)

  defp refused(conn, :not_requested, message),
    do: refuse(conn, :conflict, :not_requested, message)

  defp refused(conn, reason, message) when reason in [:wider_than_asked, :domain_not_asked],
    do: refuse(conn, :conflict, reason, message)

  defp refused(conn, :invalid, message),
    do: refuse(conn, :unprocessable_entity, :invalid, message)

  defp sign_in_request(request) do
    %{
      client: request.client,
      asks: request.asks,
      agreed: request.agreement != nil,
      agreed_at: request.agreement && request.agreement.inserted_at,
      by: request.by
    }
  end

  defp mail_request(request) do
    agreement = request.agreement

    %{
      application: request.application.name,
      environment: request.environment.name,
      asks: request.asks,
      agreed: agreement && %{level: agreement.level, reply_domains: agreement.reply_domains},
      agreed_at: agreement && agreement.updated_at,
      by: request.by
    }
  end

  defp people_request(request) do
    %{
      application: request.application.name,
      environment: request.environment.name,
      asks: request.asks,
      asked: request.asked && Parts.to_map(request.asked),
      agreed: request.agreement != nil,
      agreement: request.agreement && parts(request.agreement),
      agreed_at: request.agreement && request.agreement.inserted_at,
      by: request.by,
      from_template: request.from_template
    }
  end

  defp parts(%Agreement{} = agreement), do: agreement |> Parts.of() |> Parts.to_map()
end
