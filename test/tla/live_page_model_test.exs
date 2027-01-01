defmodule ARIA.TLA.LivePageModelTest do
  # The model check of `tla/LivePage.tla`.
  use ARIA.Test.ModelCheckCase, async: true

  test "the design has all its properties" do
    assert_holds(SpecModel.check("LivePage"))
  end

  test "a page that reads the data before it joins the channel is found" do
    assert_violates(SpecModel.check("LivePage", bug("join_late")), "RestIsCurrent")
  end

  test "a page that does not use the version of the browser is found" do
    assert_violates(SpecModel.check("LivePage", bug("no_version")), "RestIsCurrent")
  end

  test "a connection with the first URL is found" do
    assert_violates(SpecModel.check("LivePage", bug("first_url")), "RestIsCurrent")
  end

  test "a page that forgets a change for a slow browser is found" do
    assert_violates(SpecModel.check("LivePage", bug("forgets")), "RestIsCurrent")
  end

  test "requests in a different sequence are found" do
    assert_violates(SpecModel.check("LivePage", bug("any_sequence")), "RestIsCurrent")
  end

  test "a page that sends a change that the stream did not ask for is found" do
    assert_violates(SpecModel.check("LivePage", bug("not_asked")), "OneChunk")
  end

  test "a browser that sends a failed click again is found" do
    assert_violates(SpecModel.check("LivePage", bug("always_again")), "AtMostOnce")
  end
end
