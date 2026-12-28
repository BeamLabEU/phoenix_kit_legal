defmodule PhoenixKit.Modules.Legal.DesignDecisionsTest do
  @moduledoc """
  The 2026-12-26 design decisions (dev_docs/plans/2026-12-26-design-decisions.md)
  that need no database: the trash diagnosis, Acceptable Use and the
  deprecated company writer.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias PhoenixKit.Modules.Legal
  alias PhoenixKit.Modules.Legal.Test.SettingsRecorder

  defmodule TrashStore do
    alias PhoenixKit.Modules.Legal.PageStore
    @behaviour PageStore

    for {name, arity} <- PageStore.behaviour_info(:callbacks),
        {name, arity} not in [list_posts_by_status: 2, remove_group: 2] do
      args = Macro.generate_arguments(arity, __MODULE__)
      defdelegate unquote(name)(unquote_splicing(args)), to: PageStore.None
    end

    def list_posts_by_status("legal", "trashed"),
      do: [
        %{uuid: "t1", slug: "cookie-policy"},
        %{uuid: "t2", slug: "privacy-policy"},
        # Not a page type: generation never restores it, so the note leaves it out.
        %{uuid: "t3", slug: "press-release"}
      ]

    def list_posts_by_status(_, _), do: []

    def remove_group(_, _), do: raise("Reset removed the legal group")
  end

  setup do
    previous = Application.get_env(:phoenix_kit_legal, :page_store)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:phoenix_kit_legal, :page_store, previous),
        else: Application.delete_env(:phoenix_kit_legal, :page_store)
    end)

    :ok
  end

  describe "trashed legal posts" do
    setup do
      Application.put_env(:phoenix_kit_legal, :page_store, TrashStore)
      :ok
    end

    test "are a note, not a reason to reset" do
      diagnosis = Legal.diagnose_legal_pages()

      assert diagnosis.status == :ok
      assert diagnosis.issues == []
      assert diagnosis.trashed_count == 3

      assert diagnosis.notes == [
               "2 legal pages are in the trash; generating them again restores them."
             ]
    end

    test "never lead Reset to delete the group, published pages included" do
      assert Legal.reset_legal_pages() == {:error, :no_issues_detected}
    end
  end

  test "Acceptable Use is a page every framework can generate" do
    for framework <- Map.keys(Legal.available_frameworks()) do
      assert "acceptable-use" in Legal.get_all_pages_for_frameworks([framework]), framework
      refute "acceptable-use" in Legal.get_required_pages_for_frameworks([framework]), framework
    end
  end

  describe "update_company_info/2" do
    setup do
      SettingsRecorder.install()

      on_exit(fn ->
        PhoenixKit.Cache.invalidate_now(:settings, ["company_info", "legal_company_info"])
      end)

      :ok
    end

    test "still writes the legacy key, and warns that core's company_info shadows it" do
      PhoenixKit.Cache.put(:settings, "company_info", %{"name" => "Org Ltd"})

      log =
        capture_log(fn ->
          assert {:ok, _} = Legal.update_company_info(%{"name" => "Secret Name AS"})
        end)

      assert [%{key: "legal_company_info", value: %{"name" => "Secret Name AS"}}] =
               SettingsRecorder.written()

      assert log =~ "company_info setting exists and is what Legal reads"
      # Only that the write is shadowed, never the details themselves.
      refute log =~ "Secret Name AS"
    end
  end
end
