defmodule EhosWeb.EnterpriseRoute do
  @moduledoc """
  A route of EHOS's API that only tests have, an action that requires the example feature `sso`
  (D-247): through the API's own pipeline, it decides as a feature's action does, with the
  capability first, `Ehos.Licensing.require/2` after it, and `bounded: true`, and answers a
  refusal with `EhosWeb.APIRefusal`. The node it asks is the request's `licensing_node` assign,
  and the node whose warning its answers carry is `:licensing_api`.
  """

  use Boundary, top_level?: true, check: [out: false]
  use Phoenix.Router

  import Phoenix.Controller

  pipeline :api do
    plug :accepts, ["json"]
    plug EhosWeb.Plugs.APIAuth, licensing_node: :licensing_api
  end

  scope "/" do
    pipe_through :api
    post "/api/v1/example", EhosWeb.EnterpriseRouteAction, :create
  end
end
