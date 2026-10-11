defmodule EhosWeb.AgreementController do
  @moduledoc """
  The two agreements the console makes, through EHOS's API (P-4, #374), for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated. Each call goes through the function the console calls,
  which authorizes, decides and records, so a refusal leaves the record the console's leaves:

  - **Sign-in** (D-64, D-70): that another application's pages may get credentials for an
    application in an environment, as the application's environment tab agrees. Listed with
    `GET /api/v1/applications/:name/environments/:environment/sign-in`, agreed with `POST` and
    withdrawn with `DELETE` on `…/sign-in/:client`, for someone who holds
    `ehos.application.deploy` for the application there (`Ehos.SignIn.Agreements`);
  - **The people** (D-81): that an application's workload may read the company's people in an
    environment, as the people page agrees. Listed with `GET /api/v1/people-agreements`, agreed with
    `POST` and withdrawn with `DELETE` on `/api/v1/applications/:name/environments/:environment/people`,
    for someone who holds `ehos.people.manage` at the platform (`Ehos.People.Agreements`).

  An application and an environment are named by their names. A name that is no application's or
  no environment's is 404 before anything is decided, as the console never offers one. A refusal
  answers `{"error", "message"}` with `docs/refusals.md`'s code and the console's own sentence:
  403 `forbidden`, 404 `not_found`, 409 `not_requested` when no deployment in force asks.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Applications
  alias Ehos.Environments
  alias Ehos.People.Agreements, as: People
  alias Ehos.SignIn.Agreements, as: SignIn
  alias EhosWeb.ApplicationLive
  alias EhosWeb.PeopleLive

  @doc "Each application whose pages ask for the application there, or are agreed to."
  def sign_in_requests(conn, params) do
    with {:ok, application, environment} <- named(params) do
      case SignIn.requests(conn.assigns.current_scope, application, environment) do
        {:ok, requests} ->
          json(conn, %{
            application: application.name,
            environment: environment.name,
            requests: Enum.map(requests, &sign_in_request/1)
          })

        {:error, :forbidden} ->
          refuse(
            conn,
            :forbidden,
            :forbidden,
            "Reading #{application.name}'s sign-in in #{environment.name} needs " <>
              "ehos.application.deploy or ehos.application.register for it there."
          )
      end
    else
      {:error, conn_refusal} -> conn_refusal.(conn)
    end
  end

  @doc "Agrees that the client's pages may get credentials for the application there."
  def sign_in_agree(conn, params), do: sign_in_decide(conn, params, "agree", &SignIn.agree/4)

  @doc "Withdraws that agreement."
  def sign_in_withdraw(conn, params),
    do: sign_in_decide(conn, params, "withdraw", &SignIn.withdraw/4)

  defp sign_in_decide(conn, %{"client" => client} = params, action, decide) do
    with {:ok, application, environment} <- named(params) do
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
            ApplicationLive.agreement_refusal(action, reason, application, environment)
          )
      end
    else
      {:error, conn_refusal} -> conn_refusal.(conn)
    end
  end

  @doc "Each application asking to read the people in an environment, or agreed to."
  def people_requests(conn, _params) do
    case People.requests(conn.assigns.current_scope) do
      {:ok, requests} ->
        json(conn, %{requests: Enum.map(requests, &people_request/1)})

      {:error, :forbidden} ->
        refuse(conn, :forbidden, :forbidden, PeopleLive.reading_refusal(:forbidden))
    end
  end

  @doc "Agrees that the application's workload may read the people there."
  def people_agree(conn, params), do: people_decide(conn, params, "agree", &People.agree/3)

  @doc "Withdraws that agreement."
  def people_withdraw(conn, params),
    do: people_decide(conn, params, "withdraw", &People.withdraw/3)

  defp people_decide(conn, params, action, decide) do
    with {:ok, application, environment} <- named(params) do
      case decide.(conn.assigns.current_scope, application.id, environment.id) do
        {:ok, _agreement} ->
          json(conn, %{
            application: application.name,
            environment: environment.name,
            agreed: action == "agree"
          })

        {:error, reason} ->
          refused(conn, reason, PeopleLive.reading_refusal(reason))
      end
    else
      {:error, conn_refusal} -> conn_refusal.(conn)
    end
  end

  defp named(%{"name" => name, "environment" => environment_name}) do
    with {:application, application} when not is_nil(application) <-
           {:application, Applications.get_application_by_name(name)},
         {:environment, environment} when not is_nil(environment) <-
           {:environment, Environments.get_environment_by_name(environment_name)} do
      {:ok, application, environment}
    else
      {:application, nil} ->
        {:error, &refuse(&1, :not_found, :not_found, "No application is named #{name}.")}

      {:environment, nil} ->
        {:error, &refuse(&1, :not_found, :not_found, "There is no environment of that name.")}
    end
  end

  defp refused(conn, :forbidden, message), do: refuse(conn, :forbidden, :forbidden, message)
  defp refused(conn, :not_found, message), do: refuse(conn, :not_found, :not_found, message)

  defp refused(conn, :not_requested, message),
    do: refuse(conn, :conflict, :not_requested, message)

  defp sign_in_request(request) do
    %{
      client: request.client,
      asks: request.asks,
      agreed: request.agreement != nil,
      agreed_at: request.agreement && request.agreement.inserted_at,
      by: request.by
    }
  end

  defp people_request(request) do
    %{
      application: request.application.name,
      environment: request.environment.name,
      asks: request.asks,
      agreed: request.agreement != nil,
      agreed_at: request.agreement && request.agreement.inserted_at,
      by: request.by
    }
  end
end
