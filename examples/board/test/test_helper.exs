# The tests in a browser need a browser: `BROWSER=chrome mix test --only browser`.
excluded = if ARIA.Test.Browser.kind(), do: [], else: [:browser]
ExUnit.start(exclude: excluded)
