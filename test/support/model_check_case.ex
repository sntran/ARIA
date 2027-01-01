defmodule ARIA.Test.ModelCheckCase do
  @moduledoc false
  # The model check of the TLA+ specifications in `tla/`. The checker is
  # `Accord.TLA.Checker`, in Elixir.
  #
  # Each specification has the constant `Bug`. The value "none" is the
  # design. Each other value removes one rule of the design, and a test makes
  # sure that a property finds it. Thus a property that cannot fail is found.
  #
  # A model check does not use the code of the library. The tag `:model_check`
  # selects the checks: `mix test --only model_check`.
  use ExUnit.CaseTemplate

  import ExUnit.Assertions

  using do
    quote do
      @moduletag :model_check
      @moduletag timeout: 300_000

      import ARIA.Test.ModelCheckCase
      alias ARIA.Test.SpecModel
    end
  end

  # The replacement of the constant `Bug` that removes one rule.
  def bug(name), do: {~s(Bug = "none"), ~s(Bug = "#{name}")}

  def assert_holds(result) do
    assert {:ok, %{distinct_states: states, warnings: []}} = result
    assert states > 1
  end

  def assert_violates(result, property) do
    assert {:error, %{property: ^property, trace: [_ | _]}, _stats} = result
  end
end
