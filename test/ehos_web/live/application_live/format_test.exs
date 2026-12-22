defmodule EhosWeb.ApplicationLive.FormatTest do
  use ExUnit.Case, async: true

  alias EhosWeb.ApplicationLive.Format

  # #2386: a version's badge names the shared environments and counts the previews, so that it
  # stays short when a version runs in dozens of previews.
  describe "environments_said/1" do
    test "names a shared environment and counts the previews after it" do
      environments = [
        %{name: "billing-pr-1", type: :ephemeral},
        %{name: "production", type: :production},
        %{name: "billing-pr-2", type: :ephemeral}
      ]

      assert Format.environments_said(environments) == "production · 2 previews"
    end

    test "says one preview in the singular" do
      assert Format.environments_said([%{name: "billing-pr-1", type: :ephemeral}]) == "1 preview"
    end

    test "names shared environments alone when no preview runs the version" do
      environments = [%{name: "production", type: :production}, %{name: "eu", type: :production}]

      assert Format.environments_said(environments) == "production, eu"
    end
  end
end
