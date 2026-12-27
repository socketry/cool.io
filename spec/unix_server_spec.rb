require File.expand_path('../spec_helper', __FILE__)
require 'tempfile'

describe Cool.io::UNIXServer, :env => :exclude_win do

  before :each do
    @tmp = Tempfile.new('coolio_unix_server_spec')
    expect(File.unlink(@tmp.path)).to eq(1)
    expect(File.exist?(@tmp.path)).to eq(false)
  end

  it "creates a new Cool.io::UNIXServer" do
    listener = Cool.io::UNIXListener.new(@tmp.path)
    listener.listen(24)
    expect(File.socket?(@tmp.path)).to eq(true)
  end

  it "builds off an existing ::UNIXServer" do
    unix_server = ::UNIXServer.new(@tmp.path)
    expect(File.socket?(@tmp.path)).to eq(true)
    listener = Cool.io::UNIXServer.new(unix_server, Coolio::UNIXSocket)
    listener.listen(24)
    expect(File.socket?(@tmp.path)).to eq(true)
    expect(listener.fileno).to eq(unix_server.fileno)
  end

  it "cannot be wrapped as a connected socket" do
    unix_server = ::UNIXServer.new(@tmp.path)
    expect { Coolio::UNIXSocket.new(unix_server) }.to raise_error(Errno::ENOTCONN)
  ensure
    unix_server&.close
  end

  [nil, Errno::EINVAL, Errno::ENOTCONN].each do |error|
    it "accepts a connection whose peer has already disconnected#{" (peeraddr raises #{error})" if error}" do
      # Only macOS and FreeBSD raise an error without the stub.
      expect_any_instance_of(::UNIXSocket).to receive(:peeraddr).and_raise(error) if error
      events = []
      server = Cool.io::UNIXServer.new(@tmp.path, Coolio::UNIXSocket) do |connection|
        events << [connection.address_family, connection.path]
        connection.on_read { |data| events << data }
        connection.on_close { events << :closed }
      end
      loop = Coolio::Loop.new
      server.attach(loop)
      ::UNIXSocket.open(@tmp.path) { |client| client.write("hello") }

      10.times { loop.run_once(0.1) unless events.include?(:closed) }
      expect(events).to eq([["AF_UNIX", ""], "hello", :closed])
      expect(loop.watchers).to eq([server])
    ensure
      server&.close
    end
  end

end
