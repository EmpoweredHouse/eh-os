defmodule Ehos.Repo.Migrations.AddLicensingFeatureEnds do
  use Ecto.Migration

  import Ecto.Query, only: [from: 2]

  # D-247 (#2907): when each Enterprise feature last stopped, one row for each feature name, and
  # when an EE license in force last ended, whatever it named. They replace `ee_exp`, the latest
  # `exp` of any EE license ever stored, which a revocation or a license bought ahead made wrong.
  # A stored license keeps its `kid` and `features`, as it keeps the claims the queue orders by, so
  # the store writes the ends of the licenses a revocation or a drop ends without checking them.
  def up do
    create table(:licensing_feature_ends, primary_key: false) do
      add :name, :text, primary_key: true
      add :ended_at, :bigint, null: false
    end

    alter table(:licenses) do
      add :kid, :text
      add :features, {:array, :text}, null: false, default: []
    end

    alter table(:licensing_version) do
      add :ee_ended_at, :bigint
    end

    flush()

    # The claims of each stored license, from its token, which the installation checked when it
    # stored it.
    for {jti, token} <- repo().all(from(l in "licenses", select: {l.jti, l.token})) do
      {kid, features} = claims(token)

      repo().update_all(from(l in "licenses", where: l.jti == ^jti),
        set: [kid: kid, features: features]
      )
    end

    # An `ee_exp` that has passed is the end of the last EE license that ended by time; one still
    # ahead is a license held, whose end its own row gives.
    execute """
    UPDATE licensing_version
    SET ee_ended_at = ee_exp
    WHERE ee_exp <= extract(epoch FROM now())::bigint
    """

    # Before this migration, a revocation by jti deleted the license's row and left `ee_exp` as it
    # was: the end of such a license is the earlier of its `exp` and the moment it was revoked. Only
    # a revocation of an EE license within the `ee_exp` the installation held counts. The rows
    # cannot tell a license revoked before its `nbf`, or never installed, from one that ran: such a
    # revocation gives an end too, which counts only where nothing else ended (#2907).
    execute """
    UPDATE licensing_version
    SET ee_ended_at = GREATEST(ee_ended_at, (
      SELECT max(LEAST(r.exp, extract(epoch FROM r.inserted_at)::bigint))
      FROM license_revocations AS r
      WHERE r.kind = 'jti' AND r.exp IS NOT NULL AND r.exp <= licensing_version.ee_exp
        AND LEAST(r.exp, extract(epoch FROM r.inserted_at)::bigint) <= extract(epoch FROM now())::bigint
    ))
    """

    alter table(:licensing_version) do
      remove :ee_exp
    end

    alter table(:licenses) do
      modify :kid, :text, null: false
    end
  end

  def down do
    alter table(:licensing_version) do
      add :ee_exp, :bigint
    end

    flush()

    execute """
    UPDATE licensing_version
    SET ee_exp = GREATEST(ee_ended_at, (SELECT max(exp) FROM licenses WHERE edition = 'ee'))
    """

    alter table(:licensing_version) do
      remove :ee_ended_at
    end

    alter table(:licenses) do
      remove :features
      remove :kid
    end

    drop table(:licensing_feature_ends)
  end

  defp claims(token) do
    [header, payload | _signature] = String.split(token, ".")
    %{"kid" => kid} = decoded(header)
    {kid, Map.get(decoded(payload), "features", [])}
  end

  defp decoded(part), do: part |> Base.url_decode64!(padding: false) |> JSON.decode!()
end
