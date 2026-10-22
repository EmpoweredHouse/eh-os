defmodule Ehos.Repo.Migrations.AddBreakToPromotions do
  use Ecto.Migration

  # D-132, #725: a promotion asked for as a break on purpose keeps why, and the applications whose
  # subscriptions it broke when it was requested, so that it waits only for someone who may approve
  # both sides.
  def change do
    alter table(:promotions) do
      add :break_reason, :text
      add :breaks_readers, {:array, :binary_id}, null: false, default: []
    end

    create constraint(:promotions, :break_reason_is_bounded,
             check: "char_length(break_reason) BETWEEN 1 AND 1024"
           )

    # Only a break on purpose names the readers it breaks.
    create constraint(:promotions, :breaks_readers_are_a_break,
             check: "break_reason IS NOT NULL OR breaks_readers = '{}'"
           )
  end
end
