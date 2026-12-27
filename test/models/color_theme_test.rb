require "test_helper"

class ColorThemeTest < ActiveSupport::TestCase
  test "every palette color gives an accent that reads on both themes" do
    (User::PALETTE + %w[#ffffff #000000 #ffff00 #00ff00 #808080]).each do |color|
      theme = ColorTheme.for(color)
      light = theme.light
      dark = theme.dark

      assert_operator ColorTheme.contrast(light["--accent"], light["--bg"]), :>=, 4.5, "#{color} light accent on the page"
      assert_operator ColorTheme.contrast(light["--accent"], light["--accent-fg"]), :>=, 4.5, "#{color} button text"
      assert_operator ColorTheme.contrast(dark["--accent"], dark["--surface"]), :>=, 4.5, "#{color} dark accent on a card"
      assert_operator ColorTheme.contrast(dark["--accent"], dark["--accent-fg"]), :>=, 4.5, "#{color} dark button text"
    end
  end

  test "the accent keeps the person's hue" do
    hue = ->(hex) { ColorTheme::Oklch.from_hex(hex.delete("#"))[2] }
    %w[#ec4899 #22c55e #3b82f6 #f97316].each do |color|
      theme = ColorTheme.for(color)
      [ theme.light["--accent"], theme.dark["--accent"] ].each do |accent|
        drift = (hue.(accent) - hue.(color)).abs
        assert_operator [ drift, 360 - drift ].min, :<, 6, "#{color} -> #{accent}"
      end
    end
  end

  test "neutrals stay neutral: a faint tint, not a color" do
    theme = ColorTheme.for("#ef4444")
    _, chroma, = ColorTheme::Oklch.from_hex(theme.light["--bg"].delete("#"))
    assert_operator chroma, :<, 0.02
  end

  test "anything that isn't a hex color gives no theme" do
    assert_nil ColorTheme.for(nil)
    assert_nil ColorTheme.for("red")
    assert_nil ColorTheme.for("#12345")
    assert_nil ColorTheme.for("#123456;}body{display:none")
  end

  test "hex round trip" do
    %w[#6366f1 #0f766e #a8a29e #ffffff #000000].each do |color|
      assert_equal color, ColorTheme::Oklch.to_hex(*ColorTheme::Oklch.from_hex(color.delete("#")))
    end
  end
end
