defmodule Ehos.Repo.Migrations.AddWordsToDomainFeedParts do
  use Ecto.Migration

  # D-EI: how many words a part of the domain feed defines, as the renderer counts them. Null for a
  # part kept before this column, which the `ei` role serves without the count.
  def change do
    alter table(:domain_feed_parts) do
      add :words, :integer
    end
  end
end
