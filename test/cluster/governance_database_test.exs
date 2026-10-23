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
      kubectl_stdout!([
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

  describe "who reaches the governance database" do
    # D-60: the store of the platform's authority admits the governance plane, its own instances
    # and CloudNativePG's operator. A probe waits out G-23's window before it connects.
    @describetag evidence: "D-60"
    @describetag :tmp_dir
    @describetag timeout: :timer.minutes(4)

    setup do
      target =
        kubectl!([
          "-n",
          namespace(),
          "get",
          "pod",
          "-l",
          "cnpg.io/cluster=ehos-governance-db,cnpg.io/instanceRole=primary",
          "-o",
          "jsonpath={.items[0].status.podIP}"
        ])
        |> last_line()

      %{target: target}
    end

    test "the governance plane's pod reaches it", %{target: target} do
      {output, 0} =
        kubectl([
          "-n",
          namespace(),
          "exec",
          "deployment/ehos-governance",
          "-c",
          "governance",
          "--",
          "bash",
          "-c",
          "if timeout 3 bash -c '< /dev/tcp/#{target}/5432'; then echo reached; else echo blocked; fi"
        ])

      assert output =~ "reached"
    end

    test "no pod in another namespace reaches it, nor one beside it without the governance plane's labels",
         %{target: target, tmp_dir: dir} do
      elsewhere = "cluster-test-governance-db-#{System.unique_integer([:positive])}"
      kubectl!(["create", "namespace", elsewhere])
      on_exit(fn -> kubectl(["delete", "namespace", elsewhere, "--wait=false"]) end)

      # A namespace with no rules of its own: only the database's rule stands in the way.
      output = probe(elsewhere, target, 5432, dir)
      assert output =~ "dns-ok"
      assert output =~ "blocked"

      # In ehos-system itself, with no label the rule admits.
      assert probe(namespace(), target, 5432, dir) =~ "blocked"
    end

    test "CloudNativePG's operator still keeps it healthy" do
      phase =
        kubectl!([
          "-n",
          namespace(),
          "get",
          "cluster",
          "ehos-governance-db",
          "-o",
          "jsonpath={.status.phase}"
        ])
        |> last_line()

      assert phase == "Cluster in healthy state"
    end
  end
end
