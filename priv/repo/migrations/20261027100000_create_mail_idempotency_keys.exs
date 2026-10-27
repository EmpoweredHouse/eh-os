defmodule Ehos.Repo.Migrations.CreateMailIdempotencyKeys do
  use Ecto.Migration

  # D-147: a workload's mail call named by an Idempotency-Key, remembered for 24 hours from its
  # first call: the digest of its body, when it began, and, once it ended, what each recipient came
  # to, so a repeat sends nothing again. One per workload × key; Ehos.SignIn.Pruner deletes the
  # rows past the day, by began_at.
  def change do
    create table(:mail_idempotency_keys, primary_key: false) do
      add :workload_id,
          references(:workloads, type: :binary_id, on_delete: :delete_all),
          primary_key: true

      add :key, :text, primary_key: true
      add :digest, :binary, null: false
      add :results, {:array, :map}
      add :began_at, :utc_datetime_usec, null: false
    end

    create index(:mail_idempotency_keys, [:began_at])
  end
end
