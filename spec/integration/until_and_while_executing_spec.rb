# frozen_string_literal: true

unless ENV.fetch("CI", false)
  RSpec.describe "SidekiqUniqueJobs::Lock::UntilAndWhileExecuting" do
    let(:toxi_redis_url) { ENV.fetch("TOXI_REDIS_URL", "localhost:21212") }

    before do
      digests.delete_by_pattern("*")
      redis_url = ENV.fetch("REDIS_URL", "localhost:6379")

      Toxiproxy.host = ENV.fetch("TOXI_PROXY_HOST", "http://127.0.0.1:8474")
      Toxiproxy.populate([
        {
          name: :redis,
          listen: toxi_redis_url,
          upstream: redis_url,
        },
      ])
      Sidekiq::Testing.server_middleware do |chain|
        chain.add SidekiqUniqueJobs::Middleware::Server
      end

      # SidekiqUniqueJobs.reflect do |on|
      #   on.debug do |action, item, action_jid = nil, timeouts: {}|
      #     if timeouts.keys.any?
      #       p "Timeouts for #{item['lock_digest']}: "
      #       p " => brpoplpush_timeout: #{timeouts[:brpoplpush_timeout]}"
      #       p " => concurrent_timeout: #{timeouts[:concurrent_timeout]}"
      #     else
      #       p "Performed #{action} for #{item['lock_digest']} with jid #{action_jid}"
      #     end
      #   end
      # end
    end

    context "when latency is high" do
      let(:toxic_pool) { Sidekiq::RedisConnection.create(REDIS_OPTIONS.merge(url: "redis://#{toxi_redis_url}/0")) }

      it "still locks" do
        Sidekiq::Testing.inline! do
          Toxiproxy[:redis].toxic(:latency, latency: 20).apply do
            Sidekiq::Client.via(toxic_pool) do
              expect(UntilAndWhileExecutingLogRaiseJob.perform_async(1)).not_to be_nil
            end
          end
        end
      end
    end
  end
end
