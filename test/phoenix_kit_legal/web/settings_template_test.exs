defmodule PhoenixKit.Modules.Legal.Web.SettingsTemplateTest do
  @moduledoc """
  The settings page's buttons, read as source: rendering the page needs
  Publishing and a database, and what is checked here is in the markup.
  """

  use ExUnit.Case, async: true

  alias PhoenixKitWeb.Live.Modules.Legal.Settings, as: SettingsLive

  @template Path.expand("../../../lib/phoenix_kit_legal/web/settings.html.heex", __DIR__)

  # Every opening tag of `name`, attributes and all. None of these tags holds
  # a `>` inside an attribute.
  defp tags(source, name), do: Regex.scan(~r/<#{name}\b[^>]*>/s, source) |> List.flatten()

  defp event(tag) do
    case Regex.run(~r/phx-click="(\w+)"/, tag) do
      [_, event] -> event
      nil -> nil
    end
  end

  setup_all do
    %{source: File.read!(@template), buttons: tags(File.read!(@template), "button")}
  end

  test "a button that starts slow or irreversible work disables itself with a label", %{
    buttons: buttons
  } do
    expected = %{
      "generate_page" => "Generating...",
      "generate_all_pages" => "Generating...",
      "publish_page" => "Publishing...",
      "import_dpo_email" => "Importing...",
      "import_dpo_address" => "Importing..."
    }

    by_event = buttons |> Enum.filter(&event/1) |> Enum.group_by(&event/1)

    # Each of them is on the page: a renamed event would otherwise pass by
    # finding nothing to check.
    assert Enum.sort(Map.keys(by_event)) == Enum.sort(Map.keys(expected))

    for {event, label} <- expected, button <- by_event[event] do
      assert button =~ ~s[phx-disable-with={gettext("#{label}")}], "#{event}: #{button}"
    end
  end

  test "every form's submit button does too", %{source: source, buttons: buttons} do
    forms = source |> tags("form") |> Enum.filter(&(&1 =~ "phx-submit"))
    submits = Enum.filter(buttons, &(&1 =~ ~s(type="submit")))

    assert length(forms) == 2
    assert length(submits) == length(forms)

    for button <- submits do
      assert button =~ ~s[phx-disable-with={gettext("Saving...")}], button
    end
  end

  test "the preview's mock buttons and the plain toggles are left alone", %{
    source: source,
    buttons: buttons
  } do
    plain = Enum.reject(buttons, &(event(&1) || &1 =~ ~s(type="submit")))

    # The three buttons of the banner preview.
    assert length(plain) == 3
    refute Enum.any?(plain, &(&1 =~ "phx-disable-with"))

    toggles = source |> tags("input") |> Enum.filter(&event/1)
    assert length(toggles) >= 3
    refute Enum.any?(toggles, &(&1 =~ "phx-disable-with"))
  end

  # The browser client throws "form events require the input to be inside a
  # form" for a phx-change field with no form, and sends nothing. LiveViewTest
  # delivers the event anyway, so the markup is what has to be checked.
  test "every field with phx-change sits in a form", %{source: source} do
    assert [{_, 0}] = fields_outside_forms(~s(<select phx-change="x"><form></form>))
    assert [] = fields_outside_forms(~s(<form><select phx-change="x"></form>))

    assert source =~ "<form"
    assert fields_outside_forms(source) == []
  end

  # After a reconnect the server is back at the primary language. The client
  # sends the choice again only for a form with an id and its own phx-change;
  # without that, Generate would silently write another language's text.
  test "the generation language survives a reconnect", %{source: source} do
    assert [form] =
             source |> tags("form") |> Enum.filter(&(&1 =~ ~s(id="legal-generation-language")))

    assert form =~ ~s(phx-change="select_generation_language")

    [_, rest] = String.split(source, form)
    [body, _] = String.split(rest, "</form>", parts: 2)
    assert body =~ ~s(<select name="language">)
  end

  # The markup from one text up to the next, both of which must be there.
  defp between(source, from, to) do
    assert [_, rest] = String.split(source, from), from
    assert [part, _] = String.split(rest, to, parts: 2), to
    part
  end

  defp fields_outside_forms(source) do
    pattern = ~r{</?form\b|<(?:input|select|textarea)\b[^>]*phx-change[^>]*>}s

    # Each such field with the number of forms open around it.
    {0, fields} =
      source
      |> String.replace(~r/<%!--.*?--%>/s, "")
      |> then(&Regex.scan(pattern, &1))
      |> List.flatten()
      |> Enum.reduce({0, []}, fn
        "<form", {depth, fields} -> {depth + 1, fields}
        "</form", {depth, fields} -> {depth - 1, fields}
        tag, {depth, fields} -> {depth, [{tag, depth} | fields]}
      end)

    Enum.filter(fields, fn {_tag, depth} -> depth == 0 end)
  end

  # None of these gives way on its own: a flex row does not wrap, daisyUI's
  # `label` and `btn` keep their text on one line, too long for a phone.
  test "what is too wide for a phone may wrap", %{source: source, buttons: buttons} do
    notice = between(source, "@publishing_installed and not @publishing_enabled do %>", "<svg")
    assert notice =~ "alert-vertical sm:alert-horizontal"

    company = between(source, "Section 2: Company Information", "<h2")
    assert company =~ ~s(<div class="flex flex-wrap items-center justify-between)
    assert source =~ ~r/<h2 class="[^"]*wrap-anywhere[^"]*">\{gettext\("Company Information"\)/
    actions = between(source, ~s[{gettext("Company Information")}</h2>], "<.link")
    assert actions =~ ~s(<div class="flex flex-wrap)
    assert between(source, "Company info preview", "<.icon") =~ "wrap-anywhere"

    pages = between(source, "Section 4: Page Generation", "<h2")
    assert pages =~ ~s(<div class="flex flex-wrap items-center justify-between)

    assert between(source, "Policy Version Info", "badge") =~ ~s(<div class="flex flex-wrap)
    assert between(source, ~s[{gettext("Preview")}</div>], "<input") =~ "whitespace-normal"

    # Declared by other modules: a storage key or a field name has no space.
    declared = between(source, ~s(phx-click="toggle_collection"), "<p")
    assert declared =~ ~s(<div class="min-w-0 flex-1 wrap-anywhere">)
    # A badge has a fixed height, so a mode that takes two lines leaves it.
    assert declared =~ ~s("badge badge-sm max-sm:h-auto")

    hints = Regex.scan(~r/<label class="([^"]*)">\s*<span class="fieldset-label/, source)
    assert length(hints) == 2
    for [_, class] <- hints, do: assert(class =~ "whitespace-normal", class)
    # The first one names an address, which has no space to break at.
    assert hints |> hd() |> List.last() =~ "wrap-anywhere"

    long = ["generate_all_pages", "Save DPO Contact"]

    for text <- long do
      button =
        Enum.find(buttons, &(event(&1) == text)) ||
          Regex.run(~r/<button\b[^>]*>(?=\s*{gettext\("#{text}"\)})/s, source) |> hd()

      # `btn` neither wraps nor shrinks, and its height is fixed.
      for class <- ~w(max-sm:whitespace-normal max-sm:shrink max-sm:h-auto),
          do: assert(button =~ class, button)
    end
  end

  # Core's `TableFit` hook hides the highest `priority` first, and only what
  # may wrap leaves it room.
  test "the required-pages table gives up Required By before Status", %{source: source} do
    table =
      between(source, ~s(<.table_default id="legal-required-pages-table"), "</.table_default>")

    assert table =~ ~s[<.table_default_header_cell priority={2}>{gettext("Required By")}]
    assert table =~ ~s[<.table_default_header_cell priority={1}>{gettext("Status")}]
    # Packed columns are as narrow as one badge: seven frameworks, seven lines.
    assert table =~ "fit fit_pack={false}>"
    assert table =~ ~s(<div class="flex max-lg:flex-wrap justify-end gap-2">)
  end

  test "the days field has one label a translator can read whole", %{source: source} do
    assert source =~ ~s[{gettext("Ask again after (days)")}]
    # Two halves around an input cannot be reordered in a language that
    # puts the number first.
    refute source =~ ~s[gettext("Ask again after")]
    refute source =~ ~s[gettext("days")]
  end

  # Without Publishing the page says page storage is off; with Publishing
  # installed but disabled it keeps the old warning. Read as source, as above.
  test "the Publishing notices follow @publishing_installed", %{source: source} do
    assert source =~ ~r/if not @publishing_installed do %>\s*<div id="legal-no-page-store"/
    assert source =~ "if @publishing_installed and not @publishing_enabled do"

    live = File.read!(Path.expand("../../../lib/phoenix_kit_legal/web/settings.ex", __DIR__))
    assert live =~ "assign(:publishing_installed, config.publishing_installed)"
  end

  test "the Preview can show the Global Privacy Control line", %{source: source} do
    assert source =~ ~s(phx-click="toggle_preview_gpc")

    assert [preview] =
             Regex.run(~r/<p\s+:if=\{@preview_gpc\}[^>]*>\s*\{([^}]+)\}/s, source,
               capture: :all_but_first
             )

    assert preview =~ "CookieConsent.gpc_notice()"

    socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, preview_gpc: false}}

    assert {:noreply, %{assigns: %{preview_gpc: true}} = on} =
             SettingsLive.handle_event("toggle_preview_gpc", %{}, socket)

    assert {:noreply, %{assigns: %{preview_gpc: false}}} =
             SettingsLive.handle_event("toggle_preview_gpc", %{}, on)
  end

  test "the hide-for-signed-in box is shown in both consent modes", %{source: source} do
    # The setting is on by default and applies in both modes, so a box only
    # notice mode shows leaves a strict site no way to turn it off.
    assert [_, form] = String.split(source, ~s(phx-submit="save_consent_settings"))

    assert [_, after_strict] =
             String.split(form, ~s(<%= if @consent_mode == "strict" do %>), parts: 2)

    # The strict/notice block closes with the notice mode's hidden position.
    assert [by_mode, both_modes] =
             String.split(after_strict, ~r/name="icon_position" value=[^>]*>\s*<% end %>/)

    refute by_mode =~ ~s(name="hide_for_authenticated")
    assert both_modes =~ ~s(name="hide_for_authenticated")
  end

  test "the dead Reset Legal Pages block is gone", %{source: source} do
    refute source =~ "reset_legal_pages"
    refute source =~ "Issues detected with legal pages"
  end
end
