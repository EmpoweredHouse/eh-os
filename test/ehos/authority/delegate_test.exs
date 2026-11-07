defmodule Ehos.Authority.DelegateTest do
  # D-110, D-121: a deployment identity holds no role. It is allowed deploying at its application,
  # and deploying and registering in the ephemeral environments of it that it reaches, only while
  # the person it acts for holds the same there.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Person
  alias Ehos.Applications.Application
  alias Ehos.Authority
  alias Ehos.Authority.Delegate
  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Environments.{Environment, Template}

  @moduletag evidence: "D-110"

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"

  setup do
    application = Repo.insert!(%Application{name: "app#{System.unique_integer([:positive])}"})
    other = Repo.insert!(%Application{name: "app#{System.unique_integer([:positive])}"})
    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, application.id})
    [preview, other_preview] = Enum.map(1..2, fn _n -> of(environment_fixture(), application) end)

    %{
      app: application.id,
      deployer: deployer,
      preview: preview,
      other_preview: other_preview,
      removed: of(environment_fixture(), application, removed_at: DateTime.utc_now(:second)),
      production: environment_fixture(%{type: "production"}),
      theirs: of(environment_fixture(), other),
      identity: %DeploymentIdentity{application_id: application.id, on_behalf_of: deployer}
    }
  end

  describe "a deployment identity, as a delegate" do
    test "names its application and the person it acts for", c do
      assert Delegate.application_id(c.identity) == c.app
      assert Delegate.acts_for(c.identity) == c.deployer
    end

    test "reaches its application's ephemeral environments, or the one it is pinned to", c do
      assert Enum.sort(Delegate.environment_ids(c.identity)) ==
               Enum.sort([c.preview.id, c.other_preview.id])

      assert Delegate.environment_ids(%{c.identity | reaches: c.preview.name}) == [c.preview.id]
    end
  end

  describe "allowed?/3 for a deployment identity" do
    test "allows deploying at its application, and not registering there", c do
      assert Authority.allowed?(c.identity, @deploy, {:application, c.app})
      refute Authority.allowed?(c.identity, @register, {:application, c.app})
    end

    test "allows deploying and registering in an ephemeral environment of its application", c do
      for capability <- [@deploy, @register] do
        assert Authority.allowed?(c.identity, capability, at(c, c.preview))
      end
    end

    test "allows nothing in production, a removed environment or another application's", c do
      for environment <- [c.production, c.removed] do
        refute Authority.allowed?(c.identity, @deploy, at(c, environment))
      end

      refute Authority.allowed?(
               c.identity,
               @deploy,
               {:application, c.theirs.application_id, c.theirs.id}
             )
    end

    test "allows nothing beyond its kind, whatever the person it acts for holds", c do
      refute Authority.allowed?(c.identity, "ehos.audit.read", {:application, c.app})
      refute Authority.allowed?(c.identity, @deploy, :platform)
    end

    @tag evidence: "D-121"
    test "pinned by name, reaches that environment alone", c do
      pinned = %{c.identity | reaches: c.preview.name}

      assert Authority.allowed?(pinned, @deploy, at(c, c.preview))
      refute Authority.allowed?(pinned, @deploy, at(c, c.other_preview))
    end

    test "allows nothing when it acts for nobody, or for a disabled person", c do
      refute Authority.allowed?(%{c.identity | on_behalf_of: nil}, @deploy, at(c, c.preview))

      {1, _} =
        Repo.update_all(from(p in Person, where: p.id == ^c.deployer.id),
          set: [disabled_at: DateTime.utc_now(:second)]
        )

      refute Authority.allowed?(c.identity, @deploy, at(c, c.preview))
    end
  end

  describe "the other answers for a deployment identity" do
    test "its scopes are the environments it reaches where the person it acts for holds it", c do
      assert Enum.sort(Authority.scopes(c.identity, @deploy)) ==
               Enum.sort([at(c, c.preview), at(c, c.other_preview)])

      assert Authority.scopes(%{c.identity | reaches: c.preview.name}, @deploy) == [
               at(c, c.preview)
             ]

      assert Authority.scopes(%{c.identity | on_behalf_of: nil}, @deploy) == []
      assert Authority.scopes(c.identity, "ehos.audit.read") == []
    end

    test "it holds deploying, has no owner and does not open the console", c do
      assert Authority.holds_any?(c.identity, [@deploy])
      assert Authority.owner(c.identity) == nil
      refute Authority.console?(c.identity)
    end
  end

  defp at(c, environment), do: {:application, c.app, environment.id}

  defp of(environment, application, set \\ []) do
    template = Repo.insert!(%Template{name: "t-#{System.unique_integer([:positive])}"})

    {1, _} =
      Repo.update_all(from(e in Environment, where: e.id == ^environment.id),
        set:
          [application_id: application.id, expires_at: expires_at(), template_id: template.id] ++
            set
      )

    Repo.reload!(environment)
  end

  defp expires_at, do: DateTime.utc_now() |> DateTime.add(3600) |> DateTime.truncate(:second)
end
