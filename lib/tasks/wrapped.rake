namespace :wrapped do
  desc "Development: forget who has watched their Wrapped, so it pops up again"
  task reset: :environment do
    abort "Only in development." unless Rails.env.development?

    puts "Forgot #{WrappedView.delete_all} views."
  end
end
