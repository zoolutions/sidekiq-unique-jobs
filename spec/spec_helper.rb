# frozen_string_literal: true

require "bundler/setup"

if RUBY_ENGINE == "ruby" && RUBY_VERSION >= "2.6"
  require "simplecov" if ENV["COV"]

  begin
    require "pry"
  rescue LoadError
    # NO OP
  end
end

require "rspec"
require "rspec/its"

require "sidekiq"
require "sidekiq/api"
require "sidekiq-unique-jobs"
require "timecop"
require "toxiproxy"
require "sidekiq_unique_jobs/testing"

Sidekiq.log_format = :json if Sidekiq.respond_to?(:log_format)
LOGLEVEL     = ENV.fetch("LOGLEVEL", "ERROR").upcase
SUPPORT_DIR  = Pathname.new(File.join(File.dirname(__FILE__), "support"))
SCRIPTS_PATH = SUPPORT_DIR.join("lua")

Dir[SUPPORT_DIR.join("**", "*.rb")].each { |f| require f }

if Sidekiq.respond_to?(:default_job_options)
  ORIGINAL_SIDEKIQ_OPTIONS = Sidekiq.default_job_options
  Sidekiq.default_job_options = {
    backtrace: true,
    retry: true,
  }
else
  ORIGINAL_SIDEKIQ_OPTIONS = Sidekiq.default_worker_options
  Sidekiq.default_worker_options = {
    backtrace: true,
    retry: true,
  }
end

# Once, before anything opens the pool: Sidekiq 8.1.8 raises on `config.redis=` after that.
REDIS_OPTIONS = { url: "redis://#{ENV.fetch('REDIS_HOST', 'localhost')}:6379/0", driver: :ruby }.freeze

Sidekiq.configure_server do |config|
  config.redis = REDIS_OPTIONS

  config.server_middleware do |chain|
    chain.add SidekiqUniqueJobs::Middleware::Server
  end

  config.error_handlers << ->(ex, ctx_hash) {}
  config.death_handlers << lambda do |job, _ex|
    digest = job["lock_digest"]
    SidekiqUniqueJobs::Digests.new.delete_by_digest(digest) if digest
  end
end

Sidekiq.configure_client do |config|
  config.redis = REDIS_OPTIONS

  config.client_middleware do |chain|
    chain.add SidekiqUniqueJobs::Middleware::Client
  end
end

SidekiqUniqueJobs.configure do |config|
  config.logger.level = Logger.const_get(LOGLEVEL)
  config.debug_lua    = %w[1 true].include?(ENV.fetch("DEBUG_LUA", nil))
  config.max_history  = 10
  config.lock_info    = true
end

EVENTS = {} # rubocop:disable Style/MutableConstant

SidekiqUniqueJobs.reflect do |on|
  if ENV["REFLECT_DEBUG"]
    on.debug do |event, item, event_jid|
      EVENTS[item["lock_digest"]] ||= []
      EVENTS[item["lock_digest"]] << { event: event, item: item, event_jid: event_jid }
    end
  end
end

require "sidekiq/redis_connection"

Dir[File.join(File.dirname(__FILE__), "support", "**", "*.rb")].each { |f| require f }
Dir[File.join(File.dirname(__FILE__), "..", "examples", "**", "*.rb")].each { |f| require f }

RSpec.configure do |config|
  config.define_derived_metadata do |meta|
    meta[:aggregate_failures] = true
  end

  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end
  config.mock_with :rspec do |mocks|
    mocks.allow_message_expectations_on_nil = true
    mocks.verify_partial_doubles = true
  end
  config.example_status_persistence_file_path = ".rspec_status"
  config.filter_run :focus unless ENV["CI"]
  config.run_all_when_everything_filtered = true
  config.disable_monkey_patching!
  config.warnings = false
  config.default_formatter = "doc" if config.files_to_run.one?
  config.order = :random

  config.include SidekiqUniqueJobs::Testing

  Kernel.srand config.seed

  config.after(:suite) do
    if ENV["REFLECT_DEBUG"]
      # Debug output could be added here if needed
    end
  end
end

RSpec::Support::ObjectFormatter.default_instance.max_formatted_output_length = 10_000

def capture(stream)
  begin
    stream = stream.to_s
    eval("$#{stream} = StringIO.new") # rubocop:disable Security/Eval, Style/EvalWithLocation
    yield
    result = eval("$#{stream}").string # rubocop:disable Security/Eval, Style/EvalWithLocation
  ensure
    eval("$#{stream} = #{stream.upcase}") # rubocop:disable Security/Eval, Style/EvalWithLocation
  end

  result
end
