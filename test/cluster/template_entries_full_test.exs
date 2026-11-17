defmodule Ehos.Cluster.TemplateEntriesFullTest do
  # The rest of D-161's Confirmation tests (#1474), with the released `ehosctl` against EHOS on the
  # local cluster, from the template template_entries_test.exs uses:
  #
  # 1. the same developer and build as there, without `--no-role-bindings`, give the preview the
  #    colleague's role binding and the people agreement, each from the template;
  # 2. `env create --no-role-bindings`, then `deploy` twice, gives it neither.
  #
  # In the tier `cluster_full` (D-183): each test makes a preview and deploys to it, which takes a
  # while, and what a pull request most often breaks, the flag through a later deploy, is in the
  # core's template_entries_test.exs. The template, its entries, the people and the build are
  # Ehos.ClusterTemplateEntries's; what each preview holds is read in EHOS
  # (test/support/cluster/template_entries.exs), not from `ehosctl`'s words.
  #
  # The previews are made one at a time, each removed before the next, since ledger may hold three
  # ephemeral environments and the other modules keep one (environment.exs): not async. Nothing it
  # prints holds a credential or a password: a failure message reaches CI's log.
  use Ehos.ClusterCase, async: false, tier: :cluster_full

  import Ehos.ClusterTemplateEntries
  import Ehos.Ehosctl, only: [json!: 2]

  @moduletag timeout: :timer.minutes(30)
  @moduletag evidence: "D-161"

  setup_all do
    set_up!()
  end

  test "deploy --create-env without the flag gives the same developer and build's preview the colleague's role and the people agreement, from the template",
       context do
    name = "ledger-with-#{context.suffix}"
    on_exit(fn -> removed(name) end)

    first = deployed!(context, name, ["--create-env", "--template", context.template])
    assert %{"name" => ^name} = first["created_environment"]

    assert given(name) == %{
             "template_entries" => true,
             "role_bindings" => [
               %{
                 "person_id" => context.colleague,
                 "role" => "ledger.auditor",
                 "from_template" => true
               }
             ],
             "people_agreements" => [%{"from_template" => true, "withdrawn" => false}]
           }
  end

  test "env create --no-role-bindings makes a preview that gets nothing from its template, deployed to twice",
       %{terminal: terminal} = context do
    name = "ledger-made-#{context.suffix}"
    on_exit(fn -> removed(name) end)

    _created =
      json!(terminal, [
        "env",
        "create",
        name,
        "--app",
        "ledger",
        "--template",
        context.template,
        "--no-role-bindings"
      ])

    for _twice <- 1..2, do: deployed!(context, name, [])

    assert given(name) == %{
             "template_entries" => false,
             "role_bindings" => [],
             "people_agreements" => []
           }
  end
end
