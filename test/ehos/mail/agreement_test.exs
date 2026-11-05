defmodule Ehos.Mail.AgreementTest do
  use ExUnit.Case, async: true

  alias Ehos.Mail.Agreement

  describe "changeset/1" do
    test "takes a level and the reply domains, each once and sorted" do
      changeset =
        Agreement.changeset(%{
          level: "external",
          reply_domains: ["b.example", "a.example", "b.example"]
        })

      assert changeset.valid?

      assert Ecto.Changeset.apply_changes(changeset) |> Map.take([:level, :reply_domains]) ==
               %{level: :external, reply_domains: ["a.example", "b.example"]}

      assert Agreement.changeset(%{level: :internal}).valid?

      # A blank domain is kept, for the decision to refuse as one no deployment asks for.
      blank = Agreement.changeset(%{level: :internal, reply_domains: ["x.example", " ", ""]})
      assert Ecto.Changeset.get_field(blank, :reply_domains) == ["", " ", "x.example"]
    end

    test "refuses no level, another level, domains that are not a list of short text, and more than 8" do
      for agreed <- [
            %{},
            %{level: "everyone"},
            %{level: :internal, reply_domains: nil},
            %{level: :internal, reply_domains: "a.example"},
            %{level: :internal, reply_domains: [1]},
            %{level: :internal, reply_domains: [nil]},
            %{level: :internal, reply_domains: [nil, "a.example"]},
            %{"level" => "internal", "reply_domains" => ["a.example"]},
            %{level: :internal, reply_domains: [String.duplicate("a", 254)]},
            %{level: :internal, reply_domains: Enum.map(1..9, &"d#{&1}.example")}
          ] do
        refute Agreement.changeset(agreed).valid?, inspect(agreed)
      end
    end
  end
end
