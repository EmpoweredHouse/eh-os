defmodule Ehos.Cluster.TemplateEntriesTest do
  # D-161's Confirmation test that a pull request waits for (#1474): the `ehosctl` a developer
  # installs, the released binary, makes ledger's preview against EHOS on the local cluster, from
  # an environment template that holds, for ledger, a role entry for a colleague and the standing
  # people agreement, and `deploy --create-env --no-role-bindings`, then `deploy` again, gives the
  # preview neither the colleague's role binding nor the people agreement. Its second deploy is the
  # point: a template's entries are given when a version is in force, so a flag that held for the
  # first deployment only would show on the next.
  #
  # The rest of D-161's tests, the same build without the flag and `env create --no-role-bindings`,
  # are in template_entries_full_test.exs.
  #
  # The build is ehos-ledger's image, by digest, with its manifest raised to `ehos.manifest/v3`
  # asking to read the people, which is what a template's people agreement is given for (D-161,
  # rule 6): `deploy --create-env` takes only a build, so the developer registers one with
  # `ehosctl builds register`. The template, its entries, the people and the build are
  # Ehos.ClusterTemplateEntries's; what the preview holds is read in EHOS
  # (test/support/cluster/template_entries.exs), not from `ehosctl`'s words.
  #
  # What it needs is what Stage 7's closing test needs (test/cluster/ehosctl_test.exs,
  # Ehos.Ehosctl), without ehos-ledger's checkout. Not async: deploying takes a while, and ledger
  # may hold three ephemeral environments, which the other modules keep one of (environment.exs).
  # Nothing it prints holds a credential or a password: a failure message reaches CI's log.
  use Ehos.ClusterCase, async: false

  import Ehos.ClusterTemplateEntries

  @moduletag timeout: :timer.minutes(20)
  @moduletag evidence: "D-161"

  setup_all do
    set_up!()
  end

  test "deploy --create-env --no-role-bindings makes a preview that gets nothing from its template, however often the developer deploys",
       context do
    name = "ledger-without-#{context.suffix}"
    on_exit(fn -> removed(name) end)

    first =
      deployed!(context, name, [
        "--create-env",
        "--template",
        context.template,
        "--no-role-bindings"
      ])

    assert %{"name" => ^name} = first["created_environment"]
    _again = deployed!(context, name, [])

    assert given(name) == %{
             "template_entries" => false,
             "role_bindings" => [],
             "people_agreements" => []
           }
  end
end
