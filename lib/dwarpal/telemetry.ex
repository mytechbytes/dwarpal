defmodule Dwarpal.Telemetry do
  @moduledoc """
  Telemetry events Dwarpal emits (AU-03). Attach with `:telemetry.attach/4`, or
  turn them into metrics with `Telemetry.Metrics`.

  | Event | Measurements | Metadata |
  | --- | --- | --- |
  | `[:dwarpal, :sign_in, :success]` | `count` | `user_id`, `ip` |
  | `[:dwarpal, :sign_in, :failure]` | `count` | `reason` (`:invalid_credentials`, `:locked`, `:rate_limited`), `user_id` (when the email is known), `ip` |
  | `[:dwarpal, :account, :locked]` | `count` | `user_id`, `ip` |
  | `[:dwarpal, :permission, :denied]` | `count` | `permission`, `user_id`, `workspace_id` |
  | `[:dwarpal, :tenant, :resolved]` | `duration` (native units) | `result` (`:ok`, `:redirect`, `:not_found`), `workspace_id` (for `:ok`) |
  | `[:dwarpal, :rate_limit, :exceeded]` | `count` | `action`, `dimension` (`:ip`, `:email`, `:user`, ...) |

  Metadata never holds an email address or a password.
  """

  @doc false
  def execute(path, measurements, metadata),
    do: :telemetry.execute([:dwarpal | path], measurements, metadata)

  @doc false
  def count(path, metadata), do: execute(path, %{count: 1}, metadata)

  @doc false
  def permission_denied(scope, permission) do
    count([:permission, :denied], %{
      permission: permission,
      user_id: scope && scope.user && scope.user.id,
      workspace_id: scope && scope.workspace && scope.workspace.id
    })
  end
end
