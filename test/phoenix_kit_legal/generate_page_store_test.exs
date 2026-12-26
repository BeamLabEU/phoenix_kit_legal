defmodule PhoenixKit.Modules.Legal.GeneratePageStoreTest do
  @moduledoc """
  What `generate_page/2` asks the page store to do, for the 2026-12-26
  decisions LG1 (a read error reaches the caller as it came) and LG5 (a new
  post's primary-language slot gets the primary-language page). Renders read
  settings from the database, so this runs against a session-local
  `phoenix_kit_settings` shadow, as `render_page_test.exs` does.
  """

  use ExUnit.Case, async: false

  alias PhoenixKit.Modules.Legal
  alias PhoenixKit.Modules.Legal.Test.Repo

  @moduletag :integration

  # Answers from the test's process dictionary and reports each write to the
  # test process.
  defmodule RecordingStore do
    alias PhoenixKit.Modules.Legal.PageStore
    @behaviour PageStore

    @own [
      fetch_group: 1,
      get_primary_language: 0,
      read_post: 2,
      list_posts_by_status: 2,
      create_post: 2,
      update_post: 4,
      add_language_to_post: 4
    ]

    for {name, arity} <- PageStore.behaviour_info(:callbacks), {name, arity} not in @own do
      args = Macro.generate_arguments(arity, __MODULE__)
      defdelegate unquote(name)(unquote_splicing(args)), to: PageStore.None
    end

    def fetch_group(_), do: {:ok, %{}}
    def get_primary_language, do: "en"
    def read_post(_, _), do: Process.get(:read_post, {:error, :not_found})
    def list_posts_by_status(_, _), do: []

    def create_post(_, attrs) do
      send(self(), {:create_post, attrs})
      {:ok, %{uuid: "new-post", version: 1, language: "en"}}
    end

    def update_post(_, post, attrs, _opts) do
      send(self(), {:update_post, post[:language], attrs})
      {:ok, post}
    end

    def add_language_to_post(_, uuid, language, version) do
      send(self(), {:add_language, uuid, language, version})
      {:ok, %{uuid: uuid, version: version, language: language}}
    end
  end

  setup do
    previous = Application.get_env(:phoenix_kit, :repo)
    Application.put_env(:phoenix_kit, :repo, Repo)
    Application.put_env(:phoenix_kit_legal, :page_store, RecordingStore)

    on_exit(fn ->
      Application.delete_env(:phoenix_kit_legal, :page_store)

      if previous,
        do: Application.put_env(:phoenix_kit, :repo, previous),
        else: Application.delete_env(:phoenix_kit, :repo)
    end)

    PhoenixKit.Cache.put(:settings, "legal_frameworks", %{"items" => ["gdpr"]})
    PhoenixKit.Cache.put(:settings, "legal_page_templates", %{})
    PhoenixKit.Cache.put(:settings, "legal_hidden_collection", ~s({"items": []}))
    :ok
  end

  defp with_settings(fun) do
    assert {:error, :done} =
             Repo.transaction(fn ->
               Repo.query!("""
               CREATE TEMP TABLE phoenix_kit_settings (
                 uuid uuid PRIMARY KEY DEFAULT gen_random_uuid(),
                 key varchar(255) NOT NULL,
                 value text,
                 value_json jsonb,
                 module varchar(255),
                 date_added timestamp(0) NOT NULL DEFAULT now(),
                 date_updated timestamp(0) NOT NULL DEFAULT now()
               ) ON COMMIT DROP
               """)

               Repo.query!("""
               CREATE TEMP TABLE phoenix_kit_activities (
                 uuid uuid PRIMARY KEY, action varchar(255), module varchar(255), mode varchar(255),
                 actor_uuid uuid, resource_type varchar(255), resource_uuid uuid, target_uuid uuid,
                 metadata jsonb, permanent boolean, inserted_at timestamp
               ) ON COMMIT DROP
               """)

               fun.()
               Repo.rollback(:done)
             end)
  end

  test "a read error other than not-found reaches the caller as it came" do
    Process.put(:read_post, {:error, :store_offline})

    with_settings(fn ->
      assert Legal.generate_page("privacy-policy", language: "en") == {:error, :store_offline}
    end)

    refute_received {:create_post, _}
  end

  test "generating another language first writes the primary-language page first" do
    with_settings(fn ->
      assert {:ok, %{language: "et"}} = Legal.generate_page("privacy-policy", language: "et")

      assert_received {:create_post, %{title: "Privacy Policy", slug: "privacy-policy"}}
      assert_received {:update_post, "en", %{"content" => "# Privacy Policy" <> _}}
      assert_received {:add_language, "new-post", "et", 1}
      assert_received {:update_post, "et", %{"content" => et_content, "title" => et_title}}

      refute et_title == "Privacy Policy"
      assert et_content =~ "# #{et_title}"

      # Both languages' templates are recorded.
      templates = Legal.generated_page_templates()["privacy-policy"]
      assert Map.keys(templates) |> Enum.sort() == ["en", "et"]
    end)
  end

  test "generating the primary language writes one slot" do
    with_settings(fn ->
      assert {:ok, _} = Legal.generate_page("privacy-policy", language: "en")

      assert_received {:create_post, %{title: "Privacy Policy"}}
      assert_received {:update_post, "en", %{"content" => "# Privacy Policy" <> _}}
      refute_received {:add_language, _, _, _}
    end)
  end
end
