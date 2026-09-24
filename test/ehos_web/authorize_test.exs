defmodule EhosWeb.AuthorizeTest do
  use ExUnit.Case, async: true

  @moduletag evidence: "D-31"

  # Pages every signed-in person may open: their own account.
  @own_account [EhosWeb.PersonLive.Settings]

  test "every console page for signed-in people names a capability from the catalogue" do
    pages =
      for %{
            metadata: %{
              phoenix_live_view: {view, _action, _opts, %{name: :require_authenticated_person}}
            }
          } <-
            Phoenix.Router.routes(EhosWeb.Router),
          view not in @own_account,
          uniq: true,
          do: view

    assert pages != []

    for view <- pages do
      Code.ensure_loaded!(view)

      assert function_exported?(view, :__capability__, 0),
             "#{inspect(view)} names no capability: add `use EhosWeb.Authorize, \"ehos...\"`"

      assert Ehos.Authority.capability!(view.__capability__())
    end
  end

  test "a page that names a capability outside the catalogue does not compile" do
    assert_raise ArgumentError, ~r/"ehos.people.delete" is not in the platform catalogue/, fn ->
      Code.compile_quoted(
        quote do
          defmodule EhosWeb.AuthorizeTest.Unknown do
            use Phoenix.LiveView
            use EhosWeb.Authorize, "ehos.people.delete"
          end
        end
      )
    end
  end
end
