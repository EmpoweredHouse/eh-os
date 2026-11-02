defmodule EhosWeb.DeployLiveMailRelayTest do
  # D-141: the deployment's review marks a host outside the installation that is its mail relay,
  # and refuses nothing for it. Not async: it configures the relay, which every preview reads.
  use EhosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  @moduletag evidence: "D-141"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup %{conn: conn} do
    mailer = Application.get_env(:ehos, Ehos.Mailer)
    relay = Application.get_env(:ehos, Ehos.Mail.Relay)

    Application.put_env(:ehos, Ehos.Mailer, Keyword.put(mailer, :relay, "smtp-relay.example.com"))

    # `alias.example.org` is a name of the application's own that points at the relay.
    Application.put_env(:ehos, Ehos.Mail.Relay,
      lookup: fn
        name, :a when name in [~c"smtp-relay.example.com", ~c"alias.example.org"] ->
          [{192, 0, 2, 10}]

        _name, _type ->
          []
      end
    )

    on_exit(fn ->
      Application.put_env(:ehos, Ehos.Mailer, mailer)

      if relay,
        do: Application.put_env(:ehos, Ehos.Mail.Relay, relay),
        else: Application.delete_env(:ehos, Ehos.Mail.Relay)
    end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    %{conn: log_in_person(conn, administrator), target: target}
  end

  defp reaching(hosts) do
    File.read!(@v2)
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
    |> put_in(["needs", "egress"], Enum.map(hosts, &%{"host" => &1, "port" => 465}))
    |> Jason.encode!()
  end

  defp preview(conn, target, manifest) do
    {:ok, view, _html} = live(conn, ~p"/deploy")

    view
    |> form("#deploy-form",
      deployment: %{environment: target.name, image: @image, manifest: manifest}
    )
    |> render_submit()

    view
  end

  test "says a host that is the mail relay, by name or by its address, and refuses nothing for it",
       c do
    view = preview(c.conn, c.target, reaching(["smtp-relay.example.com", "alias.example.org"]))

    notice = view |> element("#deploy-mail-relay") |> render()

    assert notice =~
             "alias.example.org:465, smtp-relay.example.com:465 are this installation&#39;s mail server"

    assert notice =~ "does not pass the mail agreement or the audit record"
    assert notice =~ "stop accepting the server by its address"
    refute notice =~ "registry"
    refute has_element?(view, "#deploy-refusals")
  end

  test "says nothing of another host", c do
    view = preview(c.conn, c.target, reaching(["registry.example.org"]))
    refute has_element?(view, "#deploy-mail-relay")
  end
end
