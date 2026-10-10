defmodule Ehos.Repo.Migrations.AddTerminalsSignedOutAtToPeople do
  use Ecto.Migration

  # D-89: when a person's terminals were last signed out, to the microsecond. A terminal's code
  # issued no later than this is not exchanged, whichever way the signing-out came.
  def change do
    alter table(:people) do
      add :terminals_signed_out_at, :utc_datetime_usec
    end
  end
end
