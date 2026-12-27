defmodule PhoenixKitWeb.Live.Modules.Legal.SettingsErrorTextTest do
  @moduledoc """
  A failed generate, publish or reset tells the admin what went wrong in a
  sentence, never as an Elixir term (`:translation_unavailable`).
  """

  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias PhoenixKitWeb.Live.Modules.Legal.Settings

  test "each known reason has its own sentence" do
    for reason <- [
          :publishing_unavailable,
          :translation_unavailable,
          :page_not_found,
          :unknown_page_type,
          :template_not_found
        ] do
      text = Settings.error_text(reason)
      refute text =~ ":", "#{inspect(reason)} reads #{inspect(text)}"
      refute text =~ to_string(reason)
    end

    assert Settings.error_text(:publishing_unavailable) =~ "Publishing module is not installed"
    assert Settings.error_text(:translation_unavailable) =~ "in that language"
    assert Settings.error_text(:page_not_found) =~ "no longer exists"
    assert Settings.error_text(:unknown_page_type) =~ "Unknown page type"
    assert Settings.error_text(:template_not_found) =~ "template could not be found"
    assert Settings.error_text(:post_trashed) =~ "in the trash"
    assert Settings.error_text(:title_required) =~ "no title in its primary language"
  end

  test "a bare :not_found does not tell the admin to generate the page again" do
    # Publishing answers :not_found on a generate and on a reset too.
    text = Settings.error_text(:not_found)
    assert text =~ "could not find the page"
    refute text =~ "Generate it again"
    refute text =~ "not_found"
  end

  test "the generate, publish and reset flashes go through error_text/1" do
    # Read as source: the page needs Publishing and a database to render.
    source = File.read!(Path.expand("../../../lib/phoenix_kit_legal/web/settings.ex", __DIR__))

    for flash <- [
          "Failed to generate page: %{reason}",
          "Failed to publish page: %{reason}",
          "Reset failed: %{reason}"
        ] do
      assert source =~ ~s|gettext("#{flash}", reason: error_text(reason))|
    end

    refute source =~ "inspect(reason)"
  end

  defmodule Line do
    use Ecto.Schema

    embedded_schema do
      field(:title, :string)
    end

    def changeset(line, params) do
      line |> Ecto.Changeset.cast(params, [:title]) |> Ecto.Changeset.validate_required([:title])
    end
  end

  defmodule Page do
    use Ecto.Schema

    embedded_schema do
      embeds_many(:lines, Line)
      embeds_one(:line, Line)
    end
  end

  test "a single embed's errors read as a field path" do
    changeset =
      %Page{}
      |> Ecto.Changeset.cast(%{line: %{title: ""}}, [])
      |> Ecto.Changeset.cast_embed(:line, with: &Line.changeset/2)

    assert Settings.error_text(changeset) == "line.title: can't be blank"
  end

  test "a changeset with nothing to read falls back to the logged sentence" do
    changeset = Ecto.Changeset.cast({%{}, %{title: :string}}, %{}, [:title])

    log =
      capture_log(fn ->
        assert Settings.error_text(changeset) =~ "server log"
      end)

    assert log =~ "no_readable_errors"
  end

  test "an embed's errors read as field paths, and a bare changeset does not raise" do
    changeset =
      %Page{}
      |> Ecto.Changeset.cast(%{lines: [%{title: ""}]}, [])
      |> Ecto.Changeset.cast_embed(:lines, with: &Line.changeset/2)

    assert Settings.error_text(changeset) == "lines.title: can't be blank"

    capture_log(fn ->
      assert Settings.error_text(%Ecto.Changeset{}) =~ "server log"
    end)
  end

  test "text in a reason is logged as its length, binary or charlist" do
    log =
      capture_log(fn ->
        Settings.error_text({:store_error, ["dpo@example.com"]})
        Settings.error_text({:store_error, ~c"dpo@example.com"})
        Settings.error_text({:store_error, %{note: "dpo@example.com"}})
      end)

    assert log =~ "store_error"
    assert log =~ "<15 bytes>"
    assert log =~ "<15 chars>"
    refute log =~ "dpo@example.com"
  end

  test "an improper list in a reason does not raise" do
    log =
      capture_log(fn ->
        assert Settings.error_text({:exit, ["a" | "b"]}) =~ "server log"
      end)

    assert log =~ "improper_list"

    # A tuple of small integers is not a charlist.
    assert capture_log(fn -> Settings.error_text({72, 105}) end) =~ "{72, 105}"
  end

  test "a nested changeset is logged as its failing fields, not its values" do
    changeset =
      {%{}, %{title: :string, body: :string}}
      |> Ecto.Changeset.cast(%{body: "dpo@example.com"}, [:title, :body])
      |> Ecto.Changeset.validate_required([:title])

    log = capture_log(fn -> Settings.error_text({:publish_failed, changeset}) end)

    assert log =~ "Ecto.Changeset"
    assert log =~ ":title"
    refute log =~ "dpo@example.com"
  end

  test "another struct is logged by its kind only" do
    log =
      capture_log(fn -> Settings.error_text({:store_error, %Line{title: "dpo@example.com"}}) end)

    assert log =~ "Line"
    refute log =~ "dpo@example.com"
  end

  test "a broken template is explained and its error logged" do
    log =
      capture_log(fn ->
        assert Settings.error_text({:syntax_error, "unexpected end of string"}) =~
                 "template could not be rendered"
      end)

    assert log =~ "unexpected end of string"
  end

  test "a render error is explained too, and a long message is logged cut to 500 characters" do
    log =
      capture_log(fn ->
        assert Settings.error_text({:render_error, String.duplicate("x", 500) <> "TAIL"}) =~
                 "template could not be rendered"
      end)

    assert log =~ "render_error"
    assert log =~ String.duplicate("x", 500)
    refute log =~ "TAIL"
  end

  test "a data-collection failure is explained and its detail logged" do
    # The shapes DataCollection.fetch_declared/2 answers with: the exception a
    # module's declaration raised, a caught exit, a timeout.
    log =
      capture_log(fn ->
        for reason <- [%KeyError{key: :purpose, term: %{}}, {:exit, :killed}, :timeout] do
          assert Settings.error_text({:data_collection, reason}) =~ "could not be gathered"
        end
      end)

    assert log =~ "KeyError"
    assert log =~ "key :purpose not found"
    assert log =~ "{:exit, :killed}"
    assert log =~ ":timeout"
  end

  test "a changeset reads as its field errors" do
    changeset =
      {%{}, %{title: :string}}
      |> Ecto.Changeset.cast(%{}, [:title])
      |> Ecto.Changeset.validate_required([:title])

    assert Settings.error_text(changeset) == "title: can't be blank"

    # A cast error's option is a type, which has no String.Chars.
    changeset =
      {%{}, %{tags: {:array, :string}}}
      |> Ecto.Changeset.cast(%{tags: "not a list"}, [:tags])

    assert Settings.error_text(changeset) == "tags: is invalid"

    changeset =
      Ecto.Changeset.add_error(changeset, :tags, "expected %{type}", type: {:array, :string})

    assert Settings.error_text(changeset) =~ "expected {:array, :string}"
  end

  test "an exception is logged with the start of its message, which is what the flash promises" do
    log =
      capture_log(fn ->
        text = Settings.error_text(%RuntimeError{message: "constraint legal_slug_index"})
        assert text =~ "server log"
        refute text =~ "legal_slug_index"

        Settings.error_text(
          {:store_error, %RuntimeError{message: String.duplicate("y", 200) <> "TAIL"}}
        )
      end)

    assert log =~ "RuntimeError"
    assert log =~ "constraint legal_slug_index"
    assert log =~ String.duplicate("y", 200)
    refute log =~ "TAIL"
  end

  test "anything else is logged, not shown" do
    log =
      capture_log(fn ->
        text = Settings.error_text({:weird, %{deep: :term}})
        refute text =~ "weird"
        assert text =~ "server log"
      end)

    assert log =~ ":weird"
  end
end
