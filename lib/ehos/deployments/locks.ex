defmodule Ehos.Deployments.Locks do
  @moduledoc false

  # The advisory locks a deployment's decision and the cluster's side of Ehos.Deployments take, and
  # the order the decision takes them in. Its callers name Ehos.Deployments.
  #
  # The documents a deployment or a build keeps are locked by application, after these: the
  # assistant documents' lock (Ehos.Assistants) first, then the export documents'
  # (Ehos.EiExport), by whatever keeps or removes them, so that two never wait on each other.

  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Repo

  # An arbitrary key for PostgreSQL's advisory locks, "EHDP" in ASCII, with the environment's.
  @deploy_lock 0x45484450

  @spec locked(String.t()) :: Postgrex.Result.t()
  def locked(key) do
    {class, text} = key(key)
    Repo.query!("SELECT pg_advisory_xact_lock($1, hashtext($2))", [class, text])
  end

  # The advisory lock `locked/1` takes for `key`: its first key, and the text whose hashtext is its
  # second. What waits on it shows in pg_locks by both.
  @spec key(String.t()) :: {integer(), String.t()}
  def key(key), do: {@deploy_lock, key}

  # Deployments to an environment follow one another, and so do those making one object, whose
  # name another pair's may be: what makes a name or a binding free cannot change between the check
  # and the write. The environment's lock is always taken first. They share the environment's row,
  # as a binding does, so a removal waits for them or is seen by them (D-58). The application's row
  # is taken after it. A preview's copy of a utility service (D-188) takes its object's lock after
  # the rows, which is safe only while every other taker of it holds the environment's lock first or
  # takes no row. The writer of a subscriber's object takes the application's row after the
  # object's lock (D-228), which no copy of a utility service needs: those subscribe to nothing.
  # It takes the row only when another writer changed the version in force, and holds it through
  # the write to the cluster, so the application's other decisions wait for that write.
  # Anything that takes the two the other way round does not deadlock with them
  # only because both share the environment's row, which shares do not wait for: neither may take it
  # FOR UPDATE.
  @spec held(Environment.t(), String.t()) ::
          {:ok, Environment.t()} | {:error, :not_found}
  def held(environment, object) do
    _locked = locked(environment.id)
    _locked = locked(object)

    case Environments.lock_current(environment.id, :share) do
      nil -> {:error, :not_found}
      environment -> {:ok, environment}
    end
  end
end
