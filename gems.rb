source "https://rubygems.org"

gemspec

group :maintenance, optional: true do
  gem "bake-gem"
  gem "bake-modernize"
end

group :development, :test do
  gem 'rake-compiler', '~> 1.0'
  gem 'rdoc', '>= 3.6.0'
  gem 'rspec', '>= 2.13.0'
  gem 'ruby_memcheck', '~> 3.0' if RUBY_PLATFORM.include?('linux')
end
