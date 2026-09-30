# Script for populating the database. You can run it as:
#
#     mix run priv/repo/seeds.exs
#
# Inside the script, you can read and write to any of your
# repositories directly:
#
#     Ehos.Repo.insert!(%Ehos.SomeSchema{})
#
# We recommend using the bang functions (`insert!`, `update!`
# and so on) as they will fail if something goes wrong.

# D-54: the data resources the local cluster's chart installs, as bin/migrate registers them there.
Ehos.Release.register_resources()
