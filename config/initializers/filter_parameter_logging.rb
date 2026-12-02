# Be sure to restart your server when you modify this file.

# Configure sensitive parameters which will be filtered from the log file.
Rails.application.config.filter_parameters += [:password, :token, :tokens, :source_code, :stdin, :expected_output, :additional_files, :callback_url, :authorization, "X-Auth-Token", "X-Auth-User", ENV.fetch("AUTHN_HEADER", "X-Auth-Token"), ENV.fetch("AUTHZ_HEADER", "X-Auth-User")]
