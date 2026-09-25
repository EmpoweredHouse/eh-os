defmodule Ehos.Cluster.GovernanceDatabaseTest do
  # D-39: the governance plane runs as a database role that owns nothing, and may only insert into
  # and read the audit record. Checked from inside its own container, with its own credentials.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-39"

  # Runs in the governance container, as a release command does. `WHERE false` changes no row: the
  # privilege is checked before any row is looked at.
  @probe """
  Application.load(:ehos)

  {:ok, _, _} =
    Ecto.Migrator.with_repo(Ehos.Repo, fn repo ->
      %{rows: [[user]]} = repo.query!("SELECT current_user")
      IO.puts("user=" <> user)

      for {name, sql} <- [
            update: "UPDATE audit_events SET reason = reason WHERE false",
            delete: "DELETE FROM audit_events WHERE false",
            alter: "ALTER TABLE audit_events DISABLE TRIGGER ALL",
            select: "SELECT count(*) FROM audit_events"
          ] do
        outcome =
          case repo.query(sql) do
            {:ok, _} -> "ok"
            {:error, %Postgrex.Error{postgres: %{code: code}}} -> Atom.to_string(code)
          end

        IO.puts(Atom.to_string(name) <> "=" <> outcome)
      end
    end)
  """

  test "the governance plane cannot change the audit record, nor the schema" do
    output =
      kubectl!([
        "--namespace",
        namespace(),
        "exec",
        "deploy/ehos-governance",
        "--container",
        "governance",
        "--",
        "/app/bin/ehos",
        "eval",
        @probe
      ])

    results =
      for line <- String.split(output, "\n"),
          [key, value] <- [String.split(line, "=", parts: 2)],
          into: %{},
          do: {key, value}

    assert results["user"] == "ehos_app"
    assert results["update"] == "insufficient_privilege"
    assert results["delete"] == "insufficient_privilege"
    # Disabling the trigger needs the table's owner.
    assert results["alter"] == "insufficient_privilege"
    assert results["select"] == "ok"
  end
end
