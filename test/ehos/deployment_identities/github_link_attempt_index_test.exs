defmodule Ehos.DeploymentIdentities.GitHubLinkAttemptIndexTest do
  # #2337: a delete or an update of a person checks the foreign key of `github_link_attempts`,
  # which finds that person's attempts by an index only when its first column is `person_id` and
  # it covers every row: the partial indexes on `person_id` cannot serve the check.
  use Ehos.DataCase, async: true

  test "an index on the person covers every attempt, so a check of the person's key reads no whole table" do
    %{rows: rows} =
      Repo.query!("""
      SELECT c.relname
      FROM pg_index i
      JOIN pg_class c ON c.oid = i.indexrelid
      JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = i.indkey[0]
      WHERE i.indrelid = 'github_link_attempts'::regclass
        AND a.attname = 'person_id'
        AND i.indpred IS NULL
      """)

    assert rows == [["github_link_attempts_person_id_index"]]
  end
end
