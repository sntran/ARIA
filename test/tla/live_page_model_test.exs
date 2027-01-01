defmodule ARIA.TLA.LivePageModelTest do
  # The model check of `tla/LivePage.tla`.
  use ARIA.Test.ModelCheckCase, async: true

  # One link, and one lost connection.
  @link [{"MaxWrites = 1", "MaxWrites = 0"}, {"MaxClicks = 1", "MaxClicks = 0"}]

  test "the design has all its properties" do
    assert_holds(SpecModel.check("LivePage"))
  end

  test "the design has all its properties with two links and two faults" do
    limits = [
      {"MaxWrites = 1", "MaxWrites = 0"},
      {"MaxUrl = 1", "MaxUrl = 2"},
      {"MaxStops = 1", "MaxStops = 2"}
    ]

    assert_holds(SpecModel.check("LivePage", limits))
  end

  test "a page that reads the data before it joins the channel is found" do
    assert_violates(SpecModel.check("LivePage", bug("join_late")), "RestIsCurrent")
  end

  test "a page that does not use the version of the browser is found" do
    assert_violates(SpecModel.check("LivePage", [bug("no_version") | @link]), "RestIsCurrent")
  end

  test "a new process with the first URL is found" do
    assert_violates(SpecModel.check("LivePage", [bug("first_url") | @link]), "RestIsCurrent")
  end

  test "a page that forgets a change for a slow browser is found" do
    assert_violates(SpecModel.check("LivePage", bug("forgets")), "RestIsCurrent")
  end

  test "requests in a different sequence are found" do
    limits = [bug("any_sequence"), {"MaxUrl = 1", "MaxUrl = 2"} | @link]
    assert_violates(SpecModel.check("LivePage", limits), "RestIsCurrent")
  end

  test "a page that sends a change that the stream did not ask for is found" do
    assert_violates(SpecModel.check("LivePage", bug("not_asked")), "OneChunk")
  end

  test "a browser that sends a failed click again is found" do
    assert_violates(SpecModel.check("LivePage", bug("always_again")), "AtMostOnce")
  end

  test "a page that takes the end of an old stream as the end of its stream is found" do
    assert_violates(SpecModel.check("LivePage", [bug("old_end") | @link]), "EndsCurrent")
  end

  test "a page with no stream that does not stop is found" do
    assert_violates(SpecModel.check("LivePage", [bug("stays") | @link]), "EndsStopped")
  end

  test "a browser that closes the page before its click comes is found" do
    assert_violates(SpecModel.check("LivePage", bug("close_early")), "CloseIsLast")
  end
end
