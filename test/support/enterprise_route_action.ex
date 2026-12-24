defmodule EhosWeb.EnterpriseRouteAction do
  @moduledoc "The action of `EhosWeb.EnterpriseRoute`, which requires the example feature `sso`."

  use Boundary, top_level?: true, check: [out: false]
  use Phoenix.Controller, formats: [:json]

  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias EhosWeb.APIRefusal

  # One a person can hold without `ehos.license.manage`, so both next steps can be read.
  @capability "ehos.people.read"

  @doc "Decides the action, and answers it or its refusal."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, _params) do
    scope = conn.assigns.current_scope
    node = conn.assigns.licensing_node

    # A real action, so the row is one the audit record names.
    decided =
      Audit.decide(
        scope,
        "license.install",
        [capability: @capability, scope: :platform],
        fn -> decide(scope, node) end,
        bounded: true
      )

    case decided do
      {:ok, :done} ->
        json(conn, %{done: true})

      {:error, {:enterprise_required, refused}} ->
        APIRefusal.enterprise_required(conn, refused, scope)

      {:error, :missing_capability} ->
        APIRefusal.refuse(conn, :forbidden, :missing_capability, "missing")
    end
  end

  defp decide(scope, node) do
    with :ok <- may(scope),
         :ok <- Licensing.require(ExampleFeature.feature("sso"), node) do
      {:ok, :done, []}
    end
  end

  defp may(scope) do
    if Authority.allowed?(scope.person, @capability, :platform),
      do: :ok,
      else: {:error, :missing_capability}
  end
end
