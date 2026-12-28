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

  test "passes Ehos.Licensing named in the deps of use Boundary" do
    """
    defmodule Ehos.Reports do
      use Boundary, deps: [Ehos.Accounts, Ehos.Licensing]

      alias Ehos.Licensing
      alias Ehos.Licensing.Features

      def run, do: Licensing.require(Features.audit_export())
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

  test "fails off/1 with anything but a direct call, except in enterprise_off/1, which passes on its tag's feature" do
    """
    defmodule EhosWeb.Cards do
      alias Ehos.Licensing
      alias Ehos.Licensing.Features

      def shown, do: Licensing.off(Features.idp_sign_in())
      def hidden(feature), do: Licensing.off(feature)
    end

    defmodule EhosWeb.LicenseComponents do
      alias Ehos.Licensing

      def enterprise_off(assigns) when is_map(assigns), do: Licensing.off(assigns.feature)
      def other_notice(assigns), do: Licensing.off(assigns.feature)
      defp enterprise_off(feature, _node), do: Licensing.off(feature)
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {6, "off"},
               {13, "off"},
               {14, "off"}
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

  test "fails a feature built outside Ehos.Licensing, and an alias of its module" do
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
      assert issues |> Enum.map(& &1.line_no) |> Enum.sort() == [3, 7, 8, 9, 10, 11, 12]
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
               {6, "Ehos.Licensing"},
               {7, "Ehos.Licensing"},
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

  test "fails each other reference to Ehos.Licensing than a call of one of its functions by name" do
    """
    defmodule EhosWeb.Around do
      require Ehos.Licensing, as: L

      defdelegate check(f), to: Ehos.Licensing, as: :enabled?

      def prefixed(f), do: Elixir.Ehos.Licensing.enabled?(f)
      def captured, do: Function.capture(Ehos.Licensing, :enabled?, 1)
      def erlang(f), do: :erlang.apply(Ehos.Licensing, :enabled?, [f])
      def concat(f), do: Module.concat([Ehos, Licensing]).enabled?(f)
      def aliased(f), do: L.enabled?(f)
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {2, "Ehos.Licensing"},
               {4, "Ehos.Licensing"},
               {6, "enabled?"},
               {7, "Ehos.Licensing"},
               {8, "Ehos.Licensing"},
               {9, "enabled?"}
             ]
    end)
  end

  test "passes the calls the console and the application make of Ehos.Licensing today" do
    """
    defmodule EhosWeb.LicenseLive do
      alias Ehos.Licensing

      @spec refusal(Licensing.refusal() | :invalid_report) :: String.t()
      def show(scope), do: Licensing.show(scope)
      def max, do: Licensing.max_license_bytes()
      def children, do: [Ehos.Licensing.keys_child() | Ehos.Licensing.node_children(%{})]
      def shown(scopes), do: Enum.map(scopes, &Licensing.show/1)
      def mail?, do: Ehos.Mailer.Settings.current().enabled?()
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> refute_issues()
  end

  test "fails any reference to Ehos.Licensing.Feature outside Ehos.Licensing, under any key; a __struct__ key alone passes" do
    """
    defmodule EhosWeb.Forged do
      alias Ehos.Licensing.Feature

      def updated(map), do: %{map | __struct__: Feature}
      def put(map), do: Map.put(map, :__struct__, Ehos.Licensing.Feature)
      def atom(map), do: Map.put(map, :__struct__, :"Elixir.Ehos.Licensing.Feature")
      def read(%{__struct__: module}), do: module
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(& &1.line_no) |> Enum.sort() == [2, 4, 5, 6]
    end)
  end

  test "fails an import of Features and a call of enterprise_off as a function, outside their modules" do
    """
    defmodule EhosWeb.Imported do
      import Ehos.Licensing.Features
      import EhosWeb.LicenseComponents

      def on, do: Enum.map(all(), & &1)
      def off(assigns), do: enterprise_off(%{feature: assigns.feature})
      def remote(assigns), do: EhosWeb.LicenseComponents.enterprise_off(assigns)
      def captured, do: &enterprise_off/1
    end

    defmodule EhosWeb.LicenseComponents do
      def enterprise_off(assigns), do: assigns
      def card(assigns), do: enterprise_off(assigns)
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {2, "import"},
               {6, "enterprise_off"},
               {7, "enterprise_off"},
               {8, "enterprise_off"}
             ]
    end)
  end

  test "says why a tag with Features under another name is refused" do
    ~S'''
    defmodule EhosWeb.AliasedLive do
      use EhosWeb, :live_view
      alias Ehos.Licensing.Features, as: F

      def render(assigns) do
        ~H"""
        <.enterprise_off feature={F.sso()} />
        """
      end
    end
    '''
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issue(fn issue ->
      assert issue.line_no == 7
      assert issue.message =~ "under its own name, as Features.idp_sign_in()"
    end)
  end

  test "reads an alias in the lexical scope that makes it, a nested module's own name included" do
    """
    defmodule EhosWeb.Page do
      alias Ehos.Licensing
      alias Ehos.Licensing.Features

      defmodule Features do
        def sso, do: :elsewhere
      end

      def on?, do: Licensing.enabled?(Features.sso())
    end

    defmodule EhosWeb.Other do
      alias Ehos.Licensing

      def a do
        alias Ehos.Licensing.Features
        Licensing.enabled?(Features.sso())
      end

      def b, do: Licensing.enabled?(Features.sso())
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {9, "enabled?"},
               {20, "enabled?"}
             ]
    end)
  end

  test "fails Features passed as a value or read through reflection, and a check on a module a call answers" do
    """
    defmodule EhosWeb.Values do
      alias Ehos.Licensing.Features

      def any(name), do: apply(Features, name, [])
      def built(f), do: licensing().enabled?(f)
      def captured(fs), do: Enum.filter(fs, &licensing().enabled?/1)
      def module, do: Features.__info__(:module)
      def names, do: Ehos.Licensing.module_info(:exports)
      def field(settings), do: settings.enterprise.enabled?
      def mail?, do: Ehos.Mailer.Settings.current().enabled?()
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {4, "Ehos.Licensing.Features"},
               {5, "enabled?"},
               {6, "enabled?"},
               {7, "__info__"},
               {8, "module_info"}
             ]
    end)
  end

  test "fails enterprise_off named to apply/3 or Function.capture/3, and passes it as a key" do
    """
    defmodule EhosWeb.Off do
      import EhosWeb.LicenseComponents, only: [enterprise_off: 1]

      def applied(a), do: apply(EhosWeb.LicenseComponents, :enterprise_off, [a])
      def kernel(a), do: Kernel.apply(EhosWeb.LicenseComponents, :enterprise_off, [a])
      def captured, do: Function.capture(EhosWeb.LicenseComponents, :enterprise_off, 1)
      def field(settings), do: settings.enterprise_off
      def assigned(socket), do: assign(socket, :enterprise_off, true)
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {4, "enterprise_off"},
               {5, "enterprise_off"},
               {6, "enterprise_off"}
             ]
    end)
  end

  test "fails a feature given to struct/2 or a Map function in a pipe, by any name of the module" do
    """
    defmodule EhosWeb.Forged do
      alias Ehos.Licensing.Features
      alias Map, as: M

      def piped, do: Features.sso() |> struct(name: "other")
      def kernel, do: Kernel.struct!(Features.sso(), name: "other")
      def kernel_piped, do: Features.sso() |> Kernel.struct(name: "other")
      def map_piped, do: Features.sso() |> Elixir.Map.put(:name, "other")
      def aliased, do: Features.sso() |> M.put(:name, "other")
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(& &1.line_no) |> Enum.sort() == [5, 6, 7, 8, 9]
    end)
  end

  test "ends an alias with the clause, block or quote that makes it" do
    """
    defmodule EhosWeb.Scopes do
      alias Ehos.Licensing
      alias EhosWeb.Fake, as: Features

      def a(x) do
        if x do
          alias Ehos.Licensing.Features
        end

        case x do
          _ -> alias Ehos.Licensing.Features
        end

        quote do: alias(Ehos.Licensing.Features)
        fn -> alias Ehos.Licensing.Features end
        Licensing.enabled?(Features.sso())
      end

      defp b(x) when is_atom(x) do
        alias Ehos.Licensing.Features
        Licensing.enabled?(Features.sso())
      end

      def c, do: Licensing.enabled?(Features.sso())
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {16, "enabled?"},
               {24, "enabled?"}
             ]
    end)
  end

  test "reads a name from the root, Elixir.A, as A, whatever alias A has" do
    """
    defmodule EhosWeb.Rooted do
      alias Ehos.Licensing
      alias Ehos.Licensing.Features
      alias EhosWeb, as: Ehos

      def a, do: Licensing.enabled?(Elixir.Features.sso())
      def b(feature), do: apply(:"Elixir.Ehos.Licensing", :enabled?, [feature])
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {6, "enabled?"},
               {7, "Ehos.Licensing"}
             ]
    end)
  end

  test "passes enterprise_off called inside its own module, when the module is named from the root" do
    """
    defmodule Elixir.EhosWeb.LicenseComponents do
      def enterprise_off(assigns), do: assigns
      def wrapped(assigns), do: enterprise_off(assigns)
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> refute_issues()

    # Nested in another module, it is still the same module, and the outer one comes back after it.
    """
    defmodule EhosWeb.Outer do
      defmodule Elixir.EhosWeb.LicenseComponents do
        def wrapped(assigns), do: enterprise_off(assigns)
      end

      def outer(assigns), do: enterprise_off(assigns)
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issue(fn issue ->
      assert {issue.line_no, issue.trigger} == {6, "enterprise_off"}
    end)
  end

  test "reads a module at the top of a file through the aliases there" do
    """
    alias EhosWeb, as: Ehos

    defmodule Ehos.Licensing.Hidden do
      def check(feature), do: Elixir.Ehos.Licensing.enabled?(feature)
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issue(fn issue -> assert {issue.line_no, issue.trigger} == {4, "enabled?"} end)
  end

  test "names the line of an atom that refers to Feature, not of the node before it" do
    """
    defmodule EhosWeb.Lines do
      def put(map) do
        Map.put(
          map,
          :__struct__,
          :"Elixir.Ehos.Licensing.Feature"
        )
      end
    end
    """
    |> to_source_file()
    |> run_check(LicensedFeature)
    |> assert_issue(fn issue -> assert issue.line_no == 3 end)
  end
end
