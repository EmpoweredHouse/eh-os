defmodule Ehos.Repo.Migrations.RequirePartsOfPeopleAgreements do
  use Ecto.Migration

  # D-259: whoever gives a people agreement, in an environment or on an environment template, now
  # says both of its parts, so none is taken from a default. Every row before this one is for the
  # whole company with no check, from the migration that added the parts.
  #
  # An EHOS that does not ship this migration does not read the parts: it would read an agreement
  # to the people of one application as one to the whole company. While the database holds the
  # migration, it issues no credential (`Ehos.Audit.NewerDatabase`). Rolled back, it no longer
  # stops one, so that is refused while such an agreement stands. The check sees the moment of the
  # rollback alone: stop every governance pod before it.
  def change do
    execute("", """
    DO $$
    BEGIN
      IF EXISTS (
        SELECT 1 FROM people_agreements WHERE withdrawn_at IS NULL AND list = 'application'
      ) OR EXISTS (
        SELECT 1 FROM environment_template_people_agreements WHERE list = 'application'
      ) THEN
        RAISE EXCEPTION 'a people agreement is for only the people with a role in the application, which an older EHOS reads as the whole company, so D-259 cannot be rolled back: withdraw that agreement first, in its environment or on its environment template';
      END IF;
    END
    $$
    """)

    for table <- [:people_agreements, :environment_template_people_agreements] do
      alter table(table) do
        modify :list, :text,
          null: false,
          default: nil,
          from: {:text, null: false, default: "company"}

        modify :checks_capabilities, :boolean,
          null: false,
          default: nil,
          from: {:boolean, null: false, default: false}
      end
    end
  end
end
