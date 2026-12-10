defmodule Ehos.Repo.Migrations.TakeEnvironmentsInsertedAtFromTheDatabase do
  use Ecto.Migration

  # An environment's time comes from the database's clock, as an audit event's does: the refusals
  # an environment lists are those recorded from its creation on, and the application's clock can
  # run ahead of the database's, which then left out a refusal recorded just after it. The column
  # holds whole seconds, so the clock is truncated, never rounded up past an event of that second.
  def change do
    execute(
      "ALTER TABLE environments ALTER COLUMN inserted_at SET DEFAULT date_trunc('second', timezone('UTC', clock_timestamp()))",
      "ALTER TABLE environments ALTER COLUMN inserted_at DROP DEFAULT"
    )
  end
end
