# frozen_string_literal: true

require "ast/template"

module Kettle
  module Fwd
    # One forwarding gem's settings from the canonical repo root's .kettle/fwd.yml.
    class Config
      KEYS = %w[
        authors canonical_requirement canonical_entrypoint canonical_namespace namespaces
        post_install_message tag_prefix require_paths executables runtime_warning
      ].freeze

      attr_reader :name, :settings

      # @return [Array<Config>] one per entry under `fwd:`
      def self.load_all(root, **_options)
        data = Ast::Template::ToolConfig.load(root, canonical: CONFIG_PATH, tool: "kettle-fwd", error_class: Error)
        entries = data.fetch("fwd", nil)
        raise Error, "#{CONFIG_PATH} must have a `fwd:` mapping of fwd gem names" unless entries.is_a?(Hash) && !entries.empty?

        entries.map { |name, settings| new(name, settings || {}) }
      end

      def initialize(name, settings, **_options)
        raise Error, "fwd gem name must be a string" unless name.is_a?(String) && !name.empty?
        raise Error, "fwd.#{name} must be a mapping" unless settings.is_a?(Hash)

        unknown = settings.keys - KEYS
        raise Error, "fwd.#{name}: unknown keys #{unknown.join(", ")}" unless unknown.empty?

        @name = name
        @settings = settings
      end

      def [](key)
        settings[key]
      end

      def post_install_message?
        settings.fetch("post_install_message", true)
      end

      def runtime_warning?
        value = settings.fetch("runtime_warning", false)
        unless value == true || value == false
          raise Error, "fwd.#{name}.runtime_warning must be true or false"
        end
        value
      end

      def tag_prefix
        settings.fetch("tag_prefix", "#{name}/")
      end

      # @return [Array<Hash{String=>String}>] {"from" => old constant, "to" => canonical constant}
      def namespaces
        Array(settings["namespaces"]).map do |entry|
          unless entry.is_a?(Hash) && entry["from"].is_a?(String) && entry["to"].is_a?(String)
            raise Error, "fwd.#{name}.namespaces entries need string `from` and `to`"
          end

          entry
        end
      end
    end
  end
end
