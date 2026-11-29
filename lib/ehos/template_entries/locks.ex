defmodule Ehos.TemplateEntries.Locks do
  @moduledoc false

  # How a give from a template waits for its locks, in its own transaction: D-47's lock a few
  # seconds at most, as an expiry of a build waits; then, holding it, every other lock (the
  # environment's row, what the writes touch) half a second at most, since every sign-in waits
  # behind it. A give that times out raises `lock_not_available`, the caller tells it, and the poller
  # gives the role bindings again on a later pass (`Ehos.Deployments.give_missed_role_bindings/1`).

  alias Ehos.Authority
  alias Ehos.Repo

  @spec bindings_then_row() :: :ok
  def bindings_then_row do
    _ = Repo.query!("SET LOCAL lock_timeout = '5s'")
    :ok = Authority.lock_bindings()
    _ = Repo.query!("SET LOCAL lock_timeout = '500ms'")
    :ok
  end
end
