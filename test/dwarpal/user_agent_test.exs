defmodule Dwarpal.UserAgentTest do
  use ExUnit.Case, async: true

  alias Dwarpal.UserAgent

  @chrome_mac "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
  @safari_ios "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
  @edge_win "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36 Edg/126.0.0.0"
  @firefox_linux "Mozilla/5.0 (X11; Linux x86_64; rv:127.0) Gecko/20100101 Firefox/127.0"

  test "names common browsers and systems" do
    assert UserAgent.summary(@chrome_mac) == "Chrome on macOS"
    assert UserAgent.summary(@safari_ios) == "Safari on iOS"
    assert UserAgent.summary(@edge_win) == "Edge on Windows"
    assert UserAgent.summary(@firefox_linux) == "Firefox on Linux"
  end

  test "names just the part it recognises" do
    assert UserAgent.summary("curl/8.0 (Android)") == "Android"
    assert UserAgent.summary("Firefox/127.0") == "Firefox"
  end

  test "is nil when nothing is recognised" do
    assert UserAgent.summary(nil) == nil
    assert UserAgent.summary("curl/8.0") == nil
  end
end
