# frozen_string_literal: true

require "kettle/fwd"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"

RSpec.describe Kettle::Fwd::CLI do
  let(:out) { StringIO.new }
  let(:err) { StringIO.new }
  let(:fwd_config) do
    <<~YAML
      fwd:
        old-gem:
          authors: ["Maintainer"]
          canonical_namespace: NewGem
    YAML
  end

  around do |example|
    Dir.mktmpdir do |dir|
      @root = dir
      File.write(File.join(dir, "new-gem.gemspec"), <<~RUBY)
        Gem::Specification.new do |spec|
          spec.name = "new-gem"
          spec.version = "2.3.4"
          spec.authors = ["A", "B"]
          spec.email = ["a@example.com"]
          spec.summary = "🎁 The new gem."
          spec.homepage = "https://example.com/new-gem"
          spec.licenses = ["MIT"]
          spec.required_ruby_version = ">= 3.1"
        end
      RUBY
      File.write(File.join(dir, "MIT.md"), "MIT license text\n")
      FileUtils.mkdir_p(File.join(dir, ".kettle"))
      File.write(File.join(dir, ".kettle", "fwd.yml"), fwd_config)
      example.run
    end
  end

  attr_reader :root

  def run(*args)
    described_class.call([*args, "--root", root], out: out, err: err)
  end

  def read(path)
    File.read(File.join(root, "fwd", "old-gem", path))
  end

  it "plans creates without writing" do
    expect(run("plan")).to eq(0)
    expect(out.string).to include("create  fwd/old-gem/old-gem.gemspec", "create  fwd/old-gem/MIT.md")
    expect(File.exist?(File.join(root, "fwd"))).to be(false)
  end

  it "applies, then check reports up to date" do
    expect(run("apply")).to eq(0)
    expect(described_class.call(["check", "--root", root], out: StringIO.new, err: err)).to eq(0)
  end

  it "renders a gemspec that depends only on the canonical gem" do
    run("apply")
    spec = Gem::Specification.load(File.join(root, "fwd", "old-gem", "old-gem.gemspec"))

    expect(spec.name).to eq("old-gem")
    expect(spec.version.to_s).to eq("2.3.4")
    expect(spec.authors).to eq(["Maintainer"])
    expect(spec.summary).to eq("🎁 Wrapper for new-gem. Use new-gem directly.")
    expect(spec.runtime_dependencies.map(&:to_s)).to eq(["new-gem (~> 2.3)"])
    expect(spec.files).to match_array(%w[lib/old-gem.rb README.md CHANGELOG.md MIT.md])
    expect(spec.metadata["source_code_uri"]).to eq("https://example.com/new-gem/tree/old-gem/v2.3.4/fwd/old-gem")
    expect(read("old-gem.gemspec")).to include("OLD_GEM_NO_POST_INSTALL_MESSAGE", "bundle remove old-gem && bundle add new-gem")
  end

  it "forwards the require and documents the namespace" do
    run("apply")

    expect(read("lib/old-gem.rb")).to end_with(%(require "new-gem"\n))
    expect(read("README.md")).to include("the namespace (`NewGem`)", "[MIT](MIT.md)")
  end

  context "with runtime warnings" do
    def require_forwarder(warning_flag)
      lib = File.join(root, "fwd", "old-gem", "lib")
      File.write(File.join(lib, "new-gem.rb"), "CANONICAL_LOADED = true\n")
      Open3.capture3(RbConfig.ruby, warning_flag, "-I", lib, "-e", 'require "old-gem"; abort "not loaded" unless CANONICAL_LOADED')
    end

    it "does not warn by default" do
      expect(run("apply")).to eq(0)
      _, stderr, status = require_forwarder("-W:deprecated")
      expect(status).to be_success
      expect(stderr).to eq("")
    end

    it "warns only when deprecation warnings are enabled" do
      File.write(File.join(root, ".kettle", "fwd.yml"), "fwd:\n  old-gem:\n    runtime_warning: true\n")
      expect(run("apply")).to eq(0)

      _, stderr, status = require_forwarder("-W:deprecated")
      expect(status).to be_success
      expect(stderr).to include("old-gem forwards to new-gem", "bundle remove old-gem && bundle add new-gem")

      _, stderr, status = require_forwarder("-W:no-deprecated")
      expect(status).to be_success
      expect(stderr).to eq("")
    end

    it "rejects non-boolean settings" do
      File.write(File.join(root, ".kettle", "fwd.yml"), "fwd:\n  old-gem:\n    runtime_warning: 'false'\n")
      expect(run("apply")).to eq(2)
      expect(err.string).to include("runtime_warning must be true or false")
      expect(File.exist?(File.join(root, "fwd"))).to be(false)
    end
  end

  it "check exits 1 on drift and never overwrites the CHANGELOG" do
    run("apply")
    File.write(File.join(root, "fwd", "old-gem", "CHANGELOG.md"), "hand edits\n")
    File.write(File.join(root, "fwd", "old-gem", "README.md"), "stale\n")
    File.write(File.join(root, "fwd", "old-gem", "stray.txt"), "x\n")
    out.truncate(0)
    out.rewind

    expect(run("check")).to eq(1)
    expect(out.string).to include("update  fwd/old-gem/README.md", "extra   fwd/old-gem/stray.txt")
    expect(out.string).not_to include("CHANGELOG")
    run("apply")
    expect(read("CHANGELOG.md")).to eq("hand edits\n")
    expect(File.exist?(File.join(root, "fwd", "old-gem", "stray.txt"))).to be(true)
  end

  context "with post_install_message off and namespace aliases" do
    let(:fwd_config) do
      <<~YAML
        fwd:
          old-gem:
            post_install_message: false
            namespaces:
              - {from: "Outer::OldGem", to: "NewGem"}
      YAML
    end

    it "omits the message and aliases the old constant" do
      run("apply")

      expect(read("old-gem.gemspec")).not_to include("post_install_message")
      expect(read("lib/old-gem.rb")).to include("Outer.const_set(:OldGem, NewGem) unless Outer.const_defined?(:OldGem, false)")
      expect(read("README.md")).to include("`Outer::OldGem` is an alias of `NewGem`")
    end
  end

  context "with an invalid config" do
    let(:fwd_config) { "fwd:\n  old-gem:\n    bogus: 1\n" }

    it "reports the error and exits 2" do
      expect(run("plan")).to eq(2)
      expect(err.string).to include("unknown keys bogus")
    end
  end

  context "with canonical version requirements" do
    it "accepts a requirement satisfied by the canonical version" do
      File.write(File.join(root, ".kettle", "fwd.yml"), "fwd:\n  old-gem:\n    canonical_requirement: '~> 2.3'\n")
      expect(run("apply")).to eq(0)
      spec = Gem::Specification.load(File.join(root, "fwd", "old-gem", "old-gem.gemspec"))
      expect(spec.runtime_dependencies.first.requirement.to_s).to eq("~> 2.3")
    end

    it "rejects an excluded canonical version before writing any forwarder" do
      File.write(File.join(root, ".kettle", "fwd.yml"), "fwd:\n  first-gem: {}\n  old-gem:\n    canonical_requirement: '~> 3.0'\n")
      expect(run("apply")).to eq(2)
      expect(err.string).to include("fwd.old-gem.canonical_requirement", "new-gem 2.3.4")
      expect(File.exist?(File.join(root, "fwd"))).to be(false)
    end

    ["not a requirement", 3, false].each do |value|
      it "rejects invalid requirement #{value.inspect} without writing" do
        File.write(File.join(root, ".kettle", "fwd.yml"), {"fwd" => {"old-gem" => {"canonical_requirement" => value}}}.to_yaml)
        expect(run("apply")).to eq(2)
        expect(err.string).to include("fwd.old-gem.canonical_requirement")
        expect(File.exist?(File.join(root, "fwd"))).to be(false)
      end
    end
  end

  {
    "no fwd mapping" => ["other: 1\n", "must have a `fwd:` mapping"],
    "a non-mapping entry" => ["fwd:\n  old-gem: 3\n", "fwd.old-gem must be a mapping"],
    "a bad namespaces entry" => ["fwd:\n  old-gem:\n    namespaces: [Foo]\n", "need string `from` and `to`"]
  }.each do |label, (yaml, message)|
    context "with #{label}" do
      let(:fwd_config) { yaml }

      it "exits 2 with a clear error" do
        expect(run("plan")).to eq(2)
        expect(err.string).to include(message)
      end
    end
  end

  it "rejects an unknown command" do
    expect(run("nope")).to eq(2)
  end
end
