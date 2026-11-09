defmodule Ehos.ClusterSignIn do
  @moduledoc """
  The two applications the cluster tests of a person's sign-in deploy, in the production
  environment `signin` (test/support/cluster/browser_sign_in.exs): `ledger`, ehos-ledger's image
  whose pages sign a person in through EHOS (D-64), and `journal`, an earlier ehos-ledger image
  whose pages `ledger` calls. test/cluster/browser_sign_in_test.exs and
  mapped_domain_flow_test.exs deploy them with the same images and manifests, so that either
  module's deployment is the other's again, and nothing rolls out.

  Both images are private on ghcr.io, so the cluster needs the pull credential docs/DEVELOPMENT.md
  ("A private registry") says how to create.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import ExUnit.Assertions, only: [flunk: 1]

  # ehos-ledger's CI on 702b80d (run 39503473425, EmpoweredHouse/ehos-ledger#11) pushed this index,
  # whose pages grant and revoke a role under the person's rule.
  @ledger "ghcr.io/empoweredhouse/ehos-ledger@sha256:e1efae4130afe63adc2e1d5d313d022971071210f17c1c2c0801e0ed98d1dbfb"
  # journal's: the image from before eh_os_contract_auth refused to start under an application
  # name other than its domain's (eh-os-contract #180), which ledger's image now does.
  @journal "ghcr.io/empoweredhouse/ehos-ledger@sha256:b05ff29313806d477670ef96ba1dfa50617e5f2303076546460653802be4cf5c"

  @doc "The production environment both are deployed to."
  @spec environment() :: String.t()
  def environment, do: "signin"

  @doc "Each application's image, pinned by digest."
  @spec images() :: %{String.t() => String.t()}
  def images, do: %{"ledger" => @ledger, "journal" => @journal}

  @doc """
  Each application's manifest, as JSON, from ehos-ledger's `ehos.yaml/v2`: `ledger` signs people
  in, names `journal`, whose pages it calls (D-69, D-70), and lets a clerk grant `ledger.auditor`,
  as its domain's `may_grant:` does, which makes it an `ehos.manifest/v5` (D-112); `journal` signs
  nobody in, and stays a v2.
  """
  @spec manifests() :: %{String.t() => String.t()}
  def manifests, do: %{"ledger" => manifest("ledger"), "journal" => manifest("journal")}

  defp manifest(name) do
    document =
      Ehos.FirstDeployment.manifest()
      |> File.read!()
      |> Jason.decode!()
      |> rename(name)
      |> Map.put("ehos_yaml", "ehos.yaml/v2")

    if name == "ledger" do
      document
      |> Map.put("schema", "ehos.manifest/v5")
      |> Map.put("sign_in", %{"applications" => ["journal"]})
      |> update_in(["offers", "roles"], &Enum.map(&1, fn role -> with_rule(role) end))
      |> tap(&ruled!/1)
      |> Jason.encode!()
    else
      Jason.encode!(document)
    end
  end

  defp with_rule(%{"name" => "ledger.clerk"} = role),
    do: Map.put(role, "may_grant", ["ledger.auditor"])

  defp with_rule(role), do: role

  # A fixture without `ledger.clerk` would deploy no rule, and every grant would be refused at the
  # exchange for a reason it does not say.
  defp ruled!(document) do
    unless Enum.any?(document["offers"]["roles"], &Map.has_key?(&1, "may_grant")),
      do: flunk("ledger's manifest has no ledger.clerk to give the grant rule to")
  end

  defp rename(document, "ledger"), do: document
  defp rename(document, name), do: Ehos.AuthorityFixtures.rename_manifest_v2(document, name)
end
