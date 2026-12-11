defmodule Dwarpal do
  @moduledoc """
  Dwarpal gives a Phoenix app sign-in, workspaces (tenants), roles and
  data isolation.

  Dwarpal owns who the user is, which workspace they are in and what they
  may do. Business data and rules stay in the host app.

  Behaviour is set through `config :dwarpal` and validated at boot; see
  `Dwarpal.Config`.
  """
end
