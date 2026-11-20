defmodule EhosWeb.ServiceAgreementController do
  @moduledoc """
  Gives, lists and withdraws service agreements through EHOS's API (D-175), for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated, as the environment tabs of the console do. Each call
  goes through the function the console calls, which authorizes, decides and records, so a refusal
  leaves the record the console's leaves (`Ehos.Services.Agreements`).

  - `GET /api/v1/applications/:name/environments/:environment/services` lists, for a utility
    service, the applications that ask to call it there or are agreed to, and for an application,
    the utility services it asks to call there or is agreed for, for someone who holds
    `ehos.application.deploy` or `ehos.application.register` for `:name` there, or
    `ehos.release.approve` for an application that is not a utility service; each with the hosts
    outside the installation that the service's version in force there names, and the
    application's side;
  - `POST /api/v1/applications/:name/environments/:environment/callers/:caller` agrees that the
    application `:caller` may call the utility service `:name` there, and `DELETE` on the same path
    withdraws the service agreement, for someone who holds `ehos.application.deploy` for the
    service there;
  - `POST /api/v1/applications/:name/environments/:environment/services/:service` agrees for the
    application `:name`'s side that it may call the utility service `:service` there, which names
    hosts outside, with the body `{"hosts": [...]}`, the hosts the caller was shown, each
    `host:port`; `DELETE` on the same path withdraws that side, for someone who holds
    `ehos.release.approve` for the application there.

  A refusal answers `{"error", "message"}` with `docs/refusals.md`'s code and the console's own
  sentence: 403 `forbidden`, 404 `not_found`, 409 `not_requested` when no deployment of the
  application in force there asks to call the service, and 409 `too_many_callers` when the
  service has as many service agreements there as EHOS gives; 409 `no_hosts` when the
  application's side is given for a service whose version in force there names no host, and
  `hosts_changed` when the hosts it agrees to are not those in force there. A name is looked up only to be given to the
  context, which authorizes, decides and records before any answer depends on it; a name that is
  none is given as it was sent, which names nothing and is kept in the record.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Applications
  alias Ehos.Authority
  alias Ehos.Environments
  alias Ehos.Services.Agreements
  alias EhosWeb.ApplicationLive.ServiceAgreements, as: View

  @doc "The service agreements asked for or given there in which the application is either side."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, %{"name" => name, "environment" => environment_name}) do
    application = Applications.get_application_by_name(name)
    environment = its_environment(application, environment_name)
    named = {%{name: name}, %{name: environment_name}}

    case {application, environment} do
      {%{} = application, %{} = environment} ->
        listed(conn, application, environment)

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
              View.listing_refusal(elem(named, 0), elem(named, 1))
            )
    end
  end

  defp listed(conn, application, environment) do
    case Agreements.requests(conn.assigns.current_scope, application, environment) do
      {:ok, requests} ->
        json(conn, %{
          application: application.name,
          kind: application.kind,
          environment: environment.name,
          requests: Enum.map(requests, &request/1)
        })

      {:error, :forbidden} ->
        refuse(conn, :forbidden, :forbidden, View.listing_refusal(application, environment))
    end
  end

  @doc "Agrees that the application may call the utility service there."
  @spec agree(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def agree(conn, params), do: decide(conn, params, "agree", &Agreements.agree/4)

  @doc "Withdraws that service agreement."
  @spec withdraw(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def withdraw(conn, params), do: decide(conn, params, "withdraw", &Agreements.withdraw/4)

  @doc "Agrees for the application's side that it may call the utility service there (D-175)."
  @spec agree_for_application(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def agree_for_application(conn, params),
    do:
      decide_side(
        conn,
        params,
        &Agreements.agree_for_application(&1, &2, &3, &4, params["hosts"])
      )

  @doc "Withdraws the application's side of that service agreement."
  @spec withdraw_for_application(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def withdraw_for_application(conn, params),
    do: decide_side(conn, params, &Agreements.withdraw_for_application/4)

  defp decide_side(
         conn,
         %{"name" => caller_name, "environment" => environment_name, "service" => name},
         decide
       ) do
    service = Applications.get_application_by_name(name)
    caller = Applications.get_application_by_name(caller_name)
    environment = Environments.get_environment_by_name(environment_name)

    case decide.(
           conn.assigns.current_scope,
           (service && service.id) || name,
           (caller && caller.id) || caller_name,
           (environment && environment.id) || environment_name
         ) do
      {:ok, agreement} ->
        json(conn, %{
          service: name,
          application: caller_name,
          environment: environment_name,
          application_agreed: agreement.application_agreed_at != nil
        })

      {:error, reason} ->
        refused(
          conn,
          reason,
          View.side_refusal(reason, %{name: name}, %{name: caller_name}, %{
            name: environment_name
          })
        )
    end
  end

  defp decide(
         conn,
         %{"name" => name, "environment" => environment_name, "caller" => caller_name},
         action,
         decide
       ) do
    service = Applications.get_application_by_name(name)
    caller = Applications.get_application_by_name(caller_name)
    environment = Environments.get_environment_by_name(environment_name)
    named = {%{name: name}, %{name: caller_name}, %{name: environment_name}}

    case decide.(
           conn.assigns.current_scope,
           (service && service.id) || name,
           (caller && caller.id) || caller_name,
           (environment && environment.id) || environment_name
         ) do
      {:ok, _agreement} ->
        json(conn, %{
          service: name,
          application: caller_name,
          environment: environment_name,
          agreed: action == "agree"
        })

      {:error, reason} ->
        {service, caller, environment} = named
        refused(conn, reason, View.refusal(reason, service, caller, environment))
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

  defp refused(conn, reason, message)
       when reason in [:not_requested, :too_many_callers, :no_hosts, :hosts_changed],
       do: refuse(conn, :conflict, reason, message)

  defp request(request) do
    %{
      service: request.service,
      application: request.application,
      asks: request.asks,
      deployed: request.deployed,
      agreed: request.agreement != nil,
      holds: request.holds,
      agreed_at: request.agreement && request.agreement.inserted_at,
      by: request.by,
      variable: Ehos.Cluster.service_variable(request.service),
      hosts: request.hosts,
      application_side: request.application_side,
      application_by: request.application_by,
      # D-188: the environment template that gave it with a copy of the service, or nil.
      from_template: request.from_template
    }
  end
end
