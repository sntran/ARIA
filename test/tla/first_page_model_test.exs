defmodule ARIA.TLA.FirstPageModelTest do
  # The model check of `tla/FirstPage.tla`.
  use ARIA.Test.ModelCheckCase, async: true

  test "the design has all its properties" do
    assert_holds(SpecModel.check("FirstPage"))
  end

  test "the design has all its properties with three values and two cuts" do
    limits = [{"Values = 2", "Values = 3"}, {"MaxCuts = 1", "MaxCuts = 2"}]
    assert_holds(SpecModel.check("FirstPage", limits))
  end

  test "an event that the script applies before the last part of the HTML is found" do
    assert_violates(SpecModel.check("FirstPage", bug("no_gate")), "PatchFits")
  end

  test "a script that does not find a part that the network lost is found" do
    assert_violates(SpecModel.check("FirstPage", bug("no_check")), "PatchFits")
  end

  test "a process that uses the version of the script is found" do
    assert_violates(SpecModel.check("FirstPage", bug("told")), "LoadsOnlyAfterCut")
  end

  test "HTML that ends before the last value is found" do
    assert_violates(SpecModel.check("FirstPage", bug("ends_early")), "CompleteWithNoScript")
  end

  test "HTML that stays open after the connection of the script is found" do
    assert_violates(SpecModel.check("FirstPage", bug("stays_open")), "EndsCurrent")
  end
end
