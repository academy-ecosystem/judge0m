# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../../lib/academy/sandbox_slots"

class SandboxSlotsTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @leases = []
  end

  def teardown
    @leases.each(&:release)
    FileUtils.remove_entry(@dir)
  end

  def lease(count: 2)
    Academy::SandboxSlots.acquire(directory: @dir, count: count, timeout: 0).tap { |s| @leases << s }
  end

  def test_unique_concurrent_slots_and_reuse
    a = lease
    b = lease
    assert_equal [0, 1], [a.id, b.id]
    assert_raises(Academy::SandboxSlots::Unavailable) { lease }
    a.release
    assert_equal 0, lease.id
  end

  def test_dirty_slot_remains_quarantined
    a = lease(count: 1)
    a.mark_dirty!
    a.release
    assert_raises(Academy::SandboxSlots::Unavailable) { lease(count: 1) }
  end

  def test_successful_cleanup_releases_slot
    a = lease(count: 1)
    a.mark_dirty!
    a.mark_clean!
    a.release
    assert_equal 0, lease(count: 1).id
  end

  def test_insecure_directory_is_rejected
    File.chmod(0o755, @dir)
    assert_raises(Academy::SandboxSlots::Unavailable) { lease }
  end

  def test_invalid_count_is_rejected
    assert_raises(ArgumentError) { lease(count: 0) }
  end
end
