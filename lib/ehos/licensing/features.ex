defmodule Ehos.Licensing.Features do
  @moduledoc """
  Every Enterprise feature this release carries, one function for each (D-247): an entry of
  `priv/licensing/features.json` that is not retired gives a function of its name, which answers
  its `t:Ehos.Licensing.Feature.t/0`. A feature asks `Ehos.Licensing` with a direct call, as
  `Ehos.Licensing.enabled?(Features.idp_sign_in())`, so a misspelt name is a call to a function
  that does not exist, which the compiler reports.

  The file is read when this module compiles, and a change to it compiles the module again. No
  feature is listed yet: a feature's own decision record adds its entry.
  """

  alias Ehos.Licensing.Feature

  @path Path.expand("../../../priv/licensing/features.json", __DIR__)
  @external_resource @path

  @features for entry <- @path |> File.read!() |> Feature.parse!(),
                not entry.retired,
                do: Feature.new(entry)

  for feature <- @features do
    name = Feature.name(feature)

    @doc "#{feature.label}, an Enterprise feature (#{feature.record})."
    @spec unquote(String.to_atom(name))() :: Feature.t()
    # Credo cannot read the @spec above, which names the function as it is generated.
    # credo:disable-for-next-line Credo.Check.Readability.Specs
    def unquote(String.to_atom(name))(), do: unquote(Macro.escape(feature))
  end

  @doc "Every feature this release carries, in the file's order."
  @spec all() :: [Feature.t()]
  def all, do: @features
end
