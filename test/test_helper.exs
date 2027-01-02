# The tests in a browser need a browser: `BROWSER=chrome mix test --only browser`.
excluded = if ARIA.Test.Browser.kind(), do: [], else: [:browser]
ExUnit.start(assert_receive_timeout: 5000, exclude: excluded)
