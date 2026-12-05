defmodule Ehos.Repo.Migrations.CreateAssistantClients do
  use Ecto.Migration

  # D-214 (#2159): the Client ID Metadata Document URLs an installation lists, each an AI
  # assistant's client, by someone who holds ehos.assistant_client.manage, and whether it is a
  # program on the person's computer. A removal deletes the row; the audit record keeps who did
  # what, and when.
  def change do
    create table(:assistant_clients, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :url, :text, null: false
      add :on_computer, :boolean, null: false, default: false

      add :listed_by_id, references(:principals, type: :binary_id, on_delete: :restrict),
        null: false

      add :inserted_at, :utc_datetime_usec, null: false, default: fragment("now()")
    end

    # A sign-in finds its client by the URL; one URL is listed once.
    create unique_index(:assistant_clients, [:url])
    create constraint(:assistant_clients, :url_is_short, check: "char_length(url) <= 2000")
  end
end
