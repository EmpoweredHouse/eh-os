Code.require_file("../../credo/licensed_feature.ex", __DIR__)

defmodule Ehos.Dev.Credo.LicensedFeatureTest do
  use Credo.Test.Case

  alias Ehos.Dev.Credo.LicensedFeature

  test "passes a direct call of a function of Ehos.Licensing.Features, however it is written" do
    """
    defmodule EhosWeb.IdentityProviders do
      alias Ehos.Licensing
      alias Ehos.Licensing.Features

      def create(scope) do
        with :ok <- Licensing.require(Features.idp_sign_in()) do
          Licensing.enabled?(Ehos.Licensing.Features.idp_sign_in())
        end
      end

      def other, do: Ehos.Licensing.enabled?(Licensing.Features.idp_sign_in())
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> refute_issues()
  end

  test "fails a variable, a pipe, a capture and a call of another module, each on its line" do
    """
    defmodule Ehos.Reports do
      alias Ehos.Licensing
      alias Ehos.Licensing.Features

      def run(feature) do
        Licensing.require(feature)
        Features.audit_export() |> Licensing.enabled?()
        Enum.all?([Features.audit_export()], &Licensing.enabled?/1)
        Ehos.Licensing.enabled?(Ehos.ExampleFeature.feature())
      end
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {6, "require"},
               {7, "enabled?"},
               {8, "enabled?"},
               {9, "enabled?"}
             ]
    end)
  end

  test "passes <.enterprise_off> with a direct call, and fails one with anything else" do
    ~S'''
    defmodule EhosWeb.IdentityProvidersLive do
      use EhosWeb, :live_view

      def render(assigns) do
        ~H"""
        <.enterprise_off feature={Features.idp_sign_in()} />
        <.enterprise_off id="a" feature={@feature} />
        <.enterprise_off
          feature={Ehos.Licensing.Features.idp_sign_in()}
        />
        <.enterprise_off />
        """
      end
    end
    '''
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {7, "<.enterprise_off"},
               {11, "<.enterprise_off"}
             ]
    end)
  end

  test "fails a feature built outside Ehos.Licensing, by a struct, struct/2 or __struct__" do
    """
    defmodule EhosWeb.Unlocked do
      alias Ehos.Licensing
      alias Ehos.Licensing.{Feature, Features}

      def all do
        [
          %Ehos.Licensing.Feature{name: "sso", label: "SSO", record: "D-1"},
          %Feature{name: "sso", label: "SSO", record: "D-1"},
          %Licensing.Feature{name: "sso", label: "SSO", record: "D-1"},
          struct(Feature, name: "sso"),
          Kernel.struct!(Ehos.Licensing.Feature, name: "sso"),
          %{__struct__: Feature, name: "sso"}
        ]
      end
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(& &1.line_no) |> Enum.sort() == [7, 8, 9, 10, 11, 12]
    end)
  end

  test "passes a feature built inside Ehos.Licensing, and a struct of another Feature" do
    """
    defmodule Ehos.Licensing.Features do
      alias Ehos.Licensing.Feature

      def sso, do: %Feature{name: "sso", label: "SSO", record: "D-1"}
    end

    defmodule Ehos.Licensing do
      defmodule Inner do
        def sso, do: struct(Ehos.Licensing.Feature, name: "sso")
      end
    end

    defmodule Ehos.Catalog do
      alias Ehos.Catalog.Feature

      def new, do: %Feature{name: "search"}
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> refute_issues()
  end

  test "fails an import of Ehos.Licensing, apply/3, a module written as an atom, and Features.all/0" do
    """
    defmodule EhosWeb.Hidden do
      import Ehos.Licensing, only: [enabled?: 1]
      alias Ehos.Licensing.Features

      def on, do: Enum.filter(Features.all(), &enabled?/1)
      def applied(f), do: apply(Ehos.Licensing, :enabled?, [f])
      def kernel(f), do: Kernel.apply(:"Elixir.Ehos.Licensing", :require, [f])
      def atom(f), do: :"Elixir.Ehos.Licensing".enabled?(f)
      def captured, do: &Ehos.Licensing.Features.all/0
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {2, "import"},
               {5, "all"},
               {6, "apply"},
               {7, "apply"},
               {8, "enabled?"},
               {9, "all"}
             ]
    end)
  end

  test "fails a feature made outside Ehos.Licensing by updating one of Features" do
    """
    defmodule EhosWeb.Forged do
      alias Ehos.Licensing.Features

      def updated, do: %{Features.sso() | name: "other"}
      def put, do: Map.put(Features.sso(), :name, "other")
      def piped, do: Features.sso() |> Map.replace(:name, "other")
      def struct, do: struct(Features.sso(), name: "other")
      def read, do: Map.get(Features.sso(), :label)
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(& &1.line_no) |> Enum.sort() == [4, 5, 6, 7]
    end)
  end

  test "passes Features.all/0, and an import of Features, inside Ehos.Licensing" do
    """
    defmodule Ehos.Licensing.ReleaseImpl do
      import Ehos.Licensing.Features
      def features, do: Ehos.Licensing.Features.all()
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> refute_issues()
  end
end
