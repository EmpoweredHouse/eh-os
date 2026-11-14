defmodule Ehos.Repo.Migrations.AddOpenapiToApplicationBuilds do
  use Ecto.Migration

  # D-175 (#1599): a utility service's build may carry one OpenAPI file, at most 1 MiB, kept as it
  # came and given as a download; `openapi_path` is the name the bundle gave it, whose extension
  # names the download. Both or neither: a build registered before has neither.
  def change do
    alter table(:application_builds) do
      add :openapi, :binary
      add :openapi_path, :text
    end

    create constraint(:application_builds, :application_builds_openapi,
             check:
               "(openapi IS NULL AND openapi_path IS NULL) OR " <>
                 "(openapi IS NOT NULL AND openapi_path IS NOT NULL AND " <>
                 "openapi_path IN ('openapi.json', 'openapi.yaml', 'openapi.yml') AND " <>
                 "octet_length(openapi) BETWEEN 1 AND 1048576)"
           )
  end
end
