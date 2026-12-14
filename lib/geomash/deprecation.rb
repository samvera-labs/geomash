# frozen_string_literal: true

require 'active_support/deprecation'

# The gem's deprecator (Geomash.deprecator) and Geomash::Deprecation.
module Geomash
  def self.deprecator
    @deprecator ||= ActiveSupport::Deprecation.new('1.0', 'Geomash')
  end

  # Warn-once helper so a deprecated code path that runs on every request
  # reports itself once per process.
  module Deprecation
    MAPQUEST = 'Mapquest support is deprecated and may be removed in a future release; ' \
               'configure bing_key or google_key'

    @warned = {}
    @mutex = Mutex.new

    class << self
      # Warns with +message+ the first time +key+ is seen in this process.
      # Messages must be generic: never put a key, term or URL in one.
      def warn_once(key, message)
        first = @mutex.synchronize { @warned[key] ? false : (@warned[key] = true) }
        Geomash.deprecator.warn(message) if first
        first
      end

      # Forgets which warnings were given (for tests).
      def reset!
        @mutex.synchronize { @warned.clear }
      end
    end
  end
end
