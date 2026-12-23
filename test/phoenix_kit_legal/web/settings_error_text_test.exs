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
    assert Settings.error_text(:not_found) == Settings.error_text(:page_not_found)
    assert Settings.error_text(:post_trashed) =~ "in the trash"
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
    end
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

  test "a nested exception or text in a reason is not logged" do
    log =
      capture_log(fn ->
        Settings.error_text({:store_error, %RuntimeError{message: "dpo@example.com"}})
        Settings.error_text({:store_error, ["dpo@example.com"]})
      end)

    assert log =~ "RuntimeError"
    assert log =~ "store_error"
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

  test "a data-collection failure is explained and its detail logged" do
    log =
      capture_log(fn ->
        assert Settings.error_text({:data_collection, {:raised, SomeModule}}) =~
                 "could not be gathered"
      end)

    assert log =~ "SomeModule"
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

  test "an exception is logged by its kind only, never its message" do
    log =
      capture_log(fn ->
        Settings.error_text(%RuntimeError{message: "dpo@example.com"})
      end)

    assert log =~ "RuntimeError"
    refute log =~ "dpo@example.com"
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
