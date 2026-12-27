# frozen_string_literal: true

RSpec.configure do |config|
  config.before do |example|
    flush_redis

    if (sidekiq = example.metadata.fetch(:sidekiq, :disable))
      sidekiq = :fake if sidekiq == true
      Sidekiq::Testing.send(:"#{sidekiq}!")
    end

    if (sidekiq_ver = example.metadata[:sidekiq_ver])
      unless SidekiqUniqueJobs::VersionCheck.satisfied?(Sidekiq::VERSION, sidekiq_ver) # rubocop:disable Style/SoleNestedConditional
        skip("Sidekiq (#{Sidekiq::VERSION}) should be #{sidekiq_ver}")
      end
    end
  end

  config.after do
    flush_redis
  end
end
