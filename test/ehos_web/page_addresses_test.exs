defmodule EhosWeb.PageAddressesTest do
  # Each page of the console is under the object whose frame it draws, and its addresses are
  # verified routes the compiler sees (D-230).
  use ExUnit.Case, async: true

  @moduletag evidence: "D-230"

  @roots %{
    application: "/applications/:name",
    installation: "/installation",
    account: "/account"
  }

  # The console's pages and the earlier addresses that `EhosWeb.Plugs.EarlierAddresses` sends on.
  @console ~r{(?<!~p)"(?:[^"\n]*\})?/(applications|installation|account|environments|templates|resources|people/settings|me|credentials|github-accounts|logs|audit|domains|deploy|system/settings)(?=[/"?#])}

  # A string the scan finds that is not a console address built from a string, or one that cannot
  # be a `~p`, each with why.
  @allowed [
    # The router's own paths.
    {"lib/ehos_web/router.ex", ""},
    # GitHub's callback, which the API keeps (D-230), and the account's page, both in a context,
    # which cannot use the web layer's routes; github_link_controller_test holds the second to
    # `~p`.
    {"lib/ehos/deployment_identities/github_link.ex", "@callback_path"},
    {"lib/ehos/deployment_identities/github_link.ex", "@accounts_path"},
    # The page of a promotion in its mail, built in a context; waiting_mail_test asks the router
    # for its route.
    {"lib/ehos/promotions/waiting_mail.ex", "/promotions/"},
    # The License page in the Enterprise warning's mail, built in a context; warnings_test asks
    # the router for its route.
    {"lib/ehos/accounts/person_notifier.ex", "@license_path"},
    # The page that adds a second factor in the mail of the requirement (D-257);
    # second_factor_requirement_test asks the router for its route.
    {"lib/ehos/accounts/person_notifier.ex", "@second_factor_path \""},
    # The logs' pages in the alerts' mails (D-263); alerts_test asks the router for both routes.
    {"lib/ehos/accounts/person_notifier.ex", "@logs_path"},
    {"lib/ehos/accounts/person_notifier.ex", "@security_logs_path"},
    # The audit record in the alert of many role changes (D-267); alerts_test asks for its route.
    {"lib/ehos/accounts/person_notifier.ex", "@audit_path"},
    # A doctest's argument, not an address the console builds.
    {"lib/ehos_web/controllers/sign_in_controller.ex", "iex>"},
    # The prefixes the menu marks, which match an address rather than build one.
    {"lib/ehos_web/navigation.ex", "owns:"}
  ]

  test "each page that draws an object's frame is under the address of its object" do
    checked =
      for %{path: path, metadata: %{phoenix_live_view: {view, _action, _opts, _session}}} <-
            Phoenix.Router.routes(EhosWeb.Router),
          # `/deploy` names no application, so the deploy page draws no frame there.
          path != "/deploy",
          object <- objects(view) do
        root = Map.fetch!(@roots, object)

        assert path == root or String.starts_with?(path, root <> "/"),
               "#{inspect(view)} draws the frame of the #{object} at #{path}, not under #{root}"

        object
      end

    assert Enum.sort(Enum.uniq(checked)) == [:account, :application, :installation]
  end

  test "no console address in lib/ carries tab= or is built from a string" do
    hits =
      for file <- Path.wildcard("lib/**/*.{ex,heex}"),
          {line, number} <- file |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          # A comment names an earlier address; it builds none.
          not String.starts_with?(String.trim_leading(line), "#"),
          String.contains?(line, "tab=") or Regex.match?(@console, line),
          not Enum.any?(@allowed, fn {f, mark} -> f == file and String.contains?(line, mark) end),
          do: "#{file}:#{number}: #{String.trim(line)}"

    assert hits == []
  end

  # D-235: the deploy page is declared before a promotion's id, which would otherwise take it.
  test "the deploy page of an application is under its tab Promotions" do
    assert %{phoenix_live_view: {EhosWeb.DeployLive, :new, _opts, _session}} =
             Phoenix.Router.route_info(
               EhosWeb.Router,
               "GET",
               "/applications/ledger/promotions/deploy",
               "localhost"
             )
  end

  # The object a LiveView mounts with `EhosWeb.ObjectHooks`, or the application whose frame it
  # draws through `EhosWeb.Objects.application_object/3`.
  defp objects(view) do
    hooks =
      for %{id: {EhosWeb.ObjectHooks, object}} <- view.__live__()[:lifecycle].mount, do: object

    source = view.module_info(:compile)[:source] |> to_string() |> File.read!()

    if String.contains?(source, "Objects.application_object("),
      do: Enum.uniq([:application | hooks]),
      else: hooks
  end
end
