require File.expand_path('../spec_helper', __FILE__)

describe Cool.io::TimerWatcher do

  interval = 0.010

  let :loop do
    Cool.io::Loop.new
  end

  it "reads the interval and repeat flag set by a subclass when attaching" do
    timer_class = Class.new(Cool.io::TimerWatcher) do
      def configure_repeating_timer(interval)
        @interval = interval
        @repeating = true
      end
    end
    watcher = timer_class.new(10)
    expect(watcher.instance_variable_get(:@interval)).to eq(10.0)
    expect(watcher.instance_variable_get(:@repeating)).to be_nil
    watcher.configure_repeating_timer(0.001)
    fired = 0
    watcher.on_timer { fired += 1 }
    watcher.attach(loop)
    3.times { loop.run_once(0.1) }
    expect(fired).to be >= 2
  ensure
    watcher.detach if watcher && watcher.attached?
  end

  it "rejects an uninitialized timer before attaching it to a loop" do
    watcher = Cool.io::TimerWatcher.allocate
    expect { watcher.attach(loop) }.to raise_error(RuntimeError, "timer watcher is not initialized")
    expect(watcher).not_to be_attached
    expect(loop.watchers).to be_empty
  end

  it "uses interval and repeat changes made in an overridden detach when reattaching" do
    timer_class = Class.new(Cool.io::TimerWatcher) do
      def detach
        super
        @interval = 0.001
        @repeating = true
        self
      end
    end
    watcher = timer_class.new(10)
    fired = 0
    watcher.on_timer { fired += 1 }
    watcher.attach(loop)
    watcher.attach(loop)
    3.times { loop.run_once(0.1) }
    expect(fired).to be >= 2
  ensure
    watcher.detach if watcher && watcher.attached?
  end

  it "can have the on_timer callback defined after creation" do
    @watcher = Cool.io::TimerWatcher.new(interval, true)
    nr = '0'
    expect(@watcher.on_timer { nr.succ! }).to be_nil
    expect(@watcher.attach(loop)).to eq(@watcher)
    expect(nr).to eq('0')
    sleep interval
    loop.run_once
    expect(nr).to eq('1')
  end

  it "can be subclassed" do
    class MyTimerWatcher < Cool.io::TimerWatcher
      TMP = '0'

      def on_timer
        TMP.succ!
      end
    end
    @watcher = MyTimerWatcher.new(interval, true)
    expect(@watcher.attach(loop)).to eq(@watcher)
    expect(MyTimerWatcher::TMP).to eq('0')
    sleep interval
    loop.run_once
    expect(MyTimerWatcher::TMP).to eq('1')
  end

  it "can have the on_timer callback redefined between runs" do
    @watcher = Cool.io::TimerWatcher.new(interval, true)
    nr = '0'
    expect(@watcher.on_timer { nr.succ! }).to be_nil
    expect(@watcher.attach(loop)).to eq(@watcher)
    expect(nr).to eq('0')
    sleep interval
    loop.run_once
    expect(nr).to eq('1')
    @watcher.detach
    expect(@watcher.on_timer { nr = :foo }).to be_nil
    expect(@watcher.attach(loop)).to eq(@watcher)
    expect(nr).to eq('1')
    sleep interval
    loop.run_once
    expect(nr).to eq(:foo)
  end

  it "reports whether it is attached" do
    @watcher = Cool.io::TimerWatcher.new(interval, true)
    expect(@watcher.attached?).to eq(false)
    @watcher.attach(loop)
    expect(@watcher.attached?).to eq(true)
    @watcher.detach
    expect(@watcher.attached?).to eq(false)
  end

  after :each do
    @watcher.detach if defined?(@watcher) && @watcher.attached?
  end
end
