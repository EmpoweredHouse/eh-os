defmodule Ehos.Repo.Migrations.TimeTheGrantsInForce do
  use Ecto.Migration

  # D-226: each grant held now, each engine consumer of a subscription of a version in force, is in
  # force from this migration's time, never an earlier one: no earlier time is known to be within
  # an unbroken grant. A consumer still waiting starts there. Each row names the version in force.
  def up do
    execute("""
    INSERT INTO subscription_grants
      (id, version_in_force_id, application_id, environment_id, event, engine_consumer, since,
       manifest_version_id)
    SELECT gen_random_uuid(), f.id, f.application_id, f.environment_id, s.subscription->>'name',
           c.consumer, now() AT TIME ZONE 'UTC', f.manifest_version_id
    FROM versions_in_force f
    JOIN manifest_versions v ON v.id = f.manifest_version_id
    CROSS JOIN LATERAL jsonb_array_elements(
      CASE WHEN jsonb_typeof(v.canonical::jsonb #> '{needs,subscribes}') = 'array'
           THEN v.canonical::jsonb #> '{needs,subscribes}' ELSE '[]'::jsonb END
    ) AS s(subscription)
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(s.subscription->'consumers') = 'array'
           THEN s.subscription->'consumers' ELSE '[]'::jsonb END
    ) AS c(consumer)
    ON CONFLICT DO NOTHING
    """)
  end

  def down, do: execute("DELETE FROM subscription_grants")
end
