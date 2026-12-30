defmodule Ehos.Repo.Migrations.TraceTheEndOfTheSecondFactorCover do
  use Ecto.Migration

  # D-266: the end of the cover of the required second factor is traced too, a new row's included.
  # EHOS reads whom the requirement covers from it, and each write of it now commits with its
  # decision. A write that leaves the end as it was changes only `updated_at`, which is not traced.
  #
  # One table, in a transaction that waits for its lock 5 seconds at most, as the migration that
  # made the other triggers does.
  @disable_ddl_transaction true

  def up,
    do:
      traced("INSERT OR UPDATE OR DELETE", "updated_at", "covered_until day_at_end day_kept_for")

  def down, do: traced("UPDATE OR DELETE", "covered_until updated_at", "day_at_end day_kept_for")

  defp traced(operations, untraced, kept) do
    {:ok, _result} =
      repo().transaction(fn ->
        repo().query!("SET LOCAL lock_timeout = '5s'")

        repo().query!("""
        CREATE OR REPLACE TRIGGER trace_change_of_rights
        AFTER #{operations} ON public.second_factor_cover
        FOR EACH ROW EXECUTE FUNCTION public.trace_change_of_rights('#{untraced}', '', '#{kept}')
        """)
      end)
  end
end
