# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../../lib/academy/sandbox_files"

class SandboxFilesTest < Minitest::Test
  def test_create_clear_and_remove
    Dir.mktmpdir do |dir|
      path = File.join(dir, "metadata")
      Academy::SandboxFiles.create(path)
      assert_equal 0o600, File.stat(path).mode & 0o777
      File.write(path, "status:TO")
      Academy::SandboxFiles.clear(path)
      assert_empty File.read(path)
      Academy::SandboxFiles.remove(path)
      refute File.exist?(path)
    end
  end

  def test_symlinks_and_existing_files_are_never_followed
    Dir.mktmpdir do |dir|
      target = File.join(dir, "target")
      link = File.join(dir, "link")
      File.write(target, "keep")
      File.symlink(target, link)
      assert_raises(SystemCallError) { Academy::SandboxFiles.create(link) }
      assert_raises(SystemCallError) { Academy::SandboxFiles.clear(link) }
      assert_raises(Errno::EEXIST) { Academy::SandboxFiles.create(target) }
      assert_equal "keep", File.read(target)
    end
  end

  def test_clear_requires_regular_file
    Dir.mktmpdir do |dir|
      assert_raises(SystemCallError, RuntimeError) { Academy::SandboxFiles.clear(dir) }
    end
  end
end
