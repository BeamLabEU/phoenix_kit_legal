defmodule PhoenixKit.Modules.Legal.SettingsReadsTest do
  @moduledoc """
  What Legal reads back from its settings, for stored values the admin page
  never wrote: core's seeds, a module switched off, frameworks without a
  Cookie Policy, and page timestamps in an order `Enum.max/1` gets wrong.

  The values are put straight into the settings cache, which every reader
  here consults first.
  """

  use ExUnit.Case, async: false

  alias PhoenixKit.Modules.Legal

  @keys ~w(legal_enabled legal_consent_widget_enabled legal_cookie_banner_position
           legal_frameworks legal_consent_mode company_info legal_company_info)

  setup do
    on_exit(fn -> PhoenixKit.Cache.invalidate_now(:settings, @keys) end)
  end

  defp put(key, value), do: PhoenixKit.Cache.put(:settings, key, value)

  describe "get_auto_policy_version/1" do
    test "takes the latest date, not the one with the highest day" do
      pages = [
        %{slug: "cookie-policy", updated_at: ~U[2026-01-28 10:00:00Z]},
        %{slug: "privacy-policy", updated_at: ~U[2026-02-03 09:00:00Z]}
      ]

      assert Legal.get_auto_policy_version(pages) == "2026-02-03"
      assert Legal.get_auto_policy_version(Enum.reverse(pages)) == "2026-02-03"
    end

    test "compares naive and string timestamps chronologically too" do
      pages = [
        %{slug: "cookie-policy", updated_at: ~N[2025-12-31 23:00:00]},
        %{slug: "privacy-policy", updated_at: "2026-01-02T08:00:00Z"},
        %{slug: "terms-of-service", updated_at: ~U[2027-01-01 00:00:00Z]}
      ]

      assert Legal.get_auto_policy_version(pages) == "2026-01-02"
    end
  end

  test "a stored icon position outside the four corners reads as the default" do
    # Core seeds "bottom", which update_icon_position/2 refuses; posting it
    # back made every save of the consent form fail.
    put("legal_cookie_banner_position", "bottom")
    assert Legal.get_cookie_banner_position() == "bottom-right"

    put("legal_cookie_banner_position", "top-left")
    assert Legal.get_cookie_banner_position() == "top-left"
  end

  test "the widget is off while the Legal module is disabled" do
    put("legal_consent_widget_enabled", "true")

    put("legal_enabled", "false")
    refute Legal.consent_widget_enabled?()

    put("legal_enabled", "true")
    assert Legal.consent_widget_enabled?()
  end

  test "the legacy company info, seeded as {}, still carries every field" do
    put("company_info", nil)
    put("legal_company_info", %{})

    info = Legal.get_company_info()
    assert info["name"] == ""
    assert info["country"] == ""
  end

  describe "get_unpublished_required_pages/1" do
    test "asks for the selected frameworks' pages, not always the Cookie Policy" do
      put("legal_frameworks", %{"items" => ["ccpa"]})

      pages = [%{slug: "privacy-policy", status: "published"}]
      assert Legal.get_unpublished_required_pages(pages) == ["do-not-sell"]
    end

    test "falls back to the Privacy Policy when no framework is selected" do
      put("legal_frameworks", %{"items" => []})

      assert Legal.get_unpublished_required_pages([]) == ["privacy-policy"]
    end
  end
end
