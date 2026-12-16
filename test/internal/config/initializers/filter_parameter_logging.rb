# frozen_string_literal: true

# Keep credentials out of the test app's log, in the spirit of Rails'
# filter_parameter_logging.rb. Geomash sends the Geonames `username`, the
# Mapquest/Bing/Google `key` and the Google premier `client`/`signature` in
# query strings, and Ethon (Typhoeus' libcurl layer) logs full request URLs
# through Ethon.logger, which is Rails.logger here. Redact those values before
# anything reaches the log file.
CREDENTIAL_PARAMETERS = %i[
  username user_name key api_key apikey access_token token client signature secret password
].freeze

Rails.application.config.filter_parameters += CREDENTIAL_PARAMETERS

module GeomashTestLogRedaction
  QUERY_VALUE = /\b((?:#{CREDENTIAL_PARAMETERS.join('|')})=)[^&\s"']*/i

  def self.redact(message) = message.is_a?(String) ? message.gsub(QUERY_VALUE, '\1[FILTERED]') : message

  def call(severity, timestamp, progname, message)
    super(severity, timestamp, progname, GeomashTestLogRedaction.redact(message))
  end
end

# Extend each formatter instance (not replace it) so tagged logging keeps working.
(Rails.logger.respond_to?(:broadcasts) ? Rails.logger.broadcasts : [Rails.logger]).each do |logger|
  logger.formatter.extend(GeomashTestLogRedaction)
end
