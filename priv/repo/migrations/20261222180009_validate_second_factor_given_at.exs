defmodule Ehos.Repo.Migrations.ValidateSecondFactorGivenAt do
  use Ecto.Migration

  # D-257 (#2816): the check the previous migration added, validated while sessions are read.
  def up do
    execute "ALTER TABLE people_tokens VALIDATE CONSTRAINT second_factor_given_at"
  end

  # A constraint once validated stays so; the previous migration's down drops it.
  def down, do: :ok
end
