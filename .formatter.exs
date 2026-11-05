# test/apps and tools/ehos_dev hold applications of their own, formatted by their own .formatter.exs as
# subdirectories; their dependencies are not ours to format.
[
  import_deps: [:ecto, :ecto_sql, :phoenix],
  subdirectories: ["priv/*/migrations", "test/apps/*", "tools/ehos_dev"],
  plugins: [Phoenix.LiveView.HTMLFormatter],
  inputs:
    ["*.{heex,ex,exs}", "priv/*/seeds.exs"] ++
      Enum.reject(
        Path.wildcard("{config,lib,test,conformance}/**/*.{heex,ex,exs}"),
        &String.starts_with?(&1, "test/apps/")
      )
]
