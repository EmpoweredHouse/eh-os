defmodule Ehos.Repo.Migrations.AddSecondFactorCover do
  use Ecto.Migration

  # D-257, amended for #2961: when the cover of the Enterprise feature `required_second_factor`
  # ends, and each renewal after an end. Licensing writes the end in each write of licenses; with
  # no row, the requirement covers everyone. `day_at_end` keeps the requirement's day as it stood at
  # the end `day_kept_for`, once a later day replaces it, since whom the requirement still covers
  # depends on it; a kept day counts only while its end is the one stored. Each renewal is claimed
  # once, by the node that mails the people it newly covers.
  #
  # D-266: both tables decide whom the requirement covers, so a change of them leaves a row in
  # state_changes, but for what each write of licenses sets with no decision: the end and the new
  # row. A new row that keeps a day is refused instead. When a renewal was mailed grants nothing.
  def up do
    create table(:second_factor_cover, primary_key: false) do
      add :id, :boolean, primary_key: true, default: true
      add :covered_until, :utc_datetime
      add :day_at_end, :date
      add :day_kept_for, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create constraint(:second_factor_cover, :one_row, check: "id")

    create table(:second_factor_renewals) do
      add :lapsed_at, :utc_datetime, null: false
      add :renewed_at, :utc_datetime, null: false
      add :day_at_end, :date
      add :mailed_at, :utc_datetime
    end

    execute("""
    CREATE TRIGGER trace_change_of_rights
    AFTER UPDATE OR DELETE ON public.second_factor_cover
    FOR EACH ROW EXECUTE FUNCTION public.trace_change_of_rights('covered_until updated_at', '', 'day_at_end day_kept_for')
    """)

    execute("""
    CREATE TRIGGER trace_change_of_rights
    AFTER INSERT OR UPDATE OR DELETE ON public.second_factor_renewals
    FOR EACH ROW EXECUTE FUNCTION public.trace_change_of_rights('mailed_at', '', 'lapsed_at renewed_at day_at_end')
    """)

    execute("""
    CREATE FUNCTION public.second_factor_cover_starts_with_no_kept_day() RETURNS trigger
    LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
    BEGIN
      IF NEW.day_at_end IS NOT NULL OR NEW.day_kept_for IS NOT NULL THEN
        RAISE EXCEPTION 'a new cover of the second factor keeps no day (D-266)'
          USING ERRCODE = 'check_violation';
      END IF;

      RETURN NEW;
    END
    $$
    """)

    execute("""
    CREATE TRIGGER second_factor_cover_starts_with_no_kept_day
    BEFORE INSERT ON public.second_factor_cover
    FOR EACH ROW EXECUTE FUNCTION public.second_factor_cover_starts_with_no_kept_day()
    """)
  end

  def down do
    drop table(:second_factor_renewals)
    drop table(:second_factor_cover)
    execute("DROP FUNCTION IF EXISTS public.second_factor_cover_starts_with_no_kept_day()")
  end
end
