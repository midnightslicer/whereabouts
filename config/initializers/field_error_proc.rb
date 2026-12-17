# A field that failed validation gets aria-invalid="true" on the field
# itself, instead of Rails' default <div class="field_with_errors"> wrapper
# (which breaks layouts and tells a screen reader nothing). The CSS styles
# [aria-invalid="true"]; labels pass through unchanged.
#
# html_tag is the helper's own output, so attribute values are escaped and
# a ">" only ever closes a tag: rewriting the opening tags is safe. A
# check_box comes with its hidden "0" input, which is left alone.
ActionView::Base.field_error_proc = proc do |html_tag, _instance|
  html_tag.to_s.gsub(/<(input|select|textarea)\b[^>]*>/) do |tag|
    if tag.match?(/\stype="hidden"/) || tag.match?(/\saria-invalid=/)
      tag
    else
      tag.sub(/\A<(input|select|textarea)\b/, '\0 aria-invalid="true"')
    end
  end.html_safe
end
