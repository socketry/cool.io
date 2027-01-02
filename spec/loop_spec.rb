require File.expand_path('../spec_helper', __FILE__)
require 'rbconfig'
require 'open3'

describe Cool.io::Loop do
  it "ignores $LIBEV_FLAGS when skip_environment is true" do
    script = <<~'RUBY'
      require 'cool.io'
      loop = Cool.io::Loop.new(skip_environment: true)
      fired = false
      timer = Cool.io::TimerWatcher.new(0.01)
      timer.on_timer { fired = true; timer.detach }
      timer.attach(loop)
      loop.run
      print fired
    RUBY
    lib = File.expand_path('../lib', __dir__)
    # No CI platform has the Solaris event port backend, so honoring this would leave no backend.
    env = { 'LIBEV_FLAGS' => Cool.io::Loop::EVBACKEND_PORT.to_s }
    output, error, status = Open3.capture3(env, RbConfig.ruby, '-I', lib, '-e', script)
    expect(status.success?).to eq(true), error
    expect(output).to eq("true")
  end

  it "raises an error when no requested backend is usable" do
    backend = RUBY_PLATFORM.include?("solaris") ? :kqueue : :port
    expect {
      Cool.io::Loop.new(skip_environment: true, backend: backend)
    }.to raise_error(RuntimeError, /no usable backend/)
  end

  it "reads $LIBEV_FLAGS on each creation and lets it override the backend" do
    previous = ENV["LIBEV_FLAGS"]
    unavailable = RUBY_PLATFORM.include?("solaris") ? :kqueue : :port
    unavailable_flag = unavailable == :kqueue ? Cool.io::Loop::EVBACKEND_KQUEUE : Cool.io::Loop::EVBACKEND_PORT

    ENV["LIBEV_FLAGS"] = unavailable_flag.to_s
    expect { Cool.io::Loop.new(backend: :select) }.to raise_error(RuntimeError, /no usable backend/)
    ENV["LIBEV_FLAGS"] = Cool.io::Loop::EVBACKEND_SELECT.to_s
    expect { Cool.io::Loop.new(backend: unavailable) }.not_to raise_error
  ensure
    ENV["LIBEV_FLAGS"] = previous
  end

  it "watches more than 64 sockets at once" do
    loop = Cool.io::Loop.new
    sockets = []
    100.times do
      sockets << UDPSocket.new
      sockets.last.bind("127.0.0.1", 0)
    end
    readable = 0
    sockets.each do |socket|
      watcher = Cool.io::IOWatcher.new(socket)
      watcher.on_readable do
        socket.recv(1)
        readable += 1
      end
      watcher.attach(loop)
    end

    sockets.each { |socket| socket.send("x", 0, "127.0.0.1", socket.addr[1]) }
    100.times do
      break if readable == sockets.size
      loop.run_once(0.05)
    end

    expect(readable).to eq(sockets.size)
  ensure
    loop&.watchers&.each(&:detach)
    sockets&.each(&:close)
  end
end
