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

  # #2501: a fact of a kind of environment the reader reaches none of is said as nothing known.
  describe "facts/1" do
    test "writes a dash for each fact the reader may not read, and the others as they are" do
      facts = %{in_production: nil, previews: 1, last_deployed_at: nil}

      assert Format.facts(facts) == %{in_production: "—", previews: "1", last_deployed: "Never"}
    end

    test "writes a dash for the previews alone when the reader may read production" do
      facts = %{in_production: [], previews: nil, last_deployed_at: nil}

      assert Format.facts(facts) ==
               %{in_production: "Nothing deployed", previews: "—", last_deployed: "Never"}
    end
  end
end
