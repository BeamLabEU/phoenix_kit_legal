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
  alias PhoenixKit.Modules.Legal.PageStore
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
      add_language_to_post: 4,
      read_post: 4,
      list_posts: 1,
      publish_version: 4,
      create_version_from: 4
    ]

    for {name, arity} <- PageStore.behaviour_info(:callbacks), {name, arity} not in @own do
      args = Macro.generate_arguments(arity, __MODULE__)
      defdelegate unquote(name)(unquote_splicing(args)), to: PageStore.None
    end

    def fetch_group(_), do: {:ok, %{}}
    def get_primary_language, do: "en"
    def read_post(_, _), do: Process.get(:read_post, {:error, :not_found})
    def list_posts_by_status(_, _), do: []
    def list_posts(_), do: Process.get(:list_posts, [])

    # `:slots` holds `{version, language} => content`.
    def read_post(_, slug, language, version) do
      slots = Process.get(:slots, %{})

      {:ok,
       %{
         uuid: "post",
         slug: slug,
         version: version,
         language: language,
         content: slots[{version, language}],
         available_languages: for({{^version, lang}, _} <- slots, do: lang)
       }}
    end

    def create_version_from(_, uuid, source, _opts) do
      send(self(), {:create_version_from, uuid, source})

      {:ok,
       %{uuid: uuid, slug: "privacy-policy", version: source + 1, available_languages: ["en"]}}
    end

    def publish_version(_, uuid, version, _opts) do
      send(self(), {:publish_version, uuid, version})
      :ok
    end

    def create_post(_, attrs) do
      send(self(), {:create_post, attrs})
      {:ok, %{uuid: "new-post", version: 1, language: "en"}}
    end

    def update_post(_, post, attrs, _opts) do
      send(self(), {:update_post, post[:language], attrs})
      send(self(), {:wrote, post[:version], post[:language]})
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

  # A page whose version 1 is live in English, with `statuses` beside it.
  defp live_page(statuses \\ %{}, extra \\ %{}) do
    Map.merge(
      %{
        uuid: "post",
        slug: "privacy-policy",
        version: 1,
        language: "en",
        available_languages: ["en"],
        version_statuses: Map.merge(%{1 => "published"}, statuses),
        content_updated_at: ~U[2026-01-01 00:00:00Z],
        metadata: %{status: "published"}
      },
      extra
    )
  end

  defp generate(page, language, slots \\ %{{1, "en"} => "live"}) do
    Process.put(:read_post, {:ok, page})
    Process.put(:slots, slots)

    with_settings(fn ->
      send(self(), Legal.generate_page("privacy-policy", language: language))
    end)
  end

  describe "a language added to a published page" do
    test "goes to a new draft version, never to the live one" do
      generate(live_page(), "et")

      assert_received {:ok, _}
      assert_received {:create_version_from, "post", 1}
      assert_received {:add_language, "post", "et", 2}
      assert_received {:wrote, 2, "et"}
      refute_received {:wrote, 1, _}
      refute_received {:publish_version, _, _}
    end

    test "joins the draft already waiting" do
      generate(live_page(%{2 => "draft"}), "ru", %{{1, "en"} => "live", {2, "en"} => "live"})

      refute_received {:create_version_from, _, _}
      assert_received {:add_language, "post", "ru", 2}
      assert_received {:wrote, 2, "ru"}
    end

    test "is rewritten in the draft that has it" do
      generate(live_page(%{2 => "draft"}), "et", %{{1, "en"} => "live", {2, "et"} => "old"})

      refute_received {:add_language, _, _, _}
      assert_received {:wrote, 2, "et"}
      refute_received {:wrote, 1, _}
    end

    test "does not join a draft that is scheduled, archived or older than the live version" do
      for page <- [
            live_page(%{2 => "draft"}, %{version_schedules: %{2 => "2027-01-01T00:00"}}),
            live_page(%{2 => "archived"}),
            live_page(%{0 => "draft"})
          ] do
        generate(page, "et")
        assert_received {:create_version_from, "post", 1}
      end
    end

    test "still joins the only version of a page that was never published" do
      generate(live_page(%{1 => "draft"}), "et")

      refute_received {:create_version_from, _, _}
      assert_received {:add_language, "post", "et", 1}
    end
  end

  describe "regenerating a language that is live" do
    test "rewrites it in place, and the draft's unedited copy with it" do
      generate(live_page(%{2 => "draft"}), "en", %{{1, "en"} => "live", {2, "en"} => "live"})

      assert_received {:wrote, 1, "en"}
      assert_received {:wrote, 2, "en"}
    end

    test "leaves a copy somebody edited in the draft alone" do
      generate(live_page(%{2 => "draft"}), "en", %{{1, "en"} => "live", {2, "en"} => "edited"})

      assert_received {:wrote, 1, "en"}
      refute_received {:wrote, 2, _}
    end
  end

  test "publish_page/2 publishes the draft beside the live version" do
    Process.put(:read_post, {:ok, live_page(%{2 => "draft"})})
    assert {:ok, _} = Legal.publish_page("privacy-policy")
    assert_received {:publish_version, "post", 2}

    Process.put(:read_post, {:ok, live_page()})
    assert {:ok, _} = Legal.publish_page("privacy-policy")
    assert_received {:publish_version, "post", 1}
  end

  # The list describes the newest version, the draft: visitors must not be
  # asked again for a text they cannot see yet.
  test "a waiting draft does not move the consent version" do
    Application.put_env(:phoenix_kit_legal, :page_store, __MODULE__.EnabledStore)
    Process.put(:read_post, {:ok, live_page(%{2 => "draft"})})

    Process.put(:list_posts, [
      live_page(%{2 => "draft"}, %{version: 2, content_updated_at: ~U[2026-06-01 00:00:00Z]})
    ])

    assert [%{draft_version: 2, updated_at: ~U[2026-01-01 00:00:00Z]}] =
             pages = Legal.list_generated_pages()

    assert Legal.get_auto_policy_version(pages) == "2026-01-01"
  end

  defmodule EnabledStore do
    alias PhoenixKit.Modules.Legal.GeneratePageStoreTest.RecordingStore
    alias PhoenixKit.Modules.Legal.PageStore
    @behaviour PageStore

    for {name, arity} <- PageStore.behaviour_info(:callbacks),
        {name, arity} not in [enabled?: 0, create_version_from: 4] do
      args = Macro.generate_arguments(arity, __MODULE__)

      defdelegate unquote(name)(unquote_splicing(args)),
        to: RecordingStore
    end

    def enabled?, do: true
  end

  # EnabledStore leaves the optional callback out, as a store written before
  # it existed does.
  test "a store that cannot make a draft version is kept, and refuses instead of publishing" do
    Application.put_env(:phoenix_kit_legal, :page_store, __MODULE__.EnabledStore)
    assert PageStore.adapter() == __MODULE__.EnabledStore

    generate(live_page(), "et")
    assert_received {:error, :draft_version_unsupported}
    refute_received {:wrote, _, _}
  end
end
