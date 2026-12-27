require File.expand_path('../spec_helper', __FILE__)
require 'open3'
require 'rbconfig'

describe "GC compaction" do
  # A stale reference can crash Ruby, so each example runs in a child process.
  def run_in_child(script)
    skip "GC compaction not available" unless GC.respond_to?(:verify_compaction_references)

    setup = <<~'RUBY'
      require 'cool.io'

      COUNT = 40 # more than the initial size of the event buffer
      LOOP = Cool.io::Loop.new
      FIRED = []

      # Moves every object that is not pinned.
      def compact
        GC.verify_compaction_references(expand_heap: true, toward: :empty)
      end

      # Attaches from a fiber, so that no reference to a watcher is left on the stack.
      def attach(&block)
        Fiber.new { COUNT.times { |i| block.call(i).attach(LOOP) }; nil }.resume
      end

      def attach_sockets(&block)
        sockets = Array.new(COUNT) { UDPSocket.new.tap { |s| s.bind("127.0.0.1", 0) } }
        attach { |i| Cool.io::IOWatcher.new(sockets[i]).tap { |w| w.on_readable { sockets[i].recv(1); FIRED << i; block&.call } } }
        sockets
      end

      def send_to(sockets)
        sockets.each { |s| s.send("x", 0, "127.0.0.1", s.addr[1]) }
        sockets.each { |s| IO.select([s], nil, nil, 5) }
      end

      def run
        50.times { LOOP.run_once(0.1) if FIRED.size < COUNT }
        print FIRED.sort == [*0...COUNT]
      end
    RUBY
    lib = File.expand_path('../lib', __dir__)
    output, error, status = Open3.capture3(RbConfig.ruby, '-I', lib, '-e', setup + script)
    expect(status.success?).to eq(true), error
    output
  end

  it "keeps delivering events to timer watchers that were moved" do
    expect(run_in_child(<<~'RUBY')).to eq("true")
      attach { |i| Cool.io::TimerWatcher.new(0.01).tap { |w| w.on_timer { FIRED << i } } }
      compact
      run
    RUBY
  end

  it "keeps delivering events to stat watchers that were moved" do
    expect(run_in_child(<<~'RUBY')).to eq("true")
      require 'tmpdir'

      Dir.mktmpdir do |dir|
        paths = Array.new(COUNT) { |i| File.join(dir, i.to_s).tap { |path| File.write(path, "") } }
        attach { |i| Cool.io::StatWatcher.new(paths[i], 0.1).tap { |w| w.define_singleton_method(:on_change) { |*| FIRED << i } } }
        compact
        paths.each { |path| File.write(path, "changed") }
        run
        LOOP.watchers.each(&:detach)
      end
    RUBY
  end

  it "keeps delivering events to IO watchers that were moved" do
    expect(run_in_child(<<~'RUBY')).to eq("true")
      sockets = attach_sockets
      compact
      send_to(sockets)
      run
    RUBY
  end

  it "keeps delivering pending events when a callback compacts the heap" do
    expect(run_in_child(<<~'RUBY')).to eq("true")
      sockets = attach_sockets { compact if FIRED.size == 1 }
      send_to(sockets)
      run
    RUBY
  end
end
