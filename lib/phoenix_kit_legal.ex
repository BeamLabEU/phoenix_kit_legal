defmodule PhoenixKitLegal do
  @moduledoc """
  Legal compliance module for PhoenixKit.

  Provides GDPR/CCPA compliant legal page generation, cookie consent management,
  and consent logging.

  ## Features

  - Multi-framework compliance (GDPR, CCPA, LGPD, PIPEDA, etc.)
  - Cookie consent widget with Google Consent Mode v2
  - Legal page generation via Publishing module
  - Consent logging for audit trail

  ## Dependencies

  - `phoenix_kit` `>= 3.13.0 and < 4.0.0` — core owns the `/api/consent-config`
    endpoint this package used to serve (see AGENTS.md, "Feature notes")
  - `phoenix_kit_publishing` (required; page storage and public page
    rendering, reached only through `PhoenixKit.Modules.Legal.PageStore`)
  """

  @version Mix.Project.config()[:version]

  def version, do: @version
end
