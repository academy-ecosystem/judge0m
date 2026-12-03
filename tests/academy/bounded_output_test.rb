# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../../lib/academy/bounded_output"

class BoundedOutputTest < Minitest::Test
  def capture(command, bytes:, merged: false)
    Dir.mktmpdir do |dir|
      stdout = File.join(dir, "stdout")
      stderr = File.join(dir, "stderr")
      [stdout, stderr].each { |path| File.open(path, "wb", 0o600) {} }
      status, overflow = Academy::BoundedOutput.capture(command, stdin: "/dev/null",
        stdout: stdout, stderr: merged ? nil : stderr, bytes: bytes)
      [status.exitstatus, overflow, File.binread(stdout), File.binread(stderr)]
    end
  end

  def test_non_ascii_diagnostics_and_nonzero_exit
    assert_equal [1, false, "\xe2\x80\x98\xff".b, "".b],
      capture("printf '\\342\\200\\230\\377' >&2; exit 1", bytes: 64, merged: true)
  end

  def test_byte_boundary_inside_multibyte_character
    assert_equal [0, true, "\xe2\x80".b, "".b],
      capture("printf '\\342\\200\\230'", bytes: 2)
  end

  def test_independent_streams
    assert_equal [0, true, "abc".b, "123".b],
      capture("printf abcdef; printf 123456 >&2", bytes: 3)
  end

  def test_exact_limit_and_zero
    assert_equal [0, false, "abc".b, "".b], capture("printf abc", bytes: 3)
    assert_equal [0, true, "".b, "".b], capture("printf a", bytes: 0)
  end
end
