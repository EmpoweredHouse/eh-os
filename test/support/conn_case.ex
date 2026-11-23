defmodule EhosWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use EhosWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate
  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  alias Ehos.Accounts.Scope
  alias Ehos.AccountsFixtures

  using do
    quote do
      # The default endpoint for testing
      @endpoint EhosWeb.Endpoint

      use EhosWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import EhosWeb.ConnCase
    end
  end

  setup tags do
    Ehos.DataCase.setup_sandbox(tags)
    {:ok, conn: %{Phoenix.ConnTest.build_conn() | remote_ip: unique_client()}}
  end

  # #1385: the log-in page counts wrong passwords by client, so each test comes from an address of
  # its own, and async tests do not use up each other's allowance.
  defp unique_client do
    n = System.unique_integer([:positive])
    {127, rem(div(n, 65_536), 256), rem(div(n, 256), 256), rem(n, 256)}
  end

  @doc """
  Setup helper that registers and logs in people.

      setup :register_and_log_in_person

  It stores an updated connection and a registered person in the
  test context.
  """
  def register_and_log_in_person(%{conn: conn} = context) do
    person = AccountsFixtures.person_fixture()
    scope = Scope.for_person(person)

    opts =
      context
      |> Map.take([:token_authenticated_at])
      |> Enum.into([])

    %{conn: log_in_person(conn, person, opts), person: person, scope: scope}
  end

  @doc """
  Logs the given `person` into the `conn`.

  It returns an updated `conn`.
  """
  def log_in_person(conn, person, opts \\ []) do
    # D-131: someone who uses the console was let in, and holds `ehos.member`; `member: false` for
    # one a process brought in through an application.
    _ = if Keyword.get(opts, :member, true), do: Ehos.Authority.bind_member(person)
    token = Ehos.Accounts.generate_person_session_token(person)

    maybe_set_token_authenticated_at(token, opts[:token_authenticated_at])

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> Plug.Conn.put_session(:person_token, token)
  end

  defp maybe_set_token_authenticated_at(_token, nil), do: nil

  defp maybe_set_token_authenticated_at(token, authenticated_at) do
    Ehos.AccountsFixtures.override_token_authenticated_at(token, authenticated_at)
  end
end
