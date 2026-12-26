defmodule PhoenixKit.Modules.Legal.ConsentLogWriteTest do
  @moduledoc """
  The one thing the pure tests cannot show: that a decision reaches
  `phoenix_kit_consent_logs`.

  The rows go to a session-local shadow of the table (`CREATE TEMP TABLE`,
  which Postgres resolves before `public`), inside a transaction that is
  rolled back — so nothing is created in, or written to, any shared schema.
  Its `varchar` widths are read from `ConsentLog.column_widths/0`, like every
  other DDL in this package.
  """

  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test

  alias PhoenixKit.Modules.Legal.Consent
  alias PhoenixKit.Modules.Legal.ConsentLog
  alias PhoenixKit.Modules.Legal.Test.Repo
  alias PhoenixKit.Modules.Legal.Web.ConsentController

  @moduletag :integration

  @secret String.duplicate("s", 64)

  setup do
    previous = Application.get_env(:phoenix_kit, :repo)
    Application.put_env(:phoenix_kit, :repo, Repo)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:phoenix_kit, :repo, previous),
        else: Application.delete_env(:phoenix_kit, :repo)
    end)

    for {key, value} <- [
          {"legal_consent_log_enabled", "true"},
          {"legal_consent_log_ip", "false"},
          {"legal_consent_log_user_agent", "false"},
          {"legal_consent_cookie_days", "180"}
        ],
        do: PhoenixKit.Cache.put(:settings, key, value)

    :ok
  end

  defp in_shadow_table(fun) do
    widths = ConsentLog.column_widths()

    Repo.transaction(fn ->
      Repo.query!("""
      CREATE TEMP TABLE phoenix_kit_consent_logs (
        uuid uuid PRIMARY KEY,
        user_uuid uuid,
        session_id varchar(#{widths.session_id}),
        consent_type varchar(#{widths.consent_type}) NOT NULL,
        consent_given boolean NOT NULL DEFAULT false,
        consent_version varchar(#{widths.consent_version}),
        ip_address varchar(#{widths.ip_address}),
        user_agent_hash varchar(#{widths.user_agent_hash}),
        metadata jsonb DEFAULT '{}',
        inserted_at timestamp(0) NOT NULL,
        updated_at timestamp(0) NOT NULL
      ) ON COMMIT DROP
      """)

      fun.()
      Repo.rollback(:done)
    end)
  end

  defp request(headers \\ []) do
    conn = %{conn(:post, "/phoenix_kit/api/consent") | secret_key_base: @secret}

    Enum.reduce(headers, conn, fn {name, value}, acc -> put_req_header(acc, name, value) end)
  end

  defp rows, do: ConsentLog |> Repo.all() |> Enum.sort_by(& &1.consent_type)
  defp rows_for(user_uuid), do: Enum.filter(rows(), &(&1.user_uuid == user_uuid))
  defp cookie_for(consent), do: [{"cookie", "pk_consent=#{Consent.encode(consent, @secret)}"}]

  test "a decision is one row per category, keyed by the consent ID" do
    in_shadow_table(fn ->
      {:ok, _conn, recorded} =
        Consent.record(request(), %{"analytics" => true, "marketing" => false},
          version: "2026-10-13",
          source: "preferences"
        )

      assert [analytics, marketing, preferences] = rows()

      assert {analytics.consent_type, analytics.consent_given} == {"analytics", true}
      assert {marketing.consent_type, marketing.consent_given} == {"marketing", false}
      assert {preferences.consent_type, preferences.consent_given} == {"preferences", false}

      for row <- [analytics, marketing, preferences] do
        assert row.session_id == recorded.id
        assert row.consent_version == "2026-10-13"
        assert row.metadata == %{"source" => "preferences", "gpc" => false}
        assert row.user_uuid == nil
      end
    end)
  end

  test "with :locale, records the language, the policy language and the template versions" do
    PhoenixKit.Cache.put(:settings, "legal_frameworks", %{"items" => ["gdpr"]})
    PhoenixKit.Cache.put(:settings, "legal_page_templates", %{})

    in_shadow_table(fn ->
      {:ok, _conn, _recorded} =
        Consent.record(request(), %{"analytics" => true}, version: "1.0", locale: "et-EE")

      for row <- rows() do
        assert row.metadata["locale"] == "et-EE"
        assert row.metadata["policy_locale"] == "et"

        assert %{"privacy-policy" => "sha256:" <> _, "cookie-policy" => "sha256:" <> _} =
                 row.metadata["template_versions"]

        assert row.metadata["source"] == "banner"
      end
    end)

    in_shadow_table(fn ->
      {:ok, _conn, _} = Consent.record(request(), %{}, version: "1.0", locale: "de")
      assert Enum.all?(rows(), &(&1.metadata["policy_locale"] == "en"))
    end)
  end

  test "the consent status of nobody is empty, not another visitor's" do
    in_shadow_table(fn ->
      {:ok, _conn, recorded} = Consent.record(request(), %{"analytics" => true}, version: "1.0")

      assert ConsentLog.get_consent_status([]) == %{}
      assert ConsentLog.get_consent_status(user_uuid: nil, session_id: nil) == %{}

      assert %{"analytics" => true, "marketing" => false} =
               ConsentLog.get_consent_status(session_id: recorded.id)
    end)
  end

  test "keeps no address and no User-Agent unless the settings ask" do
    headers = [{"user-agent", "Mozilla/5.0 Test"}, {"sec-gpc", "1"}]

    in_shadow_table(fn ->
      {:ok, _conn, _recorded} = Consent.record(request(headers), %{}, version: "1.0")

      assert [%{ip_address: nil, user_agent_hash: nil, metadata: %{"gpc" => true}} | _] = rows()
    end)

    PhoenixKit.Cache.put(:settings, "legal_consent_log_ip", "true")
    PhoenixKit.Cache.put(:settings, "legal_consent_log_user_agent", "true")

    in_shadow_table(fn ->
      {:ok, _conn, _recorded} = Consent.record(request(headers), %{}, version: "1.0")

      assert [%{ip_address: "127.0.0.1", user_agent_hash: hash} | _] = rows()
      assert hash == ConsentLog.hash_user_agent("Mozilla/5.0 Test")
    end)
  end

  test "records the signed-in user when there is one" do
    user_uuid = UUIDv7.generate()

    in_shadow_table(fn ->
      {:ok, _conn, _recorded} =
        Consent.record(request(), %{}, version: "1.0", user_uuid: user_uuid)

      assert Enum.all?(rows(), &(&1.user_uuid == user_uuid))
    end)
  end

  test "the same decision again is not logged twice, a changed one is" do
    in_shadow_table(fn ->
      {:ok, _conn, first} = Consent.record(request(), %{"analytics" => true}, version: "1.0")
      again = request([{"cookie", "pk_consent=#{Consent.encode(first, @secret)}"}])

      {:ok, _conn, _same} = Consent.record(again, %{"analytics" => true}, version: "1.0")
      assert length(rows()) == 3

      {:ok, _conn, _changed} = Consent.record(again, %{"analytics" => false}, version: "1.0")
      assert length(rows()) == 6
    end)
  end

  test "forgetting logs every category as refused" do
    in_shadow_table(fn ->
      {:ok, _conn, first} = Consent.record(request(), %{"analytics" => true}, version: "1.0")

      request([{"cookie", "pk_consent=#{Consent.encode(first, @secret)}"}])
      |> Consent.forget(source: "preferences")

      assert [granted, withdrawn] = Enum.filter(rows(), &(&1.consent_type == "analytics"))
      assert Enum.sort([granted.consent_given, withdrawn.consent_given]) == [false, true]
    end)
  end

  test "forgetting a decision that granted nothing writes nothing" do
    in_shadow_table(fn ->
      {:ok, _conn, first} = Consent.record(request(), %{}, version: "1.0")
      request([{"cookie", "pk_consent=#{Consent.encode(first, @secret)}"}]) |> Consent.forget()

      assert length(rows()) == 3
    end)
  end

  test "nothing is written while the log is switched off" do
    PhoenixKit.Cache.put(:settings, "legal_consent_log_enabled", "false")

    in_shadow_table(fn ->
      {:ok, conn, _recorded} = Consent.record(request(), %{"analytics" => true}, version: "1.0")

      assert rows() == []
      assert Map.has_key?(conn.resp_cookies, "pk_consent")
    end)
  end

  test "a decision made signed out is logged once more, with the user, after sign-in" do
    user_uuid = UUIDv7.generate()

    in_shadow_table(fn ->
      {:ok, _conn, anonymous} = Consent.record(request(), %{"analytics" => true}, version: "1.0")
      cookie = fn consent -> [{"cookie", "pk_consent=#{Consent.encode(consent, @secret)}"}] end

      assert Enum.map(rows(), & &1.user_uuid) == [nil, nil, nil]

      {:ok, _conn, attributed} =
        Consent.record(request(cookie.(anonymous)), %{"analytics" => true},
          version: "1.0",
          user_uuid: user_uuid
        )

      # Three more rows: the same decision, under the same consent ID, now
      # naming who made it.
      assert length(rows()) == 6
      named = Enum.filter(rows(), &(&1.user_uuid == user_uuid))
      assert length(named) == 3
      assert Enum.all?(named, &(&1.session_id == anonymous.id))

      # Once: the re-issued cookie says it is done.
      for opts <- [[user_uuid: user_uuid], []] do
        {:ok, _conn, _same} =
          Consent.record(
            request(cookie.(attributed)),
            %{"analytics" => true},
            [version: "1.0"] ++ opts
          )
      end

      assert length(rows()) == 6
    end)
  end

  describe "a shared browser (account B signs in where A decided)" do
    test "GET says B is not named; a sync logs B once, as a sync" do
      a = UUIDv7.generate()
      b = UUIDv7.generate()

      in_shadow_table(fn ->
        {:ok, _conn, decided} =
          Consent.record(request(), %{"analytics" => true}, version: "1.0", user_uuid: a)

        assert decided.with_user
        assert Consent.attributed?(decided, a)
        refute Consent.attributed?(decided, b)

        assert %{attributed: false} = ConsentController.show_body(request(), decided, b)
        assert %{attributed: true} = ConsentController.show_body(request(), decided, a)
        refute Map.has_key?(ConsentController.show_body(request(), decided, nil), :attributed)

        # The banner script hands the stored decision over.
        {:ok, _conn, _} =
          Consent.record(request(cookie_for(decided)), %{"analytics" => true},
            version: "1.0",
            user_uuid: b,
            source: "sync"
          )

        named = rows_for(b)
        assert length(named) == 3
        assert Enum.all?(named, &(&1.session_id == decided.id))
        assert Enum.all?(named, &(&1.metadata["source"] == "sync"))
        assert Enum.find(named, &(&1.consent_type == "analytics")).consent_given
        assert Consent.attributed?(decided, b)

        # Once: the next session's sync finds B named and writes nothing.
        {:ok, _conn, _} =
          Consent.record(request(cookie_for(decided)), %{"analytics" => true},
            version: "1.0",
            user_uuid: b,
            source: "sync"
          )

        assert length(rows_for(b)) == 3
        assert length(rows()) == 6
      end)
    end

    test "the latest entries count: an older match does not hide a later change" do
      b = UUIDv7.generate()

      in_shadow_table(fn ->
        # B granted analytics, then withdrew under policy 1.0 ...
        {:ok, _conn, granted} =
          Consent.record(request(), %{"analytics" => true}, version: "1.0", user_uuid: b)

        {:ok, _conn, refused} =
          Consent.record(request(cookie_for(granted)), %{}, version: "1.0", user_uuid: b)

        # ... then someone else granted it again on this browser, signed out.
        {:ok, _conn, regranted} =
          Consent.record(request(cookie_for(refused)), %{"analytics" => true}, version: "1.0")

        assert regranted.id == granted.id
        count = length(rows())

        # B's own refusal stands against a sync: nothing is logged in B's name.
        assert Consent.attributed?(regranted, b)

        {:ok, _conn, _} =
          Consent.record(request(cookie_for(regranted)), %{"analytics" => true},
            version: "1.0",
            user_uuid: b,
            source: "sync"
          )

        assert length(rows()) == count

        # B choosing it again on the banner is B's decision, and is logged.
        {:ok, _conn, _} =
          Consent.record(request(cookie_for(regranted)), %{"analytics" => true},
            version: "1.0",
            user_uuid: b,
            source: "banner"
          )

        assert length(rows()) == count + 3

        assert 2 ==
                 Enum.count(
                   rows_for(b),
                   &(&1.consent_type == "analytics" and &1.consent_given and
                       &1.metadata["source"] == "banner")
                 )
      end)
    end

    test "with the log off, GET reports nothing to hand over" do
      PhoenixKit.Cache.put(:settings, "legal_consent_log_enabled", "false")

      in_shadow_table(fn ->
        {:ok, _conn, decided} = Consent.record(request(), %{"analytics" => true}, version: "1.0")
        assert Consent.attributed?(decided, UUIDv7.generate())
      end)
    end
  end

  test "a rejected entry is logged by field and message, never with what it holds" do
    PhoenixKit.Cache.put(:settings, "legal_consent_log_ip", "true")
    user_uuid = UUIDv7.generate()

    # A version longer than its column: every entry is rejected by the
    # changeset, before any table is touched.
    {result, log} =
      ExUnit.CaptureLog.with_log(fn ->
        Consent.record(request(), %{"analytics" => true},
          version: String.duplicate("9", 40),
          user_uuid: user_uuid
        )
      end)

    # The visitor's choice is honoured all the same.
    assert {:ok, conn, _recorded} = result
    assert Map.has_key?(conn.resp_cookies, "pk_consent")

    assert log =~ "consent decision was not logged: consent_version should be at most"

    for held <- ["127.0.0.1", user_uuid, "Ecto.Changeset", "ip_address", "999999"],
        do: refute(log =~ held)
  end
end
