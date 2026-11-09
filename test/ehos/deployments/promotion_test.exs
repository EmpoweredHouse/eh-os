defmodule Ehos.Deployments.PromotionTest do
  use ExUnit.Case, async: true

  alias Ehos.Deployments.Promotion

  describe "a promotion's reason" do
    test "takes text of 1 to 1024 code points as the reason, as it was given" do
      changeset = Promotion.reason_changeset(:reason, "  not this build  ")

      assert changeset.valid?
      assert Ecto.Changeset.get_field(changeset, :reason) == "  not this build  "
      assert Promotion.reason_changeset(:break_reason, String.duplicate("é", 1024)).valid?
    end

    test "refuses no reason, spaces, too long, not text, a NUL byte and invalid UTF-8" do
      for reason <- [nil, "", "   ", String.duplicate("a", 1025), 42, %{}, "a\0b", <<0xFF>>] do
        refute Promotion.reason_changeset(:reason, reason).valid?, inspect(reason)
      end
    end
  end
end
