require File.expand_path('../spec_helper', __FILE__)
require 'tempfile'
require 'timeout'

# GC in a Ractor can hang on older Windows Rubies (https://bugs.ruby-lang.org/issues/21537).
ractor_gc_hangs = RUBY_PLATFORM =~ /mingw|mswin/ && Gem::Version.new(RUBY_VERSION) < Gem::Version.new('4.1')

describe "Native Cool.io objects" do
  it "rejects dup and clone for loops, watchers and buffers" do
    objects = [Coolio::Loop.new, Coolio::TimerWatcher.new(0.1), Coolio::Buffer.new]
    objects.each do |object|
      expect { object.dup }.to raise_error(NoMethodError, /initialize_copy/)
      expect { object.clone }.to raise_error(NoMethodError, /initialize_copy/)
    end
  end
end

if RUBY_ENGINE == 'ruby' && defined?(Ractor) && Ractor.respond_to?(:new) && !ractor_gc_hangs
  describe "Ractor support" do
    def result(worker)
      worker.respond_to?(:value) ? worker.value : worker.take
    end

    it "rejects copying loops, watchers and buffers to another Ractor" do
      objects = [Coolio::Loop.new, Coolio::TimerWatcher.new(0.1), Coolio::Buffer.new]
      objects.each do |object|
        expect { Ractor.new(object) { nil } }.to raise_error do |error|
          expect(error).to be_a(NoMethodError).or be_a(Ractor::Error)
        end
      end
    end

    it "honors the current environment when creating a loop in a Ractor" do
      previous = ENV["LIBEV_FLAGS"]
      unavailable = RUBY_PLATFORM.include?("solaris") ? :kqueue : :port
      ENV["LIBEV_FLAGS"] = Coolio::Loop::EVBACKEND_SELECT.to_s
      worker = Ractor.new(unavailable) do |backend|
        Coolio::Loop.new(backend: backend).run_nonblock
      end
      expect(result(worker)).to eq(0)
    ensure
      ENV["LIBEV_FLAGS"] = previous
    end

    it "keeps buffer defaults local to each Ractor" do
      original = Coolio::Buffer.default_node_size
      workers = [7, 11].map do |size|
        Ractor.new(size) do |node_size|
          Coolio::Buffer.default_node_size = node_size
          buffer = Coolio::Buffer.new
          buffer << "a" * 32
          [Coolio::Buffer.default_node_size, buffer.read]
        end
      end

      expect(workers.map { |worker| result(worker) }).to eq([[7, "a" * 32], [11, "a" * 32]])
      expect(Coolio::Buffer.default_node_size).to eq(original)
    end

    it "dispatches batches of timers on separate loops after all Ractors are ready" do
      workers = 4.times.map do
        Ractor.new do
          loop = Coolio::Loop.new
          Ractor.main.send(:coolio_loop_ready)
          Ractor.receive
          fired = 0
          64.times do
            timer = Coolio::TimerWatcher.new(0.001)
            timer.on_timer do
              fired += 1
              timer.detach
            end
            timer.attach(loop)
          end
          65.times do
            break unless loop.has_active_watchers?
            loop.run_once(0.1)
          end
          fired
        end
      end

      ready = Timeout.timeout(10) { workers.map { Ractor.receive } }
      expect(ready).to eq([:coolio_loop_ready] * 4)
      workers.each { |worker| worker.send(:start) }
      expect(workers.map { |worker| result(worker) }).to eq([64] * 4)
    end

    it "dispatches file change and async wakeup callbacks", :env => :exclude_win do
      Tempfile.create("coolio-ractor") do |file|
        worker = Ractor.new(file.path) do |path|
          stat_class = Class.new(Coolio::StatWatcher) do
            attr_reader :size

            def on_change(_previous, current)
              @size = current.size
              detach
            end
          end
          loop = Coolio::Loop.new
          stat = stat_class.new(path, 0.1).attach(loop)
          async = Coolio::AsyncWatcher.new
          signaled = false
          async.on_signal do
            signaled = true
            File.write(path, "changed")
            async.detach
          end
          async.attach(loop)
          async.signal
          10.times do
            loop.run_once(0.1)
            break unless loop.has_active_watchers?
          end
          [signaled, stat.size]
        end
        expect(result(worker)).to eq([true, 7])
      end
    end

    it "connects and writes to a local TCP server from a Ractor" do
      TCPServer.open("127.0.0.1", 0) do |server|
        worker = Ractor.new(server.addr[1]) do |port|
          loop = Coolio::Loop.new
          client = Coolio::TCPSocket.connect("127.0.0.1", port)
          client.on_connect { client.write("hello") }
          client.on_write_complete { client.close }
          client.attach(loop)
          10.times do
            loop.run_once(0.1)
            break unless loop.has_active_watchers?
          end
          loop.watchers.empty?
        ensure
          client.close if client && !client.closed?
        end
        expect(result(worker)).to be(true)
        peer = server.accept_nonblock
        expect(peer.read).to eq("hello")
      ensure
        peer.close if peer
      end
    end

    it "dispatches timer and pipe events on independent default loops", :env => :exclude_win do
      workers = [1, 2].map do |id|
        Ractor.new(id) do |number|
          loop = Coolio::Loop.default
          IO.pipe do |reader, writer|
            buffer = Coolio::Buffer.new
            watcher = Coolio::IOWatcher.new(reader)
            watcher.on_readable do
              buffer.read_from(reader)
              watcher.detach
            end
            timer = Coolio::TimerWatcher.new(0.001)
            timer.on_timer do
              writer.write(number.to_s)
              timer.detach
            end
            watcher.attach(loop)
            timer.attach(loop)
            5.times do
              loop.run_once(0.1)
              break unless loop.has_active_watchers?
            end
            [buffer.read, Coolio::Loop.default.watchers.empty?]
          end
        end
      end

      expect(workers.map { |worker| result(worker) }).to eq([["1", true], ["2", true]])
    end
  end
end
