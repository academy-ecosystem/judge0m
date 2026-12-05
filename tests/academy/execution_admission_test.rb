# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../lib/academy/execution_admission"

class ExecutionAdmissionTest < Minitest::Test
  Gate = Academy::ExecutionAdmission
  def service_config
    Academy::GridFixedAdmission::REQUIRED.merge(
      "RINZLER_EXECUTION_API" => "service-v1",
      "JUDGE0_ENABLED_LANGUAGE_IDS" => "1401,1501,1502,1601,1602,1603,1701,1702,1703",
      "RINZLER_TOOLCHAIN_LAYOUT" => "vps-ubuntu24",
      "AUTHN_HEADER" => "X-Auth-Token",
      "AUTHN_TOKEN" => "synthetic-unit-fixture-" + "x" * 32
    )
  end

  def test_default_and_hosted_configuration_not_service_mode
    refute Gate.service_config?({})
    refute Gate.service_config?(service_config.merge("RINZLER_EXECUTION_API" => "hosted-ci-v1"))
    refute Gate.service_config?(service_config.merge("GITHUB_ACTIONS" => "true"))
    refute Gate.service_config?(service_config.merge("RUNNER_ENVIRONMENT" => "github-hosted"))
  end

  def test_explicit_config_preserves_all_existing_fixed_constraints
    assert Gate.service_config?(service_config)
    Academy::GridFixedAdmission::REQUIRED.each_key do |key|
      refute Gate.service_config?(service_config.reject { |k, _| k == key }), key
    end
    refute Gate.service_config?(service_config.merge("RINZLER_USER_CODE_ENABLED" => "1"))
    refute Gate.service_config?(service_config.merge("RINZLER_HOST_QA_GROUPS" => "1"))
    refute Gate.service_config?(service_config.merge("JUDGE0_ENABLED_LANGUAGE_IDS" => "1401,1501,1701"))
  end

  def test_service_authentication_config_is_mandatory
    ["", "short", "x" * 32 + " " + "y" * 32].each do |token|
      refute Gate.service_config?(service_config.merge("AUTHN_TOKEN" => token))
    end
    refute Gate.service_config?(service_config.merge("AUTHN_HEADER" => "Other-Header"))
  end

  def test_grid_installation_mode_is_explicit_and_keeps_legacy_admission_closed
    config = service_config.merge("RINZLER_DEPLOYMENT" => "grid-1.0",
      "RINZLER_EXECUTION_API" => "grid-v1", "RINZLER_GRID_FIXED" => "0",
      "AUTHN_TOKEN" => "a" * 64)
    config.delete("RINZLER_VM_TEST_ONLY")
    assert Gate.installed_service_config?(config)
    refute Gate.installed_service_config?({})
    %w[RINZLER_DEPLOYMENT AUTHN_TOKEN JUDGE0_ENABLED_LANGUAGE_IDS].each do |key|
      refute Gate.installed_service_config?(config.reject { |k, _| k == key })
    end
    refute Gate.installed_service_config?(config.merge("RINZLER_USER_CODE_ENABLED" => "1"))
    refute Gate.installed_service_config?(config.merge("RINZLER_GRID_FIXED" => "1"))
  end
end
