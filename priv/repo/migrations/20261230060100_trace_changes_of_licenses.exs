defmodule Ehos.Repo.Migrations.TraceChangesOfLicenses do
  use Ecto.Migration

  # D-266, as D-257 was amended: the end of the Enterprise license that names the required second
  # factor decides whom it covers, and these tables say when that is. Their rows have no `id`, so
  # a trigger may name the columns of the row's key in a fourth argument.
  #
  # Each table in a transaction of its own, which holds that table's lock alone and waits for it 5
  # seconds at most, as the migration that made the other triggers does.
  @disable_ddl_transaction true

  @role "ehos_app"

  @tables [
    {"licenses", "jti edition nbf exp kid features installed_by_id from_report", "jti"},
    {"license_revocations", "kind value exp inserted_at", "kind value"},
    {"licensing_feature_ends", "name ended_at", "name"}
  ]

  def up do
    locked([function(:by_key)])

    for {table, kept, key} <- @tables do
      locked([
        """
        CREATE OR REPLACE TRIGGER trace_change_of_rights
        AFTER INSERT OR UPDATE OR DELETE ON public.#{table}
        FOR EACH ROW EXECUTE FUNCTION public.trace_change_of_rights('', '', '#{kept}', '#{key}')
        """,
        "REVOKE TRUNCATE ON public.#{table} FROM #{@role}",
        """
        CREATE OR REPLACE TRIGGER rights_are_not_truncated
        BEFORE TRUNCATE ON public.#{table}
        FOR EACH STATEMENT EXECUTE FUNCTION public.rights_are_not_truncated()
        """
      ])
    end
  end

  def down do
    for {table, _kept, _key} <- @tables do
      locked([
        "DROP TRIGGER IF EXISTS rights_are_not_truncated ON public.#{table}",
        "GRANT TRUNCATE ON public.#{table} TO #{@role}",
        "DROP TRIGGER IF EXISTS trace_change_of_rights ON public.#{table}"
      ])
    end

    locked([function(:by_id)])
  end

  # The function of 20261228000322_create_state_changes, which names a row by its id; and the same
  # one, which names it by the columns of its key, the id unless the fourth argument says otherwise,
  # joined by a slash, and keeps what they were before an update.
  defp function(:by_id), do: function("", "this_row ->> 'id'", "keep || 'id'::text")

  defp function(:by_key) do
    function(
      "  named_by text[] := CASE WHEN TG_NARGS > 3 THEN string_to_array(TG_ARGV[3], ' ') ELSE '{id}' END;",
      "(SELECT string_agg(this_row ->> name, '/' ORDER BY place) " <>
        "FROM unnest(named_by) WITH ORDINALITY AS k (name, place))",
      "keep || named_by"
    )
  end

  defp function(declared, row_id, was_kept) do
    """
    CREATE OR REPLACE FUNCTION public.trace_change_of_rights() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
    DECLARE
      untraced text[] := string_to_array(TG_ARGV[0], ' ');
      emptied text[] := string_to_array(TG_ARGV[1], ' ');
      keep text[] := string_to_array(TG_ARGV[2], ' ');
    #{declared}
      old_row jsonb := CASE WHEN TG_OP = 'INSERT' THEN '{}' ELSE to_jsonb(OLD) END;
      new_row jsonb := CASE WHEN TG_OP = 'DELETE' THEN '{}' ELSE to_jsonb(NEW) END;
      this_row jsonb := CASE WHEN TG_OP = 'DELETE' THEN old_row ELSE new_row END;
      changed text[];
    BEGIN
      SELECT coalesce(array_agg(name ORDER BY name), '{}') INTO changed
      FROM jsonb_object_keys(this_row) AS name
      WHERE coalesce(old_row -> name, 'null') <> coalesce(new_row -> name, 'null');

      IF TG_OP = 'UPDATE'
        AND changed <@ untraced
        AND NOT EXISTS (
          SELECT FROM unnest(emptied) AS name
          WHERE name = ANY (changed) AND new_row -> name = 'null'
        )
      THEN
        RETURN NULL;
      END IF;

      INSERT INTO public.state_changes
        (table_name, operation, row_id, columns, kept, was, database_role, address)
      VALUES (
        TG_TABLE_NAME,
        lower(TG_OP),
        #{row_id},
        changed,
        (SELECT coalesce(jsonb_object_agg(key, value), '{}') FROM jsonb_each(this_row)
         WHERE key = ANY (keep) AND value <> 'null'),
        CASE WHEN TG_OP = 'UPDATE' THEN
          (SELECT coalesce(jsonb_object_agg(key, value), '{}') FROM jsonb_each(old_row)
           WHERE key = ANY (#{was_kept}) AND key = ANY (changed))
        ELSE '{}' END,
        session_user,
        inet_client_addr()
      );

      RETURN NULL;
    END
    $$
    """
  end

  defp locked(statements) do
    {:ok, _result} =
      repo().transaction(fn ->
        repo().query!("SET LOCAL lock_timeout = '5s'")
        Enum.each(statements, &repo().query!/1)
      end)
  end
end
