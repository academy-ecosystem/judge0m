# frozen_string_literal: true
require "minitest/autorun"
require_relative "../../lib/academy/api_auth"

class ApiAuthTest < Minitest::Test
  def valid?(configured, supplied)
    Academy::ApiAuth.valid?(configured, supplied)
  end

  def test_empty_configuration_denies_every_request
    refute valid?(nil, "token")
    refute valid?("   ", "token")
    refute valid?("", "")
  end

  def test_header_matches_exactly
    assert valid?("test-token", "test-token")
    refute valid?("test-token", "test")
    refute valid?("test-token", "test-token ")
    refute valid?("test-token", nil)
  end

  def test_rotation_accepts_either_configured_token
    assert valid?("old-token new-token", "old-token")
    assert valid?("old-token new-token", "new-token")
    refute valid?("old-token new-token", "wrong")
  end

  def test_invalid_header_rejected
    refute valid?("token", ["token"])
    refute valid?("token", "x" * 4097)
  end
end
