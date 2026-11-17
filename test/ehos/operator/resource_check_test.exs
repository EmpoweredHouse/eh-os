defmodule Ehos.Operator.ResourceCheckTest do
  # D-170: the check of a database outside the installation, run as its managing role against the
  # test database's PostgreSQL, inside the sandbox's transaction, so the roles it makes and the
  # privileges it takes from PUBLIC are rolled back with it. Not async: taking CONNECT from PUBLIC
  # on every database locks their rows in pg_database until the test ends.
  use Ehos.DataCase, async: false

  alias Ehos.Operator.ResourceCheck

  @moduletag evidence: "D-170"

  doctest ResourceCheck

  setup do
    suffix = System.unique_integer([:positive])
    managing = "check_managing_#{suffix}"
    administrator = "check_dba_#{suffix}"
    [[number]] = Repo.query!("SELECT current_setting('server_version_num')::int").rows

    Repo.query!("CREATE ROLE #{managing} NOLOGIN CREATEROLE")
    Repo.query!("CREATE ROLE #{administrator} NOLOGIN")

    %{
      managing: managing,
      administrator: administrator,
      schema: "ehos_check_#{suffix}",
      version: div(number, 10_000)
    }
  end

  # What an administrator's preparation takes from PUBLIC (D-170).
  defp prepared do
    Repo.query!("REVOKE TEMPORARY, CREATE ON DATABASE #{database()} FROM PUBLIC")

    for [name] <- Repo.query!("SELECT datname FROM pg_database WHERE datallowconn").rows,
        name != database(),
        do: Repo.query!(~s|REVOKE CONNECT ON DATABASE "#{name}" FROM PUBLIC|)
  end

  defp database, do: Repo.query!("SELECT current_database()").rows |> hd() |> hd()

  # The schema's two groups, made as the managing role makes them, which so holds ADMIN on each.
  defp groups(%{managing: managing, schema: schema}) do
    Repo.query!("SET LOCAL ROLE #{managing}")
    Repo.query!("SET LOCAL createrole_self_grant = ''")
    Repo.query!("CREATE ROLE #{schema}_read NOLOGIN")
    Repo.query!("CREATE ROLE #{schema}_write NOLOGIN")
    Repo.query!("RESET ROLE")
  end

  # Runs the check as `role`, then hands the connection back to the test's own role.
  defp checked(role, version, administrator) do
    Repo.query!("SET LOCAL ROLE #{role}")

    result =
      ResourceCheck.checked(
        fn sql, params -> Repo.query!(sql, params).rows end,
        version,
        administrator,
        []
      )

    Repo.query!("RESET ROLE")
    result
  end

  defp lines(result), do: Map.new(result["checks"], &{&1["name"], &1["passed"]})

  test "a managing role prepared as D-170 says is fit, and the administrator gets each group",
       %{managing: managing, administrator: administrator, schema: schema, version: version} =
         context do
    prepared()
    groups(context)
    Repo.query!("CREATE ROLE #{schema}_person NOLOGIN")
    Repo.query!("GRANT #{schema}_read TO #{schema}_person WITH INHERIT TRUE, SET FALSE")

    result = checked(managing, version, administrator)

    assert lines(result) == %{
             "version" => true,
             "superuser" => true,
             "createDatabase" => true,
             "createRole" => true,
             "memberships" => true,
             "publicDatabase" => true,
             "publicConnect" => true,
             "administratorRole" => true
           }

    assert ResourceCheck.fit?(result)

    assert result["groups"] == [
             %{
               "name" => "#{schema}_read",
               "members" => 2,
               "listed" => [
                 %{"role" => administrator, "admin" => true, "inherit" => false, "set" => false},
                 %{
                   "role" => "#{schema}_person",
                   "admin" => false,
                   "inherit" => true,
                   "set" => false
                 }
               ]
             },
             %{
               "name" => "#{schema}_write",
               "members" => 1,
               "listed" => [
                 %{"role" => administrator, "admin" => true, "inherit" => false, "set" => false}
               ]
             }
           ]

    assert result["groupsOmitted"] == 0
  end

  test "the administrator's grant gives it no read, and it can grant the group as itself",
       %{managing: managing, administrator: administrator, schema: schema, version: version} =
         context do
    prepared()
    groups(context)
    Repo.query!("CREATE SCHEMA #{schema}")
    Repo.query!("CREATE TABLE #{schema}.t (id int)")
    Repo.query!("GRANT USAGE ON SCHEMA #{schema} TO #{schema}_read")
    Repo.query!("GRANT SELECT ON #{schema}.t TO #{schema}_read")

    checked(managing, version, administrator)

    refute privilege?("SELECT has_table_privilege('#{administrator}', '#{schema}.t', 'SELECT')")

    Repo.query!("CREATE ROLE #{schema}_reader NOLOGIN NOINHERIT")
    Repo.query!("SET LOCAL ROLE #{administrator}")
    Repo.query!("GRANT #{schema}_read TO #{schema}_reader WITH INHERIT TRUE, SET FALSE")
    Repo.query!("RESET ROLE")

    assert privilege?("SELECT has_table_privilege('#{schema}_reader', '#{schema}.t', 'SELECT')")
  end

  test "a group made before the administrator was named gets its grant at the next check",
       %{managing: managing, administrator: administrator, version: version} = context do
    prepared()
    groups(context)

    without = checked(managing, version, nil)
    assert Enum.all?(without["groups"], &(&1["listed"] == []))

    checked(managing, version, administrator)
    # The hour after: the grant is there, and granting it again changes nothing.
    with_administrator = checked(managing, version, administrator)

    assert Enum.all?(
             with_administrator["groups"],
             &(&1["listed"] ==
                 [%{"role" => administrator, "admin" => true, "inherit" => false, "set" => false}])
           )
  end

  test "a superuser, a role that may create databases, or one that may not create roles fails",
       %{version: version} do
    prepared()
    suffix = System.unique_integer([:positive])
    Repo.query!("CREATE ROLE check_super_#{suffix} SUPERUSER NOLOGIN")
    Repo.query!("CREATE ROLE check_createdb_#{suffix} CREATEDB CREATEROLE NOLOGIN")
    Repo.query!("CREATE ROLE check_plain_#{suffix} NOLOGIN")

    assert %{"superuser" => false} = lines(checked("check_super_#{suffix}", version, nil))

    assert %{"createDatabase" => false, "createRole" => true} =
             lines(checked("check_createdb_#{suffix}", version, nil))

    assert %{"createRole" => false} = lines(checked("check_plain_#{suffix}", version, nil))
  end

  test "a member of a predefined role or a provider's role, itself or through another, fails",
       %{managing: managing, version: version} do
    prepared()
    suffix = System.unique_integer([:positive])
    Repo.query!("CREATE ROLE check_provider_#{suffix} NOLOGIN")
    Repo.query!("GRANT pg_read_all_data TO check_provider_#{suffix}")
    Repo.query!("GRANT check_provider_#{suffix} TO #{managing}")

    result = checked(managing, version, nil)

    assert %{"memberships" => false} = lines(result)
    refute ResourceCheck.fit?(result)

    assert Enum.find(result["checks"], &(&1["name"] == "memberships"))["message"] ==
             "The managing role is a member of check_provider_#{suffix}, pg_read_all_data. " <>
               "Revoke each from it."
  end

  test "PUBLIC holding CREATE or TEMPORARY on the database, or CONNECT on another, fails",
       %{managing: managing, version: version} do
    # As a new database is: PUBLIC holds TEMPORARY on it, and CONNECT on every other.
    result = checked(managing, version, nil)

    assert %{"publicDatabase" => false, "publicConnect" => false} = lines(result)

    prepared()
    Repo.query!("GRANT CREATE ON DATABASE #{database()} TO PUBLIC")
    Repo.query!("GRANT CONNECT ON DATABASE template1 TO PUBLIC")
    result = checked(managing, version, nil)

    assert %{"publicDatabase" => false, "publicConnect" => false} = lines(result)

    assert Enum.find(result["checks"], &(&1["name"] == "publicConnect"))["message"] ==
             "PUBLIC may connect to template1. Run REVOKE CONNECT ON DATABASE ... FROM PUBLIC " <>
               "for each."
  end

  test "a managing role that failed a line grants the administrator nothing",
       %{managing: managing, administrator: administrator, version: version} = context do
    # PUBLIC keeps TEMPORARY and CONNECT, as on a new server: the preparation is not done.
    groups(context)

    result = checked(managing, version, administrator)

    assert %{"publicDatabase" => false, "administratorRole" => true} = lines(result)
    assert Enum.all?(result["groups"], &(&1["listed"] == []))
  end

  test "an administrator's role that is missing, the managing role, or a provider's fails",
       %{managing: managing, version: version} do
    prepared()

    for administrator <- ["check_missing_#{System.unique_integer([:positive])}", managing] do
      assert %{"administratorRole" => false} = lines(checked(managing, version, administrator))
    end

    Repo.query!("CREATE ROLE cloudsqlsuperuser NOLOGIN")

    assert %{"administratorRole" => false} =
             lines(checked(managing, version, "cloudsqlsuperuser"))
  end

  test "a server before PostgreSQL 16, or of another major version than listed, fails at once" do
    old = fn _sql, [] -> [[150_007, "15.7"]] end

    assert ResourceCheck.checked(old, 15, nil, []) == %{
             "checks" => [
               %{
                 "name" => "version",
                 "passed" => false,
                 "message" => "The server runs PostgreSQL 15; EHOS needs 16 or later."
               }
             ],
             "serverVersion" => "15.7"
           }

    newer = fn _sql, [] -> [[170_002, "17.2"]] end

    assert %{"checks" => [%{"name" => "version", "passed" => false}]} =
             ResourceCheck.checked(newer, 16, nil, [])
  end

  test "a failed connection says which of the first lines failed" do
    tls = %DBConnection.ConnectionError{message: "ssl connect: Unknown CA"}

    assert Enum.map(ResourceCheck.failed_connection(tls), &{&1["name"], &1["passed"]}) ==
             [{"reachable", true}, {"certificate", false}]

    no_tls = %Postgrex.Error{message: "ssl not available"}

    assert Enum.map(ResourceCheck.failed_connection(no_tls), &{&1["name"], &1["passed"]}) ==
             [{"reachable", true}, {"certificate", false}]

    refused = %Postgrex.Error{
      postgres: %{code: :invalid_password, message: "password authentication failed"}
    }

    assert Enum.map(ResourceCheck.failed_connection(refused), &{&1["name"], &1["passed"]}) ==
             [{"reachable", true}, {"certificate", true}, {"signIn", false}]
  end

  defp privilege?(sql), do: match?(%{rows: [[true]]}, Repo.query!(sql))
end
