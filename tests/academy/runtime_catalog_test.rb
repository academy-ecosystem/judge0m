# frozen_string_literal: true

require "minitest/autorun"
require "tempfile"
require_relative "../../lib/academy/runtime_catalog"

class RuntimeCatalogTest < Minitest::Test
  Catalog = Academy::RuntimeCatalog

  def setup
    @profiles = Catalog.load_profiles
  end

  def test_versions_and_ids
    assert_equal [1301, 1401], @profiles.map { |p| p.fetch("id") }
    assert_equal %w[3.13.18 3.14.10], @profiles.map { |p| p.fetch("version") }
  end

  def test_legacy_defaults_keep_new_profiles_archived
    ids = Catalog.enabled_ids(@profiles, mode: "legacy", selection: "")
    assert_empty ids
    assert Catalog.seed_rows(@profiles, ids).all? { |row| row.fetch(:is_archived) }
  end

  def test_explicit_selection
    ids = Catalog.enabled_ids(@profiles, mode: "academy", selection: "1401")
    assert_equal [1401], ids
    rows = Catalog.seed_rows(@profiles, ids)
    assert rows[0].fetch(:is_archived)
    refute rows[1].fetch(:is_archived)
    assert_equal "script.py", rows[1].fetch(:source_file)
  end

  def test_bad_configuration_fails_closed
    ["", "71", "1301,1301", "1401,", " 1401", "abc"].each do |selection|
      assert_raises(ArgumentError) { Catalog.enabled_ids(@profiles, mode: "academy", selection: selection) }
    end
    assert_raises(ArgumentError) { Catalog.enabled_ids(@profiles, mode: "unknown", selection: "1401") }
    assert_raises(ArgumentError) { Catalog.enabled_ids(@profiles, mode: "legacy", selection: "1401") }
  end

  def test_modified_command_is_rejected
    @profiles[0]["run_cmd"] = "/bin/bash script.py"
    Tempfile.create("runtime-catalog") do |file|
      file.write(JSON.generate(schema_version: 1, profiles: @profiles))
      file.flush
      assert_raises(ArgumentError) { Catalog.load_profiles(path: file.path) }
    end
  end
end
