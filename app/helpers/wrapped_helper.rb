# Whereabouts Wrapped (WrappedController): who a page is talking about, and
# the paper things on it.
module WrappedHelper
  # "You" on your own, their first name on someone else's.
  def wr_who = @mine ? "You" : @story.first_name
  def wr_whose = @mine ? "Your" : "#{@story.first_name}'s"

  # Someone's first name in a sentence about the person whose page it is.
  def wr_name(user)
    user == current_user ? "you" : Wrapped::Story.first_name(user)
  end

  def wr_count(number) = number_with_delimiter(number)

  # A number that counts up as its page opens (wrapped_controller.js).
  def wr_number(number, **options)
    tag.span(wr_count(number), data: { count: number }, **options)
  end

  def wr_times(number) = number == 1 ? "once" : "#{wr_count(number)} times"

  def wr_dates(wrapped)
    "#{wrapped.first_day.strftime('%b %-d')} to #{wrapped.last_day.strftime('%b %-d, %Y')}"
  end

  def wr_face(user, **options)
    tag.span(avatar_content(user, eager: true), class: class_names("wr-face", options[:class]), aria: { hidden: true },
             style: "--user-color: #{user.color}; --user-fg: #{contrast_color(user.color)}")
  end

  # Type sized to fit `width` (in --u, hundredths of the page) whatever the
  # name: the longest word decides, up to `max`.
  def wr_fit(text, width:, max:)
    longest = text.split(/\s+/).map(&:length).max.to_i.clamp(1, 60)
    "font-size: calc(var(--u) * #{[ max, width / (longest * 0.66) ].min.round(2)})"
  end

  # "level with Mandi" / "12 behind Blake" / "303 ahead of Blake".
  def wr_rivalry(metric)
    user, gap = @story.rival(metric)
    return unless user

    if gap.zero? then "level with #{wr_name(user)}"
    elsif gap.positive? then "#{wr_count(gap)} behind #{wr_name(user)}"
    else "#{wr_count(-gap)} ahead of #{wr_name(user)}"
    end
  end

  WR_SIGNS = {
    "free" => [ "Free to call", :phone ],
    "text" => [ "Text only", :message ],
    "busy" => [ "Do not disturb", :bell_off ]
  }.freeze
end
