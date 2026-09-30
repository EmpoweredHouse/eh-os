defmodule Ehos.DeploymentHostTest do
  # D-55: a public entry's address is <name>.<environment>.<the installation's host>, which must fit
  # in a host name's 253 characters, or the deployment is refused before anything is written.
  #
  # Not async: it changes the issuer every other test reads from the application's environment.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments

  @moduletag evidence: "D-55"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup do
    config = Application.fetch_env!(:ehos, Ehos.Credentials)
    long = String.duplicate("installation.", 16) <> "example"

    Application.put_env(
      :ehos,
      Ehos.Credentials,
      Keyword.put(config, :issuer, "https://" <> long)
    )

    on_exit(fn -> Application.put_env(:ehos, Ehos.Credentials, config) end)
    :ok
  end

  test "a public entry whose host would pass 253 characters is refused, and recorded" do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    environment = environment_fixture(%{name: String.duplicate("e", 40), type: "production"})
    default_binding_fixture(environment, resource_fixture(serves: :production))

    document = @v2 |> File.read!()

    assert Deployments.deploy(Scope.for_person(administrator), environment, @image, document) ==
             {:error, :host_too_long}

    assert [event] =
             Repo.all(
               from e in Event, where: e.action == "deployment.deploy" and e.outcome == :refused
             )

    assert String.length(event.details["host"]) > 253
  end
end
