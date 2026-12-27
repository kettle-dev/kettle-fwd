# frozen_string_literal: true

require "ast/template"
require "token/resolver"

module Kettle
  module Fwd
    # Renders one fwd gem's files from templates.
    class Generator
      TEMPLATES = File.expand_path("templates", __dir__)
      TOKEN_CONFIG = Token::Resolver::Config.new(separators: ["|"]).freeze

      attr_reader :config, :canonical

      def initialize(config, canonical, **_options)
        @config = config
        @canonical = canonical
        validate_requirement!
      end

      def dir = File.join("fwd", config.name)

      # @return [Hash{String => Array(String, Symbol)}] repo-relative path => [content, policy]
      def files
        out = {
          "#{dir}/#{config.name}.gemspec" => [render("gemspec.rb.tt"), :managed],
          "#{dir}/lib/#{config.name}.rb" => [render("lib/entrypoint.rb.tt"), :managed],
          "#{dir}/test/smoke_test.rb" => [render("test/smoke_test.rb.tt"), :managed],
          "#{dir}/README.md" => [render("README.md.tt"), :managed],
          "#{dir}/CHANGELOG.md" => [render("CHANGELOG.md.tt"), :create_only]
        }
        canonical.license_files.each do |file|
          out["#{dir}/#{file}"] = [File.read(File.join(canonical.root, file)), :managed]
        end
        out
      end

      def tokens
        @tokens ||= {
          "KF|FWD_GEM" => config.name,
          "KF|CANONICAL_GEM" => canonical.name,
          "KF|CANONICAL_ENTRYPOINT" => config["canonical_entrypoint"] || canonical.name,
          "KF|CANONICAL_REQUIREMENT" => config["canonical_requirement"] || canonical.default_requirement,
          "KF|VERSION" => canonical.version.to_s,
          "KF|AUTHORS" => Array(config["authors"] || canonical.spec.authors).inspect,
          "KF|EMAIL" => Array(canonical.spec.email).inspect,
          "KF|HOMEPAGE" => canonical.homepage,
          "KF|LICENSES" => canonical.licenses.inspect,
          "KF|REQUIRED_RUBY" => canonical.spec.required_ruby_version.to_s,
          "KF|EMOJI" => canonical.emoji,
          "KF|TAG_PREFIX" => config.tag_prefix,
          "KF|ENV_PREFIX" => config.name.upcase.gsub(/[^A-Z0-9]+/, "_"),
          "KF|TEST_CLASS" => config.name.split(/[^A-Za-z0-9]+/).map(&:capitalize).join,
          "KF|PACKAGE_FILES" => package_files.map { |f| "    #{f.gsub(" ", "\\ ")}" }.join("\n"),
          "KF|LICENSE_LINKS" => license_links,
          "KF|NAMESPACE_NOTE" => namespace_note,
          "KF|RUNTIME_WARNING" => runtime_warning,
          "KF|ALIASES" => aliases
        }
      end

      private

      def validate_requirement!
        value = config["canonical_requirement"]
        value = canonical.default_requirement if value.nil?
        unless value.is_a?(String)
          raise Error, "fwd.#{config.name}.canonical_requirement must be a RubyGems requirement string"
        end

        begin
          requirement = Gem::Requirement.new(value)
        rescue Gem::Requirement::BadRequirementError
          raise Error, "fwd.#{config.name}.canonical_requirement is invalid: #{value.inspect}"
        end
        return if requirement.satisfied_by?(canonical.version)

        raise Error, "fwd.#{config.name}.canonical_requirement #{value.inspect} excludes #{canonical.name} #{canonical.version}"
      end

      def render(template)
        content = File.read(File.join(TEMPLATES, template))
        if content.include?("{KF|POST_INSTALL}")
          content = content.sub("{KF|POST_INSTALL}", config.post_install_message? ? render("post_install.rb.tt") : "")
        end
        Ast::Template::TokenApplication.apply_tokens(content, tokens, config: TOKEN_CONFIG, namespace: "KF").sub(/\n+\z/, "\n")
      end

      def package_files
        ["lib/#{config.name}.rb", "README.md", "CHANGELOG.md", *canonical.license_files]
      end

      def runtime_warning
        return "" unless config.runtime_warning?

        message = "#{config.name} forwards to #{canonical.name}; use bundle remove #{config.name} && bundle add #{canonical.name}.\n".inspect
        "if defined?(Warning) && Warning.respond_to?(:[])\n  Warning.warn(#{message}, category: :deprecated)\nelse\n  warn #{message}\nend\n"
      end

      def license_links
        links = canonical.license_files.map { |f| "[#{File.basename(f, ".md")}](#{f.gsub(" ", "%20")})" }
        links.empty? ? canonical.licenses.join(" or ") : links.join(" or ")
      end

      def namespace_note
        ns = config["canonical_namespace"]
        if config.namespaces.any?
          renamed = config.namespaces.map { |n| "`#{n["from"]}` is an alias of `#{n["to"]}`" }.join("; ")
          "Code using the old namespace keeps working (#{renamed}), but prefer the canonical names."
        elsif ns
          "No code changes are needed: the namespace (`#{ns}`) and require paths are the same."
        else
          "No code changes are needed: the require paths are the same."
        end
      end

      def aliases
        config.namespaces.map do |n|
          parent, _, const = n["from"].rpartition("::")
          owner = parent.empty? ? "Object" : parent
          "#{owner}.const_set(:#{const}, #{n["to"]}) unless #{owner}.const_defined?(:#{const}, false)"
        end.join("\n")
      end
    end
  end
end
