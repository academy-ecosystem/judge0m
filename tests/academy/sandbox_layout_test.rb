# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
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
  def test_invalid_box_root_and_id_rejected
    ['', '/', '/tmp/../tmp', '/tmp/box;echo', 'relative'].each do |root|
      assert_raises(ArgumentError) { Academy::SandboxLayout.expected_box(root, 0) }
    end
    [-1, 1000, '0'].each do |id|
      assert_raises(ArgumentError) { Academy::SandboxLayout.expected_box('/tmp', id) }
    end
  end

  def test_only_secure_root_owned_directory_is_accepted
    Dir.mktmpdir do |root|
      File.stub(:stat, Struct.new(:uid, :mode).new(0, 0o755)) do
        # File.directory? delegates to the OS; the stub supplies trusted root ownership.
        assert_equal File.join(root, '3'), Academy::SandboxLayout.expected_box(root, 3)
      end
    end
  end

end
