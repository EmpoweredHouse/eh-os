defmodule Ehos.Repo.Migrations.AddSourceToDeploymentsWhereItIsMissing do
  use Ecto.Migration

  # D-129: a database that ran 20261021090002_add_grant_to_role_bindings.exs under 20261021090000,
  # its version before it moved, recorded that version for
  # 20261021090000_add_source_to_deployments.exs too, which never ran there. Everywhere else the
  # column is there already.
  def up do
    alter table(:deployments) do
      add_if_not_exists :source, :map
    end
  end

  # The column is 20261021090000's to remove.
  def down, do: :ok
end
