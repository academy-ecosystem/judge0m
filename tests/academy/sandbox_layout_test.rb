# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../../lib/academy/sandbox_layout'

class SandboxLayoutTest < Minitest::Test
  def test_non_java_profiles_never_mount_etc
    assert_equal '', Academy::SandboxLayout.java_etc_option(1401)
    assert_equal '', Academy::SandboxLayout.java_etc_option(1701)
    assert_equal '', Academy::SandboxLayout.java_etc_option('/etc')
  end

  def test_java_mounts_only_fixed_directory_when_present
    File.stub(:directory?, ->(path) { path == '/etc/java-21-openjdk' }) do
      assert_equal '-d /etc/java-21-openjdk:noexec', Academy::SandboxLayout.java_etc_option(1501)
      assert_equal '', Academy::SandboxLayout.java_etc_option(1502)
    end
  end
end
