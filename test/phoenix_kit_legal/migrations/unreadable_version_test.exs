defmodule PhoenixKit.Modules.Legal.Migrations.UnreadableVersionTest do
  @moduledoc """
  A version that cannot be read is an error, never `0`: `0` means "not
  installed", and `mix phoenix_kit.update` writes a migration for it.
  """
  # Points `PhoenixKit.RepoHelper` at a stub through the application env.
  use ExUnit.Case, async: false

  alias PhoenixKit.Migrations.ModuleChain
  alias PhoenixKit.Modules.Legal.Migrations

  defmodule FailingRepo do
    def query(_sql, _params, _opts), do: {:error, %RuntimeError{message: "connection is closed"}}
  end

  defmodule ExitingRepo do
    def query(_sql, _params, _opts), do: exit(:noproc)
  end

  setup do
    previous = Application.get_env(:phoenix_kit, :repo)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:phoenix_kit, :repo, previous),
        else: Application.delete_env(:phoenix_kit, :repo)
    end)
  end

  for repo <- [FailingRepo, ExitingRepo] do
    test "#{inspect(repo)}: the read raises" do
      Application.put_env(:phoenix_kit, :repo, unquote(repo))

      assert_raise ModuleChain.UnreadableError, ~r/public\.phoenix_kit_consent_logs/, fn ->
        Migrations.migrated_version_runtime(prefix: "public")
      end
    end
  end
end
