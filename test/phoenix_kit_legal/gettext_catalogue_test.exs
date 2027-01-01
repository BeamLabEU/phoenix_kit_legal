defmodule PhoenixKit.Modules.Legal.GettextCatalogueTest do
  @moduledoc """
  Every string this package shows is translated into every language it ships.

  A missing or fuzzy entry does not fail anything at runtime: Gettext falls
  back to the English msgid, so the gap only shows as one English sentence
  in the middle of a German page.
  """

  use ExUnit.Case, async: true

  alias Expo.Message

  @gettext_dir Path.expand("../../priv/gettext", __DIR__)
  @translated ~w(de et fr ru uk)

  defp messages(path) do
    path |> Expo.PO.parse_file!() |> Map.fetch!(:messages) |> Enum.reject(& &1.obsolete)
  end

  defp id(%Message.Singular{msgid: msgid}), do: IO.iodata_to_binary(msgid)
  defp id(%Message.Plural{msgid: msgid}), do: IO.iodata_to_binary(msgid)

  defp translations(%Message.Singular{msgstr: msgstr}), do: [IO.iodata_to_binary(msgstr)]

  defp translations(%Message.Plural{msgstr: msgstr}),
    do: msgstr |> Map.values() |> Enum.map(&IO.iodata_to_binary/1)

  defp fuzzy?(message), do: Message.has_flag?(message, "fuzzy")

  setup_all do
    template = @gettext_dir |> Path.join("default.pot") |> messages() |> Enum.map(&id/1)

    # A template that did not parse into anything would make every check
    # below pass while checking nothing.
    assert length(template) > 100
    %{template: template}
  end

  for language <- @translated do
    test "#{language} has a translation for every string", %{template: template} do
      catalogue =
        @gettext_dir
        |> Path.join("#{unquote(language)}/LC_MESSAGES/default.po")
        |> messages()
        |> Map.new(&{id(&1), &1})

      missing = Enum.reject(template, &Map.has_key?(catalogue, &1))
      assert missing == [], "not in the #{unquote(language)} catalogue"

      untranslated =
        for msgid <- template,
            message = catalogue[msgid],
            translations = translations(message),
            translations == [] or Enum.any?(translations, &(String.trim(&1) == "")),
            do: msgid

      assert untranslated == [], "untranslated in #{unquote(language)}"

      fuzzy = for msgid <- template, fuzzy?(catalogue[msgid]), do: msgid
      assert fuzzy == [], "fuzzy in #{unquote(language)}"
    end
  end

  describe "uk catalogue" do
    defp uk_messages, do: messages(Path.join(@gettext_dir, "uk/LC_MESSAGES/default.po"))

    defp placeholders(iodata) do
      ~r/%\{\w+\}/
      |> Regex.scan(IO.iodata_to_binary(iodata))
      |> List.flatten()
      |> Enum.sort()
    end

    test "has no msgid that default.pot lacks", %{template: template} do
      assert Enum.map(uk_messages(), &id/1) -- template == []
    end

    test "keeps the placeholders of every msgid, in every plural form" do
      for message <- uk_messages() do
        expected =
          case message do
            %Message.Plural{msgid_plural: plural} -> placeholders(plural)
            %Message.Singular{msgid: msgid} -> placeholders(msgid)
          end

        for translation <- translations(message) do
          assert placeholders(translation) == expected, "#{id(message)} -> #{translation}"
        end
      end
    end

    test "picks one of three plural forms" do
      for message <- uk_messages(), match?(%Message.Plural{}, message) do
        assert length(translations(message)) == 3, id(message)
      end

      for {count, text} <- [
            {1, "1 день"},
            {2, "2 дні"},
            {5, "5 днів"},
            {11, "11 днів"},
            {21, "21 день"}
          ] do
        assert Gettext.with_locale(PhoenixKit.Modules.Legal.Gettext, "uk", fn ->
                 Gettext.ngettext(
                   PhoenixKit.Modules.Legal.Gettext,
                   "%{count} day",
                   "%{count} days",
                   count
                 )
               end) == text
      end
    end
  end

  test "en is left empty on purpose: the msgid is the English text", %{template: template} do
    catalogue =
      @gettext_dir
      |> Path.join("en/LC_MESSAGES/default.po")
      |> messages()
      |> Map.new(&{id(&1), &1})

    assert Enum.reject(template, &Map.has_key?(catalogue, &1)) == []
    refute Enum.any?(Map.values(catalogue), &fuzzy?/1)
  end
end
