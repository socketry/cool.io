require File.expand_path('../spec_helper', __FILE__)

describe Coolio::TCPSocket do
  let :loop do
    Coolio::Loop.new
  end
  
  before :each do
    @echo = TCPServer.new("127.0.0.1", 0)
    @host = @echo.addr[3]
    @port = @echo.addr[1]
    @running = true
    @echo_thread = Thread.new do
      socks = [@echo]
      begin
        serv socks
      ensure
        socks.each do |s|
          s.close
        end
      end
      Thread.pass
    end
  end
  
  def serv(socks)
    while @running
      selected = select(socks, [], [], 0.1)
      next if selected.nil?
      selected[0].each do |s|
        if s == @echo
          socks.push s.accept
          next
        end
        begin
          unless s.eof?
            s.write(s.read_nonblock 1)
          end
        rescue SystemCallError, EOFError, IOError, SocketError
        end
      end
    end
  end
  
  def shutdown
    if @running
      @running = false
      @echo_thread.join
    end
  end
  
  after :each do
    shutdown
  end

  context "#close" do
    it "detaches all watchers on #close before loop#run" do
      client = Coolio::TCPSocket.connect(@host, @port)
      loop.attach client
      client.close
      expect(loop.watchers.size).to eq 0
    end
  end

  context "#on_connect" do
    class OnConnect < Cool.io::TCPSocket
      attr :connected
      def on_connect
        @connected = true
      end
    end
    
    it "connected client called on_connect" do
      begin
        c = OnConnect.connect(@host, @port)
        loop.attach c
        loop.run_once
        expect(c.connected).to eq true
      ensure
        c.close
      end
    end

    [Errno::EINVAL, Errno::ECONNRESET].each do |error|
      it "is called even if the socket options cannot be set (#{error})" do
        begin
          c = OnConnect.connect(@host, @port)
          expect(c.instance_variable_get(:@_io)).to receive(:setsockopt).at_least(:once).and_raise(error)
          loop.attach c
          loop.run_once
          expect(c.connected).to eq true
          expect(c.attached?).to eq true
        ensure
          c.close
        end
      end
    end
  end

  context "#on_connect_failed" do
    class OnConnectFailed < Cool.io::TCPSocket
      attr :connect_failed
      def on_connect_failed
        @connect_failed = true
      end
    end
    
    it "try to connect dead host" do
      serv = TCPServer.new(0)
      dead_host = serv.addr[3]
      dead_port = serv.addr[1]
      serv.close
      
      c = OnConnectFailed.connect(dead_host, dead_port)
      loop.attach c
      loop.run_once # on_connect_failed
      expect(c.connect_failed).to eq true
    end

    it "can close the socket from the callback" do
      serv = TCPServer.new("127.0.0.1", 0)
      dead_port = serv.addr[1]
      serv.close

      c = Coolio::TCPSocket.connect("127.0.0.1", dead_port)
      c.on_connect_failed { c.close }
      loop.attach c
      loop.run_once
      expect(c.closed?).to eq true
      expect(loop.watchers).to be_empty
    end

    [Errno::ENETUNREACH, SocketError, Interrupt].each do |error|
      it "closes the socket when connecting raises #{error}" do
        socket = nil
        allow_any_instance_of(Coolio::TCPSocket::TCPConnectSocket).to receive(:connect_nonblock) do |instance|
          socket = instance
          raise error
        end
        expect { Coolio::TCPSocket.connect(@host, @port) }.to raise_error(error)
        expect(socket).to be_closed
      end
    end
  end

  context "#on_resolve_failed" do
    let :client do
      allow(Coolio::DNSResolver).to receive(:hosts).and_return(nil)
      allow(Resolv::DNS::Config).to receive(:default_config_hash).and_return({ nameserver: ["127.0.0.1"] })
      Coolio::TCPSocket.connect("host.invalid", @port)
    end

    let :resolver do
      client.instance_variable_get(:@_resolver)
    end

    before :each do
      loop.attach client
    end

    def receive_failure
      allow(resolver.instance_variable_get(:@socket)).to receive(:recvfrom_nonblock).and_raise(Errno::ECONNREFUSED)
      resolver.__send__(:on_readable)
    end

    def fail_to_connect(error)
      reply = Resolv::DNS::Message.decode(resolver.__send__(:request_message))
      reply.qr = 1
      reply.add_answer(reply.question.first.first, 60, Resolv::DNS::Resource::IN::A.new("192.0.2.1"))
      sender = ["AF_INET", 53, "127.0.0.1", "127.0.0.1"]
      allow(resolver.instance_variable_get(:@socket)).to receive(:recvfrom_nonblock).and_return([reply.encode, sender])
      allow(Coolio::TCPSocket::TCPConnectSocket).to receive(:new).and_raise(error)
      resolver.__send__(:on_readable)
    end

    def time_out
      stub_const("Coolio::DNSResolver::RETRIES", 0)
      loop.watchers.grep(Coolio::DNSResolver::Timeout).first.on_timer
    end

    it "can close the socket from the callback" do
      expect(client).to receive(:on_resolve_failed) { client.close }
      expect(client).to receive(:on_close)
      receive_failure
      expect(loop.watchers).to be_empty
    end

    it "can close the socket from the callback after a timeout" do
      expect(client).to receive(:on_resolve_failed) { client.close }
      expect(client).to receive(:on_close)
      time_out
      expect(loop.watchers).to be_empty
    end

    it "can close the socket after the callback" do
      time_out
      expect(client.attached?).to eq false
      expect(loop.watchers).to be_empty
      expect(client).to receive(:on_close)
      client.close
    end

    %i[receive_failure time_out].each do |failure|
      it "leaves no watchers behind when the callback raises after #{failure}" do
        expect(client).to receive(:on_resolve_failed).and_raise("error in the callback")
        expect { __send__(failure) }.to raise_error("error in the callback")
        expect(loop.watchers).to be_empty
      end
    end

    %i[detach enable disable].each do |method|
      it "raises RuntimeError when calling #{method} after the callback" do
        receive_failure
        expect { client.__send__(method) }.to raise_error(RuntimeError, "not attached to a loop")
      end
    end

    [Errno::ENETUNREACH, Errno::EADDRNOTAVAIL].each do |error|
      it "can close the socket from on_connect_failed when connecting to the resolved address raises #{error}" do
        expect(client).to receive(:on_connect_failed) { client.close }
        expect(client).to receive(:on_close)
        fail_to_connect error
        expect(loop.watchers).to be_empty
      end
    end

    it "can attach the socket again after connecting to the resolved address fails" do
      expect(client).to receive(:on_connect_failed) { client.detach }
      fail_to_connect Errno::ENETUNREACH
      expect(loop.watchers).to be_empty
      client.attach(loop)
      expect(client).to be_attached
    end

    it "leaves no watchers behind when on_connect_failed raises" do
      expect(client).to receive(:on_connect_failed).and_raise("error in the callback")
      expect { fail_to_connect Errno::ENETUNREACH }.to raise_error("error in the callback")
      expect(loop.watchers).to be_empty
    end

    it "leaves no watchers behind when connecting to the resolved address raises SocketError" do
      expect { fail_to_connect SocketError }.to raise_error(SocketError)
      expect(loop.watchers).to be_empty
    end
  end

  context "#attached?" do
    it "reflects the pending connection" do
      client = Coolio::TCPSocket.connect(@host, @port)
      expect(client.attached?).to eq false
      loop.attach client
      expect(client.attached?).to eq true
      client.detach
      expect(client.attached?).to eq false
      client.close
      expect(client.closed?).to eq true
    end

    it "reflects the pending name resolution" do
      allow(Coolio::DNSResolver).to receive(:hosts).and_return(nil)
      allow(Resolv::DNS::Config).to receive(:default_config_hash).and_return({ nameserver: ["127.0.0.1"] })

      client = Coolio::TCPSocket.connect("host.invalid", @port)
      expect(client.attached?).to eq false
      loop.attach client
      expect(client.attached?).to eq true
      client.detach
      expect(client.attached?).to eq false
      expect { client.close }.not_to raise_error
    end

    it "reflects the established connection" do
      client = Coolio::TCPSocket.connect(@host, @port)
      loop.attach client
      loop.run_once # on_connect
      expect(client.attached?).to eq true
      client.close
      expect(client.attached?).to eq false
    end
  end

  context "#on_close" do
    class Closed < StandardError; end
    class OnClose < Cool.io::TCPSocket
      def on_close
        raise Closed
      end
    end
    
    let :client do
      OnClose.connect(@host, @port)
    end
    
    before :each do
      loop.attach client
      loop.run_once # on_connect
      client.write "0"
    end
    
    it "disconnect from client" do
      expect { client.close }.to raise_error(Closed)
    end

    it "disconnect from server" do
      shutdown
      expect { loop.run }.to raise_error(Closed)
    end
  end
  
  context "#on_read" do
    class Finished < StandardError; end
    class OnRead < Cool.io::TCPSocket
      attr :read_data, :times
      def on_connect
        @read_data = ""
        @times = 0
      end
      def on_read(data)
        @read_data += data
        @times += 1
        if @times < 5
          write "#{@times}"
        else
          close
          raise Finished
        end
      end
    end
    
    it "receive 5 times" do
      c = OnRead.connect(@host, @port)
      loop.attach c
      loop.run_once # on_connect
      c.write "0"
      expect { loop.run }.to raise_error(Finished)
      
      expect(c.times).to eq 5
      expect(c.read_data).to eq "01234"
    end
  end
  
  context "#on_write_complete" do
    class WriteComplete < StandardError; end
    class OnWriteComplete < Cool.io::TCPSocket
      attr :called
      def on_write_complete
        @called = true
        close
        raise WriteComplete
      end
    end
    
    it "on_write_complete is called" do
      c = OnWriteComplete.connect(@host, @port)
      loop.attach c
      loop.run_once # on_connect
      c.write "aaa"
      expect { loop.run }.to raise_error(WriteComplete)
    end
  end
end
