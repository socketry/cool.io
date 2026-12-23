# frozen_string_literal: true

require_relative "lib/cool.io/version"

Gem::Specification.new do |spec|
  spec.name = "cool.io"
  spec.version = Coolio::VERSION
  spec.authors = ["Tony Arcieri", "Masahiro Nakagawa"]
  spec.email = ["tony.arcieri@gmail.com", "repeatedly@gmail.com"]

  spec.summary = "A cool framework for doing high performance I/O in Ruby"
  spec.description = "Cool.io provides a high performance event framework for Ruby which uses the libev C library"
  spec.homepage = "https://github.com/socketry/cool.io"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"

  spec.metadata = {
    "bug_tracker_uri" => "https://github.com/socketry/cool.io/issues",
    "changelog_uri" => "https://github.com/socketry/cool.io/blob/main/CHANGES.md",
    "source_code_uri" => "https://github.com/socketry/cool.io.git",
    "rubygems_mfa_required" => "true",
  }

  spec.files = IO.popen(%w[git ls-files -z -- ext lib *.md LICENSE], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true)
  end
  spec.require_paths = ["lib"]
  spec.extensions = ["ext/cool.io/extconf.rb"]
end
