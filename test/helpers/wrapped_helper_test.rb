require "test_helper"

class WrappedHelperTest < ActionView::TestCase
  test "names shrink to fit their box, short ones stay big" do
    assert_equal 17, size(wr_fit("Duke?", width: 66, height: 22, max: 17))
    long = size(wr_fit("Sir Barksalot Von Fluffington The Third?", width: 66, height: 22, max: 17))
    assert_includes 3...10, long
    assert_operator size(wr_fit("Llanfairpwllgwyngyllgogerychwyrndrobwll", width: 66, height: 22, max: 17)), :<, 4
  end

  test "a busy year's numbers shrink to fit their stamp" do
    assert_equal 9, size(wr_fit_number(497, width: 25, max: 9))
    assert_operator size(wr_fit_number(12_072, width: 25, max: 9)), :<, 8
    assert_operator size(wr_fit_number(120_720, width: 25, max: 9)), :<, 7
  end

  private
    def size(style) = style[/\* ([\d.]+)\)/, 1].to_f
end
