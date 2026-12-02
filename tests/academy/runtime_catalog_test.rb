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
    assert_equal [1301, 1401, 1501, 1502, 1601, 1602, 1603, 1701, 1702, 1703], @profiles.map { |p| p.fetch("id") }
    assert_equal %w[3.13.18 3.14.10 21 25 15 15 15 13 13 13], @profiles.map { |p| p.fetch("version") }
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
  def test_java_resources_and_selection
    java = @profiles.select { |p| p.fetch("family") == "java" }
    java.each do |profile|
      assert_equal({memory_limit: 262144, max_processes_and_or_threads: 32}, Catalog.resource_requirements(profile))
    end
    assert_equal({memory_limit: 0, max_processes_and_or_threads: 0}, Catalog.resource_requirements(@profiles.first))
    assert_equal [1501, 1502], Catalog.enabled_ids(@profiles, mode: "academy", selection: "1501,1502")
  end

  def test_java_command_and_resource_tampering_is_rejected
    [
      ["compile_cmd", "/bin/bash %s Main.java"],
      ["run_cmd", "/bin/bash Main.java"],
      ["min_memory_kib", 1],
      ["min_processes", 1]
    ].each do |key, value|
      profiles = Catalog.load_profiles
      profiles[2][key] = value
      Tempfile.create("java-catalog") do |file|
        file.write(JSON.generate(schema_version: 1, profiles: profiles))
        file.flush
        assert_raises(ArgumentError) { Catalog.load_profiles(path: file.path) }
      end
    end
  end
  def test_cpp_profiles_and_resources
    cpp = @profiles.select { |p| p.fetch("family") == "cpp" }
    assert_equal 6, cpp.size
    cpp.each do |profile|
      assert_equal({memory_limit: 65536, max_processes_and_or_threads: 8}, Catalog.resource_requirements(profile))
    end
    assert_equal [1601, 1602, 1603], Catalog.enabled_ids(@profiles, mode: "academy", selection: "1601,1602,1603")
  end

  def test_cpp_catalog_tampering_is_rejected
    [
      ["compile_cmd", "/bin/bash %s main.cpp"],
      ["run_cmd", "/bin/bash"],
      ["standard", "c++26"],
      ["version", "13"],
      ["id", 1701],
      ["min_memory_kib", 1],
      ["min_processes", 1]
    ].each do |key, value|
      profiles = Catalog.load_profiles
      profiles[4][key] = value
      Tempfile.create("cpp-catalog") do |file|
        file.write(JSON.generate(schema_version: 1, profiles: profiles))
        file.flush
        assert_raises(ArgumentError) { Catalog.load_profiles(path: file.path) }
      end
    end
  end
  def test_vps_layout_is_fixed_and_default_is_unchanged
    host = Catalog.load_profiles(layout: "vps-ubuntu24")
    system = Catalog.load_profiles(layout: "system")
    [1601, 1602, 1603].each do |id|
      actual = host.find { |profile| profile.fetch("id") == id }.fetch("compile_cmd")
      assert_match %r{\A/usr/local/judge0m/gcc/15\.3\.0/bin/g\+\+ -B/usr/bin/ }, actual
      assert_includes actual, "-static-libstdc++ -static-libgcc"
      assert_match %r{\A/usr/bin/g\+\+-15 }, system.find { |profile| profile.fetch("id") == id }.fetch("compile_cmd")
    end
    assert_equal system.find { |p| p["id"] == 1701 }, host.find { |p| p["id"] == 1701 }
    assert_raises(ArgumentError) { Catalog.load_profiles(layout: "/tmp/custom-compiler") }
  end

end
