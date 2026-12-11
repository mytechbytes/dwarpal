defmodule Dwarpal.CaptchaTest do
  # Changes the global config.
  use Dwarpal.DataCase, async: false

  import Dwarpal.ConfigHelpers
  import Dwarpal.TestHelpers

  alias Dwarpal.{Accounts, Captcha}

  # Passes only for the token "human"; records what it was asked.
  defmodule Always do
    @behaviour Dwarpal.Captcha

    @impl true
    def verify(token, context) do
      send(self(), {:verify, token, context})
      if token == "human", do: :ok, else: {:error, :bad}
    end
  end

  # Wanted only after a failure.
  defmodule AfterFailures do
    @behaviour Dwarpal.Captcha

    @impl true
    def verify(token, _context), do: if(token == "human", do: :ok, else: {:error, :bad})

    @impl true
    def required?(%{action: :sign_in, user: %{failed_attempts: n}}), do: n >= 1
    def required?(%{action: :sign_in}), do: false
    def required?(_context), do: true
  end

  describe "without a module" do
    test "nothing is checked" do
      assert Captcha.configured() == nil
      assert Captcha.check(:sign_in, nil, %{}) == :ok
    end

    test "sign-in needs no token" do
      user = confirmed_user_fixture()
      assert {:ok, _} = Accounts.authenticate(user.email, valid_user_password())
    end
  end

  describe "token/1" do
    test "reads the configured parameter" do
      assert Captcha.token(%{"captcha_token" => "abc"}) == "abc"
      assert Captcha.token(%{"captcha_token" => ""}) == nil
      assert Captcha.token(%{"captcha_token" => 5}) == nil
      assert Captcha.token(%{}) == nil

      put_config(captcha: [param: "cf-turnstile-response"])
      assert Captcha.token(%{"cf-turnstile-response" => "t"}) == "t"
      assert Captcha.token(%{"captcha_token" => "abc"}) == nil
    end
  end

  describe "with a module" do
    setup do
      put_config(captcha: [module: Always])
    end

    test "check/3 passes or fails by what the module says, and tells it the context" do
      assert Captcha.check(:sign_in, "human", %{ip: "1.2.3.4", email: "a@b.c"}) == :ok

      assert_received {:verify, "human",
                       %{action: :sign_in, ip: "1.2.3.4", email: "a@b.c", user: nil}}

      assert Captcha.check(:sign_in, "robot", %{}) == {:error, :captcha}
      assert Captcha.check(:sign_in, nil, %{}) == {:error, :captcha}
    end

    test "sign-in needs the answer, and a failed check is not a failed password" do
      user = confirmed_user_fixture()

      assert {:error, :captcha} = Accounts.authenticate(user.email, valid_user_password())

      assert {:error, :captcha} =
               Accounts.authenticate(user.email, "wrong password", captcha: "x")

      assert Accounts.get_user!(user.id).failed_attempts == 0

      assert {:ok, _} = Accounts.authenticate(user.email, valid_user_password(), captcha: "human")
    end

    test "the sign-in link and the reset link need it too" do
      user = confirmed_user_fixture()
      url = &"[TOKEN]#{&1}"

      assert {:error, :captcha} = Accounts.request_login_link(user.email, url)
      assert {:error, :captcha} = Accounts.request_password_reset(user.email, url)
      refute_received {:email, _}

      assert :ok = Accounts.request_login_link(user.email, url, captcha: "human")
      assert_received {:email, %{to: [{_, to}]}}
      assert to == user.email
      assert :ok = Accounts.request_password_reset(user.email, url, captcha: "human")
    end

    test "sign-up needs it" do
      attrs = valid_user_attributes()
      assert {:error, :captcha} = Accounts.sign_up(attrs, &"[TOKEN]#{&1}")
      assert Accounts.get_user_by_email(attrs.email) == nil
      assert {:ok, _} = Accounts.sign_up(attrs, &"[TOKEN]#{&1}", captcha: "human")
    end

    test "actions left out are not checked" do
      put_config(captcha: [module: Always, actions: [:sign_in]])
      user = confirmed_user_fixture()

      assert :ok = Accounts.request_login_link(user.email, &"[TOKEN]#{&1}")
      assert {:error, :captcha} = Accounts.authenticate(user.email, valid_user_password())
    end

    test "the rate limit is checked before the captcha is" do
      put_config(rate_limits: [magic_link: {1, :minute}])
      user = confirmed_user_fixture()
      url = &"[TOKEN]#{&1}"

      assert :ok = Accounts.request_login_link(user.email, url, captcha: "human")
      assert {:error, {:rate_limited, _}} = Accounts.request_login_link(user.email, url)
    end
  end

  describe "a module that is not loaded yet" do
    # In dev and tests a module is loaded when first used, so `required?/1` must
    # be looked for after loading it, not before.
    test "still has its required?/1 asked" do
      name = Module.concat(__MODULE__, "NotLoaded#{System.unique_integer([:positive])}")

      [{module, binary}] =
        Code.compile_string("""
        defmodule #{inspect(name)} do
          @behaviour Dwarpal.Captcha
          def verify(_token, _context), do: {:error, :bad}
          def required?(_context), do: false
        end
        """)

      dir = Path.join(System.tmp_dir!(), "dwarpal_captcha_#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "#{module}.beam"), binary)
      Code.prepend_path(dir)

      :code.purge(module)
      :code.delete(module)
      :code.purge(module)
      refute :code.is_loaded(module)

      on_exit(fn ->
        Code.delete_path(dir)
        File.rm_rf!(dir)
      end)

      put_config(captcha: [module: module])

      assert Captcha.check(:sign_in, nil, %{}) == :ok
    end
  end

  describe "required?/1" do
    setup do
      put_config(captcha: [module: AfterFailures])
    end

    test "can ask only after failures" do
      user = confirmed_user_fixture()

      assert {:ok, _} = Accounts.authenticate(user.email, valid_user_password())
      assert {:error, :invalid_credentials} = Accounts.authenticate(user.email, "wrong password")
      assert {:error, :captcha} = Accounts.authenticate(user.email, valid_user_password())

      assert {:ok, _} = Accounts.authenticate(user.email, valid_user_password(), captcha: "human")
    end
  end
end
