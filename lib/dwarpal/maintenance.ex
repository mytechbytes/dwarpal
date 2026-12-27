defmodule Dwarpal.Maintenance do
  @moduledoc """
  The daily housekeeping (JB-01): purges accounts and workspaces whose grace
  period has passed, checks verified domains still hold their DNS record, retries file deletions, prunes the audit log and deletes
  expired tokens and sessions.

  Dwarpal does not run it until you schedule it, in one of two ways:

    * with Oban, add `Dwarpal.Maintenance.Worker` to the cron plugin;
    * without Oban, add `Dwarpal.Maintenance.Scheduler` to your supervision
      tree.

  Audit events are kept until `maintenance: [audit_retention_days: n]` is set.
  """

  import Ecto.Query

  require Logger

  alias Dwarpal.Accounts.{ApiToken, UserToken}
  alias Dwarpal.{Accounts, Audit, Files, Notifications, ServiceToken, Tenancy, Tenant, Workspaces}
  alias Dwarpal.Workspaces.Domains

  @type result :: %{atom() => {:ok, term()} | {:error, String.t()}}

  defp repo, do: Dwarpal.Config.get(:repo)

  @doc """
  Runs every step and returns each one's count or error (JB-02). A step that
  fails is logged and does not stop the others.
  """
  @spec run() :: result()
  def run, do: Map.new(steps(), fn {name, fun} -> {name, step(name, fun)} end)

  defp steps do
    workspaces? = Tenancy.workspaces?(Dwarpal.Config.get(:tenancy))

    [
      accounts: &purge_accounts/0,
      workspaces: workspaces? && (&purge_workspaces/0),
      plan_notices: workspaces? && (&Dwarpal.Plans.send_expiry_notices/0),
      files: workspaces? && (&Files.purge_cleanups/0),
      domain_checks: workspaces? && domains_in_use?() && (&Domains.recheck_verified/0),
      audit_log: retention(:audit_retention_days) && (&prune_audit/0),
      api_tokens: &delete_expired_api_tokens/0,
      service_tokens: &delete_expired_service_tokens/0,
      sessions: &delete_expired_user_tokens/0,
      usage: &Dwarpal.Usage.prune/0,
      webhooks: workspaces? && Dwarpal.Webhooks.enabled?() && (&prune_webhooks/0),
      notifications: notification_retention() && (&prune_notifications/0)
    ]
    |> Enum.filter(fn {_name, fun} -> fun end)
  end

  defp domains_in_use?, do: Domains.enabled?() or Dwarpal.Sso.enabled?()

  defp step(name, fun) do
    {:ok, fun.()}
  rescue
    error -> failed(name, Exception.message(error))
  catch
    kind, reason -> failed(name, "#{kind}: #{inspect(reason)}")
  end

  defp failed(name, message) do
    Logger.error("Dwarpal maintenance: #{name} failed: #{message}")
    {:error, message}
  end

  defp retention(key), do: Dwarpal.Config.get([:maintenance, key])

  defp notification_retention,
    do: Notifications.enabled?() && Dwarpal.Config.get([:notifications, :retention_days])

  defp prune_notifications, do: Notifications.prune(notification_retention())

  defp purge_accounts do
    {purged, failed} = Accounts.purge_due_account_deletions()
    %{purged: purged, failed: failed}
  end

  defp purge_workspaces do
    {purged, failed} = Workspaces.purge_due_workspaces()
    %{purged: purged, failed: failed}
  end

  defp prune_audit, do: Audit.prune(retention(:audit_retention_days))

  defp prune_webhooks,
    do: Dwarpal.Webhooks.prune(Dwarpal.Config.get([:webhooks, :retention_days]))

  defp delete_expired_api_tokens, do: delete(expired(ApiToken))
  defp delete_expired_service_tokens, do: delete(expired(ServiceToken))

  defp expired(schema) do
    now = DateTime.utc_now()
    from t in schema, where: not is_nil(t.expires_at) and t.expires_at <= ^now
  end

  # Sessions and emailed links past the lifetime that is checked when they are
  # used. Contexts Dwarpal does not know are left alone.
  defp delete_expired_user_tokens do
    session = Dwarpal.Config.get([:session, :ttl_days])
    remember = Dwarpal.Config.get([:session, :remember_me_days])
    magic = Dwarpal.Config.get([:sign_in, :magic_link, :ttl_minutes])
    confirm = Dwarpal.Config.get([:tokens, :confirm_ttl_days])
    reset = Dwarpal.Config.get([:tokens, :reset_password_ttl_hours])
    change = Dwarpal.Config.get([:tokens, :change_email_ttl_days])
    # A used passkey token is remembered at least as long as it could be replayed.
    passkey = max(Dwarpal.Config.get([:tokens, :passkey_login_ttl_seconds]), 300)

    delete(
      from t in UserToken,
        where:
          (t.context == "session" and not t.remember_me and t.inserted_at <= ago(^session, "day")) or
            (t.context == "session" and t.remember_me and t.inserted_at <= ago(^remember, "day")) or
            (t.context == "reauth" and t.inserted_at <= ago(15, "minute")) or
            (t.context == "passkey_used" and t.inserted_at <= ago(^passkey, "second")) or
            (t.context == "magic_link" and t.inserted_at <= ago(^magic, "minute")) or
            (t.context == "confirm" and t.inserted_at <= ago(^confirm, "day")) or
            (t.context == "reset_password" and t.inserted_at <= ago(^reset, "hour")) or
            (like(t.context, "change:%") and t.inserted_at <= ago(^change, "day"))
    )
  end

  defp delete(query) do
    {count, _} = Tenant.system(fn -> repo().delete_all(query) end)
    count
  end
end
