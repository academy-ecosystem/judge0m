# frozen_string_literal: true

require "openssl"
require "digest"

module Academy
  module ApiAuth
    module_function

    # An empty configuration never grants access. Only the caller-provided
    # HTTP header is examined; request parameters are not credentials.
    def valid?(configured, supplied)
      tokens = configured.to_s.split
      return false if tokens.empty? || !supplied.is_a?(String) || supplied.empty? || supplied.bytesize > 4096

      digest = Digest::SHA256.digest(supplied)
      matched = false
      tokens.each do |token|
        matched = OpenSSL.fixed_length_secure_compare(Digest::SHA256.digest(token), digest) | matched
      end
      matched
    end
  end
end
