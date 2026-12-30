defmodule Ehos.Ei.Router do
  @moduledoc """
  Which call of the `ei` role a request is, from its method and path alone, before any token is
  read: `GET /openapi.json`, `GET /v1/catalog`, `GET /v1/catalog/<environment>/<application>`,
  `GET /v1/views/<environment>/<application>/<view>`,
  `GET /v1/documents/<environment>/<application>/<view>`, and
  `GET /v1/domain/<environment>/<application>/feed` and `…/current`.
  A name the role's API description does not allow is no path of the role (`:none`), so it costs
  the governance plane no call.
  """

  # The forms of `EnvironmentName`, `ApplicationName` and `ViewName` in the role's API description
  # (`Ehos.Ei.OpenApi`), as EHOS takes those names.
  @environment ~r/\A[a-z0-9]([-a-z0-9]*[a-z0-9])?\z/
  @max_environment 54
  @application ~r/\A[a-z]([-a-z0-9]{0,61}[a-z0-9])?\z/
  @view ~r/\A[A-Za-z_][A-Za-z0-9_]*\z/
  @max_view 63

  @typedoc "A call of the role, or none."
  @type route ::
          :openapi
          | {:catalog, Ehos.Ei.Governance.scope()}
          | {:feed | :current, {environment :: String.t(), application :: String.t()}}
          | {:views | :documents, Ehos.Ei.Views.names()}
          | :none

  @doc "The call `method` and `path`, a `Plug.Conn`'s `path_info`, make."
  @spec route(String.t(), [String.t()]) :: route()
  def route("GET", ["openapi.json"]), do: :openapi
  def route("GET", ["v1", "catalog"]), do: {:catalog, :all}

  def route("GET", ["v1", "catalog", environment, application]),
    do: named({:catalog, {environment, application}}, environment, application)

  def route("GET", ["v1", "domain", environment, application, "feed"]),
    do: named({:feed, {environment, application}}, environment, application)

  def route("GET", ["v1", "domain", environment, application, "current"]),
    do: named({:current, {environment, application}}, environment, application)

  def route("GET", ["v1", "views", environment, application, view]),
    do: viewed(:views, environment, application, view)

  def route("GET", ["v1", "documents", environment, application, view]),
    do: viewed(:documents, environment, application, view)

  def route(_method, _path), do: :none

  defp viewed(kind, environment, application, view) do
    if byte_size(view) <= @max_view and Regex.match?(@view, view),
      do: named({kind, {environment, application, view}}, environment, application),
      else: :none
  end

  defp named(route, environment, application) do
    if environment?(environment) and Regex.match?(@application, application),
      do: route,
      else: :none
  end

  defp environment?(name),
    do: byte_size(name) <= @max_environment and Regex.match?(@environment, name)
end
