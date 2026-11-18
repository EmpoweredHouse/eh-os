defmodule Ehos.Repo.Migrations.AddListedToResources do
  use Ecto.Migration

  # #1691: whether the chart's list, as the last install or upgrade registered it, still names the
  # resource. One it no longer names stays registered for the bindings that name it, and is bound
  # nowhere new.
  def change do
    alter table(:resources) do
      add :listed, :boolean, null: false, default: true
    end
  end
end
