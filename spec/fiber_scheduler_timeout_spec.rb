# frozen_string_literal: true

require "timeout"

RSpec.describe Rage::FiberScheduler do
  before do
    Fiber.set_scheduler(described_class.new)
  end

  after do
    Fiber.set_scheduler(nil)
  end

  it "supports Timeout.timeout through scheduler#timeout_after" do
    within_reactor do
      Timeout.timeout(0.05) { sleep(0.2) }

      raise "test failed"
    rescue Timeout::Error
      -> {}
    end
  end
end
