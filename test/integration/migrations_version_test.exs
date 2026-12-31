defmodule PhoenixKit.Modules.Legal.Integration.MigrationsVersionTest do
  @moduledoc """
  How the chain reads its installed version, through core's
  `PhoenixKit.Migrations.ModuleChain`: a missing table, each marker form, and a
  table without a marker. These are the answers the module's own reader gave
  before it moved to core, so an installed site reads the same version.

  No sandbox in this suite: the scratch schema is dropped after each test, and
  `PhoenixKit.RepoHelper` is pointed at the test repo for the test's duration
  (this package's test config does not set it).
  """
  use ExUnit.Case, async: false

  alias PhoenixKit.Modules.Legal.Migrations, as: Chain
  alias PhoenixKit.Modules.Legal.Test.Repo, as: VersionRepo

  @moduletag :integration
  @moduletag :needs_unreleased_core

  @prefix "pk_mc_version_test"
  @table "phoenix_kit_consent_logs"

  setup do
    previous = Application.get_env(:phoenix_kit, :repo)
    Application.put_env(:phoenix_kit, :repo, VersionRepo)
    VersionRepo.query!("DROP SCHEMA IF EXISTS #{@prefix} CASCADE")
    VersionRepo.query!("CREATE SCHEMA #{@prefix}")

    on_exit(fn ->
      VersionRepo.query!("DROP SCHEMA IF EXISTS #{@prefix} CASCADE")

      if previous,
        do: Application.put_env(:phoenix_kit, :repo, previous),
        else: Application.delete_env(:phoenix_kit, :repo)
    end)
  end

  defp create_version_table(comment) do
    VersionRepo.query!("CREATE TABLE #{@prefix}.#{@table} (id integer)")

    if comment do
      VersionRepo.query!("COMMENT ON TABLE #{@prefix}.#{@table} IS '#{comment}'")
    end
  end

  test "a schema without the version table reads 0" do
    assert Chain.migrated_version_runtime(prefix: @prefix) == 0
    assert Chain.migrated_version_runtime(%{prefix: @prefix}) == 0
  end

  for {comment, expected} <- [
        {nil, 0},
        {"pkl_schema:1", 1},
        {"pkl_schema:0", 0},
        {"pkl_schema:-1", 0},
        {"pkl_schema:1 ", 0},
        {"1", 0},
        {"not a version", 0}
      ] do
    test "a version table commented #{inspect(comment)} reads #{expected}" do
      create_version_table(unquote(comment))
      assert Chain.migrated_version_runtime(prefix: @prefix) == unquote(expected)
    end
  end

  test "an invalid prefix raises instead of reading 0" do
    assert_raise ArgumentError, fn -> Chain.migrated_version_runtime(prefix: "bad prefix") end
  end
end
