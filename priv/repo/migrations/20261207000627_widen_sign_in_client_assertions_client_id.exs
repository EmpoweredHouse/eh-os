defmodule Ehos.Repo.Migrations.WidenSignInClientAssertionsClientId do
  use Ecto.Migration

  # D-219 (#2194): a listed assistant's client proves itself with an assertion, and its client_id
  # is its document's URL, listed up to 2,000 characters; varchar(255) would refuse a used
  # assertion's row with an error. From varchar to text PostgreSQL rewrites neither the table nor
  # its index.
  def up do
    alter table(:sign_in_client_assertions) do
      modify :client_id, :text, null: false
    end
  end

  def down do
    alter table(:sign_in_client_assertions) do
      modify :client_id, :string, null: false
    end
  end
end
